// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Script/Plugin ABI Handshake & Feature Negotiation
//
// Ensures the launcher, lml_coop_sync.asi, and any live game hook agree on
// ABI version, packet layout sizes, and enabled feature flags before syncing.
// Prevents silent memory corruption if one component is updated independently.

#pragma once

#include "coop_animation_sync.hpp"
#include "coop_npc_ai_sync.hpp"
#include "coop_protocol.hpp"

#include <cstdint>

namespace lml::coop {

static constexpr uint32_t kCoopAbiVersion = 0x00020001u; // 2.1

// Feature capability flags negotiated at session start
static constexpr uint32_t kCapTransformSync    = 1u << 0;
static constexpr uint32_t kCapSharedWanted     = 1u << 1;
static constexpr uint32_t kCapPartnerGuard     = 1u << 2;
static constexpr uint32_t kCapMissionGuard     = 1u << 3;
static constexpr uint32_t kCapChapterRules     = 1u << 4;
static constexpr uint32_t kCapInCharSpectate   = 1u << 5;
static constexpr uint32_t kCapVehicleSync      = 1u << 6;
static constexpr uint32_t kCapCombatRevive     = 1u << 7;
static constexpr uint32_t kCapRobberySync      = 1u << 8;
static constexpr uint32_t kCapActorPool        = 1u << 9;
static constexpr uint32_t kCapAnimSync         = 1u << 10;
static constexpr uint32_t kCapVoiceDSP         = 1u << 11;
static constexpr uint32_t kCapReliableChannel  = 1u << 12;
static constexpr uint32_t kCapSaveManifest     = 1u << 13;
static constexpr uint32_t kCapPrediction       = 1u << 14;
static constexpr uint32_t kCapE2ECrypto        = 1u << 15;

static constexpr uint32_t kAllLocalCapabilities =
    kCapTransformSync | kCapSharedWanted | kCapPartnerGuard | kCapMissionGuard |
    kCapChapterRules | kCapInCharSpectate | kCapVehicleSync | kCapCombatRevive |
    kCapRobberySync | kCapActorPool | kCapAnimSync | kCapVoiceDSP |
    kCapReliableChannel | kCapSaveManifest | kCapPrediction | kCapE2ECrypto;

struct CoopAbiDescriptor {
    uint32_t abi_version = kCoopAbiVersion;
    uint32_t sync_packet_bytes = sizeof(SyncPacket);
    uint32_t actor_wire_bytes = sizeof(ActorWireState);
    uint32_t anim_wire_bytes = sizeof(AnimWireState);
    uint32_t capabilities = kAllLocalCapabilities;
    uint32_t reserved = 0;
};

enum class AbiCheckResult : uint8_t {
    Compatible       = 0,
    VersionMismatch  = 1,
    LayoutMismatch   = 2,
    MissingRequired  = 3,
};

inline AbiCheckResult validate_peer_abi(
    const CoopAbiDescriptor& local,
    const CoopAbiDescriptor& remote,
    uint32_t required_caps = (kCapTransformSync | kCapSharedWanted | kCapE2ECrypto)
) {
    if ((local.abi_version >> 16) != (remote.abi_version >> 16)) {
        return AbiCheckResult::VersionMismatch;
    }
    if (local.sync_packet_bytes != remote.sync_packet_bytes ||
        local.actor_wire_bytes != remote.actor_wire_bytes ||
        local.anim_wire_bytes != remote.anim_wire_bytes) {
        return AbiCheckResult::LayoutMismatch;
    }
    if ((remote.capabilities & required_caps) != required_caps) {
        return AbiCheckResult::MissingRequired;
    }
    return AbiCheckResult::Compatible;
}

inline uint32_t negotiated_capabilities(const CoopAbiDescriptor& local, const CoopAbiDescriptor& remote) {
    return local.capabilities & remote.capabilities;
}

// Compile-time layout invariants across all packed wire structs.
static_assert(sizeof(SyncPacket) == 64, "SyncPacket layout invariant broken");
static_assert(sizeof(ActorWireState) == 36, "ActorWireState layout invariant broken");
static_assert(sizeof(AnimWireState) == 16, "AnimWireState layout invariant broken");

// Helper converting a LinkGrade enum to a short UI label.
inline const char* link_grade_label(uint8_t grade) {
    switch (grade) {
        case 1: return "Excellent";
        case 2: return "Good";
        case 3: return "Fair";
        case 4: return "Poor";
        case 5: return "Critical";
        default: return "Measuring";
    }
}

// Helper converting a RobberyPhase enum to a short UI label.
inline const char* robbery_phase_label(uint8_t phase) {
    switch (phase) {
        case 0: return "Idle";
        case 1: return "Threatening";
        case 2: return "Opening Register";
        case 3: return "Filling Bag";
        case 4: return "Alarm Triggered";
        case 5: return "Escaping";
        case 6: return "Completed";
        case 7: return "Failed";
        case 8: return "Cooldown";
        default: return "Unknown";
    }
}

// Helper converting a MissionPhase enum to a short UI label.
inline const char* mission_phase_label(uint8_t phase) {
    switch (phase) {
        case 0: return "Free Roam";
        case 1: return "Shared Story";
        case 2: return "Solo Cutscene";
        case 3: return "Solo Mission";
        case 4: return "Handoff";
        default: return "Unknown";
    }
}

} // namespace lml::coop
