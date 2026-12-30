// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Client-Side Prediction & Authoritative Reconciliation
//
// Keeps movement and driving responsive even over higher-latency UPnP links:
//  - Fixed 64-slot ring buffer of local predicted states keyed by input seq
//  - Compares authoritative host state against historical predicted state
//  - Smooth exponential correction offset for small drift (< 3.5 m)
//  - Instant hard snap for large divergence / teleports (>= 3.5 m)
//  - Tracks misprediction count, peak correction distance, and avg drift

#pragma once

#include "coop_protocol.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

namespace lml::coop {

struct PredictedInput {
    uint32_t seq = 0;
    float dt_sec = 0.016f;
    float move_x = 0.0f;
    float move_y = 0.0f;
    float throttle = 0.0f;
    float brake = 0.0f;
    float steer = 0.0f;
    uint16_t buttons = 0;
};

struct PredictedState {
    uint32_t seq = 0;
    Vec3 pos{};
    Vec3 vel{};
    float heading = 0.0f;
    bool valid = false;
};

struct ReconciliationStats {
    uint32_t inputs_recorded = 0;
    uint32_t reconciles_clean = 0;
    uint32_t reconciles_soft = 0;
    uint32_t reconciles_hard = 0;
    float last_error_m = 0.0f;
    float peak_error_m = 0.0f;
    float current_offset_m = 0.0f;
};

class PredictionReconciler {
public:
    static constexpr size_t kRingCap          = 64u;
    static constexpr float  kSoftThresholdM   = 0.15f; // ignore micro-drift below 15 cm
    static constexpr float  kHardSnapM        = 3.50f; // snap outright past 3.5 m
    static constexpr float  kMaxErrorOffsetM  = 3.00f;
    static constexpr float  kDecayRatePerSec  = 11.0f;

    void reset() {
        for (auto& s : history_) s = PredictedState{};
        for (auto& i : inputs_) i = PredictedInput{};
        head_ = 0;
        count_ = 0;
        visual_offset_ = {};
        heading_offset_ = 0.0f;
        stats_ = ReconciliationStats{};
    }

    // Records a locally predicted state paired with its input command.
    void record(const PredictedInput& input, const PredictedState& state) {
        if (!state.pos.is_finite()) return;
        inputs_[head_] = input;
        history_[head_] = state;
        history_[head_].valid = true;
        head_ = (head_ + 1u) % kRingCap;
        if (count_ < kRingCap) ++count_;
        ++stats_.inputs_recorded;
    }

    // Reconciles against an authoritative snapshot from the host for `ack_seq`.
    // Returns true if a hard snap occurred.
    bool reconcile(uint32_t ack_seq, const Vec3& auth_pos, const Vec3& auth_vel, float auth_heading) {
        if (!auth_pos.is_finite()) return false;
        const size_t idx = find_seq(ack_seq);
        if (idx == kRingCap) return false;

        const Vec3 predicted = history_[idx].pos;
        const Vec3 diff = auth_pos - predicted;
        const float err = diff.length();
        stats_.last_error_m = err;
        if (err > stats_.peak_error_m) stats_.peak_error_m = err;

        if (err < kSoftThresholdM) {
            ++stats_.reconciles_clean;
            return false;
        }

        if (err >= kHardSnapM) {
            visual_offset_ = {};
            heading_offset_ = 0.0f;
            history_[idx].pos = auth_pos;
            history_[idx].vel = auth_vel;
            history_[idx].heading = auth_heading;
            ++stats_.reconciles_hard;
            return true;
        }

        // Accumulate smooth visual error offset so correction eases over ~150 ms.
        visual_offset_ = clamp_magnitude(visual_offset_ + diff, kMaxErrorOffsetM);
        heading_offset_ = clampf(heading_offset_ + shortest_angle_delta(history_[idx].heading, auth_heading), -35.0f, 35.0f);
        history_[idx].pos = auth_pos;
        history_[idx].vel = auth_vel;
        history_[idx].heading = auth_heading;
        ++stats_.reconciles_soft;
        return false;
    }

    // Steps exponential decay on the visual correction offset each render frame.
    void step_decay(float dt_sec) {
        const float dt = clampf(dt_sec, 0.001f, 0.1f);
        const float k = std::exp(-kDecayRatePerSec * dt);
        visual_offset_ = visual_offset_ * k;
        heading_offset_ *= k;
        if (visual_offset_.length_sq() < 1e-6f) visual_offset_ = {};
        if (std::fabs(heading_offset_) < 0.01f) heading_offset_ = 0.0f;
        stats_.current_offset_m = visual_offset_.length();
    }

    Vec3 apply_visual_pos(const Vec3& raw_pos) const {
        return raw_pos + visual_offset_;
    }

    float apply_visual_heading(float raw_heading) const {
        return wrap_degrees_360(raw_heading + heading_offset_);
    }

    // Replays unacknowledged inputs after `ack_seq` using a simple kinematic step.
    Vec3 replay_unacked(uint32_t ack_seq, const Vec3& start_pos, const Vec3& start_vel, float speed_mps) const {
        Vec3 pos = start_pos;
        Vec3 vel = start_vel;
        const size_t oldest = (head_ + kRingCap - count_) % kRingCap;
        for (size_t i = 0; i < count_; ++i) {
            const size_t idx = (oldest + i) % kRingCap;
            if (!history_[idx].valid || history_[idx].seq <= ack_seq) continue;
            const PredictedInput& in = inputs_[idx];
            const float dt = clampf(in.dt_sec, 0.001f, 0.1f);
            vel = {in.move_x * speed_mps, in.move_y * speed_mps, vel.z};
            pos += vel * dt;
        }
        return pos;
    }

    ReconciliationStats stats() const { return stats_; }

private:
    size_t find_seq(uint32_t seq) const {
        for (size_t i = 0; i < count_; ++i) {
            const size_t idx = (head_ + kRingCap - 1u - i) % kRingCap;
            if (history_[idx].valid && history_[idx].seq == seq) return idx;
        }
        return kRingCap;
    }

    std::array<PredictedState, kRingCap> history_{};
    std::array<PredictedInput, kRingCap> inputs_{};
    size_t head_ = 0;
    size_t count_ = 0;
    Vec3 visual_offset_{};
    float heading_offset_ = 0.0f;
    ReconciliationStats stats_{};
};

} // namespace lml::coop
