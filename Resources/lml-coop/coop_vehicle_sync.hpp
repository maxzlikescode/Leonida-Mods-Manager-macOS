// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Shared Vehicle State, Seat Ownership & Damage Sync
//
// Manages a conflict-free view of shared vehicles between Jason and Lucia:
//  - Up to 4 seats per tracked vehicle (driver + 3 passengers)
//  - Atomic ownership handoff with monotonic epochs when switching driver
//  - Steering, throttle, brake, handbrake, siren, lights, horn, engine health
//  - Door & tyre-burst bitmasks with monotonic damage coalescing
//  - Safe clamping against NaN / out-of-range inputs

#pragma once

#include "coop_protocol.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

namespace lml::coop {

static constexpr uint8_t kSeatDriver        = 0u;
static constexpr uint8_t kSeatFrontRight    = 1u;
static constexpr uint8_t kSeatRearLeft      = 2u;
static constexpr uint8_t kSeatRearRight     = 3u;
static constexpr uint8_t kSeatNone          = 255u;
static constexpr size_t  kMaxVehicleSeats   = 4u;
static constexpr size_t  kMaxTrackedVehicles = 8u;

// Vehicle control / visual flags
static constexpr uint16_t kVehFlagHeadlights  = 1u << 0;
static constexpr uint16_t kVehFlagHighBeams   = 1u << 1;
static constexpr uint16_t kVehFlagHandbrake   = 1u << 2;
static constexpr uint16_t kVehFlagHorn        = 1u << 3;
static constexpr uint16_t kVehFlagSiren       = 1u << 4;
static constexpr uint16_t kVehFlagEngineOn    = 1u << 5;
static constexpr uint16_t kVehFlagLocked      = 1u << 6;
static constexpr uint16_t kVehFlagExploded    = 1u << 7;
static constexpr uint16_t kVehFlagRoofOpen    = 1u << 8;
static constexpr uint16_t kVehFlagBurnout     = 1u << 9;

struct VehicleControls {
    float steer_angle = 0.0f;    // -1.0 (left) .. +1.0 (right)
    float throttle = 0.0f;       // 0.0 .. 1.0
    float brake = 0.0f;          // 0.0 .. 1.0
    float rpm = 0.0f;            // 0.0 .. 1.0
    uint8_t gear = 1;            // 0 = reverse, 1..8 = forward
    uint16_t flags = 0;          // kVehFlag*
};

struct VehicleDamage {
    float engine_health = 1000.0f; // 0 .. 1000
    float body_health = 1000.0f;   // 0 .. 1000
    float petrol_tank_hp = 1000.0f;
    uint8_t doors_open_mask = 0;   // bits 0..5
    uint8_t doors_broken_mask = 0; // bits 0..5
    uint8_t tyres_burst_mask = 0;  // bits 0..5
    uint8_t windows_broken_mask = 0;
    uint8_t exploded = 0;
};

struct SharedVehicleState {
    uint32_t net_id = 0;
    uint32_t model_hash = 0;
    uint32_t ownership_epoch = 0;
    uint8_t owner_protagonist = 0; // 0 = Jason, 1 = Lucia
    uint8_t seats[kMaxVehicleSeats]{255, 255, 255, 255}; // 255 = empty, 0 = Jason, 1 = Lucia
    Vec3 pos{};
    Vec3 vel{};
    float heading = 0.0f;
    float pitch = 0.0f;
    float roll = 0.0f;
    VehicleControls controls{};
    VehicleDamage damage{};
    uint64_t last_update_ms = 0;
    bool active = false;
};

enum class SeatResult : uint8_t {
    Granted        = 0,
    Occupied       = 1,
    InvalidSeat    = 2,
    VehicleMissing = 3,
    Locked         = 4,
};

struct VehicleSyncStats {
    uint32_t active_vehicles = 0;
    uint32_t ownership_transfers = 0;
    uint32_t damage_events = 0;
    uint32_t seat_conflicts = 0;
    uint32_t stale_epochs_dropped = 0;
    uint32_t explosion_deduped = 0;
};

class VehicleSyncManager {
public:
    static constexpr uint64_t kStaleVehicleTimeoutMs = 30000u;

    void reset() {
        for (auto& v : vehicles_) v = SharedVehicleState{};
        next_net_id_ = 1;
        stats_ = VehicleSyncStats{};
    }

