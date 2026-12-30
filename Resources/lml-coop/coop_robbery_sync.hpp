// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Shared Store Robbery & Co-op Heist State Machine
//
// Coordinates store robberies, register holdups, loot bags, getaway vehicles,
// alarm escalation, and per-store cooldowns between Jason and Lucia:
//  - Up to 16 tracked stores with independent robbery cooldowns
//  - Deterministic state transitions: Idle -> Threatening -> RegisterOpening ->
//    BagFilling -> AlarmTriggered -> Escaping -> Completed / Failed -> Cooldown
//  - Supports Jason + Lucia split roles (e.g. one intimidates clerk, other grabs
//    bags or waits in getaway vehicle)
//  - Loot bag pickup / drop / handoff between players with zero duplication
//  - Integrates cleanly with SharedWantedCoordinator and EconomyInventorySync

#pragma once

#include "coop_economy_inventory.hpp"
#include "coop_protocol.hpp"
#include "coop_wanted.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

namespace lml::coop {

enum class RobberyPhase : uint8_t {
    Idle            = 0,
    Threatening     = 1, // Player(s) aiming at clerk; intimidation meter rising
    RegisterOpening = 2, // Clerk opening register/safe
    BagFilling      = 3, // Loot accumulating in bag
    AlarmTriggered  = 4, // Silent or loud alarm tripped; police dispatched
    Escaping        = 5, // Players left store with loot; evading police
    Completed       = 6, // Payout settled
    Failed          = 7, // Clerk killed early / players arrested or downed
    Cooldown        = 8, // Store temporarily closed / restocking
};

enum class RobberyRole : uint8_t {
    None       = 0,
    Gunman     = 1, // Keeps clerk intimidated
    Bagger     = 2, // Collects cash from register/safe
    Lookout    = 3, // Watches door / drives getaway vehicle
};

struct LootBagState {
    uint32_t bag_id = 0;
    uint32_t store_hash = 0;
    int32_t cash_value = 0;
    uint8_t carrier_protagonist = 255; // 255 = dropped on ground, 0 = Jason, 1 = Lucia
    Vec3 world_pos{};
    uint8_t secured = 0;
    bool active = false;
};

struct StoreRobberyState {
    uint32_t store_hash = 0;
    Vec3 store_pos{};
    float store_radius_m = 18.0f;
    RobberyPhase phase = RobberyPhase::Idle;
    RobberyRole roles[2]{RobberyRole::None, RobberyRole::None};
    float intimidation = 0.0f;      // 0.0 .. 1.0
    float register_progress = 0.0f; // 0.0 .. 1.0
    float clerk_health = 100.0f;    // 0 .. 100
    float alarm_timer_sec = 0.0f;
    int32_t max_payout = 2500;
    int32_t collected_cash = 0;
    uint32_t getaway_vehicle_id = 0;
    uint32_t tx_id = 0;
    uint8_t alarm_tripped = 0;
    uint8_t escape_stars = 2;
    uint64_t phase_started_ms = 0;
    uint64_t cooldown_until_ms = 0;
    bool registered = false;
};

struct RobberyStats {
    uint32_t started_count = 0;
    uint32_t completed_count = 0;
    uint32_t failed_count = 0;
    uint32_t alarms_tripped = 0;
    uint32_t bag_handoffs = 0;
    int32_t total_cash_paid = 0;
};

class RobberySyncManager {
public:
    static constexpr size_t   kMaxStores            = 16u;
    static constexpr size_t   kMaxLootBags          = 8u;
    static constexpr uint64_t kStoreCooldownMs      = 300000u; // 5 min restock cooldown
    static constexpr float    kIntimidateRatePerSec = 0.55f;
    static constexpr float    kIntimidateDecaySec   = 0.25f;
    static constexpr float    kRegisterOpenSec      = 4.0f;
    static constexpr float    kBagFillRatePerSec    = 450.0f;
    static constexpr float    kDefaultAlarmDelaySec = 14.0f;
    static constexpr float    kBagPickupDistM       = 3.0f;

