// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Chapter Modifiers & Scripted AI-Escort Sequence Guard
//
// Solves two major story-mode co-op edge cases cleanly:
//  1. Chapters where one protagonist is sidelined by the story:
//     - Chapter 1 Intro: Jason runs opening beats; Lucia remains playable in
//       free roam with normal stats instead of being locked out.
//     - Chapter 2 Recovery: Lucia drives the main story, while Jason stays
//       playable in an "Injured" state (45% max health, 40% stamina, capped
//       vehicle speed ~58 km/h, and continuous sprinting past 1.8 s drains HP).
//  2. Scripted AI-driven sequences (e.g. wheelchair escape, scripted chases):
//     - Allows the mission AI to keep driving/steering the wheelchair or
//       escort vehicle so scripted pathing never breaks, while giving the
//       shooting player AimAndShootOnly control.
//     - Automatically releases back to FullControl when the sequence ends
//       (with a safety timeout so neither player can ever get stuck in AI mode).

#pragma once

#include <algorithm>
#include <cmath>
#include <cstdint>

namespace lml::coop {

enum class StoryChapter : uint8_t {
    FreeRoam     = 0,
    Ch1Intro     = 1,
    Ch1Late      = 2,
    Ch2Recovery  = 3, // Lucia leads; Jason plays injured
    Ch3Plus      = 4, // Full dual-protagonist co-op
};

enum class ControlMode : uint8_t {
    FullControl           = 0,
    AimAndShootOnly       = 1, // AI steers/moves (e.g. wheelchair escape); player aims & shoots
    EscortAIDriven        = 2, // AI owns movement/steering for scripted escort beats
    InCharacterSpectate   = 3, // Seamless watch-from-own-protagonist view while AI runs their role
};

enum class SpectatePhase : uint8_t {
    None            = 0,
    BlendingIn      = 1, // 0.45 s smooth transition into AI-driven partner view
    Spectating      = 2, // Locked to own protagonist's view; no move/shoot/steer
    BlendingOut     = 3, // 0.45 s smooth return to FullControl
};

struct SpectateState {
    uint8_t phase = 0;          // SpectatePhase
    float blend_t = 0.0f;       // 0.0 = player control, 1.0 = full AI spectator
    uint8_t lock_move = 0;
    uint8_t lock_shoot = 0;
    uint8_t lock_steer = 0;
    uint8_t lock_interact = 0;
    uint8_t allow_camera_look = 1;
    uint8_t allow_voice_chat = 1;
    uint8_t ai_owns_partner_ped = 0;
    uint8_t camera_owner_protagonist = 0; // Own protagonist's view (0 = Jason, 1 = Lucia)
};

struct ProtagonistModifiers {
    float max_health_scale = 1.0f;
    float max_stamina_scale = 1.0f;
    float max_vehicle_speed_mps = 120.0f; // uncapped
    float sprint_grace_sec = 0.0f;
    float sprint_hp_drain_per_sec = 0.0f;
    uint8_t is_injured = 0;
    uint8_t can_lead_story = 1;
    uint8_t allow_partner_freeroam = 1;
    uint8_t control_mode = 0; // ControlMode
};

class ChapterRulesEngine {
public:
    static constexpr uint64_t kSequenceSafetyTimeoutMs = 180000u; // 3 min safety ceiling
    static constexpr float kSpectateBlendSec = 0.45f;           // smooth 450 ms blend in/out

    void reset() {
        chapter_ = StoryChapter::FreeRoam;
        local_protagonist_ = 0;
        local_control_mode_ = ControlMode::FullControl;
        spectate_phase_ = SpectatePhase::None;
        spectate_blend_t_ = 0.0f;
        sequence_active_ = false;
        sequence_start_ms_ = 0;
        continuous_sprint_sec_ = 0.0f;
    }

    void set_chapter(StoryChapter ch, uint32_t local_protagonist) {
        chapter_ = ch;
        local_protagonist_ = static_cast<uint8_t>(local_protagonist == 1u ? 1u : 0u);
        if (ch != StoryChapter::Ch2Recovery) {
            continuous_sprint_sec_ = 0.0f;
        }
    }

    // Begins a delicate scripted sequence (e.g. wheelchair escape, guided stealth/breach).
    // When `use_spectate_for_escort` is true, the escort player seamlessly blends into
    // InCharacterSpectate (watching through their own protagonist's view while AI drives)
    // with movement, shooting, steering, and interaction locked.
    void begin_scripted_sequence(uint8_t shooter_protagonist, uint8_t escort_protagonist, uint64_t now_ms, bool use_spectate_for_escort = true) {
        sequence_active_ = true;
        sequence_start_ms_ = now_ms;
        if (local_protagonist_ == shooter_protagonist) {
            local_control_mode_ = ControlMode::AimAndShootOnly;
            spectate_phase_ = SpectatePhase::None;
            spectate_blend_t_ = 0.0f;
        } else if (local_protagonist_ == escort_protagonist) {
            if (use_spectate_for_escort) {
                local_control_mode_ = ControlMode::InCharacterSpectate;
                spectate_phase_ = SpectatePhase::BlendingIn;
            } else {
                local_control_mode_ = ControlMode::EscortAIDriven;
                spectate_phase_ = SpectatePhase::None;
            }
        } else {
            local_control_mode_ = ControlMode::FullControl;
            spectate_phase_ = SpectatePhase::None;
        }
    }