    // Registers or retrieves a tracked vehicle by model + spawn position proximity.
    uint32_t register_vehicle(uint32_t model_hash, const Vec3& pos, uint8_t owner_protagonist, uint64_t now_ms) {
        if (model_hash == 0 || !pos.is_finite()) return 0;

        // Reuse an existing close match if already tracked.
        for (auto& v : vehicles_) {
            if (v.active && v.model_hash == model_hash && (v.pos - pos).length_sq() < 25.0f) {
                v.last_update_ms = now_ms;
                return v.net_id;
            }
        }

        // Find free slot or evict oldest unoccupied vehicle.
        SharedVehicleState* slot = nullptr;
        for (auto& v : vehicles_) {
            if (!v.active) {
                slot = &v;
                break;
            }
        }
        if (!slot) {
            uint64_t oldest_ms = UINT64_MAX;
            for (auto& v : vehicles_) {
                if (is_empty(v) && v.last_update_ms < oldest_ms) {
                    oldest_ms = v.last_update_ms;
                    slot = &v;
                }
            }
        }
        if (!slot) return 0;

        *slot = SharedVehicleState{};
        slot->net_id = next_net_id_++;
        slot->model_hash = model_hash;
        slot->ownership_epoch = 1;
        slot->owner_protagonist = owner_protagonist <= 1u ? owner_protagonist : 0u;
        slot->pos = pos;
        slot->last_update_ms = now_ms;
        slot->active = true;
        return slot->net_id;
    }

    // Attempts to place a protagonist into a specific seat.
    // Entering the driver seat atomically transfers vehicle ownership and bumps epoch.
    SeatResult request_seat(uint32_t net_id, uint8_t protagonist, uint8_t seat, uint64_t now_ms) {
        if (seat >= kMaxVehicleSeats) return SeatResult::InvalidSeat;
        SharedVehicleState* v = find_mut(net_id);
        if (!v) return SeatResult::VehicleMissing;
        if (v->controls.flags & kVehFlagLocked) return SeatResult::Locked;

        const uint8_t occupant = v->seats[seat];
        if (occupant != 255 && occupant != protagonist) {
            ++stats_.seat_conflicts;
            return SeatResult::Occupied;
        }

        // Remove protagonist from any other seat they held in this vehicle.
        for (size_t i = 0; i < kMaxVehicleSeats; ++i) {
            if (v->seats[i] == protagonist) v->seats[i] = 255;
        }

        v->seats[seat] = protagonist;
        v->last_update_ms = now_ms;
        if (seat == kSeatDriver && v->owner_protagonist != protagonist) {
            v->owner_protagonist = protagonist;
            ++v->ownership_epoch;
            ++stats_.ownership_transfers;
        }
        return SeatResult::Granted;
    }

    // Removes a protagonist from a vehicle. If the driver exits and a passenger
    // is in the front right seat, leaves ownership ready for clean handoff.
    void leave_vehicle(uint32_t net_id, uint8_t protagonist, uint64_t now_ms) {
        SharedVehicleState* v = find_mut(net_id);
        if (!v) return;
        for (size_t i = 0; i < kMaxVehicleSeats; ++i) {
            if (v->seats[i] == protagonist) {
                v->seats[i] = 255;
                v->last_update_ms = now_ms;
            }
        }
    }

    // Applies authoritative physics/control state from the owning player.
    bool apply_state(
        uint32_t net_id,
        uint32_t epoch,
        const Vec3& pos,
        const Vec3& vel,
        float heading,
        float pitch,
        float roll,
        const VehicleControls& controls,
        uint64_t now_ms
    ) {
        SharedVehicleState* v = find_mut(net_id);
        if (!v) return false;
        if (epoch < v->ownership_epoch) {
            ++stats_.stale_epochs_dropped;
            return false;
        }
        if (!pos.is_finite()) return false;

        v->ownership_epoch = epoch;
        v->pos = pos;
        v->vel = clamp_magnitude(vel, kMaxSpeedMps);
        v->heading = wrap_degrees_360(heading);
        v->pitch = clampf(pitch, -180.0f, 180.0f);
        v->roll = clampf(roll, -180.0f, 180.0f);

        v->controls.steer_angle = clampf(controls.steer_angle, -1.0f, 1.0f);
        v->controls.throttle = clampf(controls.throttle, 0.0f, 1.0f);
        v->controls.brake = clampf(controls.brake, 0.0f, 1.0f);
        v->controls.rpm = clampf(controls.rpm, 0.0f, 1.0f);
        v->controls.gear = controls.gear <= 8 ? controls.gear : 8;
        v->controls.flags = controls.flags;
        v->last_update_ms = now_ms;
        return true;
    }

