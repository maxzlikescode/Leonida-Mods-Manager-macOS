// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Locomotion, Aim, Cover & Interaction Animation Sync
//
// Keeps the partner's Jason/Lucia model looking alive and grounded instead of
// sliding in a static pose:
//  - Quantized locomotion blendspace (move_speed, move_angle, turn_rate)
//  - Upper-body aim pitch/yaw with smooth angular blending
//  - Reload, weapon-swap, cover-peek, melee-combo, and vehicle-entry phases
//  - Rate-limited emote trigger tracking

#pragma once

#include "coop_protocol.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>

namespace lml::coop {

enum class StanceState : uint8_t {
    Standing   = 0,
    Crouching  = 1,
    InCover    = 2,
    Swimming   = 3,
    Climbing   = 4,
    Falling    = 5,
    Ragdoll    = 6,
    Seated     = 7,
    Wheelchair = 8,
};

enum class ActionAnim : uint8_t {
    None          = 0,
    Reloading     = 1,
    WeaponSwap    = 2,
    MeleeCombo1   = 3,
    MeleeCombo2   = 4,
    MeleeCombo3   = 5,
    EnterVehicle  = 6,
    ExitVehicle   = 7,
    PickupLoot    = 8,
    Intimidate    = 9,
    RevivePartner = 10,
    HealItem      = 11,
    Emote         = 12,
};

#pragma pack(push, 1)
struct AnimWireState {
    uint8_t stance;         // StanceState
    uint8_t action;         // ActionAnim
    uint8_t action_phase;   // 0..255 normalized progress
    int8_t  cover_side;     // -1 = left, 0 = none, +1 = right
    int16_t move_speed_q;   // cm/s (0..1200)
    int16_t move_angle_q;   // relative movement angle (-180..180)
    int16_t aim_pitch_q;    // upper-body aim pitch (-90..90)
    int16_t aim_yaw_q;      // upper-body aim yaw (-180..180)
    uint16_t emote_id;      // optional emote identifier
    uint16_t flags;         // bit0: aiming, bit1: peeking, bit2: firing, bit3: injured_limp
};
#pragma pack(pop)

static_assert(sizeof(AnimWireState) == 16, "AnimWireState must be 16 bytes");

struct AnimState {
    StanceState stance = StanceState::Standing;
    ActionAnim action = ActionAnim::None;
    float action_progress = 0.0f; // 0.0 .. 1.0
    int8_t cover_side = 0;
    float move_speed_mps = 0.0f;
    float move_angle_deg = 0.0f;
    float aim_pitch_deg = 0.0f;
    float aim_yaw_deg = 0.0f;
    uint16_t emote_id = 0;
    bool aiming = false;
    bool peeking = false;
    bool firing = false;
    bool injured_limp = false;
};

class AnimationSyncBlender {
public:
    static constexpr uint64_t kEmoteCooldownMs = 1500u;

    void reset() {
        current_ = AnimState{};
        target_ = AnimState{};
        last_emote_ms_ = 0;
        has_sample_ = false;
    }

    static AnimWireState pack(const AnimState& s) {
        AnimWireState w{};
        w.stance = static_cast<uint8_t>(s.stance);
        w.action = static_cast<uint8_t>(s.action);
        w.action_phase = static_cast<uint8_t>(clampf(s.action_progress, 0.0f, 1.0f) * 255.0f);
        w.cover_side = s.cover_side < 0 ? -1 : (s.cover_side > 0 ? 1 : 0);
        w.move_speed_q = static_cast<int16_t>(clampf(s.move_speed_mps * 100.0f, 0.0f, 1200.0f));
        w.move_angle_q = pack_angle_deg_i16(s.move_angle_deg);
        w.aim_pitch_q = pack_angle_deg_i16(clampf(s.aim_pitch_deg, -90.0f, 90.0f));
        w.aim_yaw_q = pack_angle_deg_i16(s.aim_yaw_deg);
        w.emote_id = s.emote_id;
        uint16_t f = 0;
        if (s.aiming) f |= 1u << 0;
        if (s.peeking) f |= 1u << 1;
        if (s.firing) f |= 1u << 2;
        if (s.injured_limp) f |= 1u << 3;
        w.flags = f;
        return w;
    }

