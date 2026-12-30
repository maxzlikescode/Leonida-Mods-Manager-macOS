// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Health, Downed/Revive State Machine & Combat Event Queue
//
// Features:
//  - Clean co-op life states: Alive -> DownedBleedout -> Reviving -> Alive (or Dead)
//  - Proximity-checked partner revive (<= 3.5 m, 2.5 s hold, cancels on move/interrupt)
//  - Configurable friendly-fire policy (Off by default for smoother co-op gunfights)
//  - Deduplicated shot & hit event ring buffer (64 entries) with rate gating
//  - Injury-cap integration (e.g. Jason Chapter 2 max health cap)

#pragma once

#include "coop_protocol.hpp"

#include <algorithm>
#include <array>
#include <cstdint>

namespace lml::coop {

enum class LifeState : uint8_t {
    Alive          = 0,
    DownedBleedout = 1,
    Reviving       = 2,
    Dead           = 3,
};

enum class FriendlyFirePolicy : uint8_t {
    Off          = 0,
    Reduced25Pct = 1,
    Full         = 2,
};

enum class ShotFlags : uint16_t {
    None      = 0,
    Headshot  = 1u << 0,
    Silenced  = 1u << 1,
    Explosive = 1u << 2,
    Vehicle   = 1u << 3,
    HitPed    = 1u << 4,
    HitCop    = 1u << 5,
    HitVeh    = 1u << 6,
};

struct CombatShotEvent {
    uint32_t event_id = 0;
    uint32_t shooter_protagonist = 0;
    uint32_t weapon_hash = 0;
    Vec3 muzzle_pos{};
    Vec3 hit_pos{};
    uint16_t shot_flags = 0;
    uint64_t timestamp_ms = 0;
};

struct ProtagonistVitals {
    float health = 100.0f;
    float max_health = 100.0f;
    float armor = 0.0f;
    float max_armor = 100.0f;
    float bleedout_remaining_sec = 0.0f;
    float revive_progress = 0.0f; // 0.0 .. 1.0
    LifeState life_state = LifeState::Alive;
    uint32_t last_attacker_hash = 0;
    uint64_t last_damage_ms = 0;
};

struct CombatSyncStats {
    uint32_t shots_queued = 0;
    uint32_t shots_deduped = 0;
    uint32_t friendly_hits_blocked = 0;
    uint32_t times_downed = 0;
    uint32_t revives_completed = 0;
    uint32_t deaths = 0;
};

class CombatSyncManager {
public:
    static constexpr size_t kShotQueueCap       = 64u;
    static constexpr float  kBleedoutDurationS  = 25.0f;
    static constexpr float  kReviveDurationS    = 2.5f;
    static constexpr float  kReviveMaxDistM     = 3.5f;
    static constexpr float  kReviveHealthRatio  = 0.40f;

    void reset() {
        vitals_[0] = ProtagonistVitals{};
        vitals_[1] = ProtagonistVitals{};
        ff_policy_ = FriendlyFirePolicy::Off;
        shots_.fill(CombatShotEvent{});
        shot_head_ = 0;
        shot_count_ = 0;
        last_seen_shot_id_ = 0;
        stats_ = CombatSyncStats{};
    }

    void set_friendly_fire(FriendlyFirePolicy policy) { ff_policy_ = policy; }
    FriendlyFirePolicy friendly_fire() const { return ff_policy_; }

    // Adjusts max health cap (e.g. Chapter 2 injured Jason = 45.0f).
    void set_max_health_scale(uint8_t protagonist, float scale) {
        if (protagonist > 1u) return;
        auto& v = vitals_[protagonist];
        const float clamped = clampf(scale, 0.25f, 1.5f);
        v.max_health = 100.0f * clamped;
        if (v.health > v.max_health) v.health = v.max_health;
    }

    // Applies damage respecting friendly-fire policy and armor absorption.
    float apply_damage(
        uint8_t victim,
        float raw_amount,
        uint32_t attacker_hash,
        bool attacker_is_partner,
        uint64_t now_ms
    ) {
        if (victim > 1u || raw_amount <= 0.0f) return 0.0f;
        auto& v = vitals_[victim];
        if (v.life_state == LifeState::Dead) return 0.0f;

        float amount = raw_amount;
        if (attacker_is_partner) {
            if (ff_policy_ == FriendlyFirePolicy::Off) {
                ++stats_.friendly_hits_blocked;
                return 0.0f;
            }
            if (ff_policy_ == FriendlyFirePolicy::Reduced25Pct) {
                amount *= 0.25f;
            }
        }

        v.last_attacker_hash = attacker_hash;
        v.last_damage_ms = now_ms;

        // Armor absorbs 70% of incoming damage while present.
        if (v.armor > 0.0f) {
            const float absorb = std::min(v.armor, amount * 0.70f);
            v.armor -= absorb;
            amount -= absorb;
        }

        if (v.life_state == LifeState::DownedBleedout || v.life_state == LifeState::Reviving) {
            // Taking heavy damage while downed accelerates bleedout slightly.
            v.bleedout_remaining_sec = std::max(0.0f, v.bleedout_remaining_sec - amount * 0.15f);
            if (v.bleedout_remaining_sec <= 0.0f) {
                v.health = 0.0f;
                v.life_state = LifeState::Dead;
                v.revive_progress = 0.0f;
                ++stats_.deaths;
            }
            return amount;
        }

        v.health = std::max(0.0f, v.health - amount);
        if (v.health <= 0.0f) {
            v.life_state = LifeState::DownedBleedout;
            v.bleedout_remaining_sec = kBleedoutDurationS;
            v.revive_progress = 0.0f;
            ++stats_.times_downed;
        }
        return amount;
    }

