// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Co-op binary wire protocol, math helpers, and CRC-32
//
// Shared header used by lml_coop_sync.asi (MinGW x86-64) and native unit tests.
// Every struct is explicitly packed and static_asserted so the wire format never
// drifts between compilers or platforms.

#pragma once

#include <cmath>
#include <cstdint>
#include <cstring>

namespace lml::coop {

// Protocol constants
static constexpr uint32_t kSyncMagic          = 0x4C4D4C32u; // "LML2"
static constexpr uint16_t kSyncVersion        = 2u;
static constexpr uint16_t kLauncherRecvPort   = 49777u;      // ASI -> Launcher
static constexpr uint16_t kPluginRecvPort     = 49778u;      // Launcher -> ASI

// State flags packed into SyncPacket::flags
static constexpr uint16_t kFlagSwapLocked     = 1u << 0;
static constexpr uint16_t kFlagInVehicle      = 1u << 1;
static constexpr uint16_t kFlagActivePlay     = 1u << 2;
static constexpr uint16_t kFlagSprinting      = 1u << 3;
static constexpr uint16_t kFlagCrouching      = 1u << 4;
static constexpr uint16_t kFlagAiming         = 1u << 5;
static constexpr uint16_t kFlagShooting       = 1u << 6;
static constexpr uint16_t kFlagRagdoll        = 1u << 7;
static constexpr uint16_t kFlagDead           = 1u << 8;
static constexpr uint16_t kFlagWantedActive   = 1u << 9;
static constexpr uint16_t kFlagWantedCleared  = 1u << 10;
static constexpr uint16_t kFlagIsHost         = 1u << 11;

// Wanted-level cause flags
static constexpr uint8_t kWantedCauseNone     = 0u;
static constexpr uint8_t kWantedCauseCrime    = 1u << 0;
static constexpr uint8_t kWantedCauseCopHit   = 1u << 1;
static constexpr uint8_t kWantedCauseRobbery  = 1u << 2;
static constexpr uint8_t kWantedCauseEscape   = 1u << 3;
static constexpr uint8_t kWantedCauseCleared  = 1u << 4;

// Network timing parameters
static constexpr uint64_t kSendIntervalMovingMs = 50u;   // 20 Hz while moving
static constexpr uint64_t kSendIntervalIdleMs   = 100u;  // 10 Hz when velocity near zero
static constexpr uint64_t kKeepaliveMs          = 1000u; // 1 Hz heartbeat when static
static constexpr uint64_t kBlendTickMs          = 8u;    // ~125 Hz local smoothing

// Delta-gating thresholds
static constexpr float kPosDeltaMinM     = 0.01f;  // 1 cm
static constexpr float kVelDeltaMinMps   = 0.08f;  // 8 cm/s
static constexpr float kYawDeltaMinDeg   = 0.5f;   // 0.5 deg
static constexpr float kPitchDeltaMinDeg = 0.75f;  // 0.75 deg
static constexpr float kMaxSpeedMps      = 120.0f; // clamp impossible velocities (~432 km/h)
static constexpr float kMaxAccelMps2     = 45.0f;  // clamp acceleration spikes
static constexpr float kMaxExtrapolateS  = 0.25f;  // 250 ms dead-reckoning ceiling
static constexpr float kTeleportDistM    = 18.0f;  // snap instead of sliding past 18 m

struct Vec3 {
    float x = 0.0f;
    float y = 0.0f;
    float z = 0.0f;

    Vec3 operator+(const Vec3& o) const { return {x + o.x, y + o.y, z + o.z}; }
    Vec3 operator-(const Vec3& o) const { return {x - o.x, y - o.y, z - o.z}; }
    Vec3 operator*(float s) const { return {x * s, y * s, z * s}; }

    Vec3& operator+=(const Vec3& o) {
        x += o.x;
        y += o.y;
        z += o.z;
        return *this;
    }

    float length_sq() const { return x * x + y * y + z * z; }
    float length() const { return std::sqrt(length_sq()); }

