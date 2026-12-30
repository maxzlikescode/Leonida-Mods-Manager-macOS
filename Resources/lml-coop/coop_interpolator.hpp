// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Adaptive Jitter Buffer & Cubic Hermite Interpolator
//
// Features:
//  - 32-slot chronological snapshot ring buffer with duplicate/out-of-order handling
//  - RFC 3550 EWMA jitter estimation adapting playback delay between 40 ms and 160 ms
//  - Cubic Hermite spline interpolation using position + velocity tangents (smooth on curves)
//  - Quadratic dead reckoning (vel + clamped accel) capped at 250 ms during packet stalls
//  - Exponential error decay so corrections never snap abruptly
//  - Clean teleport / vehicle-swap snapping (> 18 m or model change)
//  - Per-session health telemetry (loss %, jitter ms, buffer depth, extrapolation ms)

#pragma once

#include "coop_protocol.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

namespace lml::coop {

enum class InterpMode : uint8_t {
    None        = 0,
    Interpolate = 1, // Cubic Hermite between two buffered snapshots
    Extrapolate = 2, // Dead reckoning beyond newest buffered snapshot
    Snapped     = 3, // Teleport / initial sample snap
};

struct BlendedState {
    float px = 0.0f, py = 0.0f, pz = 0.0f;
    float vx = 0.0f, vy = 0.0f, vz = 0.0f;
    float heading = 0.0f;
    float pitch = 0.0f;
    float roll = 0.0f;
    uint32_t protagonist = 0;
    uint32_t vehicle_model = 0;
    uint8_t vehicle_seat = 255;
    uint8_t wanted_level = 0;
    uint16_t flags = 0;
    uint8_t interp_mode = 0;
    uint8_t valid = 0;
};

struct CoopTelemetry {
    uint32_t packets_sent = 0;
    uint32_t packets_received = 0;
    uint32_t packets_dropped_crc = 0;
    uint32_t packets_out_of_order = 0;
    uint32_t teleports_snapped = 0;
    float jitter_ms = 0.0f;
    float target_delay_ms = 65.0f;
    float packet_loss_pct = 0.0f;
    float extrapolation_ms = 0.0f;
    float error_offset_m = 0.0f;
    uint32_t buffer_depth = 0;
    uint8_t interp_mode = 0;
    uint8_t shared_wanted_level = 0;
};

class SnapshotInterpolator {
public:
    static constexpr size_t kHistoryCap = 32;
    static constexpr float kMinDelayMs = 40.0f;
    static constexpr float kMaxDelayMs = 160.0f;
    static constexpr float kDefaultDelayMs = 65.0f;

    void reset() {
        history_.fill(Snapshot{});
        count_ = 0;
        has_clock_offset_ = false;
        clock_offset_ms_ = 0.0;
        jitter_ms_ = 0.0f;
        target_delay_ms_ = kDefaultDelayMs;
        last_transit_valid_ = false;
        last_transit_ms_ = 0.0;
        last_seq_ = 0;
        has_seq_ = false;
        expected_packets_ = 0;
        received_packets_ = 0;
        out_of_order_ = 0;
        teleports_ = 0;
        error_offset_ = {};
        heading_error_ = 0.0f;
        last_output_ = {};
        last_mode_ = InterpMode::None;
        last_extrap_ms_ = 0.0f;
        has_output_ = false;
    }

