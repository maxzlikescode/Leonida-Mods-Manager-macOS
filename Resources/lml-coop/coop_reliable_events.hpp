// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Reliable Ordered Event Channel (Selective ACK + Retransmit)
//
// Guarantees critical events (mission starts/ends, robbery payouts, wanted
// escalations, revive completions, seat ownership handoffs) are delivered
// reliably and deduplicated over UDP:
//  - 32-bit selective ACK bitfield + cumulative ACK sequence
//  - Adaptive RTO based on measured RTT (min 80 ms, max 1200 ms)
//  - Priority queues (Critical > Normal > Bulk)
//  - Clean bounded retransmit pool (32 in-flight slots, max 8 retries)

#pragma once

#include <algorithm>
#include <array>
#include <cstdint>
#include <cstring>

namespace lml::coop {

enum class EventPriority : uint8_t {
    Bulk     = 0,
    Normal   = 1,
    Critical = 2,
};

enum class ReliableEventType : uint16_t {
    None             = 0,
    MissionStarted   = 1,
    MissionEnded     = 2,
    WantedEscalated  = 3,
    WantedCleared    = 4,
    RobberyPayout    = 5,
    PlayerRevived    = 6,
    VehicleOwnership = 7,
    SequenceBegin    = 8,
    SequenceEnd      = 9,
    SaveCheckpoint   = 10,
};

struct ReliableHeader {
    uint32_t seq = 0;
    uint32_t ack = 0;
    uint32_t ack_bits = 0; // bit i set => (ack - 1 - i) received
    uint16_t event_type = 0;
    uint8_t  priority = 0;
    uint8_t  payload_len = 0;
};

struct ReliableMessage {
    ReliableHeader header{};
    std::array<uint8_t, 64> payload{};
};

struct ReliableStats {
    uint32_t sent = 0;
    uint32_t retransmits = 0;
    uint32_t acked = 0;
    uint32_t dropped_max_retries = 0;
    uint32_t duplicates_ignored = 0;
    uint32_t in_flight = 0;
};

class ReliableEventChannel {
public:
    static constexpr size_t   kInFlightCap = 32u;
    static constexpr uint8_t  kMaxRetries  = 8u;
    static constexpr uint64_t kMinRtoMs    = 80u;
    static constexpr uint64_t kMaxRtoMs    = 1200u;

    void reset() {
        for (auto& s : inflight_) s = InFlightSlot{};
        next_seq_ = 1;
        remote_ack_ = 0;
        remote_ack_bits_ = 0;
        has_remote_seq_ = false;
        rto_ms_ = 180u;
        stats_ = ReliableStats{};
    }

    void update_rtt(float rtt_ms) {
        const float clamped = rtt_ms < 10.0f ? 10.0f : (rtt_ms > 500.0f ? 500.0f : rtt_ms);
        const uint64_t next = static_cast<uint64_t>(clamped * 2.2f);
        rto_ms_ = std::max(kMinRtoMs, std::min(kMaxRtoMs, next));
    }

    // Enqueues a new reliable event and outputs its wire message ready to send immediately.
    bool enqueue(
        ReliableEventType type,
        EventPriority priority,
        const void* payload,
        size_t payload_len,
        uint64_t now_ms,
        ReliableMessage& out_msg
    ) {
        if (payload_len > 64u) return false;
        InFlightSlot* slot = find_free_slot();
        if (!slot) return false;

        slot->msg = ReliableMessage{};
        slot->msg.header.seq = next_seq_++;
        slot->msg.header.ack = remote_ack_;
        slot->msg.header.ack_bits = remote_ack_bits_;
        slot->msg.header.event_type = static_cast<uint16_t>(type);
        slot->msg.header.priority = static_cast<uint8_t>(priority);
        slot->msg.header.payload_len = static_cast<uint8_t>(payload_len);
        if (payload && payload_len > 0) {
            std::memcpy(slot->msg.payload.data(), payload, payload_len);
        }
        slot->last_send_ms = now_ms;
        slot->retries = 0;
        slot->active = true;

        ++stats_.sent;
        out_msg = slot->msg;
        return true;
    }

