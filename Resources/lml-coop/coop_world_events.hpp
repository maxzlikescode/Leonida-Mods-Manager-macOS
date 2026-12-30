// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — World Clock, Weather, Store Robberies & Map Ping Sync
//
// Keeps both players in a coherent shared world:
//  - Host-authoritative time-of-day with smooth drift convergence (no sky jumps)
//  - Weather transition blending (0.0 -> 1.0)
//  - Store robbery & co-op activity event queue with deduplication
//  - Rate-limited 3D map pings / shared waypoints with automatic TTL expiry
//  - Deterministic 50/50 loot & robbery payout splitter

#pragma once

#include "coop_protocol.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

namespace lml::coop {

enum class WorldEventKind : uint8_t {
    RobberyStarted      = 1,
    RobberyAlarm        = 2,
    RobberyBagCollected = 3,
    RobberyCompleted    = 4,
    RobberyFailed       = 5,
    ActivityInvite      = 6,
    ActivityAccepted    = 7,
    SafehouseEntered    = 8,
    GarageOpened        = 9,
};

struct WorldEvent {
    uint32_t event_id = 0;
    WorldEventKind kind = WorldEventKind::RobberyStarted;
    uint8_t protagonist = 0;
    uint32_t target_hash = 0; // store / activity / interior hash
    int32_t value = 0;        // cash amount / progress
    Vec3 pos{};
    uint64_t timestamp_ms = 0;
};

struct MapPing {
    uint32_t ping_id = 0;
    uint8_t owner_protagonist = 0;
    uint8_t kind = 0; // 0 = waypoint, 1 = danger, 2 = loot, 3 = regroup
    Vec3 pos{};
    uint64_t created_ms = 0;
    uint64_t expires_ms = 0;
    bool active = false;
};

struct WorldClockState {
    uint8_t hour = 12;
    uint8_t minute = 0;
    uint8_t second = 0;
    uint32_t weather_from_hash = 0;
    uint32_t weather_to_hash = 0;
    float weather_blend = 1.0f; // 0.0 -> 1.0
    float time_scale = 1.0f;
};

struct CashSplit {
    int32_t host_share = 0;
    int32_t guest_share = 0;
};

class WorldEventsManager {
public:
    static constexpr size_t   kEventQueueCap     = 32u;
    static constexpr size_t   kMaxPings          = 4u;
    static constexpr uint64_t kPingCooldownMs    = 1200u;
    static constexpr uint64_t kPingDefaultTtlMs  = 25000u;
    static constexpr uint32_t kSecondsPerDay     = 86400u;

    void reset() {
        clock_ = WorldClockState{};
        accum_seconds_ = 0.0;
        events_.fill(WorldEvent{});
        event_head_ = 0;
        event_count_ = 0;
        last_event_id_ = 0;
        for (auto& p : pings_) p = MapPing{};
        next_ping_id_ = 1;
        last_ping_ms_[0] = 0;
        last_ping_ms_[1] = 0;
        pings_rate_limited_ = 0;
    }

    // Host sets authoritative world time & weather.
    void set_host_clock(uint8_t hour, uint8_t minute, uint8_t second, float time_scale = 1.0f) {
        clock_.hour = hour % 24u;
        clock_.minute = minute % 60u;
        clock_.second = second % 60u;
        clock_.time_scale = clampf(time_scale, 0.0f, 60.0f);
        accum_seconds_ = static_cast<double>(clock_.hour * 3600u + clock_.minute * 60u + clock_.second);
    }

    // Guest converges smoothly toward host clock; snaps only if drift > 15 minutes.
    void sync_remote_clock(uint8_t host_hour, uint8_t host_min, uint8_t host_sec) {
        const double host_s = static_cast<double>((host_hour % 24u) * 3600u + (host_min % 60u) * 60u + (host_sec % 60u));
        double diff = host_s - accum_seconds_;
        if (diff > static_cast<double>(kSecondsPerDay) * 0.5) diff -= static_cast<double>(kSecondsPerDay);
        if (diff < -static_cast<double>(kSecondsPerDay) * 0.5) diff += static_cast<double>(kSecondsPerDay);

        if (std::fabs(diff) > 900.0) {
            accum_seconds_ = host_s;
        } else {
            accum_seconds_ += diff * 0.25;
        }
        wrap_clock();
    }

    void begin_weather_transition(uint32_t new_weather_hash) {
        if (new_weather_hash == clock_.weather_to_hash) return;
        clock_.weather_from_hash = clock_.weather_to_hash;
        clock_.weather_to_hash = new_weather_hash;
        clock_.weather_blend = 0.0f;
    }

