// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — Native C++ 2-player co-op sync plugin (lml_coop_sync.asi)
//
// Zero-disk-I/O loopback UDP bridge to Leonida Mod Loader's E2E-encrypted
// (X25519 + AES-256-GCM) transport.
//
// Architecture:
//  - 64-byte packed binary wire format with IEEE 802.3 CRC-32 (coop_protocol.hpp)
//  - Adaptive RFC 3550 jitter buffer + Cubic Hermite spline interpolation +
//    quadratic dead reckoning + exponential error decay (coop_interpolator.hpp)
//  - Shared Wanted-Level Coordinator: if either player gets wanted, both get
//    wanted immediately, with hysteresis & host-authoritative evasion decay (coop_wanted.hpp)
//  - ~125 Hz local smoothing loop paired with 20 Hz delta-gated network sends
//  - Simple token-bucket rate limiter so burst updates never flood the socket

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>

#include "coop_ai_escort_catalog.hpp"
#include "coop_animation_sync.hpp"
#include "coop_chapter_rules.hpp"
#include "coop_combat_sync.hpp"
#include "coop_contact_guard.hpp"
#include "coop_diagnostics.hpp"
#include "coop_economy_inventory.hpp"
#include "coop_input_filter.hpp"
#include "coop_interest_manager.hpp"
#include "coop_interpolator.hpp"
#include "coop_mission_guard.hpp"
#include "coop_npc_ai_sync.hpp"
#include "coop_protocol.hpp"
#include "coop_reconciler.hpp"
#include "coop_reliable_events.hpp"
#include "coop_robbery_sync.hpp"
#include "coop_save_sync.hpp"
#include "coop_script_bridge.hpp"
#include "coop_session_health.hpp"
#include "coop_splitscreen.hpp"
#include "coop_vehicle_sync.hpp"
#include "coop_voice_jitter.hpp"
#include "coop_wanted.hpp"
#include "coop_world_events.hpp"

#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>

using namespace lml::coop;

// Lightweight token-bucket rate limiter (caps sends at 25 packets/sec burst 4).
class TokenBucket {
public:
    TokenBucket(float rate_per_sec, float burst)
        : rate_(rate_per_sec), burst_(burst), tokens_(burst) {}

    bool take(uint64_t now_ms) {
        if (last_ms_ == 0) {
            last_ms_ = now_ms;
        } else if (now_ms > last_ms_) {
            const float dt = static_cast<float>(now_ms - last_ms_) * 0.001f;
            tokens_ = std::min(burst_, tokens_ + dt * rate_);
            last_ms_ = now_ms;
        }
        if (tokens_ >= 1.0f) {
            tokens_ -= 1.0f;
            return true;
        }
        return false;
    }

    void reset() {
        tokens_ = burst_;
        last_ms_ = 0;
    }

private:
    float rate_;
    float burst_;
    float tokens_;
    uint64_t last_ms_ = 0;
};

static std::atomic<bool> g_running{false};
static HANDLE g_thread = nullptr;
static CRITICAL_SECTION g_lock;
static bool g_lock_init = false;

static Snapshot g_local{};
static Snapshot g_last_sent{};
static uint64_t g_last_local_vel_ms = 0;
static Vec3 g_prev_local_vel{};
static float g_prev_local_heading = 0.0f;
static uint64_t g_last_send_ms = 0;
static uint32_t g_seq = 0;
static uint32_t g_packets_sent = 0;
static uint32_t g_packets_received = 0;
static uint32_t g_packets_dropped_crc = 0;
static bool g_has_sent_once = false;
static bool g_force_send_wanted = false;

static SnapshotInterpolator g_interp;
static SharedWantedCoordinator g_wanted;
static PartnerContactGuard g_contact_guard;
static MissionGuard g_mission_guard;
static ChapterRulesEngine g_chapter_rules;
static VehicleSyncManager g_vehicle_sync;
static CombatSyncManager g_combat_sync;
static WorldEventsManager g_world_events;
static SessionHealthMonitor g_health_monitor;
static SceneCatalog g_scene_catalog;
static EconomyInventorySync g_economy;
static RobberySyncManager g_robbery_sync;
static ActorSyncPool g_actor_pool;
static AnimationSyncBlender g_anim_blender;
static VoiceDSPProcessor g_voice_dsp;
static VoiceJitterBuffer g_voice_jitter;
static SplitScreenCoordinator g_splitscreen;
static InterestManager g_interest;
static ReliableEventChannel g_reliable;
static MultiplayerSaveManifest g_save_manifest;
static PredictionReconciler g_reconciler;
static CoopInputFilter g_input_filter;
static CoopDiagnosticsAggregator g_diagnostics;
static BlendedState g_smoothed{};
static TokenBucket g_rate_limiter(25.0f, 4.0f);

