// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Session Health, RTT Ping/Pong, Reconnect & Diagnostics
//
// Features:
//  - EMA-smoothed RTT ping/pong tracker with link quality grading
//  - Exponential-backoff reconnect state machine (0.5 s .. 8 s, max 5 attempts)
//  - Malformed-packet circuit breaker & sliding-window anti-flood guard
//  - Fixed 64-entry structured event ring log (zero heap allocation, zero disk spam)

#pragma once

#include "coop_protocol.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>

namespace lml::coop {

enum class LinkGrade : uint8_t {
    Unknown   = 0,
    Excellent = 1, // < 25 ms RTT, < 0.5% loss
    Good      = 2, // < 60 ms RTT, < 2% loss
    Fair      = 3, // < 120 ms RTT, < 5% loss
    Poor      = 4, // < 220 ms RTT, < 10% loss
    Critical  = 5, // >= 220 ms RTT or >= 10% loss
};

enum class ReconnectPhase : uint8_t {
    Connected   = 0,
    BackingOff  = 1,
    Attempting  = 2,
    Exhausted   = 3,
};

enum class DiagSeverity : uint8_t {
    Info  = 0,
    Warn  = 1,
    Error = 2,
};

struct DiagEntry {
    uint64_t timestamp_ms = 0;
    uint16_t code = 0;
    uint8_t severity = 0;
    char tag[21]{};
};

struct SessionHealthSnapshot {
    float rtt_ms = 0.0f;
    float rtt_min_ms = 0.0f;
    float rtt_max_ms = 0.0f;
    float rtt_jitter_ms = 0.0f;
    uint8_t link_grade = 0;       // LinkGrade
    uint8_t reconnect_phase = 0;  // ReconnectPhase
    uint8_t reconnect_attempt = 0;
    uint8_t circuit_tripped = 0;
    uint32_t pings_sent = 0;
    uint32_t pongs_received = 0;
    uint32_t malformed_packets = 0;
    uint32_t flood_drops = 0;
    uint64_t next_retry_ms = 0;
};

class SessionHealthMonitor {
public:
    static constexpr size_t   kPendingPingsCap      = 16u;
    static constexpr size_t   kDiagRingCap          = 64u;
    static constexpr uint8_t  kMaxReconnectAttempts = 5u;
    static constexpr uint64_t kBaseBackoffMs        = 500u;
    static constexpr uint64_t kMaxBackoffMs         = 8000u;
    static constexpr uint64_t kFloodWindowMs        = 1000u;
    static constexpr uint32_t kMaxPacketsPerWindow  = 60u;
    static constexpr uint32_t kMalformedTripLimit   = 12u;

    void reset() {
        pending_.fill({0, 0, false});
        next_ping_id_ = 1;
        pings_sent_ = 0;
        pongs_received_ = 0;
        rtt_ms_ = 0.0f;
        rtt_min_ms_ = 0.0f;
        rtt_max_ms_ = 0.0f;
        rtt_jitter_ms_ = 0.0f;
        has_rtt_ = false;
        reconnect_phase_ = ReconnectPhase::Connected;
        reconnect_attempt_ = 0;
        next_retry_ms_ = 0;
        malformed_count_ = 0;
        circuit_tripped_ = false;
        flood_window_start_ms_ = 0;
        flood_window_packets_ = 0;
        flood_drops_ = 0;
        diag_.fill(DiagEntry{});
        diag_head_ = 0;
        diag_count_ = 0;
    }

    // Registers an outgoing ping and returns its id.
    uint32_t record_ping_sent(uint64_t now_ms) {
        const uint32_t id = next_ping_id_++;
        const size_t slot = id % kPendingPingsCap;
        pending_[slot] = {id, now_ms, true};
        ++pings_sent_;
        return id;
    }

    // Processes an incoming pong and updates EMA RTT & jitter.
    bool record_pong_received(uint32_t ping_id, uint64_t now_ms) {
        const size_t slot = ping_id % kPendingPingsCap;
        auto& p = pending_[slot];
        if (!p.active || p.id != ping_id || now_ms < p.sent_ms) return false;

        const float sample = static_cast<float>(now_ms - p.sent_ms);
        p.active = false;
        ++pongs_received_;

        if (!has_rtt_) {
            rtt_ms_ = sample;
            rtt_min_ms_ = sample;
            rtt_max_ms_ = sample;
            rtt_jitter_ms_ = 0.0f;
            has_rtt_ = true;
        } else {
            const float diff = std::fabs(sample - rtt_ms_);
            rtt_jitter_ms_ += (diff - rtt_jitter_ms_) * 0.125f;
            rtt_ms_ += (sample - rtt_ms_) * 0.20f;
            rtt_min_ms_ = std::min(rtt_min_ms_, sample);
            rtt_max_ms_ = std::max(rtt_max_ms_, sample);
        }

        if (reconnect_phase_ != ReconnectPhase::Connected) {
            reconnect_phase_ = ReconnectPhase::Connected;
            reconnect_attempt_ = 0;
            next_retry_ms_ = 0;
            log_event(now_ms, 100, DiagSeverity::Info, "reconnected");
        }
        return true;
    }

    // Sliding-window anti-flood check. Returns false if the sender exceeded the packet budget.
    bool allow_incoming_packet(uint64_t now_ms) {
        if (circuit_tripped_) return false;
        if (flood_window_start_ms_ == 0 || (now_ms >= flood_window_start_ms_ && (now_ms - flood_window_start_ms_) >= kFloodWindowMs)) {
            flood_window_start_ms_ = now_ms;
            flood_window_packets_ = 0;
        }
        if (flood_window_packets_ >= kMaxPacketsPerWindow) {
            ++flood_drops_;
            if (flood_drops_ == 1 || (flood_drops_ % 20u) == 0) {
                log_event(now_ms, 201, DiagSeverity::Warn, "flood_drop");
            }
            return false;
        }
        ++flood_window_packets_;
        return true;
    }

