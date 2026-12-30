// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Spatial Interest Management & Bandwidth Governor
//
// Keeps bandwidth low and frame times steady over both Wi-Fi and UPnP internet:
//  - Scales partner / NPC / vehicle update cadence smoothly by distance
//  - Adaptive congestion controller reacts to RTT spikes & packet loss
//  - Per-channel rolling byte accounting (Transform, Vehicle, NPC, Combat, Voice, Reliable)
//  - Soft budget throttling so voice & critical wanted/mission events are never starved

#pragma once

#include "coop_protocol.hpp"

#include <algorithm>
#include <array>
#include <cstdint>

namespace lml::coop {

enum class NetChannel : uint8_t {
    Transform = 0,
    Vehicle   = 1,
    ActorAI   = 2,
    Combat    = 3,
    World     = 4,
    Voice     = 5,
    Reliable  = 6,
    Count     = 7,
};

enum class DistanceTier : uint8_t {
    Close   = 0, // <= 30 m:  20 Hz
    Medium  = 1, // <= 120 m: 10 Hz
    Far     = 2, // <= 350 m:  4 Hz
    Distant = 3, //  > 350 m:  1 Hz
};

struct BandwidthSnapshot {
    uint32_t total_bytes_per_sec = 0;
    uint32_t budget_bytes_per_sec = 48000;
    uint32_t channel_bps[static_cast<size_t>(NetChannel::Count)]{};
    uint32_t throttled_packets = 0;
    float congestion_scale = 1.0f; // 0.35 .. 1.0
    uint8_t congested = 0;
};

class InterestManager {
public:
    static constexpr uint32_t kDefaultBudgetBps = 48000u; // ~48 KB/s (plenty for 2-player co-op + voice)
    static constexpr uint32_t kMinBudgetBps     = 16000u;
    static constexpr uint32_t kMaxBudgetBps     = 128000u;
    static constexpr uint64_t kWindowMs         = 1000u;

    void reset() {
        budget_bps_ = kDefaultBudgetBps;
        congestion_scale_ = 1.0f;
        window_start_ms_ = 0;
        channel_bytes_.fill(0);
        last_channel_bps_.fill(0);
        last_total_bps_ = 0;
        throttled_packets_ = 0;
        congested_ = false;
    }

    void set_budget_bps(uint32_t bps) {
        budget_bps_ = std::max(kMinBudgetBps, std::min(kMaxBudgetBps, bps));
    }

    static DistanceTier classify_distance(const Vec3& a, const Vec3& b) {
        const float d_sq = (a - b).length_sq();
        if (d_sq <= 30.0f * 30.0f) return DistanceTier::Close;
        if (d_sq <= 120.0f * 120.0f) return DistanceTier::Medium;
        if (d_sq <= 350.0f * 350.0f) return DistanceTier::Far;
        return DistanceTier::Distant;
    }

    // Returns recommended send interval (ms) for an entity at `dist` taking congestion into account.
    uint64_t recommended_interval_ms(DistanceTier tier, NetChannel channel) const {
        uint64_t base_ms = 50u;
        switch (tier) {
            case DistanceTier::Close:   base_ms = 50u;   break; // 20 Hz
            case DistanceTier::Medium:  base_ms = 100u;  break; // 10 Hz
            case DistanceTier::Far:     base_ms = 250u;  break; // 4 Hz
            case DistanceTier::Distant: base_ms = 1000u; break; // 1 Hz
        }
        if (channel == NetChannel::ActorAI && tier != DistanceTier::Close) {
            base_ms *= 2u; // NPCs need less cadence than protagonists
        }
        const float scale = 1.0f / std::max(0.35f, congestion_scale_);
        return static_cast<uint64_t>(static_cast<float>(base_ms) * scale);
    }

    // Feeds live link telemetry to adapt the congestion scale gently.
    void update_congestion(float rtt_ms, float packet_loss_pct) {
        const bool bad = (packet_loss_pct >= 5.0f) || (rtt_ms >= 180.0f);
        const bool great = (packet_loss_pct < 1.0f) && (rtt_ms < 80.0f);
        if (bad) {
            congestion_scale_ = std::max(0.35f, congestion_scale_ * 0.85f);
            congested_ = true;
        } else if (great) {
            congestion_scale_ = std::min(1.0f, congestion_scale_ + 0.05f);
            if (congestion_scale_ >= 0.9f) congested_ = false;
        }
    }

    // Checks whether `channel` is allowed to send `bytes` right now.
    // Reliable and Voice channels are never dropped by the soft governor.
    bool allow_send(NetChannel channel, uint32_t bytes, uint64_t now_ms) {
        roll_window_if_needed(now_ms);
        const size_t idx = static_cast<size_t>(channel);
        if (idx >= static_cast<size_t>(NetChannel::Count)) return false;

        if (channel == NetChannel::Reliable || channel == NetChannel::Voice || channel == NetChannel::Combat) {
            channel_bytes_[idx] += bytes;
            return true;
        }

        const uint32_t used = total_current_bytes();
        const uint32_t effective_budget = static_cast<uint32_t>(static_cast<float>(budget_bps_) * congestion_scale_);
        if (used + bytes > effective_budget) {
            ++throttled_packets_;
            return false;
        }
        channel_bytes_[idx] += bytes;
        return true;
    }

    BandwidthSnapshot snapshot(uint64_t now_ms) {
        roll_window_if_needed(now_ms);
        BandwidthSnapshot s{};
        s.total_bytes_per_sec = last_total_bps_ > 0 ? last_total_bps_ : total_current_bytes();
        s.budget_bytes_per_sec = budget_bps_;
        for (size_t i = 0; i < static_cast<size_t>(NetChannel::Count); ++i) {
            s.channel_bps[i] = last_channel_bps_[i] > 0 ? last_channel_bps_[i] : channel_bytes_[i];
        }
        s.throttled_packets = throttled_packets_;
        s.congestion_scale = congestion_scale_;
        s.congested = congested_ ? 1 : 0;
        return s;
    }

private:
    uint32_t total_current_bytes() const {
        uint32_t sum = 0;
        for (uint32_t b : channel_bytes_) sum += b;
        return sum;
    }

    void roll_window_if_needed(uint64_t now_ms) {
        if (window_start_ms_ == 0) {
            window_start_ms_ = now_ms;
            return;
        }
        if (now_ms >= window_start_ms_ && (now_ms - window_start_ms_) >= kWindowMs) {
            last_channel_bps_ = channel_bytes_;
            last_total_bps_ = total_current_bytes();
            channel_bytes_.fill(0);
            window_start_ms_ = now_ms;
        }
    }

    uint32_t budget_bps_ = kDefaultBudgetBps;
    float congestion_scale_ = 1.0f;
    uint64_t window_start_ms_ = 0;
    std::array<uint32_t, static_cast<size_t>(NetChannel::Count)> channel_bytes_{};
    std::array<uint32_t, static_cast<size_t>(NetChannel::Count)> last_channel_bps_{};
    uint32_t last_total_bps_ = 0;
    uint32_t throttled_packets_ = 0;
    bool congested_ = false;
};

} // namespace lml::coop
