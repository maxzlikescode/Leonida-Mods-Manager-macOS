// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Forced-Solo Mission & Cutscene State Coordinator
//
// In Story Mode, certain missions and cutscenes assume a single active
// protagonist or trigger scripted character handoffs. Naively calling
// STREAMING::STOP_PLAYER_SWITCH() during those moments would soft-lock the
// mission. This coordinator tracks mission phase cleanly so:
//  - Both players stay connected in the session without crashes or kicks.
//  - During forced-solo scenes or cutscenes, scripted handoffs are allowed
//    to complete cleanly for the assigned protagonist.
//  - The non-assigned player enters Spectator / FreeRoam standby instead of
//    fighting the mission script for control.
//  - Once the mission completes, strict 2-player swap locking and partner-only
//    contact blocking automatically re-engage.

#pragma once

#include <cmath>
#include <cstdint>

namespace lml::coop {

enum class MissionPhase : uint8_t {
    FreeRoam           = 0,
    SharedStory        = 1,
    ForcedSoloCutscene = 2,
    ForcedSoloMission  = 3,
    HandoffWait        = 4,
};

enum class PartnerStandbyMode : uint8_t {
    Active             = 0, // Both players have full co-op control
    SpectatePartner    = 1, // Non-assigned player follows assigned player's camera
    FreeRoamStandby    = 2, // Non-assigned player stays in free roam outside mission zone
};

enum class ZoneProximity : uint8_t {
    Clear             = 0,
    NearMissionZone   = 1, // Soft HUD warning band
    InsideMissionZone = 2, // Ghost partner / prevent interfering with mission NPCs
};

enum class SpawnPolicy : uint8_t {
    Default                 = 0,
    StoryStart              = 1,
    HostSave                = 2,
    EndOfStoryLastSafehouse = 3, // Last safehouse unlocked at the end of the story
};

struct MissionGuardState {
    uint8_t phase = 0;
    uint8_t local_is_assigned = 1;
    uint8_t allow_scripted_switch = 0;
    uint8_t standby_mode = 0;
    uint8_t forced_protagonist = 255; // 255 = none, 0 = Jason, 1 = Lucia
    uint8_t suppress_wanted_sync = 0;
    uint8_t block_new_story_missions = 0;
    uint8_t ghost_partner_in_zone = 0;
    uint8_t story_disabled = 0;
    uint8_t disable_story_cutscenes = 0;
    uint8_t disable_story_calls_texts = 0;
    uint8_t spawn_policy = 0; // SpawnPolicy
    uint32_t mission_hash = 0;
    uint32_t softlock_skips = 0;
};

class MissionGuard {
public:
    static constexpr uint64_t kHandoffTimeoutMs = 10000u;

    void reset() {
        phase_ = MissionPhase::FreeRoam;
        local_protagonist_ = 0;
        forced_protagonist_ = 255;
        mission_hash_ = 0;
        phase_start_ms_ = 0;
        in_cutscene_ = false;
        softlock_skips_ = 0;
        has_zone_ = false;
        zone_x_ = 0.0f;
        zone_y_ = 0.0f;
        zone_z_ = 0.0f;
        zone_radius_ = 45.0f;
        zone_warn_radius_ = 85.0f;
        story_disabled_ = false;
        spawn_policy_ = SpawnPolicy::Default;
    }

    // Configures Free Roam sandbox mode: disables every story mechanism (missions,
    // cutscenes, story calls/texts, chapter locks) and spawns players at the last
    // safehouse unlocked at the end of the story.
    void enter_free_roam_sandbox() {
        phase_ = MissionPhase::FreeRoam;
        forced_protagonist_ = 255;
        mission_hash_ = 0;
        has_zone_ = false;
        in_cutscene_ = false;
        story_disabled_ = true;
        spawn_policy_ = SpawnPolicy::EndOfStoryLastSafehouse;
    }

    void exit_free_roam_sandbox(SpawnPolicy next_policy = SpawnPolicy::StoryStart) {
        story_disabled_ = false;
        spawn_policy_ = next_policy;
    }

    bool is_story_disabled() const { return story_disabled_; }
    SpawnPolicy spawn_policy() const { return spawn_policy_; }

    // Sets the active solo mission's exclusion bubble so a free-roaming partner
    // receives a warning near the zone and ghosts inside it without breaking NPCs.
    void set_mission_zone(float x, float y, float z, float core_radius = 45.0f, float warn_radius = 85.0f) {
        has_zone_ = true;
        zone_x_ = x;
        zone_y_ = y;
        zone_z_ = z;
        zone_radius_ = core_radius > 5.0f ? core_radius : 45.0f;
        zone_warn_radius_ = warn_radius > zone_radius_ ? warn_radius : (zone_radius_ + 40.0f);
    }

    void clear_mission_zone() { has_zone_ = false; }

    ZoneProximity evaluate_freeroam_position(float px, float py, float pz) const {
        if (!has_zone_ || phase_ != MissionPhase::ForcedSoloMission) return ZoneProximity::Clear;
        const float dx = px - zone_x_;
        const float dy = py - zone_y_;
        const float dz = pz - zone_z_;
        const float dist_sq = dx * dx + dy * dy + dz * dz;
        if (dist_sq <= zone_radius_ * zone_radius_) return ZoneProximity::InsideMissionZone;
        if (dist_sq <= zone_warn_radius_ * zone_warn_radius_) return ZoneProximity::NearMissionZone;
        return ZoneProximity::Clear;
    }