    static AnimState unpack(const AnimWireState& w) {
        AnimState s{};
        s.stance = static_cast<StanceState>(w.stance <= 8 ? w.stance : 0);
        s.action = static_cast<ActionAnim>(w.action <= 12 ? w.action : 0);
        s.action_progress = static_cast<float>(w.action_phase) / 255.0f;
        s.cover_side = w.cover_side < 0 ? -1 : (w.cover_side > 0 ? 1 : 0);
        s.move_speed_mps = clampf(static_cast<float>(w.move_speed_q) * 0.01f, 0.0f, 12.0f);
        s.move_angle_deg = unpack_angle_deg_i16(w.move_angle_q);
        s.aim_pitch_deg = clampf(unpack_angle_deg_i16(w.aim_pitch_q), -90.0f, 90.0f);
        s.aim_yaw_deg = unpack_angle_deg_i16(w.aim_yaw_q);
        s.emote_id = w.emote_id;
        s.aiming = (w.flags & (1u << 0)) != 0;
        s.peeking = (w.flags & (1u << 1)) != 0;
        s.firing = (w.flags & (1u << 2)) != 0;
        s.injured_limp = (w.flags & (1u << 3)) != 0;
        return s;
    }

    // Receives a target animation state from the remote partner.
    bool push_remote(const AnimWireState& w, uint64_t now_ms) {
        AnimState next = unpack(w);
        if (next.action == ActionAnim::Emote) {
            if (last_emote_ms_ > 0 && now_ms >= last_emote_ms_ && (now_ms - last_emote_ms_) < kEmoteCooldownMs) {
                next.action = ActionAnim::None;
                next.emote_id = 0;
            } else {
                last_emote_ms_ = now_ms;
            }
        }
        target_ = next;
        if (!has_sample_) {
            current_ = next;
            has_sample_ = true;
        }
        return true;
    }

    // Smoothly blends continuous locomotion & aim angles while keeping discrete states crisp.
    AnimState step(float dt_sec) {
        if (!has_sample_) return current_;
        const float dt = clampf(dt_sec, 0.001f, 0.1f);
        const float k_blend = 1.0f - std::exp(-14.0f * dt);

        current_.stance = target_.stance;
        current_.action = target_.action;
        current_.cover_side = target_.cover_side;
        current_.emote_id = target_.emote_id;
        current_.aiming = target_.aiming;
        current_.peeking = target_.peeking;
        current_.firing = target_.firing;
        current_.injured_limp = target_.injured_limp;

        current_.move_speed_mps += (target_.move_speed_mps - current_.move_speed_mps) * k_blend;
        current_.move_angle_deg = wrap_degrees_180(
            current_.move_angle_deg + shortest_angle_delta(current_.move_angle_deg, target_.move_angle_deg) * k_blend
        );
        current_.aim_pitch_deg += (target_.aim_pitch_deg - current_.aim_pitch_deg) * k_blend;
        current_.aim_yaw_deg = wrap_degrees_180(
            current_.aim_yaw_deg + shortest_angle_delta(current_.aim_yaw_deg, target_.aim_yaw_deg) * k_blend
        );

        if (target_.action == ActionAnim::None) {
            current_.action_progress = 0.0f;
        } else {
            current_.action_progress += (target_.action_progress - current_.action_progress) * k_blend;
        }
        return current_;
    }

    // Computes whether an animation update is worth transmitting immediately.
    static bool needs_send(const AnimState& cur, const AnimState& prev) {
        if (cur.stance != prev.stance || cur.action != prev.action || cur.cover_side != prev.cover_side) return true;
        if (cur.aiming != prev.aiming || cur.peeking != prev.peeking || cur.firing != prev.firing) return true;
        if (cur.injured_limp != prev.injured_limp || cur.emote_id != prev.emote_id) return true;
        if (std::fabs(cur.move_speed_mps - prev.move_speed_mps) > 0.15f) return true;
        if (std::fabs(shortest_angle_delta(prev.aim_yaw_deg, cur.aim_yaw_deg)) > 2.5f) return true;
        if (std::fabs(cur.aim_pitch_deg - prev.aim_pitch_deg) > 2.5f) return true;
        return false;
    }

    const AnimState& current() const { return current_; }

private:
    AnimState current_{};
    AnimState target_{};
    uint64_t last_emote_ms_ = 0;
    bool has_sample_ = false;
};

} // namespace lml::coop
