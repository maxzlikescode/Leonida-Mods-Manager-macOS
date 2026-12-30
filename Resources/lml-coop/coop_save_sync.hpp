// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Isolated Multiplayer Save Manifest & Checksum Validator
//
// Ensures multiplayer saves stay completely isolated from single-player saves
// and detects desync between host and guest progress:
//  - FNV-1a 64-bit checksums for save snapshots
//  - 5-slot rolling checkpoint ring for instant rollback on crashes/corruption
//  - Host-vs-guest divergence check (chapter, completed missions hash, cash)
//  - Explicit schema version gating so old saves migrate safely

#pragma once

#include <array>
#include <cstdint>
#include <cstring>

namespace lml::coop {

static constexpr uint32_t kSaveSchemaVersion = 1u;

struct SaveCheckpoint {
    uint32_t checkpoint_id = 0;
    uint32_t schema_version = kSaveSchemaVersion;
    uint8_t  mode = 0;            // 0 = story_start, 1 = story_host_save, 2 = free_roam
    uint8_t  chapter = 0;
    uint16_t completed_missions_count = 0;
    uint32_t missions_hash = 0;
    int32_t  host_cash = 0;
    int32_t  guest_cash = 0;
    uint64_t timestamp_ms = 0;
    uint64_t checksum_fnv64 = 0;
    bool valid = false;
};

enum class SaveCompareResult : uint8_t {
    InSync             = 0,
    SchemaMismatch     = 1,
    ChapterMismatch    = 2,
    MissionsMismatch   = 3,
    CashMismatch       = 4,
    ChecksumCorrupted  = 5,
};

class MultiplayerSaveManifest {
public:
    static constexpr size_t kRollbackSlots = 5u;

    void reset() {
        slots_.fill(SaveCheckpoint{});
        head_ = 0;
        count_ = 0;
        next_id_ = 1;
        corrupt_rejected_ = 0;
    }

    static uint64_t compute_fnv1a_64(const SaveCheckpoint& cp) {
        uint64_t h = 14695981039346656037ULL;
        auto mix = [&](const void* ptr, size_t len) {
            const auto* b = static_cast<const uint8_t*>(ptr);
            for (size_t i = 0; i < len; ++i) {
                h ^= static_cast<uint64_t>(b[i]);
                h *= 1099511628211ULL;
            }
        };
        mix(&cp.checkpoint_id, sizeof(cp.checkpoint_id));
        mix(&cp.schema_version, sizeof(cp.schema_version));
        mix(&cp.mode, sizeof(cp.mode));
        mix(&cp.chapter, sizeof(cp.chapter));
        mix(&cp.completed_missions_count, sizeof(cp.completed_missions_count));
        mix(&cp.missions_hash, sizeof(cp.missions_hash));
        mix(&cp.host_cash, sizeof(cp.host_cash));
        mix(&cp.guest_cash, sizeof(cp.guest_cash));
        mix(&cp.timestamp_ms, sizeof(cp.timestamp_ms));
        return h;
    }

    static bool verify_checksum(const SaveCheckpoint& cp) {
        return cp.valid && cp.checksum_fnv64 == compute_fnv1a_64(cp);
    }

    SaveCheckpoint create_checkpoint(
        uint8_t mode,
        uint8_t chapter,
        uint16_t completed_missions_count,
        uint32_t missions_hash,
        int32_t host_cash,
        int32_t guest_cash,
        uint64_t now_ms
    ) {
        SaveCheckpoint cp{};
        cp.checkpoint_id = next_id_++;
        cp.schema_version = kSaveSchemaVersion;
        cp.mode = mode;
        cp.chapter = chapter;
        cp.completed_missions_count = completed_missions_count;
        cp.missions_hash = missions_hash;
        cp.host_cash = host_cash;
        cp.guest_cash = guest_cash;
        cp.timestamp_ms = now_ms;
        cp.valid = true;
        cp.checksum_fnv64 = compute_fnv1a_64(cp);

        slots_[head_] = cp;
        head_ = (head_ + 1u) % kRollbackSlots;
        if (count_ < kRollbackSlots) ++count_;
        return cp;
    }

    // Returns the newest valid checkpoint (index 0 = newest, 1 = previous, ...).
    bool get_checkpoint(size_t age_index, SaveCheckpoint& out) {
        if (age_index >= count_) return false;
        const size_t idx = (head_ + kRollbackSlots - 1u - age_index) % kRollbackSlots;
        const SaveCheckpoint& cp = slots_[idx];
        if (!verify_checksum(cp)) {
            ++corrupt_rejected_;
            return false;
        }
        out = cp;
        return true;
    }

    // Compares host vs guest save checkpoints for divergence before starting Active Play.
    static SaveCompareResult compare(const SaveCheckpoint& host, const SaveCheckpoint& guest) {
        if (!verify_checksum(host) || !verify_checksum(guest)) {
            return SaveCompareResult::ChecksumCorrupted;
        }
        if (host.schema_version != guest.schema_version) {
            return SaveCompareResult::SchemaMismatch;
        }
        if (host.chapter != guest.chapter) {
            return SaveCompareResult::ChapterMismatch;
        }
        if (host.missions_hash != guest.missions_hash ||
            host.completed_missions_count != guest.completed_missions_count) {
            return SaveCompareResult::MissionsMismatch;
        }
        if (host.host_cash != guest.host_cash || host.guest_cash != guest.guest_cash) {
            return SaveCompareResult::CashMismatch;
        }
        return SaveCompareResult::InSync;
    }

    size_t count() const { return count_; }
    uint32_t corrupt_rejected() const { return corrupt_rejected_; }

private:
    std::array<SaveCheckpoint, kRollbackSlots> slots_{};
    size_t head_ = 0;
    size_t count_ = 0;
    uint32_t next_id_ = 1;
    uint32_t corrupt_rejected_ = 0;
};

} // namespace lml::coop