    // Monotonically merges damage so concurrent impacts never heal a burst tyre
    // or double-trigger an explosion event.
    bool merge_damage(uint32_t net_id, const VehicleDamage& incoming, uint64_t now_ms, bool* out_newly_exploded = nullptr) {
        if (out_newly_exploded) *out_newly_exploded = false;
        SharedVehicleState* v = find_mut(net_id);
        if (!v) return false;

        bool changed = false;
        const float eng = clampf(incoming.engine_health, 0.0f, 1000.0f);
        const float body = clampf(incoming.body_health, 0.0f, 1000.0f);
        const float tank = clampf(incoming.petrol_tank_hp, 0.0f, 1000.0f);

        if (eng < v->damage.engine_health) { v->damage.engine_health = eng; changed = true; }
        if (body < v->damage.body_health) { v->damage.body_health = body; changed = true; }
        if (tank < v->damage.petrol_tank_hp) { v->damage.petrol_tank_hp = tank; changed = true; }

        if ((v->damage.doors_broken_mask | incoming.doors_broken_mask) != v->damage.doors_broken_mask) {
            v->damage.doors_broken_mask |= incoming.doors_broken_mask;
            changed = true;
        }
        if ((v->damage.tyres_burst_mask | incoming.tyres_burst_mask) != v->damage.tyres_burst_mask) {
            v->damage.tyres_burst_mask |= incoming.tyres_burst_mask;
            changed = true;
        }
        if ((v->damage.windows_broken_mask | incoming.windows_broken_mask) != v->damage.windows_broken_mask) {
            v->damage.windows_broken_mask |= incoming.windows_broken_mask;
            changed = true;
        }
        v->damage.doors_open_mask = incoming.doors_open_mask;

        if (incoming.exploded != 0) {
            if (v->damage.exploded == 0) {
                v->damage.exploded = 1;
                v->controls.flags |= kVehFlagExploded;
                v->damage.engine_health = 0.0f;
                v->damage.body_health = 0.0f;
                if (out_newly_exploded) *out_newly_exploded = true;
                changed = true;
            } else {
                ++stats_.explosion_deduped;
            }
        }

        if (changed) {
            ++stats_.damage_events;
            v->last_update_ms = now_ms;
        }
        return changed;
    }

    // Repairs a vehicle (e.g. Pay 'n' Spray / garage) and resets damage cleanly.
    bool repair_vehicle(uint32_t net_id, uint64_t now_ms) {
        SharedVehicleState* v = find_mut(net_id);
        if (!v) return false;
        v->damage = VehicleDamage{};
        v->controls.flags &= static_cast<uint16_t>(~kVehFlagExploded);
        v->last_update_ms = now_ms;
        return true;
    }

    void set_locked(uint32_t net_id, bool locked) {
        SharedVehicleState* v = find_mut(net_id);
        if (!v) return;
        if (locked) v->controls.flags |= kVehFlagLocked;
        else v->controls.flags &= static_cast<uint16_t>(~kVehFlagLocked);
    }

    // Smoothly blends visual wheel steering & body attitude between snapshots.
    static VehicleControls blend_controls(const VehicleControls& a, const VehicleControls& b, float t) {
        const float u = clampf(t, 0.0f, 1.0f);
        VehicleControls out{};
        out.steer_angle = a.steer_angle + (b.steer_angle - a.steer_angle) * u;
        out.throttle = a.throttle + (b.throttle - a.throttle) * u;
        out.brake = a.brake + (b.brake - a.brake) * u;
        out.rpm = a.rpm + (b.rpm - a.rpm) * u;
        out.gear = u >= 0.5f ? b.gear : a.gear;
        out.flags = b.flags;
        return out;
    }

    // Prunes unoccupied vehicles that haven't received updates recently.
    size_t prune_stale(uint64_t now_ms) {
        size_t pruned = 0;
        for (auto& v : vehicles_) {
            if (v.active && is_empty(v) && now_ms > v.last_update_ms &&
                (now_ms - v.last_update_ms) >= kStaleVehicleTimeoutMs) {
                v = SharedVehicleState{};
                ++pruned;
            }
        }
        return pruned;
    }

    const SharedVehicleState* get(uint32_t net_id) const {
        for (const auto& v : vehicles_) {
            if (v.active && v.net_id == net_id) return &v;
        }
        return nullptr;
    }

    VehicleSyncStats stats() const {
        VehicleSyncStats s = stats_;
        uint32_t active_count = 0;
        for (const auto& v : vehicles_) {
            if (v.active) ++active_count;
        }
        s.active_vehicles = active_count;
        return s;
    }

private:
    SharedVehicleState* find_mut(uint32_t net_id) {
        for (auto& v : vehicles_) {
            if (v.active && v.net_id == net_id) return &v;
        }
        return nullptr;
    }

    static bool is_empty(const SharedVehicleState& v) {
        for (size_t i = 0; i < kMaxVehicleSeats; ++i) {
            if (v.seats[i] != 255) return false;
        }
        return true;
    }

    std::array<SharedVehicleState, kMaxTrackedVehicles> vehicles_{};
    uint32_t next_net_id_ = 1;
    VehicleSyncStats stats_{};
};

} // namespace lml::coop