    // True while the other player is running a solo mission and free-roam must stay isolated.
    bool should_isolate_freeroam() const {
        return phase_ == MissionPhase::ForcedSoloMission;
    }

    void set_local_protagonist(uint32_t protagonist) {
        local_protagonist_ = static_cast<uint8_t>(protagonist == 1u ? 1u : 0u);
    }

    void set_cutscene_active(bool active, uint64_t now_ms) {
        in_cutscene_ = active;
        if (active && phase_ == MissionPhase::SharedStory) {
            phase_ = MissionPhase::ForcedSoloCutscene;
            phase_start_ms_ = now_ms;
        } else if (!active && phase_ == MissionPhase::ForcedSoloCutscene) {
            phase_ = MissionPhase::SharedStory;
            forced_protagonist_ = 255;
            phase_start_ms_ = now_ms;
        }
    }

    // Signals a mission that forces a specific protagonist (0 = Jason, 1 = Lucia).
    void begin_forced_solo(uint32_t mission_hash, uint8_t forced_protagonist, uint64_t now_ms) {
        mission_hash_ = mission_hash;
        forced_protagonist_ = forced_protagonist <= 1u ? forced_protagonist : 255u;
        phase_ = MissionPhase::ForcedSoloMission;
        phase_start_ms_ = now_ms;
    }

    // Ends the forced-solo mission and returns to full 2-player lock mode.
    void end_forced_solo(uint64_t now_ms) {
        mission_hash_ = 0;
        forced_protagonist_ = 255;
        has_zone_ = false;
        phase_ = in_cutscene_ ? MissionPhase::ForcedSoloCutscene : MissionPhase::SharedStory;
        phase_start_ms_ = now_ms;
    }

    // Signals a scripted switch handoff; auto-recovers after kHandoffTimeoutMs to prevent stuck state.
    void begin_handoff(uint64_t now_ms) {
        phase_ = MissionPhase::HandoffWait;
        phase_start_ms_ = now_ms;
    }

    void tick(uint64_t now_ms) {
        if (phase_ == MissionPhase::HandoffWait && (now_ms - phase_start_ms_) >= kHandoffTimeoutMs) {
            phase_ = (forced_protagonist_ <= 1u) ? MissionPhase::ForcedSoloMission : MissionPhase::SharedStory;
            phase_start_ms_ = now_ms;
        }
    }

    // Returns true if the game script should be allowed to perform a character switch
    // right now (cutscene, forced-solo mission, or handoff) to prevent soft-locking.
    bool should_allow_scripted_switch() {
        const bool allow =
            in_cutscene_ ||
            phase_ == MissionPhase::ForcedSoloCutscene ||
            phase_ == MissionPhase::ForcedSoloMission ||
            phase_ == MissionPhase::HandoffWait;
        if (allow) ++softlock_skips_;
        return allow;
    }

    MissionGuardState state() const {
        MissionGuardState s{};
        s.phase = static_cast<uint8_t>(phase_);
        s.forced_protagonist = forced_protagonist_;
        s.mission_hash = mission_hash_;
        s.softlock_skips = softlock_skips_;
        s.story_disabled = story_disabled_ ? 1 : 0;
        s.disable_story_cutscenes = story_disabled_ ? 1 : 0;
        s.disable_story_calls_texts = story_disabled_ ? 1 : 0;
        s.spawn_policy = static_cast<uint8_t>(spawn_policy_);
        if (story_disabled_) {
            s.block_new_story_missions = 1;
            s.suppress_wanted_sync = 0; // shared wanted stays live in Free Roam
        }
        s.allow_scripted_switch = (
            !story_disabled_ && (
            in_cutscene_ ||
            phase_ == MissionPhase::ForcedSoloCutscene ||
            phase_ == MissionPhase::ForcedSoloMission ||
            phase_ == MissionPhase::HandoffWait)
        ) ? 1 : 0;

        if (forced_protagonist_ <= 1u && forced_protagonist_ != local_protagonist_) {
            s.local_is_assigned = 0;
            // Always allow the non-assigned player to keep free-roaming during solo missions.
            s.standby_mode = static_cast<uint8_t>(PartnerStandbyMode::FreeRoamStandby);
            s.suppress_wanted_sync = 1;
            s.block_new_story_missions = 1;
            s.ghost_partner_in_zone = has_zone_ ? 1 : 0;
        } else {
            s.local_is_assigned = 1;
            s.standby_mode = static_cast<uint8_t>(PartnerStandbyMode::Active);
            if (phase_ == MissionPhase::ForcedSoloMission) {
                s.suppress_wanted_sync = 1;
                s.block_new_story_missions = 1;
            }
        }
        return s;
    }

private:
    MissionPhase phase_ = MissionPhase::FreeRoam;
    uint8_t local_protagonist_ = 0;
    uint8_t forced_protagonist_ = 255;
    uint32_t mission_hash_ = 0;
    uint64_t phase_start_ms_ = 0;
    bool in_cutscene_ = false;
    uint32_t softlock_skips_ = 0;
    bool has_zone_ = false;
    float zone_x_ = 0.0f;
    float zone_y_ = 0.0f;
    float zone_z_ = 0.0f;
    float zone_radius_ = 45.0f;
    float zone_warn_radius_ = 85.0f;
    bool story_disabled_ = false;
    SpawnPolicy spawn_policy_ = SpawnPolicy::Default;
};

} // namespace lml::coop