static SyncPacket encode_local_packet(const Snapshot& s, uint32_t seq, uint64_t now_ms) {
    SyncPacket pkt{};
    pkt.seq = seq;
    pkt.client_time_ms = static_cast<uint32_t>(now_ms & 0xFFFFFFFFu);
    pkt.protagonist = s.protagonist;
    pkt.px = s.pos.x;
    pkt.py = s.pos.y;
    pkt.pz = s.pos.z;
    pkt.vx_q = pack_vel_i16(s.vel.x);
    pkt.vy_q = pack_vel_i16(s.vel.y);
    pkt.vz_q = pack_vel_i16(s.vel.z);
    pkt.ax_q = pack_accel_i8(s.accel.x);
    pkt.ay_q = pack_accel_i8(s.accel.y);
    pkt.az_q = pack_accel_i8(s.accel.z);
    pkt.wanted_level = g_wanted.shared_level();
    pkt.wanted_cause = g_wanted.local_cause();
    pkt.vehicle_seat = s.vehicle_seat;
    pkt.heading_q = pack_angle_deg_i16(s.heading);
    pkt.pitch_q = pack_angle_deg_i16(s.pitch);
    pkt.roll_q = pack_angle_deg_i16(s.roll);
    pkt.yaw_rate_q = static_cast<int16_t>(clampf(s.yaw_rate * 64.0f, -32767.0f, 32767.0f));
    pkt.vehicle_model = s.vehicle_model;
    pkt.wanted_event_id = g_wanted.event_id();
    pkt.flags = s.flags;
    if (g_wanted.shared_level() > 0) pkt.flags |= kFlagWantedActive;
    if (g_wanted.local_cause() & kWantedCauseCleared) pkt.flags |= kFlagWantedCleared;
    finalize_packet(pkt);
    return pkt;
}