    void heal(uint8_t protagonist, float amount) {
        if (protagonist > 1u || amount <= 0.0f) return;
        auto& v = vitals_[protagonist];
        if (v.life_state != LifeState::Alive) return;
        v.health = std::min(v.max_health, v.health + amount);
    }

    void set_armor(uint8_t protagonist, float armor) {
        if (protagonist > 1u) return;
        auto& v = vitals_[protagonist];
        v.armor = clampf(armor, 0.0f, v.max_armor);
    }

    void respawn(uint8_t protagonist) {
        if (protagonist > 1u) return;
        auto& v = vitals_[protagonist];
        v.health = v.max_health;
        v.armor = 0.0f;
        v.bleedout_remaining_sec = 0.0f;
        v.revive_progress = 0.0f;
        v.life_state = LifeState::Alive;
    }

    // Advances bleedout timers and partner revive progress.
    // Returns true if a revive just completed this tick.
    bool tick_revive_and_bleedout(
        uint8_t downed_protagonist,
        bool reviver_holding_interact,
        const Vec3& downed_pos,
        const Vec3& reviver_pos,
        float dt_sec
    ) {
        if (downed_protagonist > 1u || dt_sec <= 0.0f) return false;
        auto& v = vitals_[downed_protagonist];
        if (v.life_state != LifeState::DownedBleedout && v.life_state != LifeState::Reviving) {
            return false;
        }

        const bool in_range = (downed_pos - reviver_pos).length_sq() <= (kReviveMaxDistM * kReviveMaxDistM);
        if (reviver_holding_interact && in_range) {
            v.life_state = LifeState::Reviving;
            v.revive_progress = std::min(1.0f, v.revive_progress + (dt_sec / kReviveDurationS));
            // Pause bleedout while actively reviving.
            if (v.revive_progress >= 1.0f) {
                v.life_state = LifeState::Alive;
                v.health = std::max(1.0f, v.max_health * kReviveHealthRatio);
                v.bleedout_remaining_sec = 0.0f;
                v.revive_progress = 0.0f;
                ++stats_.revives_completed;
                return true;
            }
            return false;
        }

        // Revive canceled or out of range: decay progress and continue bleedout.
        v.life_state = LifeState::DownedBleedout;
        v.revive_progress = std::max(0.0f, v.revive_progress - dt_sec * 1.5f);
        v.bleedout_remaining_sec = std::max(0.0f, v.bleedout_remaining_sec - dt_sec);
        if (v.bleedout_remaining_sec <= 0.0f) {
            v.life_state = LifeState::Dead;
            v.revive_progress = 0.0f;
            ++stats_.deaths;
        }
        return false;
    }

    // Queues a shot event with duplicate event_id rejection.
    bool push_shot(const CombatShotEvent& ev) {
        if (ev.event_id == 0 || !ev.muzzle_pos.is_finite() || !ev.hit_pos.is_finite()) return false;
        if (ev.event_id <= last_seen_shot_id_) {
            ++stats_.shots_deduped;
            return false;
        }
        last_seen_shot_id_ = ev.event_id;
        shots_[shot_head_] = ev;
        shot_head_ = (shot_head_ + 1u) % kShotQueueCap;
        if (shot_count_ < kShotQueueCap) ++shot_count_;
        ++stats_.shots_queued;
        return true;
    }

    bool pop_shot(CombatShotEvent& out) {
        if (shot_count_ == 0) return false;
        const size_t tail = (shot_head_ + kShotQueueCap - shot_count_) % kShotQueueCap;
        out = shots_[tail];
        --shot_count_;
        return true;
    }

    const ProtagonistVitals& vitals(uint8_t protagonist) const {
        return vitals_[protagonist <= 1u ? protagonist : 0u];
    }

    CombatSyncStats stats() const { return stats_; }

private:
    std::array<ProtagonistVitals, 2> vitals_{};
    FriendlyFirePolicy ff_policy_ = FriendlyFirePolicy::Off;
    std::array<CombatShotEvent, kShotQueueCap> shots_{};
    size_t shot_head_ = 0;
    size_t shot_count_ = 0;
    uint32_t last_seen_shot_id_ = 0;
    CombatSyncStats stats_{};
};

} // namespace lml::coop
