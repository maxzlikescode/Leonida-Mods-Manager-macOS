// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Shared Ambient NPC, Cop & Enemy AI Sync Pool
//
// Keeps nearby cops, enemies, and key mission/store NPCs coherent across both
// players without flooding the socket:
//  - Fixed pool of up to 48 tracked actors (zero heap allocations)
//  - Deterministic proximity-based AI authority (closest player owns actor;
//    hysteresis prevents ownership thrashing at the midpoint)
//  - Compact 36-byte packed wire delta for each actor update
//  - Alert/combat/flee/ragdoll/dead states + monotonic health coalescing
//  - Automatic despawn/pruning past relevance radius or staleness timeout

#pragma once

#include "coop_protocol.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

namespace lml::coop {

static constexpr size_t kMaxSyncedActors = 48u;

enum class ActorKind : uint8_t {
    Civilian   = 0,
    Cop        = 1,
    SWAT       = 2,
    Enemy      = 3,
    StoreClerk = 4,
    MissionNPC = 5,
};

enum class ActorAIState : uint8_t {
    Idle      = 0,
    Wandering = 1,
    Alert     = 2,
    Combat    = 3,
    Fleeing   = 4,
    Surrender = 5,
    Ragdoll   = 6,
    Dead      = 7,
};

#pragma pack(push, 1)
struct ActorWireState {
    uint32_t actor_net_id;   // [0..4]
    uint32_t model_hash;     // [4..8]
    uint16_t ownership_epoch;// [8..10]
    uint8_t owner;           // [10] 0 = Jason, 1 = Lucia
    uint8_t kind;            // [11] ActorKind
    uint8_t ai_state;        // [12] ActorAIState
    uint8_t target_player;   // [13] 0 = Jason, 1 = Lucia, 255 = none
    uint8_t health_pct;      // [14] 0..100
    uint8_t flags;           // [15] bit0: in_vehicle, bit1: aiming, bit2: shooting, bit3: has_los
    float px, py, pz;        // [16..28]
    int16_t vx_q, vy_q;      // [28..32] quantized 2D velocity
    int16_t heading_q;       // [32..34] quantized yaw
    uint16_t weapon_short;   // [34..36] compact weapon id
};
#pragma pack(pop)

static_assert(sizeof(ActorWireState) == 36, "ActorWireState must be 36 bytes");

struct SyncedActor {
    uint32_t actor_net_id = 0;
    uint32_t model_hash = 0;
    uint16_t ownership_epoch = 0;
    uint8_t owner = 0;
    ActorKind kind = ActorKind::Civilian;
    ActorAIState ai_state = ActorAIState::Idle;
    uint8_t target_player = 255;
    uint8_t health_pct = 100;
    uint8_t flags = 0;
    Vec3 pos{};
    Vec3 vel{};
    float heading = 0.0f;
    uint16_t weapon_short = 0;
    uint64_t last_update_ms = 0;
    uint64_t last_owner_switch_ms = 0;
    bool active = false;
};

struct ActorPoolStats {
    uint32_t active_actors = 0;
    uint32_t authority_transfers = 0;
    uint32_t stale_epoch_drops = 0;
    uint32_t actors_pruned = 0;
    uint32_t deaths_recorded = 0;
};

class ActorSyncPool {
public:
    static constexpr float    kAuthorityHysteresisM  = 8.0f;    // must be 8 m closer to steal AI ownership
    static constexpr uint64_t kOwnerSwitchCooldownMs = 1500u;
    static constexpr uint64_t kActorStaleTimeoutMs   = 15000u;
    static constexpr float    kRelevanceRadiusM      = 180.0f;

    void reset() {
        for (auto& a : actors_) a = SyncedActor{};
        next_actor_id_ = 1;
        stats_ = ActorPoolStats{};
    }

