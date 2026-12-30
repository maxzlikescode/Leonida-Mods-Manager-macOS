// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Unified Co-op Diagnostics & Performance Profiler
//
// Aggregates metrics across every subsystem into a single fixed-size binary
// snapshot (`UnifiedDiagnostics`) suitable for lightweight 1 Hz polling by
// the launcher or live overlay without allocating memory or stalling the game.

#pragma once

#include "coop_animation_sync.hpp"
#include "coop_combat_sync.hpp"
#include "coop_contact_guard.hpp"
#include "coop_interest_manager.hpp"
#include "coop_interpolator.hpp"
#include "coop_mission_guard.hpp"
#include "coop_npc_ai_sync.hpp"
#include "coop_reliable_events.hpp"
#include "coop_robbery_sync.hpp"
#include "coop_save_sync.hpp"
#include "coop_session_health.hpp"
#include "coop_vehicle_sync.hpp"

#include <array>
#include <cstdint>
#include <cstring>

namespace lml::coop {

enum class DiagAlert : uint16_t {
    None              = 0,
    HighLatency       = 1u << 0,
    HighPacketLoss    = 1u << 1,
    Congested         = 1u << 2,
    CircuitTripped    = 1u << 3,
    HighExtrapolation = 1u << 4,
    SaveDiverged      = 1u << 5,
    FloodDetected     = 1u << 6,
    ActorPoolNearFull = 1u << 7,
};

struct UnifiedDiagnostics {
    uint64_t timestamp_ms = 0;
    uint16_t alerts_mask = 0;
    uint8_t  link_grade = 0;
    uint8_t  interp_mode = 0;

    // Transport & timing
    float rtt_ms = 0.0f;
    float jitter_ms = 0.0f;
    float packet_loss_pct = 0.0f;
    float extrapolation_ms = 0.0f;
    uint32_t total_bps = 0;
    float congestion_scale = 1.0f;

    // Entity pools
    uint32_t active_vehicles = 0;
    uint32_t active_actors = 0;
    uint32_t reliable_in_flight = 0;

    // Gameplay counters
    uint8_t shared_wanted_level = 0;
    uint8_t contact_guard_active = 0;
    uint8_t mission_phase = 0;
    uint8_t save_checkpoints = 0;
    uint32_t robberies_completed = 0;
    uint32_t revives_completed = 0;
    uint32_t blocked_partner_contacts = 0;
    uint32_t voice_plc_frames = 0;
};

class CoopDiagnosticsAggregator {
public:
    static constexpr size_t kHistoryCap = 60u; // 1 minute at 1 Hz

    void reset() {
        history_.fill(UnifiedDiagnostics{});
        head_ = 0;
        count_ = 0;
        total_alerts_ = 0;
    }

    UnifiedDiagnostics capture(
        uint64_t now_ms,
        const CoopTelemetry& net_tel,
        const SessionHealthSnapshot& health,
        const BandwidthSnapshot& bw,
        const VehicleSyncStats& veh,
        const ActorPoolStats& actors,
        const CombatSyncStats& combat,
        const RobberyStats& robbery,
        const ContactGuardStats& guard,
        const MissionGuardState& mission,
        const ReliableStats& reliable,
        size_t save_checkpoints,
        uint32_t voice_plc_frames,
        bool save_diverged = false
    ) {
        UnifiedDiagnostics d{};
        d.timestamp_ms = now_ms;
        d.link_grade = health.link_grade;
        d.interp_mode = net_tel.interp_mode;
        d.rtt_ms = health.rtt_ms;
        d.jitter_ms = net_tel.jitter_ms;
        d.packet_loss_pct = net_tel.packet_loss_pct;
        d.extrapolation_ms = net_tel.extrapolation_ms;
        d.total_bps = bw.total_bytes_per_sec;
        d.congestion_scale = bw.congestion_scale;
        d.active_vehicles = veh.active_vehicles;
        d.active_actors = actors.active_actors;
        d.reliable_in_flight = reliable.in_flight;
        d.shared_wanted_level = net_tel.shared_wanted_level;
        d.contact_guard_active = guard.active;
        d.mission_phase = mission.phase;
        d.save_checkpoints = static_cast<uint8_t>(save_checkpoints > 255 ? 255 : save_checkpoints);
        d.robberies_completed = robbery.completed_count;
        d.revives_completed = combat.revives_completed;
        d.blocked_partner_contacts = guard.blocked_calls + guard.blocked_texts + guard.blocked_hangouts + guard.blocked_auto_texts;
        d.voice_plc_frames = voice_plc_frames;

        uint16_t alerts = 0;
        if (d.rtt_ms >= 150.0f) alerts |= static_cast<uint16_t>(DiagAlert::HighLatency);
        if (d.packet_loss_pct >= 5.0f) alerts |= static_cast<uint16_t>(DiagAlert::HighPacketLoss);
        if (bw.congested) alerts |= static_cast<uint16_t>(DiagAlert::Congested);
        if (health.circuit_tripped) alerts |= static_cast<uint16_t>(DiagAlert::CircuitTripped);
        if (d.extrapolation_ms >= 150.0f) alerts |= static_cast<uint16_t>(DiagAlert::HighExtrapolation);
        if (save_diverged) alerts |= static_cast<uint16_t>(DiagAlert::SaveDiverged);
        if (health.flood_drops > 0) alerts |= static_cast<uint16_t>(DiagAlert::FloodDetected);
        if (d.active_actors >= (kMaxSyncedActors * 9u) / 10u) alerts |= static_cast<uint16_t>(DiagAlert::ActorPoolNearFull);
        d.alerts_mask = alerts;

        if (alerts != 0) ++total_alerts_;

        history_[head_] = d;
        head_ = (head_ + 1u) % kHistoryCap;
        if (count_ < kHistoryCap) ++count_;
        return d;
    }

    bool latest(UnifiedDiagnostics& out) const {
        if (count_ == 0) return false;
        const size_t idx = (head_ + kHistoryCap - 1u) % kHistoryCap;
        out = history_[idx];
        return true;
    }

    // Computes rolling average RTT across the captured history window.
    float average_rtt_ms() const {
        if (count_ == 0) return 0.0f;
        float sum = 0.0f;
        for (size_t i = 0; i < count_; ++i) sum += history_[i].rtt_ms;
        return sum / static_cast<float>(count_);
    }

    float max_jitter_ms() const {
        float best = 0.0f;
        for (size_t i = 0; i < count_; ++i) {
            if (history_[i].jitter_ms > best) best = history_[i].jitter_ms;
        }
        return best;
    }

    size_t sample_count() const { return count_; }
    uint32_t total_alert_samples() const { return total_alerts_; }

private:
    std::array<UnifiedDiagnostics, kHistoryCap> history_{};
    size_t head_ = 0;
    size_t count_ = 0;
    uint32_t total_alerts_ = 0;
};

} // namespace lml::coop
