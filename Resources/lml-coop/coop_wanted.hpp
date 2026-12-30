// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Shared Wanted-Level Coordinator
//
// Guarantees that if either player gets wanted (or escalates stars), the other
// player mirrors that wanted level immediately, without ping-pong loops:
//  - Escalation always wins immediately: shared = max(local, remote).
//  - Coalesces rapid local star bumps inside a 250 ms window into one event.
//  - Clear / evasion decay requires a 1.5 s hysteresis guard or an explicit
//    host clear event so transient sync skew never drops active police chases.
//  - Exposes a single `consume_pending_apply` flag for the game hook so the
//    native PLAYER::SET_PLAYER_WANTED_LEVEL is only invoked on actual changes.

#pragma once

#include "coop_protocol.hpp"

#include <algorithm>
#include <cstdint>

namespace lml::coop {

class SharedWantedCoordinator {
public:
    static constexpr uint64_t kCoalesceWindowMs = 250u;
    static constexpr uint64_t kClearHysteresisMs = 1500u;

    void reset() {
        shared_level_ = 0;
        local_level_ = 0;
        remote_level_ = 0;
        local_cause_ = kWantedCauseNone;
        event_id_ = 0;
        last_remote_event_id_ = 0;
        last_escalation_ms_ = 0;
        last_local_change_ms_ = 0;
        last_cleared_ms_ = 0;
        pending_apply_ = false;
        is_host_ = false;
        isolated_ = false;
    }

    void set_is_host(bool host) { is_host_ = host; }
    // Isolates wanted levels while either player is in a solo-only mission so free-roam
    // chaos never accidentally fails the mission player's story objective.
    void set_solo_mission_isolation(bool isolated) { isolated_ = isolated; }
    bool is_isolated() const { return isolated_; }

    uint8_t shared_level() const { return shared_level_; }
    uint8_t local_cause() const { return local_cause_; }
    uint32_t event_id() const { return event_id_; }

    // Called when the local player's in-game wanted level is read.
    // Returns true if a new event should be transmitted immediately.
    bool update_local(uint8_t stars, uint8_t cause_flags, uint64_t now_ms) {
        if (stars > 5) stars = 5;
        const uint8_t prev_local = local_level_;
        local_level_ = stars;

        // While isolated in a solo mission, track locally without escalating the partner.
        if (isolated_) {
            shared_level_ = stars;
            local_cause_ = cause_flags ? cause_flags : kWantedCauseCrime;
            return false;
        }

        // Escalation: propagate immediately to partner!
        if (stars > shared_level_) {
            shared_level_ = stars;
            local_cause_ = cause_flags ? cause_flags : kWantedCauseCrime;
            last_escalation_ms_ = now_ms;
            if ((now_ms - last_local_change_ms_) >= kCoalesceWindowMs || prev_local == 0 || stars == 5) {
                ++event_id_;
                last_local_change_ms_ = now_ms;
                return true;
            }
            return false;
        }

        // Local dropped to 0 while shared > 0: only clear if host is legitimately clearing
        // or both sides have dropped and the hysteresis guard has elapsed.
        if (stars == 0 && prev_local > 0 && shared_level_ > 0) {
            const bool elapsed = (now_ms - last_escalation_ms_) >= kClearHysteresisMs;
            const bool can_clear = elapsed && (is_host_ || remote_level_ == 0);
            if (can_clear) {
                shared_level_ = 0;
                local_cause_ = kWantedCauseCleared;
                last_cleared_ms_ = now_ms;
                ++event_id_;
                last_local_change_ms_ = now_ms;
                return true;
            }
            // Keep local mirrored to shared level until the chase truly ends.
            pending_apply_ = true;
            return false;
        }

        // Host-authoritative decay when host legitimately loses a star (e.g. evasion finished).
        if (is_host_ && stars < prev_local && stars < shared_level_ &&
            (now_ms - last_escalation_ms_) >= kClearHysteresisMs) {
            shared_level_ = stars;
            local_cause_ = (stars == 0) ? kWantedCauseCleared : kWantedCauseEscape;
            ++event_id_;
            last_local_change_ms_ = now_ms;
            return true;
        }

        return false;
    }

    // Called when a remote snapshot arrives with the partner's wanted state.
    // Returns true if our local game needs PLAYER::SET_PLAYER_WANTED_LEVEL called.
    bool apply_remote(uint8_t remote_stars, uint8_t remote_cause, uint32_t remote_event_id, bool remote_is_host, uint64_t now_ms) {
        if (remote_stars > 5) remote_stars = 5;
        remote_level_ = remote_stars;

        // While isolated during a solo-only mission, ignore partner's wanted changes.
        if (isolated_) return false;

        const bool is_new_event = remote_event_id != 0 && remote_event_id != last_remote_event_id_;
        if (is_new_event) {
            last_remote_event_id_ = remote_event_id;
        }

        // Rule 1: Escalation from partner always mirrors immediately (either player gets wanted -> both get wanted).
        if (remote_stars > shared_level_) {
            shared_level_ = remote_stars;
            local_cause_ = remote_cause ? remote_cause : kWantedCauseCrime;
            last_escalation_ms_ = now_ms;
            pending_apply_ = true;
            return true;
        }

        // Rule 2: Explicit clear event from partner (or host decay) after hysteresis.
        if ((remote_cause & kWantedCauseCleared) != 0 && is_new_event) {
            if (remote_stars == 0 && (remote_is_host || (now_ms - last_escalation_ms_) >= kClearHysteresisMs)) {
                if (shared_level_ != 0) {
                    shared_level_ = 0;
                    local_cause_ = kWantedCauseCleared;
                    last_cleared_ms_ = now_ms;
                    pending_apply_ = true;
                    return true;
                }
            }
        }

        // Rule 3: Host-authoritative lower star level during escape/evasion.
        if (remote_is_host && !is_host_ && is_new_event && remote_stars < shared_level_ &&
            (now_ms - last_escalation_ms_) >= kClearHysteresisMs) {
            shared_level_ = remote_stars;
            local_cause_ = remote_cause ? remote_cause : kWantedCauseEscape;
            pending_apply_ = true;
            return true;
        }

        return false;
    }

    // Consumes whether the game bridge should call PLAYER::SET_PLAYER_WANTED_LEVEL.
    bool consume_pending_apply(uint8_t& out_stars) {
        out_stars = shared_level_;
        if (!pending_apply_) return false;
        pending_apply_ = false;
        return true;
    }

private:
    uint8_t shared_level_ = 0;
    uint8_t local_level_ = 0;
    uint8_t remote_level_ = 0;
    uint8_t local_cause_ = kWantedCauseNone;
    uint32_t event_id_ = 0;
    uint32_t last_remote_event_id_ = 0;
    uint64_t last_escalation_ms_ = 0;
    uint64_t last_local_change_ms_ = 0;
    uint64_t last_cleared_ms_ = 0;
    bool pending_apply_ = false;
    bool is_host_ = false;
    bool isolated_ = false;
};

} // namespace lml::coop
