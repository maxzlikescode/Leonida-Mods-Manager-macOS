// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Co-op Economy Ledger, Weapon Loadout & Appearance Sync
//
// Features:
//  - Atomic cash ledger with duplicate transaction-ID rejection
//  - Deterministic 50/50 robbery/mission payout crediting (zero lost dollars)
//  - Compact fixed-size weapon loadout & ammo diff sync (up to 16 slots)
//  - Outfit / appearance variation hash sync per protagonist

#pragma once

#include "coop_world_events.hpp"

#include <array>
#include <cstdint>

namespace lml::coop {

struct WeaponSlot {
    uint32_t weapon_hash = 0;
    uint16_t ammo = 0;
    uint16_t clip_ammo = 0;
};

struct LoadoutSnapshot {
    uint32_t equipped_weapon_hash = 0;
    uint32_t outfit_hash = 0;
    uint8_t slot_count = 0;
    std::array<WeaponSlot, 16> slots{};
};

struct LedgerEntry {
    uint32_t tx_id = 0;
    int32_t host_delta = 0;
    int32_t guest_delta = 0;
    uint8_t kind = 0; // 0 = personal, 1 = shared split, 2 = penalty
};

class EconomyInventorySync {
public:
    static constexpr size_t kTxHistoryCap = 32u;
    static constexpr int32_t kMaxCash = 2'000'000'000;

    void reset() {
        cash_[0] = 0;
        cash_[1] = 0;
        seen_tx_.fill(0);
        tx_head_ = 0;
        tx_count_ = 0;
        dupes_rejected_ = 0;
        loadouts_[0] = LoadoutSnapshot{};
        loadouts_[1] = LoadoutSnapshot{};
    }

    void set_cash(uint8_t protagonist, int32_t amount) {
        if (protagonist > 1u) return;
        cash_[protagonist] = clamp_cash(amount);
    }

    int32_t cash(uint8_t protagonist) const {
        return protagonist <= 1u ? cash_[protagonist] : 0;
    }

    // Credits a shared payout (robbery/heist/activity) split 50/50 with duplicate tx_id protection.
    bool credit_shared_payout(uint32_t tx_id, int32_t total_amount, CashSplit* out_split = nullptr) {
        if (tx_id == 0 || total_amount <= 0) return false;
        if (has_seen_tx(tx_id)) {
            ++dupes_rejected_;
            return false;
        }
        record_tx(tx_id);
        const CashSplit split = WorldEventsManager::split_payout(total_amount);
        cash_[0] = clamp_cash(cash_[0] + split.host_share);
        cash_[1] = clamp_cash(cash_[1] + split.guest_share);
        if (out_split) *out_split = split;
        return true;
    }

    // Applies a personal cash delta (store purchase, medical fee, etc.) with dedupe.
    bool apply_personal_delta(uint32_t tx_id, uint8_t protagonist, int32_t delta) {
        if (tx_id == 0 || protagonist > 1u) return false;
        if (has_seen_tx(tx_id)) {
            ++dupes_rejected_;
            return false;
        }
        record_tx(tx_id);
        const int64_t next = static_cast<int64_t>(cash_[protagonist]) + static_cast<int64_t>(delta);
        if (next < 0) {
            cash_[protagonist] = 0;
        } else if (next > kMaxCash) {
            cash_[protagonist] = kMaxCash;
        } else {
            cash_[protagonist] = static_cast<int32_t>(next);
        }
        return true;
    }

    // Updates a protagonist's loadout; returns true if anything changed since last snapshot.
    bool update_loadout(uint8_t protagonist, const LoadoutSnapshot& next) {
        if (protagonist > 1u) return false;
        LoadoutSnapshot& cur = loadouts_[protagonist];
        bool changed = (cur.equipped_weapon_hash != next.equipped_weapon_hash) ||
                       (cur.outfit_hash != next.outfit_hash) ||
                       (cur.slot_count != next.slot_count);
        const uint8_t count = next.slot_count <= 16u ? next.slot_count : 16u;
        if (!changed) {
            for (uint8_t i = 0; i < count; ++i) {
                if (cur.slots[i].weapon_hash != next.slots[i].weapon_hash ||
                    cur.slots[i].ammo != next.slots[i].ammo ||
                    cur.slots[i].clip_ammo != next.slots[i].clip_ammo) {
                    changed = true;
                    break;
                }
            }
        }
        if (changed) {
            cur = next;
            cur.slot_count = count;
        }
        return changed;
    }

    const LoadoutSnapshot& loadout(uint8_t protagonist) const {
        return loadouts_[protagonist <= 1u ? protagonist : 0u];
    }

    uint32_t duplicates_rejected() const { return dupes_rejected_; }

private:
    static int32_t clamp_cash(int64_t v) {
        if (v < 0) return 0;
        if (v > kMaxCash) return kMaxCash;
        return static_cast<int32_t>(v);
    }

    bool has_seen_tx(uint32_t tx_id) const {
        for (size_t i = 0; i < tx_count_; ++i) {
            if (seen_tx_[i] == tx_id) return true;
        }
        return false;
    }

    void record_tx(uint32_t tx_id) {
        seen_tx_[tx_head_] = tx_id;
        tx_head_ = (tx_head_ + 1u) % kTxHistoryCap;
        if (tx_count_ < kTxHistoryCap) ++tx_count_;
    }

    int32_t cash_[2]{0, 0};
    std::array<uint32_t, kTxHistoryCap> seen_tx_{};
    size_t tx_head_ = 0;
    size_t tx_count_ = 0;
    uint32_t dupes_rejected_ = 0;
    std::array<LoadoutSnapshot, 2> loadouts_{};
};

} // namespace lml::coop