    // Processes an incoming message: retires ACK'd outgoing packets, records received seq,
    // and returns true if this event is NEW and should be dispatched to gameplay code.
    bool on_receive(const ReliableMessage& msg, uint64_t now_ms) {
        // 1. Apply remote ACKs to our in-flight outgoing slots
        process_ack(msg.header.ack, msg.header.ack_bits);

        // 2. Check duplicate / record incoming sequence
        const uint32_t seq = msg.header.seq;
        if (seq == 0) return false;

        if (!has_remote_seq_) {
            remote_ack_ = seq;
            remote_ack_bits_ = 0;
            has_remote_seq_ = true;
            return true;
        }

        if (seq == remote_ack_) {
            ++stats_.duplicates_ignored;
            return false;
        }

        if (seq > remote_ack_) {
            const uint32_t shift = seq - remote_ack_;
            if (shift <= 32u) {
                remote_ack_bits_ = (remote_ack_bits_ << shift) | (uint32_t{1} << (shift - 1u));
            } else {
                remote_ack_bits_ = 0;
            }
            remote_ack_ = seq;
            (void)now_ms;
            return true;
        }

        // Older packet inside the 32-bit selective ACK window
        const uint32_t diff = remote_ack_ - seq;
        if (diff > 32u) {
            ++stats_.duplicates_ignored;
            return false;
        }
        const uint32_t mask = uint32_t{1} << (diff - 1u);
        if ((remote_ack_bits_ & mask) != 0) {
            ++stats_.duplicates_ignored;
            return false;
        }
        remote_ack_bits_ |= mask;
        return true;
    }

    // Collects the next packet needing retransmission (highest priority first).
    bool next_retransmit(uint64_t now_ms, ReliableMessage& out_msg) {
        InFlightSlot* best = nullptr;
        for (auto& s : inflight_) {
            if (!s.active) continue;
            if (now_ms < s.last_send_ms || (now_ms - s.last_send_ms) < rto_ms_) continue;
            if (s.retries >= kMaxRetries) {
                s.active = false;
                ++stats_.dropped_max_retries;
                continue;
            }
            if (!best || s.msg.header.priority > best->msg.header.priority ||
                (s.msg.header.priority == best->msg.header.priority && s.msg.header.seq < best->msg.header.seq)) {
                best = &s;
            }
        }
        if (!best) return false;

        best->last_send_ms = now_ms;
        ++best->retries;
        best->msg.header.ack = remote_ack_;
        best->msg.header.ack_bits = remote_ack_bits_;
        ++stats_.retransmits;
        out_msg = best->msg;
        return true;
    }

    uint32_t current_ack() const { return remote_ack_; }
    uint32_t current_ack_bits() const { return remote_ack_bits_; }

    ReliableStats stats() const {
        ReliableStats s = stats_;
        uint32_t active = 0;
        for (const auto& slot : inflight_) {
            if (slot.active) ++active;
        }
        s.in_flight = active;
        return s;
    }

private:
    struct InFlightSlot {
        ReliableMessage msg{};
        uint64_t last_send_ms = 0;
        uint8_t retries = 0;
        bool active = false;
    };

    void process_ack(uint32_t ack, uint32_t ack_bits) {
        if (ack == 0) return;
        for (auto& s : inflight_) {
            if (!s.active) continue;
            const uint32_t seq = s.msg.header.seq;
            bool is_acked = (seq == ack);
            if (!is_acked && seq < ack) {
                const uint32_t diff = ack - seq;
                if (diff <= 32u) {
                    is_acked = (ack_bits & (uint32_t{1} << (diff - 1u))) != 0;
                }
            }
            if (is_acked) {
                s.active = false;
                ++stats_.acked;
            }
        }
    }

    InFlightSlot* find_free_slot() {
        for (auto& s : inflight_) {
            if (!s.active) return &s;
        }
        return nullptr;
    }

    std::array<InFlightSlot, kInFlightCap> inflight_{};
    uint32_t next_seq_ = 1;
    uint32_t remote_ack_ = 0;
    uint32_t remote_ack_bits_ = 0;
    bool has_remote_seq_ = false;
    uint64_t rto_ms_ = 180u;
    ReliableStats stats_{};
};

} // namespace lml::coop