    // Inserts a validated remote snapshot, updates jitter & packet-loss stats,
    // and keeps the history ordered by sender timestamp.
    bool push(const Snapshot& s) {
        // Sequence tracking for packet loss & out-of-order rejection
        if (has_seq_) {
            if (s.seq == last_seq_) {
                return false; // duplicate
            }
            if (s.seq < last_seq_) {
                ++out_of_order_;
                return false;
            }
            const uint32_t delta = s.seq - last_seq_;
            expected_packets_ += delta;
            if (delta > 1) {
                // Keep loss accounting bounded during huge pauses
                if (delta > 64) {
                    expected_packets_ = received_packets_ + 1;
                }
            }
        } else {
            expected_packets_ = 1;
            has_seq_ = true;
        }
        last_seq_ = s.seq;
        ++received_packets_;

        // Update RFC 3550 EWMA jitter estimate and clock offset
        const double transit_ms = static_cast<double>(s.recv_time_ms) - static_cast<double>(s.client_time_ms);
        if (!has_clock_offset_) {
            clock_offset_ms_ = transit_ms;
            has_clock_offset_ = true;
        } else {
            // Smoothly follow gradual clock drift without letting spikes corrupt the render timeline
            const double diff = transit_ms - clock_offset_ms_;
            const double rate = std::fabs(diff) > 250.0 ? 0.25 : 0.015;
            clock_offset_ms_ += diff * rate;
        }

        if (last_transit_valid_) {
            const float d = static_cast<float>(std::fabs(transit_ms - last_transit_ms_));
            jitter_ms_ += (d - jitter_ms_) * (1.0f / 16.0f);
            // Target playback delay = 1 snapshot interval + 2.5x measured jitter
            const float desired = 50.0f + jitter_ms_ * 2.5f;
            const float clamped = clampf(desired, kMinDelayMs, kMaxDelayMs);
            target_delay_ms_ += (clamped - target_delay_ms_) * 0.1f;
        }
        last_transit_ms_ = transit_ms;
        last_transit_valid_ = true;

        // Detect teleport or vehicle swap between consecutive snapshots
        if (count_ > 0) {
            const Snapshot& prev = history_[count_ - 1];
            const bool model_swapped = prev.vehicle_model != s.vehicle_model;
            const bool far_jump = (s.pos - prev.pos).length_sq() > (kTeleportDistM * kTeleportDistM);
            if (model_swapped || far_jump) {
                ++teleports_;
                count_ = 0;
                error_offset_ = {};
                heading_error_ = 0.0f;
            }
        }

        // Append in chronological order by client_time_ms
        if (count_ == kHistoryCap) {
            for (size_t i = 1; i < kHistoryCap; ++i) {
                history_[i - 1] = history_[i];
            }
            --count_;
        }
        history_[count_++] = s;

        // Maintain ascending order if minor local reordering slipped past
        size_t idx = count_ - 1;
        while (idx > 0 && history_[idx].client_time_ms < history_[idx - 1].client_time_ms) {
            std::swap(history_[idx], history_[idx - 1]);
            --idx;
        }
        return true;
    }

    // Evaluates the smoothed remote state at local monotonic time `now_ms`.
    bool sample(uint64_t now_ms, float dt_sec, BlendedState& out) {
        if (count_ == 0 || !has_clock_offset_) {
            out.valid = 0;
            return false;
        }

        const double dt_s = clampf(dt_sec, 0.001f, 0.1f);
        const double render_remote_ms = static_cast<double>(now_ms) - clock_offset_ms_ - static_cast<double>(target_delay_ms_);

        Vec3 raw_pos{};
        Vec3 raw_vel{};
        float raw_heading = 0.0f;
        float raw_pitch = 0.0f;
        float raw_roll = 0.0f;
        const Snapshot* meta = &history_[count_ - 1];
        InterpMode mode = InterpMode::Interpolate;
        float extrap_ms = 0.0f;

        if (count_ == 1 || render_remote_ms <= static_cast<double>(history_[0].client_time_ms)) {
            const Snapshot& a = history_[0];
            meta = &a;
            raw_pos = a.pos;
            raw_vel = a.vel;
            raw_heading = a.heading;
            raw_pitch = a.pitch;
            raw_roll = a.roll;
            mode = (count_ == 1) ? InterpMode::Snapped : InterpMode::Interpolate;
        } else if (render_remote_ms >= static_cast<double>(history_[count_ - 1].client_time_ms)) {
            // Quadratic dead reckoning beyond newest received snapshot (clamped to kMaxExtrapolateS)
            const Snapshot& newest = history_[count_ - 1];
            meta = &newest;
            const double ahead_ms = render_remote_ms - static_cast<double>(newest.client_time_ms);
            const float t_s = clampf(static_cast<float>(ahead_ms * 0.001), 0.0f, kMaxExtrapolateS);
            extrap_ms = t_s * 1000.0f;

            // Only apply gentle acceleration extrapolation during short gaps (< 120 ms)
            const float accel_t = std::min(t_s, 0.12f);
            raw_pos = newest.pos + newest.vel * t_s + newest.accel * (0.5f * accel_t * accel_t);
            raw_vel = clamp_magnitude(newest.vel + newest.accel * accel_t, kMaxSpeedMps);
            raw_heading = wrap_degrees_360(newest.heading + newest.yaw_rate * t_s);
            raw_pitch = newest.pitch;
            raw_roll = newest.roll;
            mode = InterpMode::Extrapolate;
        } else {
            // Locate bracketing snapshots [a, b] where a.t <= render_remote_ms <= b.t
            size_t b_idx = 1;
            while (b_idx < count_ - 1 && static_cast<double>(history_[b_idx].client_time_ms) < render_remote_ms) {
                ++b_idx;
            }
            const Snapshot& a = history_[b_idx - 1];
            const Snapshot& b = history_[b_idx];
            meta = &b;

            const double span_ms = static_cast<double>(b.client_time_ms) - static_cast<double>(a.client_time_ms);
            const float span_s = static_cast<float>(std::max(1.0, span_ms) * 0.001);
            const float u = clampf(static_cast<float>((render_remote_ms - static_cast<double>(a.client_time_ms)) / std::max(1.0, span_ms)), 0.0f, 1.0f);

            // Cubic Hermite basis functions: h00, h10, h01, h11
            const float u2 = u * u;
            const float u3 = u2 * u;
            const float h00 = 2.0f * u3 - 3.0f * u2 + 1.0f;
            const float h10 = u3 - 2.0f * u2 + u;
            const float h01 = -2.0f * u3 + 3.0f * u2;
            const float h11 = u3 - u2;

            // Clamp tangents if span is unusually large to prevent spline overshoot
            const float tan_scale = std::min(span_s, 0.25f);
            const Vec3 m0 = a.vel * tan_scale;
            const Vec3 m1 = b.vel * tan_scale;

            raw_pos = a.pos * h00 + m0 * h10 + b.pos * h01 + m1 * h11;
            raw_vel = a.vel * (1.0f - u) + b.vel * u;
            raw_heading = lerp_angle_deg(a.heading, b.heading, u);
            raw_pitch = lerp_angle_deg(a.pitch, b.pitch, u);
            raw_roll = lerp_angle_deg(a.roll, b.roll, u);
            mode = InterpMode::Interpolate;
        }

        // Exponential error decay when transitioning from extrapolation back to interpolation
        if (has_output_ && mode != InterpMode::Snapped) {
            const float jump_sq = (raw_pos - Vec3{last_output_.px, last_output_.py, last_output_.pz}).length_sq();
            if (jump_sq > (kTeleportDistM * kTeleportDistM)) {
                error_offset_ = {};
                heading_error_ = 0.0f;
                mode = InterpMode::Snapped;
                ++teleports_;
            } else if (last_mode_ == InterpMode::Extrapolate && mode == InterpMode::Interpolate) {
                error_offset_ = Vec3{last_output_.px, last_output_.py, last_output_.pz} - raw_pos;
                heading_error_ = shortest_angle_delta(raw_heading, last_output_.heading);
                if (error_offset_.length() > 4.0f) {
                    error_offset_ = clamp_magnitude(error_offset_, 4.0f);
                }
            }
        }

        const float decay = std::exp(-10.0f * static_cast<float>(dt_s));
        error_offset_ = error_offset_ * decay;
        heading_error_ *= decay;
        if (error_offset_.length_sq() < 1e-6f) error_offset_ = {};
        if (std::fabs(heading_error_) < 0.01f) heading_error_ = 0.0f;

        const Vec3 final_pos = raw_pos + error_offset_;
        const float final_heading = wrap_degrees_360(raw_heading + heading_error_);

        out.px = final_pos.x;
        out.py = final_pos.y;
        out.pz = final_pos.z;
        out.vx = raw_vel.x;
        out.vy = raw_vel.y;
        out.vz = raw_vel.z;
        out.heading = final_heading;
        out.pitch = raw_pitch;
        out.roll = raw_roll;
        out.protagonist = meta->protagonist;
        out.vehicle_model = meta->vehicle_model;
        out.vehicle_seat = meta->vehicle_seat;
        out.wanted_level = meta->wanted_level;
        out.flags = meta->flags;
        out.interp_mode = static_cast<uint8_t>(mode);
        out.valid = 1;

        last_output_ = out;
        last_mode_ = mode;
        last_extrap_ms_ = extrap_ms;
        has_output_ = true;
        return true;
    }