    void reset() {
        for (auto& s : stores_) s = StoreRobberyState{};
        for (auto& b : bags_) b = LootBagState{};
        next_bag_id_ = 1;
        next_tx_id_ = 1000;
        stats_ = RobberyStats{};
    }

    // Registers a store location with payout cap and police response tier.
    bool register_store(uint32_t store_hash, const Vec3& pos, float radius_m, int32_t max_payout, uint8_t escape_stars = 2) {
        if (store_hash == 0 || !pos.is_finite() || max_payout <= 0) return false;
        for (auto& s : stores_) {
            if (s.registered && s.store_hash == store_hash) {
                s.store_pos = pos;
                s.store_radius_m = clampf(radius_m, 6.0f, 60.0f);
                s.max_payout = max_payout;
                s.escape_stars = escape_stars > 5 ? 5 : (escape_stars == 0 ? 1 : escape_stars);
                return true;
            }
        }
        for (auto& s : stores_) {
            if (!s.registered) {
                s = StoreRobberyState{};
                s.store_hash = store_hash;
                s.store_pos = pos;
                s.store_radius_m = clampf(radius_m, 6.0f, 60.0f);
                s.max_payout = max_payout;
                s.escape_stars = escape_stars > 5 ? 5 : (escape_stars == 0 ? 1 : escape_stars);
                s.registered = true;
                return true;
            }
        }
        return false;
    }

    // Starts a robbery at `store_hash` if idle and off cooldown.
    bool begin_robbery(uint32_t store_hash, uint8_t initiator, uint64_t now_ms) {
        if (initiator > 1u) return false;
        StoreRobberyState* s = find_mut(store_hash);
        if (!s) return false;
        if (s->phase == RobberyPhase::Cooldown) {
            if (now_ms < s->cooldown_until_ms) return false;
            s->phase = RobberyPhase::Idle;
        }
        if (s->phase != RobberyPhase::Idle) return false;

        s->phase = RobberyPhase::Threatening;
        s->roles[initiator] = RobberyRole::Gunman;
        s->roles[initiator ^ 1u] = RobberyRole::None;
        s->intimidation = 0.2f;
        s->register_progress = 0.0f;
        s->clerk_health = 100.0f;
        s->alarm_timer_sec = kDefaultAlarmDelaySec;
        s->collected_cash = 0;
        s->alarm_tripped = 0;
        s->tx_id = next_tx_id_++;
        s->phase_started_ms = now_ms;
        ++stats_.started_count;
        return true;
    }

    // Assigns a co-op role for a player participating in an active store robbery.
    bool assign_role(uint32_t store_hash, uint8_t protagonist, RobberyRole role) {
        if (protagonist > 1u) return false;
        StoreRobberyState* s = find_mut(store_hash);
        if (!s || !is_active_phase(s->phase)) return false;
        s->roles[protagonist] = role;
        return true;
    }

    bool link_getaway_vehicle(uint32_t store_hash, uint32_t vehicle_net_id) {
        StoreRobberyState* s = find_mut(store_hash);
        if (!s || !is_active_phase(s->phase)) return false;
        s->getaway_vehicle_id = vehicle_net_id;
        return true;
    }