    // Registers or returns an existing nearby matching actor.
    uint32_t register_actor(uint32_t model_hash, ActorKind kind, const Vec3& pos, uint8_t initial_owner, uint64_t now_ms) {
        if (model_hash == 0 || !pos.is_finite()) return 0;

        for (auto& a : actors_) {
            if (a.active && a.model_hash == model_hash && (a.pos - pos).length_sq() < 16.0f) {
                a.last_update_ms = now_ms;
                return a.actor_net_id;
            }
        }

        SyncedActor* slot = find_free_or_evict(kind);
        if (!slot) return 0;

        *slot = SyncedActor{};
        slot->actor_net_id = next_actor_id_++;
        slot->model_hash = model_hash;
        slot->ownership_epoch = 1;
        slot->owner = initial_owner <= 1u ? initial_owner : 0u;
        slot->kind = kind;
        slot->ai_state = ActorAIState::Idle;
        slot->health_pct = 100;
        slot->pos = pos;
        slot->last_update_ms = now_ms;
        slot->last_owner_switch_ms = now_ms;
        slot->active = true;
        return slot->actor_net_id;
    }

    // Deterministic proximity authority check with hysteresis to avoid owner flipping.
    uint8_t evaluate_authority(uint32_t actor_net_id, const Vec3& host_pos, const Vec3& guest_pos, uint64_t now_ms) {
        SyncedActor* a = find_mut(actor_net_id);
        if (!a) return 0;

        if (now_ms >= a->last_owner_switch_ms && (now_ms - a->last_owner_switch_ms) < kOwnerSwitchCooldownMs) {
            return a->owner;
        }

        const float d_host = (host_pos - a->pos).length();
        const float d_guest = (guest_pos - a->pos).length();

        if (a->owner == 0 && (d_guest + kAuthorityHysteresisM) < d_host) {
            a->owner = 1;
            ++a->ownership_epoch;
            a->last_owner_switch_ms = now_ms;
            ++stats_.authority_transfers;
        } else if (a->owner == 1 && (d_host + kAuthorityHysteresisM) < d_guest) {
            a->owner = 0;
            ++a->ownership_epoch;
            a->last_owner_switch_ms = now_ms;
            ++stats_.authority_transfers;
        }
        return a->owner;
    }

    // Packs an actor into the 36-byte wire format.
    bool pack_actor(uint32_t actor_net_id, ActorWireState& out) const {
        const SyncedActor* a = get(actor_net_id);
        if (!a) return false;
        out.actor_net_id = a->actor_net_id;
        out.model_hash = a->model_hash;
        out.ownership_epoch = a->ownership_epoch;
        out.owner = a->owner;
        out.kind = static_cast<uint8_t>(a->kind);
        out.ai_state = static_cast<uint8_t>(a->ai_state);
        out.target_player = a->target_player;
        out.health_pct = a->health_pct;
        out.flags = a->flags;
        out.px = a->pos.x;
        out.py = a->pos.y;
        out.pz = a->pos.z;
        out.vx_q = pack_vel_i16(a->vel.x);
        out.vy_q = pack_vel_i16(a->vel.y);
        out.heading_q = pack_angle_deg_i16(a->heading);
        out.weapon_short = a->weapon_short;
        return true;
    }

