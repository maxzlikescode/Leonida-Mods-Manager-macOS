// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Scripted AI-Escort & Story Scene Rule Catalog
//
// Centralizes per-scene co-op behavior profiles so delicate story scenes
// (where Lucia's or Jason's AI must drive, steer, breach, rescue, or guide)
// never soft-lock, while keeping dual-protagonist control everywhere else.
//
// Supports runtime registration of exact mission script hashes once discovered
// without requiring netcode changes.

#pragma once

#include "coop_chapter_rules.hpp"
#include "coop_mission_guard.hpp"
#include "coop_wanted.hpp"

#include <array>
#include <cstdint>

namespace lml::coop {

enum class SceneKind : uint8_t {
    StandardCoop         = 0, // Both players have full control
    WheelchairEscape     = 1, // AI steers wheelchair; shooter aims & shoots; escort spectates
    ScriptedVehicleChase = 2, // AI drives getaway/escort vehicle; partner shoots or spectates
    StealthBreachGuide   = 3, // AI guides route/cover timing; partner watches from own view
    RescueCarrySequence  = 4, // AI carries/drags injured partner; injured player spectates
    SoloStoryBeat        = 5, // One character leads; other keeps isolated FreeRoam
    Chapter2Recovery     = 6, // Lucia leads; Jason plays with injury modifiers
    RailShooterPassenger = 7, // Driver AI/player holds path; passenger aims & shoots
};

// Rule flags packed into SceneRuleProfile::flags
static constexpr uint16_t kSceneFlagAllowScriptedSwitch = 1u << 0;
static constexpr uint16_t kSceneFlagSuppressWantedSync  = 1u << 1;
static constexpr uint16_t kSceneFlagBlockNewMissions    = 1u << 2;
static constexpr uint16_t kSceneFlagAIOwnsEscortPed     = 1u << 3;
static constexpr uint16_t kSceneFlagSpectateEscort      = 1u << 4;
static constexpr uint16_t kSceneFlagAllowFreeRoam       = 1u << 5;
static constexpr uint16_t kSceneFlagBlockPartnerPhone   = 1u << 6;
static constexpr uint16_t kSceneFlagGhostInMissionZone  = 1u << 7;

struct SceneRuleProfile {
    uint32_t mission_hash = 0;       // 0 for generic template entries
    SceneKind kind = SceneKind::StandardCoop;
    StoryChapter chapter = StoryChapter::FreeRoam;
    uint8_t shooter_protagonist = 255; // 0 = Jason, 1 = Lucia, 255 = both/none
    uint8_t escort_protagonist = 255;  // 0 = Jason, 1 = Lucia, 255 = none
    uint8_t core_zone_radius_m = 45;
    uint8_t warn_zone_radius_m = 85;
    uint16_t flags = 0;
};

class SceneCatalog {
public:
    static constexpr size_t kCustomCap = 32u;

    void reset() {
        custom_count_ = 0;
        for (auto& e : custom_) e = SceneRuleProfile{};
    }