    // Steps active robbery timers, intimidation, register opening, loot fill, and alarms.
    void tick_store(
        uint32_t store_hash,
        bool gunman_aiming,
        bool gunman_shouting_or_shooting,
        bool bagger_collecting,
        bool clerk_alive,
        float dt_sec,
        uint64_t now_ms,
        SharedWantedCoordinator* wanted_out = nullptr
    ) {
        StoreRobberyState* s = find_mut(store_hash);
        if (!s || dt_sec <= 0.0f) return;

        if (s->phase == RobberyPhase::Cooldown) {
            if (now_ms >= s->cooldown_until_ms) {
                s->phase = RobberyPhase::Idle;
                s->intimidation = 0.0f;
                s->register_progress = 0.0f;
                s->clerk_health = 100.0f;
            }
            return;
        }

        if (!is_active_phase(s->phase)) return;

        // If clerk dies before register opens, trip alarm immediately & fail if nothing collected.
        if (!clerk_alive && s->phase != RobberyPhase::BagFilling && s->phase != RobberyPhase::Escaping) {
            trip_alarm(*s, now_ms, wanted_out);
            s->clerk_health = 0.0f;
            s->register_progress = 1.0f;
            s->phase = RobberyPhase::BagFilling;
            s->phase_started_ms = now_ms;
            return;
        }

        // Countdown silent/delayed alarm once robbery is underway.
        if (!s->alarm_tripped && s->phase != RobberyPhase::Escaping) {
            const float alarm_speed = gunman_shouting_or_shooting ? 2.2f : 1.0f;
            s->alarm_timer_sec = std::max(0.0f, s->alarm_timer_sec - dt_sec * alarm_speed);
            if (s->alarm_timer_sec <= 0.0f) {
                trip_alarm(*s, now_ms, wanted_out);
            }
        }

        switch (s->phase) {
            case RobberyPhase::Threatening:
                if (gunman_aiming) {
                    const float boost = gunman_shouting_or_shooting ? 1.8f : 1.0f;
                    s->intimidation = std::min(1.0f, s->intimidation + dt_sec * kIntimidateRatePerSec * boost);
                } else {
                    s->intimidation = std::max(0.0f, s->intimidation - dt_sec * kIntimidateDecaySec);
                }
                if (s->intimidation >= 0.75f) {
                    s->phase = RobberyPhase::RegisterOpening;
                    s->phase_started_ms = now_ms;
                }
                break;

            case RobberyPhase::RegisterOpening:
                if (gunman_aiming || bagger_collecting) {
                    const float mult = gunman_shouting_or_shooting ? 1.35f : 1.0f;
                    s->register_progress = std::min(1.0f, s->register_progress + (dt_sec * mult) / kRegisterOpenSec);
                }
                if (s->register_progress >= 1.0f) {
                    s->phase = RobberyPhase::BagFilling;
                    s->phase_started_ms = now_ms;
                }
                break;

            case RobberyPhase::BagFilling:
            case RobberyPhase::AlarmTriggered:
                if (bagger_collecting || gunman_aiming) {
                    const int32_t add = static_cast<int32_t>(kBagFillRatePerSec * dt_sec);
                    s->collected_cash = std::min(s->max_payout, s->collected_cash + std::max(1, add));
                }
                if (s->collected_cash >= s->max_payout) {
                    spawn_loot_bag(s->store_hash, s->collected_cash, s->store_pos, 0);
                    s->phase = RobberyPhase::Escaping;
                    s->phase_started_ms = now_ms;
                    if (!s->alarm_tripped) {
                        trip_alarm(*s, now_ms, wanted_out);
                    }
                }
                break;

            default:
                break;
        }
    }

    // Spawns a tracked loot bag if not already at capacity.
    uint32_t spawn_loot_bag(uint32_t store_hash, int32_t cash_value, const Vec3& pos, uint8_t carrier = 255) {
        if (cash_value <= 0 || !pos.is_finite()) return 0;
        for (auto& b : bags_) {
            if (!b.active) {
                b.bag_id = next_bag_id_++;
                b.store_hash = store_hash;
                b.cash_value = cash_value;
                b.carrier_protagonist = carrier <= 1u ? carrier : 255u;
                b.world_pos = pos;
                b.secured = 0;
                b.active = true;
                return b.bag_id;
            }
        }
        return 0;
    }

    // Drops a carried loot bag onto the ground (e.g. if carrier is downed).
    bool drop_bag(uint32_t bag_id, const Vec3& drop_pos) {
        if (!drop_pos.is_finite()) return false;
        LootBagState* b = find_bag_mut(bag_id);
        if (!b || b->secured) return false;
        b->carrier_protagonist = 255;
        b->world_pos = drop_pos;
        return true;
    }