    // Applies an incoming wire update; rejects stale ownership epochs and never resurrects dead actors.
    bool apply_wire(const ActorWireState& w, uint64_t now_ms) {
        if (w.actor_net_id == 0 || !std::isfinite(w.px) || !std::isfinite(w.py) || !std::isfinite(w.pz)) {
            return false;
        }
        SyncedActor* a = find_mut(w.actor_net_id);
        if (!a) {
            a = find_free_or_evict(static_cast<ActorKind>(w.kind));
            if (!a) return false;
            *a = SyncedActor{};
            a->actor_net_id = w.actor_net_id;
            a->model_hash = w.model_hash;
            a->ownership_epoch = w.ownership_epoch;
            a->active = true;
        } else if (w.ownership_epoch < a->ownership_epoch) {
            ++stats_.stale_epoch_drops;
            return false;
        }

        const bool was_dead = (a->ai_state == ActorAIState::Dead);
        a->ownership_epoch = w.ownership_epoch;
        a->owner = w.owner <= 1u ? w.owner : 0u;
        a->kind = static_cast<ActorKind>(w.kind <= 5 ? w.kind : 0);
        a->target_player = w.target_player;
        a->flags = w.flags;
        a->pos = {w.px, w.py, w.pz};
        a->vel = {unpack_vel_i16(w.vx_q), unpack_vel_i16(w.vy_q), 0.0f};
        a->heading = wrap_degrees_360(unpack_angle_deg_i16(w.heading_q));
        a->weapon_short = w.weapon_short;
        a->last_update_ms = now_ms;

        if (!was_dead) {
            const uint8_t next_hp = w.health_pct <= 100 ? w.health_pct : 100;
            a->health_pct = std::min(a->health_pct, next_hp);
            a->ai_state = static_cast<ActorAIState>(w.ai_state <= 7 ? w.ai_state : 0);
            if (a->health_pct == 0 || a->ai_state == ActorAIState::Dead) {
                a->health_pct = 0;
                a->ai_state = ActorAIState::Dead;
                ++stats_.deaths_recorded;
            }
        }
        return true;
    }

    // Prunes actors that are both stale and far from both players.
    // MissionNPC and StoreClerk actors are kept longer to preserve continuity.
    size_t prune(const Vec3& host_pos, const Vec3& guest_pos, uint64_t now_ms) {
        size_t pruned = 0;
        const float r_sq = kRelevanceRadiusM * kRelevanceRadiusM;
        for (auto& a : actors_) {
            if (!a.active) continue;
            const bool protected_kind = (a.kind == ActorKind::MissionNPC || a.kind == ActorKind::StoreClerk);
            const uint64_t timeout = protected_kind ? (kActorStaleTimeoutMs * 4u) : kActorStaleTimeoutMs;
            const bool stale = now_ms > a.last_update_ms && (now_ms - a.last_update_ms) >= timeout;
            const bool far_host = (host_pos - a.pos).length_sq() > r_sq;
            const bool far_guest = (guest_pos - a.pos).length_sq() > r_sq;
            if (stale || (far_host && far_guest && !protected_kind)) {
                a = SyncedActor{};
                ++pruned;
                ++stats_.actors_pruned;
            }
        }
        return pruned;
    }

    const SyncedActor* get(uint32_t actor_net_id) const {
        for (const auto& a : actors_) {
            if (a.active && a.actor_net_id == actor_net_id) return &a;
        }
        return nullptr;
    }

    ActorPoolStats stats() const {
        ActorPoolStats s = stats_;
        uint32_t count = 0;
        for (const auto& a : actors_) {
            if (a.active) ++count;
        }
        s.active_actors = count;
        return s;
    }

private:
    SyncedActor* find_mut(uint32_t actor_net_id) {
        for (auto& a : actors_) {
            if (a.active && a.actor_net_id == actor_net_id) return &a;
        }
        return nullptr;
    }

    SyncedActor* find_free_or_evict(ActorKind incoming_kind) {
        for (auto& a : actors_) {
            if (!a.active) return &a;
        }
        // Evict oldest dead civilian first; never evict active mission NPCs for civilians.
        SyncedActor* victim = nullptr;
        uint64_t oldest = UINT64_MAX;
        for (auto& a : actors_) {
            if (a.kind == ActorKind::MissionNPC && incoming_kind == ActorKind::Civilian) continue;
            if (a.ai_state == ActorAIState::Dead && a.last_update_ms < oldest) {
                oldest = a.last_update_ms;
                victim = &a;
            }
        }
        if (victim) return victim;
        for (auto& a : actors_) {
            if (a.kind == ActorKind::Civilian && a.last_update_ms < oldest) {
                oldest = a.last_update_ms;
                victim = &a;
            }
        }
        return victim;
    }

    std::array<SyncedActor, kMaxSyncedActors> actors_{};
    uint32_t next_actor_id_ = 1;
    ActorPoolStats stats_{};
};

} // namespace lml::coop