    // Returns the canonical built-in template profile for a SceneKind.
    static SceneRuleProfile template_for(SceneKind kind) {
        SceneRuleProfile p{};
        p.kind = kind;

        switch (kind) {
            case SceneKind::WheelchairEscape:
                p.chapter = StoryChapter::Ch1Late;
                p.shooter_protagonist = 0; // Jason shoots
                p.escort_protagonist = 1;  // Lucia's AI drives wheelchair
                p.core_zone_radius_m = 55;
                p.warn_zone_radius_m = 95;
                p.flags = kSceneFlagAllowScriptedSwitch |
                          kSceneFlagBlockNewMissions |
                          kSceneFlagAIOwnsEscortPed |
                          kSceneFlagSpectateEscort |
                          kSceneFlagBlockPartnerPhone;
                break;

            case SceneKind::ScriptedVehicleChase:
                p.chapter = StoryChapter::FreeRoam;
                p.shooter_protagonist = 0;
                p.escort_protagonist = 1;
                p.core_zone_radius_m = 60;
                p.warn_zone_radius_m = 110;
                p.flags = kSceneFlagAllowScriptedSwitch |
                          kSceneFlagBlockNewMissions |
                          kSceneFlagAIOwnsEscortPed |
                          kSceneFlagSpectateEscort |
                          kSceneFlagBlockPartnerPhone;
                break;

            case SceneKind::StealthBreachGuide:
                p.chapter = StoryChapter::FreeRoam;
                p.shooter_protagonist = 1;
                p.escort_protagonist = 0;
                p.core_zone_radius_m = 45;
                p.warn_zone_radius_m = 85;
                p.flags = kSceneFlagAllowScriptedSwitch |
                          kSceneFlagSuppressWantedSync |
                          kSceneFlagBlockNewMissions |
                          kSceneFlagAIOwnsEscortPed |
                          kSceneFlagSpectateEscort |
                          kSceneFlagBlockPartnerPhone;
                break;

            case SceneKind::RescueCarrySequence:
                p.chapter = StoryChapter::Ch2Recovery;
                p.shooter_protagonist = 1; // Lucia carries/escorts
                p.escort_protagonist = 0;  // Jason spectates in-character
                p.core_zone_radius_m = 40;
                p.warn_zone_radius_m = 75;
                p.flags = kSceneFlagAllowScriptedSwitch |
                          kSceneFlagSuppressWantedSync |
                          kSceneFlagBlockNewMissions |
                          kSceneFlagAIOwnsEscortPed |
                          kSceneFlagSpectateEscort |
                          kSceneFlagBlockPartnerPhone;
                break;

            case SceneKind::SoloStoryBeat:
                p.chapter = StoryChapter::Ch1Intro;
                p.core_zone_radius_m = 45;
                p.warn_zone_radius_m = 85;
                p.flags = kSceneFlagAllowScriptedSwitch |
                          kSceneFlagSuppressWantedSync |
                          kSceneFlagBlockNewMissions |
                          kSceneFlagAllowFreeRoam |
                          kSceneFlagBlockPartnerPhone |
                          kSceneFlagGhostInMissionZone;
                break;

            case SceneKind::Chapter2Recovery:
                p.chapter = StoryChapter::Ch2Recovery;
                p.shooter_protagonist = 1;
                p.escort_protagonist = 255;
                p.core_zone_radius_m = 45;
                p.warn_zone_radius_m = 85;
                p.flags = kSceneFlagAllowFreeRoam |
                          kSceneFlagBlockPartnerPhone |
                          kSceneFlagSuppressWantedSync |
                          kSceneFlagBlockNewMissions |
                          kSceneFlagGhostInMissionZone;
                break;

            case SceneKind::RailShooterPassenger:
                p.chapter = StoryChapter::FreeRoam;
                p.shooter_protagonist = 0;
                p.escort_protagonist = 1;
                p.core_zone_radius_m = 70;
                p.warn_zone_radius_m = 120;
                p.flags = kSceneFlagAllowScriptedSwitch |
                          kSceneFlagBlockNewMissions |
                          kSceneFlagAIOwnsEscortPed |
                          kSceneFlagSpectateEscort |
                          kSceneFlagBlockPartnerPhone;
                break;

            case SceneKind::StandardCoop:
            default:
                p.flags = kSceneFlagAllowFreeRoam | kSceneFlagBlockPartnerPhone;
                break;
        }
        return p;
    }

    // Registers or overrides a concrete mission hash rule at runtime.
    bool register_scene(const SceneRuleProfile& profile) {
        if (profile.mission_hash == 0) return false;
        for (size_t i = 0; i < custom_count_; ++i) {
            if (custom_[i].mission_hash == profile.mission_hash) {
                custom_[i] = profile;
                return true;
            }
        }
        if (custom_count_ >= kCustomCap) return false;
        custom_[custom_count_++] = profile;
        return true;
    }

    // Resolves the rule profile for a concrete mission hash, falling back to StandardCoop.
    SceneRuleProfile resolve(uint32_t mission_hash) const {
        for (size_t i = 0; i < custom_count_; ++i) {
            if (custom_[i].mission_hash == mission_hash) {
                return custom_[i];
            }
        }
        return template_for(SceneKind::StandardCoop);
    }

    // Applies a resolved scene profile across MissionGuard, ChapterRules, and WantedCoordinator.
    static void apply_profile(
        const SceneRuleProfile& profile,
        uint32_t local_protagonist,
        MissionGuard& mission_guard,
        ChapterRulesEngine& chapter_rules,
        SharedWantedCoordinator& wanted,
        uint64_t now_ms
    ) {
        chapter_rules.set_chapter(profile.chapter, local_protagonist);
        wanted.set_solo_mission_isolation((profile.flags & kSceneFlagSuppressWantedSync) != 0);

        if ((profile.flags & kSceneFlagAIOwnsEscortPed) != 0 &&
            profile.shooter_protagonist <= 1u &&
            profile.escort_protagonist <= 1u) {
            const bool spectate = (profile.flags & kSceneFlagSpectateEscort) != 0;
            chapter_rules.begin_scripted_sequence(
                profile.shooter_protagonist,
                profile.escort_protagonist,
                now_ms,
                spectate
            );
        } else {
            chapter_rules.end_scripted_sequence();
        }

        if ((profile.flags & kSceneFlagBlockNewMissions) != 0 &&
            (profile.flags & kSceneFlagAllowFreeRoam) != 0) {
            const uint8_t forced = profile.shooter_protagonist <= 1u ? profile.shooter_protagonist : 0u;
            mission_guard.begin_forced_solo(profile.mission_hash, forced, now_ms);
        }
    }

    size_t custom_count() const { return custom_count_; }

private:
    std::array<SceneRuleProfile, kCustomCap> custom_{};
    size_t custom_count_ = 0;
};

} // namespace lml::coop