    // Transfers a dropped bag to a nearby protagonist within kBagPickupDistM.
    bool pickup_bag(uint32_t bag_id, uint8_t protagonist, const Vec3& player_pos) {
        if (protagonist > 1u || !player_pos.is_finite()) return false;
        LootBagState* b = find_bag_mut(bag_id);
        if (!b || b->secured || b->carrier_protagonist != 255) return false;
        if ((player_pos - b->world_pos).length_sq() > (kBagPickupDistM * kBagPickupDistM)) return false;
        b->carrier_protagonist = protagonist;
        ++stats_.bag_handoffs;
        return true;
    }

    // Completes a robbery once players escape police heat, settling 50/50 split cleanly.
    bool complete_robbery(uint32_t store_hash, uint64_t now_ms, EconomyInventorySync* eco = nullptr, CashSplit* out_split = nullptr) {
        StoreRobberyState* s = find_mut(store_hash);
        if (!s || (s->phase != RobberyPhase::Escaping && s->phase != RobberyPhase::BagFilling && s->phase != RobberyPhase::AlarmTriggered)) {
            return false;
        }
        if (s->collected_cash <= 0) {
            return fail_robbery(store_hash, now_ms);
        }

        const int32_t payout = s->collected_cash;
        if (eco) {
            eco->credit_shared_payout(s->tx_id, payout, out_split);
        } else if (out_split) {
            *out_split = WorldEventsManager::split_payout(payout);
        }

        for (auto& b : bags_) {
            if (b.active && b.store_hash == store_hash) {
                b.secured = 1;
                b.active = false;
            }
        }

        s->phase = RobberyPhase::Cooldown;
        s->cooldown_until_ms = now_ms + kStoreCooldownMs;
        s->phase_started_ms = now_ms;
        ++stats_.completed_count;
        stats_.total_cash_paid += payout;
        return true;
    }

    bool fail_robbery(uint32_t store_hash, uint64_t now_ms) {
        StoreRobberyState* s = find_mut(store_hash);
        if (!s || !is_active_phase(s->phase)) return false;
        for (auto& b : bags_) {
            if (b.active && b.store_hash == store_hash) b = LootBagState{};
        }
        s->phase = RobberyPhase::Cooldown;
        s->cooldown_until_ms = now_ms + (kStoreCooldownMs / 2u);
        s->collected_cash = 0;
        s->phase_started_ms = now_ms;
        ++stats_.failed_count;
        return true;
    }

    const StoreRobberyState* get_store(uint32_t store_hash) const {
        for (const auto& s : stores_) {
            if (s.registered && s.store_hash == store_hash) return &s;
        }
        return nullptr;
    }

    const LootBagState* get_bag(uint32_t bag_id) const {
        for (const auto& b : bags_) {
            if (b.active && b.bag_id == bag_id) return &b;
        }
        return nullptr;
    }

    RobberyStats stats() const { return stats_; }

private:
    static bool is_active_phase(RobberyPhase p) {
        return p == RobberyPhase::Threatening ||
               p == RobberyPhase::RegisterOpening ||
               p == RobberyPhase::BagFilling ||
               p == RobberyPhase::AlarmTriggered ||
               p == RobberyPhase::Escaping;
    }

    void trip_alarm(StoreRobberyState& s, uint64_t now_ms, SharedWantedCoordinator* wanted) {
        if (!s.alarm_tripped) {
            s.alarm_tripped = 1;
            ++stats_.alarms_tripped;
            if (wanted) {
                wanted->update_local(s.escape_stars, kWantedCauseRobbery, now_ms);
            }
        }
    }

    StoreRobberyState* find_mut(uint32_t store_hash) {
        for (auto& s : stores_) {
            if (s.registered && s.store_hash == store_hash) return &s;
        }
        return nullptr;
    }

    LootBagState* find_bag_mut(uint32_t bag_id) {
        for (auto& b : bags_) {
            if (b.active && b.bag_id == bag_id) return &b;
        }
        return nullptr;
    }

    std::array<StoreRobberyState, kMaxStores> stores_{};
    std::array<LootBagState, kMaxLootBags> bags_{};
    uint32_t next_bag_id_ = 1;
    uint32_t next_tx_id_ = 1000;
    RobberyStats stats_{};
};

} // namespace lml::coop