// Exported C ABI for ViceHook / native script bridges.
extern "C" {

__declspec(dllexport) void LMLCoop_SetRole(uint8_t is_host, uint8_t swap_locked, uint8_t active_play) {
    if (!g_lock_init) return;
    EnterCriticalSection(&g_lock);
    g_wanted.set_is_host(is_host != 0);
    g_contact_guard.configure(swap_locked != 0, g_local.protagonist);
    g_local.flags &= static_cast<uint16_t>(~(kFlagIsHost | kFlagSwapLocked | kFlagActivePlay));
    if (is_host) g_local.flags |= kFlagIsHost;
    if (swap_locked) g_local.flags |= kFlagSwapLocked;
    if (active_play) g_local.flags |= kFlagActivePlay;
    LeaveCriticalSection(&g_lock);
}

__declspec(dllexport) void LMLCoop_SetPartnerContactHash(uint32_t contact_hash) {
    if (!g_lock_init) return;
    EnterCriticalSection(&g_lock);
    g_contact_guard.add_partner_contact_hash(contact_hash);
    LeaveCriticalSection(&g_lock);
}

// Returns 1 if the call/text targets the OTHER protagonist (blocked in MP); 0 for all other contacts.
__declspec(dllexport) int LMLCoop_ShouldBlockContact(uint32_t contact_hash, uint8_t action, uint8_t* out_notify) {
    if (!g_lock_init) return 0;
    const uint64_t now = GetTickCount64();
    bool notify = false;
    EnterCriticalSection(&g_lock);
    const bool blocked = g_contact_guard.should_block_hash(contact_hash, static_cast<ContactAction>(action), now, &notify);
    LeaveCriticalSection(&g_lock);
    if (out_notify) *out_notify = notify ? 1 : 0;
    return blocked ? 1 : 0;
}

__declspec(dllexport) int LMLCoop_ShouldBlockContactName(const char* contact_name, uint8_t action, uint8_t* out_notify) {
    if (!g_lock_init) return 0;
    const uint64_t now = GetTickCount64();
    bool notify = false;
    EnterCriticalSection(&g_lock);
    const bool blocked = g_contact_guard.should_block_name(contact_name, static_cast<ContactAction>(action), now, &notify);
    LeaveCriticalSection(&g_lock);
    if (out_notify) *out_notify = notify ? 1 : 0;
    return blocked ? 1 : 0;
}

__declspec(dllexport) int LMLCoop_GetContactGuardStats(ContactGuardStats* out) {
    if (!out || !g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    *out = g_contact_guard.stats();
    LeaveCriticalSection(&g_lock);
    return 1;
}

__declspec(dllexport) int LMLCoop_ShouldBlockPartnerThread(uint32_t sender_hash, uint32_t recipient_hash, uint8_t action, uint8_t* out_notify) {
    if (!g_lock_init) return 0;
    const uint64_t now = GetTickCount64();
    bool notify = false;
    EnterCriticalSection(&g_lock);
    const bool blocked = g_contact_guard.should_block_partner_thread(
        sender_hash, recipient_hash, static_cast<ContactAction>(action), now, &notify
    );
    LeaveCriticalSection(&g_lock);
    if (out_notify) *out_notify = notify ? 1 : 0;
    return blocked ? 1 : 0;
}

__declspec(dllexport) void LMLCoop_SetCutsceneActive(uint8_t active) {
    if (!g_lock_init) return;
    const uint64_t now = GetTickCount64();
    EnterCriticalSection(&g_lock);
    g_mission_guard.set_cutscene_active(active != 0, now);
    LeaveCriticalSection(&g_lock);
}

__declspec(dllexport) void LMLCoop_BeginForcedSoloMission(uint32_t mission_hash, uint8_t forced_protagonist) {
    if (!g_lock_init) return;
    const uint64_t now = GetTickCount64();
    EnterCriticalSection(&g_lock);
    g_mission_guard.begin_forced_solo(mission_hash, forced_protagonist, now);
    g_wanted.set_solo_mission_isolation(true);
    LeaveCriticalSection(&g_lock);
}

__declspec(dllexport) void LMLCoop_EndForcedSoloMission(void) {
    if (!g_lock_init) return;
    const uint64_t now = GetTickCount64();
    EnterCriticalSection(&g_lock);
    g_mission_guard.end_forced_solo(now);
    g_wanted.set_solo_mission_isolation(false);
    LeaveCriticalSection(&g_lock);
}

__declspec(dllexport) void LMLCoop_EnterFreeRoamMode(void) {
    if (!g_lock_init) return;
    EnterCriticalSection(&g_lock);
    g_mission_guard.enter_free_roam_sandbox();
    g_chapter_rules.set_chapter(StoryChapter::FreeRoam, g_local.protagonist);
    g_wanted.set_solo_mission_isolation(false);
    LeaveCriticalSection(&g_lock);
}

__declspec(dllexport) void LMLCoop_SetMissionZone(float x, float y, float z, float core_radius, float warn_radius) {
    if (!g_lock_init) return;
    EnterCriticalSection(&g_lock);
    g_mission_guard.set_mission_zone(x, y, z, core_radius, warn_radius);
    LeaveCriticalSection(&g_lock);
}

__declspec(dllexport) int LMLCoop_EvaluateFreeRoamZone(float px, float py, float pz) {
    if (!g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    const auto prox = g_mission_guard.evaluate_freeroam_position(px, py, pz);
    LeaveCriticalSection(&g_lock);
    return static_cast<int>(prox);
}

__declspec(dllexport) void LMLCoop_SetChapter(uint8_t chapter, uint32_t local_protagonist) {
    if (!g_lock_init) return;
    EnterCriticalSection(&g_lock);
    g_chapter_rules.set_chapter(static_cast<StoryChapter>(chapter), local_protagonist);
    LeaveCriticalSection(&g_lock);
}

__declspec(dllexport) void LMLCoop_BeginScriptedSequence(uint8_t shooter_protagonist, uint8_t escort_protagonist) {
    if (!g_lock_init) return;
    const uint64_t now = GetTickCount64();
    EnterCriticalSection(&g_lock);
    g_chapter_rules.begin_scripted_sequence(shooter_protagonist, escort_protagonist, now, true);
    LeaveCriticalSection(&g_lock);
}

__declspec(dllexport) int LMLCoop_GetSpectateState(SpectateState* out, float dt_sec) {
    if (!out || !g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    g_chapter_rules.tick(GetTickCount64(), dt_sec);
    *out = g_chapter_rules.spectate_state();
    LeaveCriticalSection(&g_lock);
    return 1;
}

__declspec(dllexport) void LMLCoop_EndScriptedSequence(void) {
    if (!g_lock_init) return;
    EnterCriticalSection(&g_lock);
    g_chapter_rules.end_scripted_sequence();
    LeaveCriticalSection(&g_lock);
}

__declspec(dllexport) int LMLCoop_GetChapterModifiers(ProtagonistModifiers* out) {
    if (!out || !g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    g_chapter_rules.tick(GetTickCount64());
    *out = g_chapter_rules.current_modifiers();
    LeaveCriticalSection(&g_lock);
    return 1;
}

__declspec(dllexport) float LMLCoop_TickInjurySprintDrain(uint8_t is_sprinting, float dt_sec) {
    if (!g_lock_init) return 0.0f;
    EnterCriticalSection(&g_lock);
    const float drain = g_chapter_rules.tick_sprint_injury_drain(is_sprinting != 0, dt_sec);
    LeaveCriticalSection(&g_lock);
    return drain;
}

// Vehicle sync ABI
__declspec(dllexport) uint32_t LMLCoop_RegisterVehicle(uint32_t model_hash, float px, float py, float pz, uint8_t owner) {
    if (!g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    const uint32_t id = g_vehicle_sync.register_vehicle(model_hash, {px, py, pz}, owner, GetTickCount64());
    LeaveCriticalSection(&g_lock);
    return id;
}

__declspec(dllexport) int LMLCoop_RequestVehicleSeat(uint32_t net_id, uint8_t protagonist, uint8_t seat) {
    if (!g_lock_init) return static_cast<int>(SeatResult::VehicleMissing);
    EnterCriticalSection(&g_lock);
    const auto r = g_vehicle_sync.request_seat(net_id, protagonist, seat, GetTickCount64());
    LeaveCriticalSection(&g_lock);
    return static_cast<int>(r);
}

__declspec(dllexport) void LMLCoop_LeaveVehicle(uint32_t net_id, uint8_t protagonist) {
    if (!g_lock_init) return;
    EnterCriticalSection(&g_lock);
    g_vehicle_sync.leave_vehicle(net_id, protagonist, GetTickCount64());
    LeaveCriticalSection(&g_lock);
}

__declspec(dllexport) int LMLCoop_GetVehicleStats(VehicleSyncStats* out) {
    if (!out || !g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    *out = g_vehicle_sync.stats();
    LeaveCriticalSection(&g_lock);
    return 1;
}

// Combat & revive ABI
__declspec(dllexport) void LMLCoop_SetFriendlyFire(uint8_t policy) {
    if (!g_lock_init) return;
    EnterCriticalSection(&g_lock);
    g_combat_sync.set_friendly_fire(static_cast<FriendlyFirePolicy>(policy <= 2 ? policy : 0));
    LeaveCriticalSection(&g_lock);
}

__declspec(dllexport) int LMLCoop_GetCombatStats(CombatSyncStats* out) {
    if (!out || !g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    *out = g_combat_sync.stats();
    LeaveCriticalSection(&g_lock);
    return 1;
}

// World clock, weather & map ping ABI
__declspec(dllexport) void LMLCoop_SetHostClock(uint8_t hour, uint8_t minute, uint8_t second, float time_scale) {
    if (!g_lock_init) return;
    EnterCriticalSection(&g_lock);
    g_world_events.set_host_clock(hour, minute, second, time_scale);
    LeaveCriticalSection(&g_lock);
}

__declspec(dllexport) uint32_t LMLCoop_PlaceMapPing(uint8_t protagonist, uint8_t kind, float px, float py, float pz) {
    if (!g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    const uint32_t id = g_world_events.place_ping(protagonist, kind, {px, py, pz}, GetTickCount64());
    LeaveCriticalSection(&g_lock);
    return id;
}

// Session health & diagnostics ABI
__declspec(dllexport) int LMLCoop_GetSessionHealth(SessionHealthSnapshot* out) {
    if (!out || !g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    CoopTelemetry tel{};
    g_interp.fill_telemetry(tel);
    *out = g_health_monitor.snapshot(tel.packet_loss_pct);
    LeaveCriticalSection(&g_lock);
    return 1;
}

// Scene catalog ABI
__declspec(dllexport) int LMLCoop_ApplySceneTemplate(uint8_t scene_kind) {
    if (!g_lock_init) return 0;
    const uint64_t now = GetTickCount64();
    EnterCriticalSection(&g_lock);
    const auto profile = SceneCatalog::template_for(static_cast<SceneKind>(scene_kind));
    SceneCatalog::apply_profile(profile, g_local.protagonist, g_mission_guard, g_chapter_rules, g_wanted, now);
    LeaveCriticalSection(&g_lock);
    return 1;
}

// Economy ABI
__declspec(dllexport) int LMLCoop_CreditSharedPayout(uint32_t tx_id, int32_t total_amount, CashSplit* out_split) {
    if (!g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    const bool ok = g_economy.credit_shared_payout(tx_id, total_amount, out_split);
    LeaveCriticalSection(&g_lock);
    return ok ? 1 : 0;
}

__declspec(dllexport) int32_t LMLCoop_GetCash(uint8_t protagonist) {
    if (!g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    const int32_t c = g_economy.cash(protagonist);
    LeaveCriticalSection(&g_lock);
    return c;
}

// Store robbery ABI
__declspec(dllexport) int LMLCoop_RegisterStore(uint32_t store_hash, float x, float y, float z, float radius_m, int32_t max_payout, uint8_t escape_stars) {
    if (!g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    const bool ok = g_robbery_sync.register_store(store_hash, {x, y, z}, radius_m, max_payout, escape_stars);
    LeaveCriticalSection(&g_lock);
    return ok ? 1 : 0;
}

__declspec(dllexport) int LMLCoop_BeginRobbery(uint32_t store_hash, uint8_t initiator) {
    if (!g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    const bool ok = g_robbery_sync.begin_robbery(store_hash, initiator, GetTickCount64());
    LeaveCriticalSection(&g_lock);
    return ok ? 1 : 0;
}

__declspec(dllexport) int LMLCoop_CompleteRobbery(uint32_t store_hash, CashSplit* out_split) {
    if (!g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    const bool ok = g_robbery_sync.complete_robbery(store_hash, GetTickCount64(), &g_economy, out_split);
    LeaveCriticalSection(&g_lock);
    return ok ? 1 : 0;
}

// Shared NPC / cop AI ABI
__declspec(dllexport) uint32_t LMLCoop_RegisterActor(uint32_t model_hash, uint8_t kind, float px, float py, float pz, uint8_t owner) {
    if (!g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    const uint32_t id = g_actor_pool.register_actor(model_hash, static_cast<ActorKind>(kind), {px, py, pz}, owner, GetTickCount64());
    LeaveCriticalSection(&g_lock);
    return id;
}

__declspec(dllexport) int LMLCoop_GetActorPoolStats(ActorPoolStats* out) {
    if (!out || !g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    *out = g_actor_pool.stats();
    LeaveCriticalSection(&g_lock);
    return 1;
}

// Animation sync ABI
__declspec(dllexport) int LMLCoop_PushRemoteAnim(const AnimWireState* wire) {
    if (!wire || !g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    const bool ok = g_anim_blender.push_remote(*wire, GetTickCount64());
    LeaveCriticalSection(&g_lock);
    return ok ? 1 : 0;
}

// Voice DSP ABI
__declspec(dllexport) int LMLCoop_VoiceProcessCapture(int16_t* samples, uint32_t count) {
    if (!samples || !g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    const bool active = g_voice_dsp.process_capture(samples, count);
    LeaveCriticalSection(&g_lock);
    return active ? 1 : 0;
}

__declspec(dllexport) int LMLCoop_VoicePushFrame(uint32_t seq, const int16_t* samples, uint32_t count) {
    if (!samples || !g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    const bool ok = g_voice_jitter.push_frame(seq, samples, count);
    LeaveCriticalSection(&g_lock);
    return ok ? 1 : 0;
}

__declspec(dllexport) int LMLCoop_VoicePopFrame(int16_t* out_samples) {
    if (!out_samples || !g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    const bool ok = g_voice_jitter.pop_frame(out_samples);
    LeaveCriticalSection(&g_lock);
    return ok ? 1 : 0;
}

// Reliable event & save manifest ABI
__declspec(dllexport) int LMLCoop_CreateSaveCheckpoint(
    uint8_t mode,
    uint8_t chapter,
    uint16_t completed_missions,
    uint32_t missions_hash,
    SaveCheckpoint* out_cp
) {
    if (!out_cp || !g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    *out_cp = g_save_manifest.create_checkpoint(
        mode, chapter, completed_missions, missions_hash,
        g_economy.cash(0), g_economy.cash(1), GetTickCount64()
    );
    LeaveCriticalSection(&g_lock);
    return 1;
}

// Unified diagnostics ABI
__declspec(dllexport) int LMLCoop_GetAbiDescriptor(CoopAbiDescriptor* out) {
    if (!out) return 0;
    *out = CoopAbiDescriptor{};
    return 1;
}

__declspec(dllexport) int LMLCoop_GetReconcileStats(ReconciliationStats* out) {
    if (!out || !g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    *out = g_reconciler.stats();
    LeaveCriticalSection(&g_lock);
    return 1;
}

__declspec(dllexport) uint32_t LMLCoop_GetBlockedControlsMask(void) {
    if (!g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    const bool swap_locked = (g_local.flags & kFlagSwapLocked) != 0;
    const auto mods = g_chapter_rules.current_modifiers();
    const auto life = g_combat_sync.vitals(static_cast<uint8_t>(g_local.protagonist <= 1u ? g_local.protagonist : 0u)).life_state;
    const uint32_t mask = CoopInputFilter::compute_blocked_mask(
        swap_locked, g_chapter_rules.control_mode(), life, mods.is_injured != 0
    );
    LeaveCriticalSection(&g_lock);
    return mask;
}

__declspec(dllexport) int LMLCoop_GetUnifiedDiagnostics(UnifiedDiagnostics* out) {
    if (!out || !g_lock_init) return 0;
    const uint64_t now = GetTickCount64();
    EnterCriticalSection(&g_lock);
    CoopTelemetry net_tel{};
    net_tel.packets_sent = g_packets_sent;
    net_tel.packets_received = g_packets_received;
    net_tel.packets_dropped_crc = g_packets_dropped_crc;
    net_tel.shared_wanted_level = g_wanted.shared_level();
    g_interp.fill_telemetry(net_tel);
    const auto health = g_health_monitor.snapshot(net_tel.packet_loss_pct);
    const auto bw = g_interest.snapshot(now);
    const auto veh = g_vehicle_sync.stats();
    const auto actors = g_actor_pool.stats();
    const auto combat = g_combat_sync.stats();
    const auto robbery = g_robbery_sync.stats();
    const auto guard = g_contact_guard.stats();
    const auto mission = g_mission_guard.state();
    const auto rel = g_reliable.stats();
    const auto vstat = g_voice_jitter.stats();
    *out = g_diagnostics.capture(
        now, net_tel, health, bw, veh, actors, combat, robbery, guard, mission, rel,
        g_save_manifest.count(), vstat.plc_concealed_frames, false
    );
    LeaveCriticalSection(&g_lock);
    return 1;
}

__declspec(dllexport) int LMLCoop_GetMissionGuardState(MissionGuardState* out) {
    if (!out || !g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    g_mission_guard.tick(GetTickCount64());
    *out = g_mission_guard.state();
    LeaveCriticalSection(&g_lock);
    return 1;
}

__declspec(dllexport) int LMLCoop_StartSplitScreen(
    uint8_t p1_protag, uint8_t p1_device, int8_t p1_ctrl,
    uint8_t p2_protag, uint8_t p2_device, int8_t p2_ctrl,
    uint8_t layout, int connected_controllers
) {
    if (!g_lock_init) return static_cast<int>(SplitValidationResult::MissingDevice);
    EnterCriticalSection(&g_lock);
    const SplitPlayerSlot p1{p1_protag, static_cast<InputDeviceKind>(p1_device), p1_ctrl};
    const SplitPlayerSlot p2{p2_protag, static_cast<InputDeviceKind>(p2_device), p2_ctrl};
    const auto res = g_splitscreen.start(p1, p2, static_cast<SplitLayout>(layout), connected_controllers);
    if (res == SplitValidationResult::Ok) {
        g_local.flags |= kFlagSwapLocked;
        g_contact_guard.configure(true, p1_protag);
    }
    LeaveCriticalSection(&g_lock);
    return static_cast<int>(res);
}

__declspec(dllexport) void LMLCoop_StopSplitScreen(void) {
    if (!g_lock_init) return;
    EnterCriticalSection(&g_lock);
    g_splitscreen.stop();
    g_local.flags &= static_cast<uint16_t>(~kFlagSwapLocked);
    g_contact_guard.configure(false, g_local.protagonist);
    LeaveCriticalSection(&g_lock);
}

__declspec(dllexport) int LMLCoop_GetSplitScreenState(SplitScreenState* out) {
    if (!out || !g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    *out = g_splitscreen.state();
    LeaveCriticalSection(&g_lock);
    return 1;
}

__declspec(dllexport) void LMLCoop_SetLocalState(
    uint32_t protagonist,
    float px, float py, float pz,
    float vx, float vy, float vz,
    float heading,
    float pitch,
    float roll,
    uint32_t vehicle_model,
    uint8_t vehicle_seat,
    uint8_t in_vehicle,
    uint8_t wanted_level,
    uint16_t action_flags
) {
    if (!g_lock_init) return;
    const uint64_t now = GetTickCount64();
    EnterCriticalSection(&g_lock);

    // Derive acceleration & angular velocity smoothly for Hermite / dead-reckoning accuracy.
    const Vec3 vel = clamp_magnitude({vx, vy, vz}, kMaxSpeedMps);
    if (g_last_local_vel_ms > 0 && now > g_last_local_vel_ms) {
        const float dt = clampf(static_cast<float>(now - g_last_local_vel_ms) * 0.001f, 0.004f, 0.25f);
        const Vec3 raw_accel = clamp_magnitude((vel - g_prev_local_vel) * (1.0f / dt), kMaxAccelMps2);
        // Low-pass filter accel so discrete frame jitter doesn't cause wild extrapolation
        g_local.accel = g_local.accel * 0.65f + raw_accel * 0.35f;
        const float raw_yaw_rate = clampf(shortest_angle_delta(g_prev_local_heading, heading) / dt, -500.0f, 500.0f);
        g_local.yaw_rate = g_local.yaw_rate * 0.65f + raw_yaw_rate * 0.35f;
    }
    g_prev_local_vel = vel;
    g_prev_local_heading = heading;
    g_last_local_vel_ms = now;

    g_local.protagonist = protagonist;
    g_local.pos = {px, py, pz};
    g_local.vel = vel;
    g_local.heading = wrap_degrees_360(heading);
    g_local.pitch = pitch;
    g_local.roll = roll;
    g_local.vehicle_model = vehicle_model;
    g_local.vehicle_seat = in_vehicle ? vehicle_seat : 255;

    const uint16_t keep = g_local.flags & (kFlagSwapLocked | kFlagActivePlay | kFlagIsHost);
    uint16_t merged = keep | (action_flags & static_cast<uint16_t>(~(kFlagSwapLocked | kFlagActivePlay | kFlagIsHost)));
    if (in_vehicle) merged |= kFlagInVehicle;
    g_local.flags = merged;

    if (g_wanted.update_local(wanted_level, kWantedCauseCrime, now)) {
        g_force_send_wanted = true;
    }
    LeaveCriticalSection(&g_lock);
}

// Explicit wanted trigger (e.g. store robbery or shooting a cop) for instant partner escalation.
__declspec(dllexport) void LMLCoop_SetLocalWanted(uint8_t stars, uint8_t cause_flags) {
    if (!g_lock_init) return;
    const uint64_t now = GetTickCount64();
    EnterCriticalSection(&g_lock);
    if (g_wanted.update_local(stars, cause_flags, now)) {
        g_force_send_wanted = true;
    }
    LeaveCriticalSection(&g_lock);
}

// Returns 1 if the game hook should apply `*out_stars` via PLAYER::SET_PLAYER_WANTED_LEVEL.
__declspec(dllexport) int LMLCoop_GetSharedWanted(uint8_t* out_stars, uint8_t* out_changed) {
    if (!out_stars || !g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    uint8_t stars = 0;
    const bool changed = g_wanted.consume_pending_apply(stars);
    *out_stars = stars;
    if (out_changed) *out_changed = changed ? 1 : 0;
    LeaveCriticalSection(&g_lock);
    return 1;
}

__declspec(dllexport) int LMLCoop_GetRemoteState(BlendedState* out) {
    if (!out || !g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    if (!g_smoothed.valid) {
        LeaveCriticalSection(&g_lock);
        return 0;
    }
    *out = g_smoothed;
    LeaveCriticalSection(&g_lock);
    return 1;
}

__declspec(dllexport) int LMLCoop_GetTelemetry(CoopTelemetry* out) {
    if (!out || !g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    CoopTelemetry t{};
    t.packets_sent = g_packets_sent;
    t.packets_received = g_packets_received;
    t.packets_dropped_crc = g_packets_dropped_crc;
    t.shared_wanted_level = g_wanted.shared_level();
    g_interp.fill_telemetry(t);
    *out = t;
    LeaveCriticalSection(&g_lock);
    return 1;
}

__declspec(dllexport) int LMLCoop_IsSwapLocked(void) {
    if (!g_lock_init) return 0;
    EnterCriticalSection(&g_lock);
    const int locked = ((g_local.flags | g_smoothed.flags) & kFlagSwapLocked) ? 1 : 0;
    LeaveCriticalSection(&g_lock);
    return locked;
}

__declspec(dllexport) void LMLCoop_Reset(void) {
    if (!g_lock_init) return;
    EnterCriticalSection(&g_lock);
    g_interp.reset();
    g_wanted.reset();
    g_contact_guard.reset();
    g_mission_guard.reset();
    g_chapter_rules.reset();
    g_vehicle_sync.reset();
    g_combat_sync.reset();
    g_world_events.reset();
    g_health_monitor.reset();
    g_scene_catalog.reset();
    g_economy.reset();
    g_robbery_sync.reset();
    g_actor_pool.reset();
    g_anim_blender.reset();
    g_voice_dsp.reset();
    g_voice_jitter.reset();
    g_splitscreen.reset();
    g_interest.reset();
    g_reliable.reset();
    g_save_manifest.reset();
    g_reconciler.reset();
    g_input_filter.reset();
    g_diagnostics.reset();
    g_rate_limiter.reset();
    g_smoothed = {};
    g_local = {};
    g_last_sent = {};
    g_has_sent_once = false;
    g_force_send_wanted = false;
    g_packets_sent = 0;
    g_packets_received = 0;
    g_packets_dropped_crc = 0;
    g_last_local_vel_ms = 0;
    g_last_send_ms = 0;
    LeaveCriticalSection(&g_lock);
}

} // extern "C"

static DWORD WINAPI sync_thread_proc(LPVOID) {
    WSADATA wsa{};
    if (WSAStartup(MAKEWORD(2, 2), &wsa) != 0) {
        return 1;
    }

    SOCKET sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (sock == INVALID_SOCKET) {
        WSACleanup();
        return 1;
    }

    u_long nonblock = 1;
    ioctlsocket(sock, FIONBIO, &nonblock);

    sockaddr_in bind_addr{};
    bind_addr.sin_family = AF_INET;
    bind_addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    bind_addr.sin_port = htons(kPluginRecvPort);
    bind(sock, reinterpret_cast<sockaddr*>(&bind_addr), sizeof(bind_addr));

    sockaddr_in launcher_addr{};
    launcher_addr.sin_family = AF_INET;
    launcher_addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    launcher_addr.sin_port = htons(kLauncherRecvPort);

    uint64_t prev_tick = GetTickCount64();

    while (g_running.load(std::memory_order_relaxed)) {
        const uint64_t now = GetTickCount64();
        const float dt = static_cast<float>(now - prev_tick) * 0.001f;
        prev_tick = now;

        // 1. Drain incoming remote 64-byte packets from launcher loopback bridge.
        SyncPacket incoming{};
        sockaddr_in from{};
        int from_len = sizeof(from);
        while (recvfrom(sock, reinterpret_cast<char*>(&incoming), sizeof(incoming), 0,
                        reinterpret_cast<sockaddr*>(&from), &from_len) == sizeof(incoming)) {
            if (from.sin_addr.s_addr != htonl(INADDR_LOOPBACK)) continue;
            if (!validate_packet(incoming)) {
                EnterCriticalSection(&g_lock);
                ++g_packets_dropped_crc;
                LeaveCriticalSection(&g_lock);
                continue;
            }
            const Snapshot snap = decode_packet(incoming, now);
            EnterCriticalSection(&g_lock);
            if (g_interp.push(snap)) {
                ++g_packets_received;
                const bool remote_is_host = (snap.flags & kFlagIsHost) != 0;
                g_wanted.apply_remote(snap.wanted_level, snap.wanted_cause, snap.wanted_event_id, remote_is_host, now);
            }
            LeaveCriticalSection(&g_lock);
        }

        // 2. Evaluate ~125 Hz Cubic Hermite / dead-reckoned remote pose.
        EnterCriticalSection(&g_lock);
        g_interp.sample(now, dt, g_smoothed);

        // 3. Delta-gated, rate-limited send (immediate bypass for wanted escalations).
        g_local.wanted_level = g_wanted.shared_level();
        g_local.wanted_event_id = g_wanted.event_id();
        const bool urgent = g_force_send_wanted;
        const bool wants_send = urgent || !g_has_sent_once || is_delta_significant(g_local, g_last_sent, now, g_last_send_ms);

        if (wants_send && (urgent || g_rate_limiter.take(now))) {
            const uint32_t seq = ++g_seq;
            SyncPacket pkt = encode_local_packet(g_local, seq, now);
            g_last_sent = g_local;
            g_last_send_ms = now;
            g_has_sent_once = true;
            g_force_send_wanted = false;
            ++g_packets_sent;
            LeaveCriticalSection(&g_lock);
            sendto(sock, reinterpret_cast<const char*>(&pkt), sizeof(pkt), 0,
                   reinterpret_cast<sockaddr*>(&launcher_addr), sizeof(launcher_addr));
        } else {
            LeaveCriticalSection(&g_lock);
        }

        Sleep(static_cast<DWORD>(kBlendTickMs));
    }

    closesocket(sock);
    WSACleanup();
    return 0;
}

BOOL APIENTRY DllMain(HMODULE module, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) {
        DisableThreadLibraryCalls(module);
        InitializeCriticalSection(&g_lock);
        g_lock_init = true;
        g_running.store(true, std::memory_order_relaxed);
        g_thread = CreateThread(nullptr, 0, sync_thread_proc, nullptr, 0, nullptr);
    } else if (reason == DLL_PROCESS_DETACH) {
        g_running.store(false, std::memory_order_relaxed);
        if (g_thread) {
            WaitForSingleObject(g_thread, 1000);
            CloseHandle(g_thread);
            g_thread = nullptr;
        }
        if (g_lock_init) {
            DeleteCriticalSection(&g_lock);
            g_lock_init = false;
        }
    }
    return TRUE;
}