    void fill_telemetry(CoopTelemetry& t) const {
        t.packets_out_of_order = out_of_order_;
        t.teleports_snapped = teleports_;
        t.jitter_ms = jitter_ms_;
        t.target_delay_ms = target_delay_ms_;
        t.extrapolation_ms = last_extrap_ms_;
        t.error_offset_m = error_offset_.length();
        t.buffer_depth = static_cast<uint32_t>(count_);
        t.interp_mode = static_cast<uint8_t>(last_mode_);
        if (expected_packets_ > 0 && expected_packets_ >= received_packets_) {
            const float lost = static_cast<float>(expected_packets_ - received_packets_);
            t.packet_loss_pct = clampf((lost / static_cast<float>(expected_packets_)) * 100.0f, 0.0f, 100.0f);
        } else {
            t.packet_loss_pct = 0.0f;
        }
    }

private:
    std::array<Snapshot, kHistoryCap> history_{};
    size_t count_ = 0;

    bool has_clock_offset_ = false;
    double clock_offset_ms_ = 0.0;
    float jitter_ms_ = 0.0f;
    float target_delay_ms_ = kDefaultDelayMs;
    bool last_transit_valid_ = false;
    double last_transit_ms_ = 0.0;

    uint32_t last_seq_ = 0;
    bool has_seq_ = false;
    uint64_t expected_packets_ = 0;
    uint64_t received_packets_ = 0;
    uint32_t out_of_order_ = 0;
    uint32_t teleports_ = 0;

    Vec3 error_offset_{};
    float heading_error_ = 0.0f;
    BlendedState last_output_{};
    InterpMode last_mode_ = InterpMode::None;
    float last_extrap_ms_ = 0.0f;
    bool has_output_ = false;
};

} // namespace lml::coop
