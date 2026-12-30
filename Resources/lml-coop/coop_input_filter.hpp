// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Input Filter & Per-State Control Lock Enforcement
//
// Centralizes which controls are allowed or blocked across every co-op mode:
//  - FullControl: everything permitted except the character wheel (swap lock)
//  - AimAndShootOnly: AI drives/steers (wheelchair/getaway); player aims & shoots
//  - EscortAIDriven: AI owns movement/steering for scripted escort beats
//  - InCharacterSpectate: locked move/shoot/steer/interact; look & voice stay live
//  - DownedBleedout: only camera look, voice, and crawl hint allowed
//  - Includes stick deadzone + smooth expo curve for crisp partner input replay

#pragma once

#include "coop_chapter_rules.hpp"
#include "coop_combat_sync.hpp"

#include <cmath>
#include <cstdint>

namespace lml::coop {

// Canonical control mask bits
static constexpr uint32_t kCtrlMove       = 1u << 0;
static constexpr uint32_t kCtrlSprint     = 1u << 1;
static constexpr uint32_t kCtrlJump       = 1u << 2;
static constexpr uint32_t kCtrlAim        = 1u << 3;
static constexpr uint32_t kCtrlShoot      = 1u << 4;
static constexpr uint32_t kCtrlMelee      = 1u << 5;
static constexpr uint32_t kCtrlReload     = 1u << 6;
static constexpr uint32_t kCtrlSteer      = 1u << 7;
static constexpr uint32_t kCtrlThrottle   = 1u << 8;
static constexpr uint32_t kCtrlInteract   = 1u << 9;
static constexpr uint32_t kCtrlCharWheel  = 1u << 10;
static constexpr uint32_t kCtrlCameraLook = 1u << 11;
static constexpr uint32_t kCtrlVoicePTT   = 1u << 12;
static constexpr uint32_t kCtrlPhone      = 1u << 13;

struct FilteredInputFrame {
    float move_x = 0.0f;
    float move_y = 0.0f;
    float steer = 0.0f;
    float throttle = 0.0f;
    float brake = 0.0f;
    float look_x = 0.0f;
    float look_y = 0.0f;
    uint32_t allowed_mask = 0;
    uint32_t blocked_mask = 0;
    uint8_t interact_pressed = 0;
    uint8_t shoot_pressed = 0;
    uint8_t aim_pressed = 0;
};

class CoopInputFilter {
public:
    static constexpr float kDefaultDeadzone = 0.08f;
    static constexpr uint64_t kInteractCooldownMs = 350u;

    void reset() {
        deadzone_ = kDefaultDeadzone;
        last_interact_ms_ = 0;
        blocked_count_ = 0;
    }

    void set_deadzone(float dz) {
        deadzone_ = clampf(dz, 0.0f, 0.35f);
    }

    // Applies radial deadzone + gentle exponential response curve.
    static float shape_axis(float raw, float deadzone) {
        if (!std::isfinite(raw)) return 0.0f;
        const float v = clampf(raw, -1.0f, 1.0f);
        const float mag = std::fabs(v);
        if (mag <= deadzone) return 0.0f;
        const float norm = (mag - deadzone) / std::max(0.01f, 1.0f - deadzone);
        const float curved = norm * norm * (3.0f - 2.0f * norm); // smoothstep
        return v < 0.0f ? -curved : curved;
    }

