// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Local Split-Screen Coordinator & Input Device Validator
//
// Runs 2 players (Jason & Lucia) on the SAME Mac with strict rules matching LAN:
//  - Unique protagonists (no Jason+Jason or Lucia+Lucia)
//  - Explicit input device assignment per player: KB+M or a connected Controller
//  - Blocks 2x Keyboard & Mouse (single OS cursor/focus constraint on macOS)
//  - Blocks both players binding the same Controller index
//  - Computes exact normalized viewport rectangles for Side-by-Side & Top/Bottom

#pragma once

#include <cstdint>

namespace lml::coop {

enum class SplitLayout : uint8_t {
    SideBySide = 0, // Player 1 left, Player 2 right
    TopBottom  = 1, // Player 1 top, Player 2 bottom
};

enum class InputDeviceKind : uint8_t {
    None            = 0,
    KeyboardMouse   = 1,
    Controller      = 2,
};

struct SplitPlayerSlot {
    uint8_t protagonist = 0;       // 0 = Jason, 1 = Lucia
    InputDeviceKind device_kind = InputDeviceKind::None;
    int8_t controller_index = -1;  // 0..3 when device_kind == Controller
};

struct ViewportRect {
    float x = 0.0f;
    float y = 0.0f;
    float w = 1.0f;
    float h = 1.0f;
};

enum class SplitValidationResult : uint8_t {
    Ok                  = 0,
    DuplicateProtagonist= 1,
    BothKeyboardMouse   = 2,
    DuplicateController = 3,
    MissingDevice       = 4,
    InvalidController   = 5,
};

struct SplitScreenState {
    uint8_t active = 0;
    uint8_t layout = 0; // SplitLayout
    SplitPlayerSlot p1{};
    SplitPlayerSlot p2{};
    ViewportRect v1{};
    ViewportRect v2{};
    uint8_t swap_locked = 0;
    uint8_t block_partner_contacts = 0;
};

class SplitScreenCoordinator {
public:
    static constexpr int8_t kMaxControllers = 4;

    void reset() {
        state_ = SplitScreenState{};
        state_.p1 = {0, InputDeviceKind::KeyboardMouse, -1};
        state_.p2 = {1, InputDeviceKind::Controller, 0};
        recompute_viewports();
    }

    static SplitValidationResult validate(
        const SplitPlayerSlot& p1,
        const SplitPlayerSlot& p2,
        int connected_controllers
    ) {
        if (p1.protagonist == p2.protagonist) {
            return SplitValidationResult::DuplicateProtagonist;
        }
        if (p1.device_kind == InputDeviceKind::None || p2.device_kind == InputDeviceKind::None) {
            return SplitValidationResult::MissingDevice;
        }
        if (p1.device_kind == InputDeviceKind::KeyboardMouse &&
            p2.device_kind == InputDeviceKind::KeyboardMouse) {
            return SplitValidationResult::BothKeyboardMouse;
        }
        if (p1.device_kind == InputDeviceKind::Controller) {
            if (p1.controller_index < 0 || p1.controller_index >= connected_controllers ||
                p1.controller_index >= kMaxControllers) {
                return SplitValidationResult::InvalidController;
            }
        }
        if (p2.device_kind == InputDeviceKind::Controller) {
            if (p2.controller_index < 0 || p2.controller_index >= connected_controllers ||
                p2.controller_index >= kMaxControllers) {
                return SplitValidationResult::InvalidController;
            }
        }
        if (p1.device_kind == InputDeviceKind::Controller &&
            p2.device_kind == InputDeviceKind::Controller &&
            p1.controller_index == p2.controller_index) {
            return SplitValidationResult::DuplicateController;
        }
        return SplitValidationResult::Ok;
    }

    SplitValidationResult start(
        const SplitPlayerSlot& p1,
        const SplitPlayerSlot& p2,
        SplitLayout layout,
        int connected_controllers
    ) {
        const auto res = validate(p1, p2, connected_controllers);
        if (res != SplitValidationResult::Ok) return res;

        state_.p1 = p1;
        state_.p2 = p2;
        state_.layout = static_cast<uint8_t>(layout);
        state_.active = 1;
        state_.swap_locked = 1;
        state_.block_partner_contacts = 1;
        recompute_viewports();
        return SplitValidationResult::Ok;
    }

    void stop() {
        state_.active = 0;
        state_.swap_locked = 0;
        state_.block_partner_contacts = 0;
        recompute_viewports();
    }

    void set_layout(SplitLayout layout) {
        state_.layout = static_cast<uint8_t>(layout);
        recompute_viewports();
    }

    const SplitScreenState& state() const { return state_; }

private:
    void recompute_viewports() {
        if (!state_.active) {
            state_.v1 = {0.0f, 0.0f, 1.0f, 1.0f};
            state_.v2 = {0.0f, 0.0f, 0.0f, 0.0f};
            return;
        }
        if (static_cast<SplitLayout>(state_.layout) == SplitLayout::TopBottom) {
            state_.v1 = {0.0f, 0.0f, 1.0f, 0.5f};
            state_.v2 = {0.0f, 0.5f, 1.0f, 0.5f};
        } else {
            state_.v1 = {0.0f, 0.0f, 0.5f, 1.0f};
            state_.v2 = {0.5f, 0.0f, 0.5f, 1.0f};
        }
    }

    SplitScreenState state_{};
};

} // namespace lml::coop