    void end_scripted_sequence() {
        sequence_active_ = false;
        sequence_start_ms_ = 0;
        if (spectate_phase_ == SpectatePhase::BlendingIn || spectate_phase_ == SpectatePhase::Spectating) {
            spectate_phase_ = SpectatePhase::BlendingOut;
        } else {
            spectate_phase_ = SpectatePhase::None;
            spectate_blend_t_ = 0.0f;
            local_control_mode_ = ControlMode::FullControl;
        }
    }

    void tick(uint64_t now_ms, float dt_sec = 0.0f) {
        if (sequence_active_ && sequence_start_ms_ > 0 &&
            (now_ms - sequence_start_ms_) >= kSequenceSafetyTimeoutMs) {
            end_scripted_sequence();
        }
        if (dt_sec > 0.0f) {
            const float step = dt_sec / kSpectateBlendSec;
            if (spectate_phase_ == SpectatePhase::BlendingIn) {
                spectate_blend_t_ = std::min(1.0f, spectate_blend_t_ + step);
                if (spectate_blend_t_ >= 1.0f) spectate_phase_ = SpectatePhase::Spectating;
            } else if (spectate_phase_ == SpectatePhase::BlendingOut) {
                spectate_blend_t_ = std::max(0.0f, spectate_blend_t_ - step);
                if (spectate_blend_t_ <= 0.0f) {
                    spectate_phase_ = SpectatePhase::None;
                    local_control_mode_ = ControlMode::FullControl;
                }
            }
        }
    }

    SpectateState spectate_state() const {
        SpectateState s{};
        s.phase = static_cast<uint8_t>(spectate_phase_);
        s.blend_t = spectate_blend_t_;
        s.camera_owner_protagonist = local_protagonist_;
        s.allow_camera_look = 1;
        s.allow_voice_chat = 1;
        const bool locked = (spectate_phase_ == SpectatePhase::BlendingIn ||
                             spectate_phase_ == SpectatePhase::Spectating ||
                             spectate_phase_ == SpectatePhase::BlendingOut);
        if (locked) {
            s.lock_move = 1;
            s.lock_shoot = 1;
            s.lock_steer = 1;
            s.lock_interact = 1;
            s.ai_owns_partner_ped = 1;
        }
        return s;
    }

    ProtagonistModifiers current_modifiers() const {
        ProtagonistModifiers m{};
        m.control_mode = static_cast<uint8_t>(local_control_mode_);

        switch (chapter_) {
            case StoryChapter::Ch1Intro:
                // Jason runs opening solo beats; Lucia remains free to roam normally.
                m.can_lead_story = (local_protagonist_ == 0u) ? 1 : 0;
                m.allow_partner_freeroam = 1;
                break;

            case StoryChapter::Ch2Recovery:
                // Lucia drives Chapter 2; Jason stays playable but injured.
                m.can_lead_story = (local_protagonist_ == 1u) ? 1 : 0;
                m.allow_partner_freeroam = 1;
                if (local_protagonist_ == 0u) {
                    m.is_injured = 1;
                    m.max_health_scale = 0.45f;
                    m.max_stamina_scale = 0.40f;
                    m.max_vehicle_speed_mps = 16.0f; // ~58 km/h injured driving cap
                    m.sprint_grace_sec = 1.8f;
                    m.sprint_hp_drain_per_sec = 4.0f;
                }
                break;

            case StoryChapter::Ch1Late:
            case StoryChapter::Ch3Plus:
            case StoryChapter::FreeRoam:
            default:
                break;
        }
        return m;
    }

    // Steps continuous sprint tracking and returns HP to drain this tick (0 if healthy or within grace).
    float tick_sprint_injury_drain(bool is_sprinting, float dt_sec) {
        const ProtagonistModifiers m = current_modifiers();
        if (!m.is_injured || dt_sec <= 0.0f) {
            continuous_sprint_sec_ = 0.0f;
            return 0.0f;
        }
        if (!is_sprinting) {
            // Recover grace timer gradually when resting/walking.
            continuous_sprint_sec_ = std::max(0.0f, continuous_sprint_sec_ - dt_sec * 1.5f);
            return 0.0f;
        }
        continuous_sprint_sec_ += dt_sec;
        if (continuous_sprint_sec_ <= m.sprint_grace_sec) {
            return 0.0f;
        }
        const float drain_dt = std::min(dt_sec, continuous_sprint_sec_ - m.sprint_grace_sec);
        return m.sprint_hp_drain_per_sec * drain_dt;
    }

    float continuous_sprint_sec() const { return continuous_sprint_sec_; }
    bool is_sequence_active() const { return sequence_active_; }
    ControlMode control_mode() const { return local_control_mode_; }

private:
    StoryChapter chapter_ = StoryChapter::FreeRoam;
    uint8_t local_protagonist_ = 0;
    ControlMode local_control_mode_ = ControlMode::FullControl;
    SpectatePhase spectate_phase_ = SpectatePhase::None;
    float spectate_blend_t_ = 0.0f;
    bool sequence_active_ = false;
    uint64_t sequence_start_ms_ = 0;
    float continuous_sprint_sec_ = 0.0f;
};

} // namespace lml::coop