    // Builds the blocked-control bitmask for the active co-op state.
    static uint32_t compute_blocked_mask(
        bool swap_locked,
        ControlMode control_mode,
        LifeState life_state,
        bool is_injured_ch2
    ) {
        uint32_t blocked = 0;
        if (swap_locked) {
            blocked |= kCtrlCharWheel;
        }
        if (life_state == LifeState::DownedBleedout || life_state == LifeState::Dead) {
            blocked |= (kCtrlMove | kCtrlSprint | kCtrlJump | kCtrlAim | kCtrlShoot |
                        kCtrlMelee | kCtrlReload | kCtrlSteer | kCtrlThrottle | kCtrlInteract);
            return blocked;
        }

        switch (control_mode) {
            case ControlMode::AimAndShootOnly:
                // AI drives/steers (wheelchair/getaway); player keeps aim, shoot, reload, look, voice.
                blocked |= (kCtrlMove | kCtrlSprint | kCtrlJump | kCtrlSteer | kCtrlThrottle);
                break;

            case ControlMode::EscortAIDriven:
                blocked |= (kCtrlMove | kCtrlSprint | kCtrlJump | kCtrlSteer | kCtrlThrottle | kCtrlInteract);
                break;

            case ControlMode::InCharacterSpectate:
                // Watch from own protagonist view: no move/shoot/steer/interact, look & voice stay live.
                blocked |= (kCtrlMove | kCtrlSprint | kCtrlJump | kCtrlAim | kCtrlShoot |
                            kCtrlMelee | kCtrlReload | kCtrlSteer | kCtrlThrottle | kCtrlInteract);
                break;

            case ControlMode::FullControl:
            default:
                break;
        }

        if (is_injured_ch2) {
            blocked |= kCtrlJump; // injured Jason cannot jump/vault freely
        }
        return blocked;
    }

    FilteredInputFrame filter(
        float raw_move_x,
        float raw_move_y,
        float raw_steer,
        float raw_throttle,
        float raw_brake,
        float raw_look_x,
        float raw_look_y,
        bool raw_aim,
        bool raw_shoot,
        bool raw_interact,
        bool swap_locked,
        ControlMode control_mode,
        LifeState life_state,
        bool is_injured_ch2,
        uint64_t now_ms
    ) {
        FilteredInputFrame out{};
        out.blocked_mask = compute_blocked_mask(swap_locked, control_mode, life_state, is_injured_ch2);
        out.allowed_mask = ~out.blocked_mask;

        const bool allow_move = (out.blocked_mask & kCtrlMove) == 0;
        const bool allow_steer = (out.blocked_mask & kCtrlSteer) == 0;
        const bool allow_aim = (out.blocked_mask & kCtrlAim) == 0;
        const bool allow_shoot = (out.blocked_mask & kCtrlShoot) == 0;
        const bool allow_interact = (out.blocked_mask & kCtrlInteract) == 0;

        out.move_x = allow_move ? shape_axis(raw_move_x, deadzone_) : 0.0f;
        out.move_y = allow_move ? shape_axis(raw_move_y, deadzone_) : 0.0f;
        out.steer = allow_steer ? shape_axis(raw_steer, deadzone_) : 0.0f;
        out.throttle = allow_steer ? clampf(raw_throttle, 0.0f, 1.0f) : 0.0f;
        out.brake = allow_steer ? clampf(raw_brake, 0.0f, 1.0f) : 0.0f;
        out.look_x = shape_axis(raw_look_x, deadzone_ * 0.5f);
        out.look_y = shape_axis(raw_look_y, deadzone_ * 0.5f);

        if (raw_aim && !allow_aim) ++blocked_count_;
        if (raw_shoot && !allow_shoot) ++blocked_count_;
        if (raw_move_y != 0.0f && !allow_move) ++blocked_count_;

        out.aim_pressed = (raw_aim && allow_aim) ? 1 : 0;
        out.shoot_pressed = (raw_shoot && allow_shoot) ? 1 : 0;

        if (raw_interact && allow_interact) {
            if (last_interact_ms_ == 0 || (now_ms >= last_interact_ms_ && (now_ms - last_interact_ms_) >= kInteractCooldownMs)) {
                out.interact_pressed = 1;
                last_interact_ms_ = now_ms;
            }
        }
        return out;
    }

    uint32_t blocked_count() const { return blocked_count_; }

private:
    float deadzone_ = kDefaultDeadzone;
    uint64_t last_interact_ms_ = 0;
    uint32_t blocked_count_ = 0;
};

} // namespace lml::coop