    // Records a malformed/CRC-failed packet; trips circuit breaker after kMalformedTripLimit.
    void record_malformed_packet(uint64_t now_ms) {
        ++malformed_count_;
        if (malformed_count_ >= kMalformedTripLimit && !circuit_tripped_) {
            circuit_tripped_ = true;
            log_event(now_ms, 301, DiagSeverity::Error, "circuit_trip");
        }
    }

    void reset_circuit() {
        malformed_count_ = 0;
        circuit_tripped_ = false;
    }

    // Triggers exponential-backoff reconnect scheduling on unexpected disconnect.
    void on_disconnected(uint64_t now_ms) {
        if (reconnect_attempt_ >= kMaxReconnectAttempts) {
            reconnect_phase_ = ReconnectPhase::Exhausted;
            log_event(now_ms, 404, DiagSeverity::Error, "reconnect_exhausted");
            return;
        }
        const uint64_t mult = uint64_t{1} << reconnect_attempt_;
        const uint64_t delay = std::min(kMaxBackoffMs, kBaseBackoffMs * mult);
        ++reconnect_attempt_;
        next_retry_ms_ = now_ms + delay;
        reconnect_phase_ = ReconnectPhase::BackingOff;
        log_event(now_ms, 401, DiagSeverity::Warn, "reconnect_scheduled");
    }

    bool should_attempt_reconnect(uint64_t now_ms) {
        if (reconnect_phase_ == ReconnectPhase::BackingOff && now_ms >= next_retry_ms_) {
            reconnect_phase_ = ReconnectPhase::Attempting;
            return true;
        }
        return false;
    }

    void log_event(uint64_t now_ms, uint16_t code, DiagSeverity sev, const char* tag) {
        DiagEntry& e = diag_[diag_head_];
        e.timestamp_ms = now_ms;
        e.code = code;
        e.severity = static_cast<uint8_t>(sev);
        std::memset(e.tag, 0, sizeof(e.tag));
        if (tag) {
            std::strncpy(e.tag, tag, sizeof(e.tag) - 1);
        }
        diag_head_ = (diag_head_ + 1u) % kDiagRingCap;
        if (diag_count_ < kDiagRingCap) ++diag_count_;
    }

    LinkGrade compute_grade(float packet_loss_pct) const {
        if (!has_rtt_) return LinkGrade::Unknown;
        if (rtt_ms_ < 25.0f && packet_loss_pct < 0.5f) return LinkGrade::Excellent;
        if (rtt_ms_ < 60.0f && packet_loss_pct < 2.0f) return LinkGrade::Good;
        if (rtt_ms_ < 120.0f && packet_loss_pct < 5.0f) return LinkGrade::Fair;
        if (rtt_ms_ < 220.0f && packet_loss_pct < 10.0f) return LinkGrade::Poor;
        return LinkGrade::Critical;
    }

    SessionHealthSnapshot snapshot(float packet_loss_pct) const {
        SessionHealthSnapshot s{};
        s.rtt_ms = rtt_ms_;
        s.rtt_min_ms = rtt_min_ms_;
        s.rtt_max_ms = rtt_max_ms_;
        s.rtt_jitter_ms = rtt_jitter_ms_;
        s.link_grade = static_cast<uint8_t>(compute_grade(packet_loss_pct));
        s.reconnect_phase = static_cast<uint8_t>(reconnect_phase_);
        s.reconnect_attempt = reconnect_attempt_;
        s.circuit_tripped = circuit_tripped_ ? 1 : 0;
        s.pings_sent = pings_sent_;
        s.pongs_received = pongs_received_;
        s.malformed_packets = malformed_count_;
        s.flood_drops = flood_drops_;
        s.next_retry_ms = next_retry_ms_;
        return s;
    }

    size_t diag_count() const { return diag_count_; }

    bool get_diag_entry(size_t index_from_oldest, DiagEntry& out) const {
        if (index_from_oldest >= diag_count_) return false;
        const size_t start = (diag_head_ + kDiagRingCap - diag_count_) % kDiagRingCap;
        out = diag_[(start + index_from_oldest) % kDiagRingCap];
        return true;
    }

private:
    struct PendingPing {
        uint32_t id = 0;
        uint64_t sent_ms = 0;
        bool active = false;
    };

    std::array<PendingPing, kPendingPingsCap> pending_{};
    uint32_t next_ping_id_ = 1;
    uint32_t pings_sent_ = 0;
    uint32_t pongs_received_ = 0;

    bool has_rtt_ = false;
    float rtt_ms_ = 0.0f;
    float rtt_min_ms_ = 0.0f;
    float rtt_max_ms_ = 0.0f;
    float rtt_jitter_ms_ = 0.0f;

    ReconnectPhase reconnect_phase_ = ReconnectPhase::Connected;
    uint8_t reconnect_attempt_ = 0;
    uint64_t next_retry_ms_ = 0;

    uint32_t malformed_count_ = 0;
    bool circuit_tripped_ = false;

    uint64_t flood_window_start_ms_ = 0;
    uint32_t flood_window_packets_ = 0;
    uint32_t flood_drops_ = 0;

    std::array<DiagEntry, kDiagRingCap> diag_{};
    size_t diag_head_ = 0;
    size_t diag_count_ = 0;
};

} // namespace lml::coop
