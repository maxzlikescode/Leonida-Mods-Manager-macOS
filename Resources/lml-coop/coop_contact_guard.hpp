// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Partner-Only Text & Call Guard
//
// Blocks in-game calls, texts, hangout invites, and switch prompts aimed ONLY
// at the other protagonist during an active 2-player multiplayer session, while
// leaving the rest of the mobile phone (other contacts, texting, camera, apps)
// completely usable.
//
// This avoids calling MOBILE::_CAN_PED_USE_MOBILE_PHONE(false), which would
// shut down the entire phone.

#pragma once

#include <cctype>
#include <cstdint>
#include <cstring>

namespace lml::coop {

// Canonical protagonist character hashes (matches Resources/duo/main.lua).
static constexpr uint32_t kPersCharJason = 0x072B3FF4u;
static constexpr uint32_t kPersCharLucia = 0xD058819Fu;

enum class ContactAction : uint8_t {
    Call          = 0,
    Text          = 1,
    Hangout       = 2,
    SwitchRequest = 3,
    AutoText      = 4, // Random ambient Jason <-> Lucia texts
    AmbientCall   = 5, // Random ambient Jason <-> Lucia incoming calls
};

struct ContactGuardStats {
    uint32_t blocked_calls = 0;
    uint32_t blocked_texts = 0;
    uint32_t blocked_hangouts = 0;
    uint32_t blocked_auto_texts = 0;
    uint32_t allowed_other = 0;
    uint8_t active = 0;
    uint8_t partner_protagonist = 0; // 0 = Jason, 1 = Lucia
};

class PartnerContactGuard {
public:
    static constexpr size_t kExtraHashesCap = 8;
    static constexpr uint64_t kNotifyCooldownMs = 2000u;

    void reset() {
        enabled_ = false;
        local_is_lucia_ = false;
        partner_hash_ = kPersCharLucia;
        extra_count_ = 0;
        for (size_t i = 0; i < kExtraHashesCap; ++i) extra_hashes_[i] = 0;
        blocked_calls_ = 0;
        blocked_texts_ = 0;
        blocked_hangouts_ = 0;
        blocked_auto_texts_ = 0;
        allowed_other_ = 0;
        last_notify_ms_ = 0;
    }

    // Enables or disables partner-only call/text blocking.
    void configure(bool enabled, uint32_t local_protagonist) {
        enabled_ = enabled;
        local_is_lucia_ = (local_protagonist == 1u);
        partner_hash_ = local_is_lucia_ ? kPersCharJason : kPersCharLucia;
    }

    // Optionally registers an additional script contact hash that refers to the partner.
    void add_partner_contact_hash(uint32_t hash) {
        if (hash == 0 || hash == partner_hash_) return;
        for (size_t i = 0; i < extra_count_; ++i) {
            if (extra_hashes_[i] == hash) return;
        }
        if (extra_count_ < kExtraHashesCap) {
            extra_hashes_[extra_count_++] = hash;
        }
    }

    bool is_enabled() const { return enabled_; }
    uint32_t partner_hash() const { return partner_hash_; }

    // Returns true ONLY when the action targets the partner protagonist while enabled.
    // All other contacts return false so normal phone texting/calling keeps working.
    bool should_block_hash(uint32_t contact_hash, ContactAction action, uint64_t now_ms, bool* out_notify = nullptr) {
        if (out_notify) *out_notify = false;
        if (!enabled_) {
            ++allowed_other_;
            return false;
        }
        if (!matches_partner_hash(contact_hash)) {
            ++allowed_other_;
            return false;
        }
        record_block(action, now_ms, out_notify);
        return true;
    }

    // Case-insensitive name filter for script/UI layers that identify contacts by label.
    bool should_block_name(const char* contact_name, ContactAction action, uint64_t now_ms, bool* out_notify = nullptr) {
        if (out_notify) *out_notify = false;
        if (!enabled_ || !contact_name || contact_name[0] == '\0') {
            ++allowed_other_;
            return false;
        }
        const char* partner_label = local_is_lucia_ ? "jason" : "lucia";
        if (!equals_ignore_case(contact_name, partner_label)) {
            ++allowed_other_;
            return false;
        }
        record_block(action, now_ms, out_notify);
        return true;
    }

    // Blocks ambient / random automatic text threads between Jason and Lucia
    // in either direction while leaving all NPC/mission texts completely untouched.
    bool should_block_partner_thread(uint32_t sender_hash, uint32_t recipient_hash, ContactAction action, uint64_t now_ms, bool* out_notify = nullptr) {
        if (out_notify) *out_notify = false;
        if (!enabled_) {
            ++allowed_other_;
            return false;
        }
        const bool is_protag_pair =
            (is_protagonist_hash(sender_hash) && is_protagonist_hash(recipient_hash)) &&
            (sender_hash != recipient_hash);
        if (!is_protag_pair) {
            ++allowed_other_;
            return false;
        }
        record_block(action, now_ms, out_notify);
        return true;
    }

    ContactGuardStats stats() const {
        ContactGuardStats s{};
        s.blocked_calls = blocked_calls_;
        s.blocked_texts = blocked_texts_;
        s.blocked_hangouts = blocked_hangouts_;
        s.blocked_auto_texts = blocked_auto_texts_;
        s.allowed_other = allowed_other_;
        s.active = enabled_ ? 1 : 0;
        s.partner_protagonist = local_is_lucia_ ? 0 : 1;
        return s;
    }

private:
    bool is_protagonist_hash(uint32_t hash) const {
        if (hash == kPersCharJason || hash == kPersCharLucia) return true;
        for (size_t i = 0; i < extra_count_; ++i) {
            if (extra_hashes_[i] == hash) return true;
        }
        return false;
    }
    bool matches_partner_hash(uint32_t hash) const {
        if (hash == 0) return false;
        if (hash == partner_hash_) return true;
        for (size_t i = 0; i < extra_count_; ++i) {
            if (extra_hashes_[i] == hash) return true;
        }
        return false;
    }

    void record_block(ContactAction action, uint64_t now_ms, bool* out_notify) {
        switch (action) {
            case ContactAction::Call:
            case ContactAction::AmbientCall:
                ++blocked_calls_;
                break;
            case ContactAction::Text:
                ++blocked_texts_;
                break;
            case ContactAction::AutoText:
                ++blocked_auto_texts_;
                break;
            case ContactAction::Hangout:
            case ContactAction::SwitchRequest:
                ++blocked_hangouts_;
                break;
        }
        if (out_notify && (last_notify_ms_ == 0 || (now_ms >= last_notify_ms_ && (now_ms - last_notify_ms_) >= kNotifyCooldownMs))) {
            last_notify_ms_ = now_ms;
            *out_notify = true;
        }
    }

    static bool equals_ignore_case(const char* a, const char* b) {
        while (*a && *b) {
            if (std::tolower(static_cast<unsigned char>(*a)) != std::tolower(static_cast<unsigned char>(*b))) {
                return false;
            }
            ++a;
            ++b;
        }
        return *a == '\0' && *b == '\0';
    }

    bool enabled_ = false;
    bool local_is_lucia_ = false;
    uint32_t partner_hash_ = kPersCharLucia;
    uint32_t extra_hashes_[kExtraHashesCap]{};
    size_t extra_count_ = 0;
    uint32_t blocked_calls_ = 0;
    uint32_t blocked_texts_ = 0;
    uint32_t blocked_hangouts_ = 0;
    uint32_t blocked_auto_texts_ = 0;
    uint32_t allowed_other_ = 0;
    uint64_t last_notify_ms_ = 0;
};

} // namespace lml::coop