    bool is_finite() const {
        return std::isfinite(x) && std::isfinite(y) && std::isfinite(z);
    }
};

inline Vec3 clamp_magnitude(const Vec3& v, float max_len) {
    if (!v.is_finite()) return {};
    const float len_sq = v.length_sq();
    if (len_sq <= max_len * max_len || len_sq < 1e-8f) return v;
    const float scale = max_len / std::sqrt(len_sq);
    return v * scale;
}

inline float wrap_degrees_180(float deg) {
    if (!std::isfinite(deg)) return 0.0f;
    float d = std::fmod(deg + 180.0f, 360.0f);
    if (d < 0.0f) d += 360.0f;
    return d - 180.0f;
}

inline float wrap_degrees_360(float deg) {
    if (!std::isfinite(deg)) return 0.0f;
    float d = std::fmod(deg, 360.0f);
    if (d < 0.0f) d += 360.0f;
    return d;
}

inline float shortest_angle_delta(float from_deg, float to_deg) {
    return wrap_degrees_180(to_deg - from_deg);
}

inline float lerp_angle_deg(float from_deg, float to_deg, float t) {
    return wrap_degrees_360(from_deg + shortest_angle_delta(from_deg, to_deg) * t);
}

inline float clampf(float v, float lo, float hi) {
    if (!std::isfinite(v)) return lo;
    return v < lo ? lo : (v > hi ? hi : v);
}

// Quantized int16 packing helpers for compact bandwidth-efficient wire fields.
inline int16_t pack_angle_deg_i16(float deg) {
    const float w = wrap_degrees_180(deg);
    return static_cast<int16_t>(clampf(w * (32767.0f / 180.0f), -32767.0f, 32767.0f));
}

inline float unpack_angle_deg_i16(int16_t raw) {
    return static_cast<float>(raw) * (180.0f / 32767.0f);
}

inline int16_t pack_vel_i16(float mps) {
    const float c = clampf(mps, -kMaxSpeedMps, kMaxSpeedMps);
    return static_cast<int16_t>(c * 256.0f); // 1/256 m/s resolution (~3.9 mm/s)
}

inline float unpack_vel_i16(int16_t raw) {
    return static_cast<float>(raw) * (1.0f / 256.0f);
}

inline int8_t pack_accel_i8(float mps2) {
    const float c = clampf(mps2, -kMaxAccelMps2, kMaxAccelMps2);
    return static_cast<int8_t>(c * 2.0f); // 0.5 m/s^2 resolution
}

inline float unpack_accel_i8(int8_t raw) {
    return static_cast<float>(raw) * 0.5f;
}

// 64-byte packed wire packet carrying full kinematics, vehicle state, and shared wanted state.
#pragma pack(push, 1)
struct SyncPacket {
    uint32_t magic;            // [0..4]   kSyncMagic
    uint16_t version;          // [4..6]   kSyncVersion
    uint16_t flags;            // [6..8]   kFlag* bitmask
    uint32_t seq;              // [8..12]  monotonic sender sequence
    uint32_t client_time_ms;   // [12..16] sender steady clock (ms)
    uint32_t protagonist;      // [16..20] 0 = Jason, 1 = Lucia
    float px;                  // [20..24] world X (m)
    float py;                  // [24..28] world Y (m)
    float pz;                  // [28..32] world Z (m)
    int16_t vx_q;              // [32..34] quantized velocity X (1/256 m/s)
    int16_t vy_q;              // [34..36] quantized velocity Y (1/256 m/s)
    int16_t vz_q;              // [36..38] quantized velocity Z (1/256 m/s)
    int8_t ax_q;               // [38..39] quantized accel X (0.5 m/s^2)
    int8_t ay_q;               // [39..40] quantized accel Y (0.5 m/s^2)
    int8_t az_q;               // [40..41] quantized accel Z (0.5 m/s^2)
    uint8_t wanted_level;      // [41..42] 0..5 stars (shared between both players)
    uint8_t wanted_cause;      // [42..43] kWantedCause* flags
    uint8_t vehicle_seat;      // [43..44] 0 = driver, 1+ = passenger, 255 = on foot
    int16_t heading_q;         // [44..46] yaw (-180..180 deg)
    int16_t pitch_q;           // [46..48] pitch (-180..180 deg)
    int16_t roll_q;            // [48..50] roll (-180..180 deg)
    int16_t yaw_rate_q;        // [50..52] angular velocity deg/s (scaled x64)
    uint32_t vehicle_model;    // [52..56] model hash (0 if on foot)
    uint32_t wanted_event_id;  // [56..60] monotonic wanted event id for conflict-free sync
    uint32_t crc32;            // [60..64] IEEE 802.3 CRC-32 of bytes [0..60)
};
#pragma pack(pop)

static_assert(sizeof(SyncPacket) == 64, "SyncPacket must be exactly 64 bytes");

// Decoded floating-point snapshot used internally by interpolator & gameplay bridges.
struct Snapshot {
    uint32_t seq = 0;
    uint32_t client_time_ms = 0;
    uint64_t recv_time_ms = 0;
    uint32_t protagonist = 0;
    Vec3 pos{};
    Vec3 vel{};
    Vec3 accel{};
    float heading = 0.0f;
    float pitch = 0.0f;
    float roll = 0.0f;
    float yaw_rate = 0.0f;
    uint32_t vehicle_model = 0;
    uint8_t vehicle_seat = 255;
    uint8_t wanted_level = 0;
    uint8_t wanted_cause = 0;
    uint32_t wanted_event_id = 0;
    uint16_t flags = 0;
};

// IEEE 802.3 CRC-32 (branchless table-free compact helper for 60-byte headers).
inline uint32_t compute_crc32(const void* data, size_t len) {
    const auto* bytes = static_cast<const uint8_t*>(data);
    uint32_t crc = 0xFFFFFFFFu;
    for (size_t i = 0; i < len; ++i) {
        crc ^= static_cast<uint32_t>(bytes[i]);
        for (int b = 0; b < 8; ++b) {
            const uint32_t mask = -(crc & 1u);
            crc = (crc >> 1) ^ (0xEDB88320u & mask);
        }
    }
    return ~crc;
}

inline void finalize_packet(SyncPacket& pkt) {
    pkt.magic = kSyncMagic;
    pkt.version = kSyncVersion;
    pkt.crc32 = compute_crc32(&pkt, sizeof(SyncPacket) - sizeof(uint32_t));
}

inline bool validate_packet(const SyncPacket& pkt) {
    if (pkt.magic != kSyncMagic || pkt.version != kSyncVersion) return false;
    if (pkt.wanted_level > 5) return false;
    if (!std::isfinite(pkt.px) || !std::isfinite(pkt.py) || !std::isfinite(pkt.pz)) return false;
    const uint32_t expected = compute_crc32(&pkt, sizeof(SyncPacket) - sizeof(uint32_t));
    return pkt.crc32 == expected;
}

inline Snapshot decode_packet(const SyncPacket& pkt, uint64_t recv_time_ms) {
    Snapshot s{};
    s.seq = pkt.seq;
    s.client_time_ms = pkt.client_time_ms;
    s.recv_time_ms = recv_time_ms;
    s.protagonist = pkt.protagonist;
    s.pos = {pkt.px, pkt.py, pkt.pz};
    s.vel = clamp_magnitude({unpack_vel_i16(pkt.vx_q), unpack_vel_i16(pkt.vy_q), unpack_vel_i16(pkt.vz_q)}, kMaxSpeedMps);
    s.accel = clamp_magnitude({unpack_accel_i8(pkt.ax_q), unpack_accel_i8(pkt.ay_q), unpack_accel_i8(pkt.az_q)}, kMaxAccelMps2);
    s.heading = wrap_degrees_360(unpack_angle_deg_i16(pkt.heading_q));
    s.pitch = unpack_angle_deg_i16(pkt.pitch_q);
    s.roll = unpack_angle_deg_i16(pkt.roll_q);
    s.yaw_rate = static_cast<float>(pkt.yaw_rate_q) * (1.0f / 64.0f);
    s.vehicle_model = pkt.vehicle_model;
    s.vehicle_seat = pkt.vehicle_seat;
    s.wanted_level = pkt.wanted_level;
    s.wanted_cause = pkt.wanted_cause;
    s.wanted_event_id = pkt.wanted_event_id;
    s.flags = pkt.flags;
    return s;
}

inline bool is_delta_significant(const Snapshot& cur, const Snapshot& prev, uint64_t now_ms, uint64_t last_send_ms) {
    if (last_send_ms == 0) return true;
    const uint64_t elapsed = now_ms >= last_send_ms ? (now_ms - last_send_ms) : 0;
    if (elapsed >= kKeepaliveMs) return true;

    // Immediate send on state transitions, vehicle changes, or wanted changes.
    if (cur.flags != prev.flags ||
        cur.protagonist != prev.protagonist ||
        cur.vehicle_model != prev.vehicle_model ||
        cur.vehicle_seat != prev.vehicle_seat ||
        cur.wanted_level != prev.wanted_level ||
        cur.wanted_event_id != prev.wanted_event_id) {
        return true;
    }

    const bool moving = cur.vel.length_sq() > 0.04f || prev.vel.length_sq() > 0.04f;
    const uint64_t min_interval = moving ? kSendIntervalMovingMs : kSendIntervalIdleMs;
    if (elapsed < min_interval) return false;

    if ((cur.pos - prev.pos).length_sq() > (kPosDeltaMinM * kPosDeltaMinM)) return true;
    if ((cur.vel - prev.vel).length_sq() > (kVelDeltaMinMps * kVelDeltaMinMps)) return true;
    if (std::fabs(shortest_angle_delta(prev.heading, cur.heading)) > kYawDeltaMinDeg) return true;
    if (std::fabs(shortest_angle_delta(prev.pitch, cur.pitch)) > kPitchDeltaMinDeg) return true;
    if (std::fabs(shortest_angle_delta(prev.roll, cur.roll)) > kPitchDeltaMinDeg) return true;
    return false;
}

} // namespace lml::coop