    void tick(float dt_sec, uint64_t now_ms) {
        if (dt_sec > 0.0f) {
            accum_seconds_ += static_cast<double>(dt_sec * clock_.time_scale);
            wrap_clock();
            if (clock_.weather_blend < 1.0f) {
                clock_.weather_blend = std::min(1.0f, clock_.weather_blend + dt_sec * 0.1f); // 10 s blend
            }
        }
        for (auto& p : pings_) {
            if (p.active && now_ms >= p.expires_ms) {
                p = MapPing{};
            }
        }
    }

    const WorldClockState& clock() const { return clock_; }

    // Deduplicated push for robbery/activity world events.
    bool push_event(const WorldEvent& ev) {
        if (ev.event_id == 0 || ev.event_id <= last_event_id_) return false;
        if (!ev.pos.is_finite()) return false;
        last_event_id_ = ev.event_id;
        events_[event_head_] = ev;
        event_head_ = (event_head_ + 1u) % kEventQueueCap;
        if (event_count_ < kEventQueueCap) ++event_count_;
        return true;
    }

    bool pop_event(WorldEvent& out) {
        if (event_count_ == 0) return false;
        const size_t tail = (event_head_ + kEventQueueCap - event_count_) % kEventQueueCap;
        out = events_[tail];
        --event_count_;
        return true;
    }

    // Places a shared 3D map ping with per-player anti-spam rate limiting.
    uint32_t place_ping(uint8_t protagonist, uint8_t kind, const Vec3& pos, uint64_t now_ms, uint64_t ttl_ms = kPingDefaultTtlMs) {
        if (protagonist > 1u || !pos.is_finite()) return 0;
        if (last_ping_ms_[protagonist] > 0 && now_ms >= last_ping_ms_[protagonist] &&
            (now_ms - last_ping_ms_[protagonist]) < kPingCooldownMs) {
            ++pings_rate_limited_;
            return 0;
        }
        last_ping_ms_[protagonist] = now_ms;

        // Reuse this player's existing ping of the same kind so map stays clean.
        MapPing* slot = nullptr;
        for (auto& p : pings_) {
            if (p.active && p.owner_protagonist == protagonist && p.kind == kind) {
                slot = &p;
                break;
            }
        }
        if (!slot) {
            for (auto& p : pings_) {
                if (!p.active) {
                    slot = &p;
                    break;
                }
            }
        }
        if (!slot) slot = &pings_[0];

        slot->ping_id = next_ping_id_++;
        slot->owner_protagonist = protagonist;
        slot->kind = kind;
        slot->pos = pos;
        slot->created_ms = now_ms;
        slot->expires_ms = now_ms + (ttl_ms > 1000u ? ttl_ms : kPingDefaultTtlMs);
        slot->active = true;
        return slot->ping_id;
    }

    void clear_pings_for(uint8_t protagonist) {
        for (auto& p : pings_) {
            if (p.active && p.owner_protagonist == protagonist) p = MapPing{};
        }
    }

    const MapPing* active_ping(size_t index) const {
        if (index >= kMaxPings || !pings_[index].active) return nullptr;
        return &pings_[index];
    }

    uint32_t pings_rate_limited() const { return pings_rate_limited_; }

    // Deterministic 50/50 payout splitter for store robberies & shared activities.
    static CashSplit split_payout(int32_t total_amount) {
        if (total_amount <= 0) return {0, 0};
        const int32_t half = total_amount / 2;
        const int32_t rem = total_amount - (half * 2);
        return {half + rem, half};
    }

private:
    void wrap_clock() {
        const double day = static_cast<double>(kSecondsPerDay);
        while (accum_seconds_ < 0.0) accum_seconds_ += day;
        while (accum_seconds_ >= day) accum_seconds_ -= day;
        const uint32_t whole = static_cast<uint32_t>(accum_seconds_);
        clock_.hour = static_cast<uint8_t>((whole / 3600u) % 24u);
        clock_.minute = static_cast<uint8_t>((whole / 60u) % 60u);
        clock_.second = static_cast<uint8_t>(whole % 60u);
    }

    WorldClockState clock_{};
    double accum_seconds_ = 43200.0; // noon default
    std::array<WorldEvent, kEventQueueCap> events_{};
    size_t event_head_ = 0;
    size_t event_count_ = 0;
    uint32_t last_event_id_ = 0;
    std::array<MapPing, kMaxPings> pings_{};
    uint32_t next_ping_id_ = 1;
    uint64_t last_ping_ms_[2]{0, 0};
    uint32_t pings_rate_limited_ = 0;
};

} // namespace lml::coop
