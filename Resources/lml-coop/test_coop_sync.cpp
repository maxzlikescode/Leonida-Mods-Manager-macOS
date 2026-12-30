// Native C++17 unit test suite for Leonida Mod Loader co-op netcode headers.
// Build & run on macOS: clang++ -std=c++17 -O2 -Wall -Wextra test_coop_sync.cpp -o /tmp/test_coop && /tmp/test_coop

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

#include <cassert>
#include <cmath>
#include <cstdio>

using namespace lml::coop;

static void test_protocol_and_crc() {
    static_assert(sizeof(SyncPacket) == 64, "SyncPacket must be 64 bytes");

    SyncPacket pkt{};
    pkt.seq = 42;
    pkt.client_time_ms = 12345;
    pkt.protagonist = 1;
    pkt.px = 100.5f;
    pkt.py = -240.25f;
    pkt.pz = 14.75f;
    pkt.vx_q = pack_vel_i16(22.5f);
    pkt.vy_q = pack_vel_i16(-10.25f);
    pkt.vz_q = pack_vel_i16(0.5f);
    pkt.ax_q = pack_accel_i8(3.5f);
    pkt.heading_q = pack_angle_deg_i16(270.0f);
    pkt.wanted_level = 3;
    pkt.wanted_cause = kWantedCauseRobbery;
    pkt.vehicle_model = 0xDEADBEEFu;
    finalize_packet(pkt);

    assert(validate_packet(pkt));

    // Decode accuracy checks
    Snapshot s = decode_packet(pkt, 12390);
    assert(s.seq == 42);
    assert(s.protagonist == 1);
    assert(std::fabs(s.pos.x - 100.5f) < 1e-4f);
    assert(std::fabs(s.vel.x - 22.5f) < 0.01f);
    assert(std::fabs(s.vel.y - (-10.25f)) < 0.01f);
    assert(std::fabs(s.accel.x - 3.5f) < 0.6f);
    assert(std::fabs(s.heading - 270.0f) < 0.02f);
    assert(s.wanted_level == 3);
    assert(s.vehicle_model == 0xDEADBEEFu);

    // Flip a single bit -> CRC-32 must reject
    SyncPacket bad = pkt;
    bad.px += 0.001f;
    assert(!validate_packet(bad));

    // Invalid wanted level > 5 must reject even with valid CRC
    SyncPacket bad_wanted = pkt;
    bad_wanted.wanted_level = 6;
    finalize_packet(bad_wanted);
    assert(!validate_packet(bad_wanted));

    // Angle wrap shortest arc across 359 -> 1 deg
    assert(std::fabs(shortest_angle_delta(359.0f, 1.0f) - 2.0f) < 1e-3f);
    assert(std::fabs(shortest_angle_delta(1.0f, 359.0f) - (-2.0f)) < 1e-3f);
    std::printf("[PASS] test_protocol_and_crc\n");
}

static void test_hermite_interpolation_and_jitter() {
    SnapshotInterpolator interp;
    interp.reset();

    // Feed 10 snapshots of smooth forward + slight right turn at 20 Hz (50 ms)
    for (uint32_t i = 0; i < 10; ++i) {
        Snapshot s{};
        s.seq = i + 1;
        s.client_time_ms = 1000 + i * 50;
        s.recv_time_ms = s.client_time_ms + 20 + ((i % 2) ? 6 : 0); // mild Wi-Fi jitter
        const float t = static_cast<float>(i) * 0.05f;
        s.pos = {t * 20.0f, t * t * 4.0f, 10.0f};
        s.vel = {20.0f, t * 8.0f, 0.0f};
        s.accel = {0.0f, 8.0f, 0.0f};
        s.heading = wrap_degrees_360(t * 30.0f);
        assert(interp.push(s));
    }

    // Duplicate & out-of-order rejection
    Snapshot dup{};
    dup.seq = 10;
    dup.client_time_ms = 1450;
    assert(!interp.push(dup));
    Snapshot old{};
    old.seq = 3;
    old.client_time_ms = 1100;
    assert(!interp.push(old));

    // Sample across the interpolated window and verify monotonic smooth X progression
    BlendedState out{};
    float prev_x = -1.0f;
    for (uint64_t now = 1200; now <= 1450; now += 16) {
        assert(interp.sample(now, 0.016f, out));
        assert(out.valid == 1);
        assert(out.px >= prev_x);
        prev_x = out.px;
    }

    // Sample far ahead -> dead reckoning must clamp smoothly and set Extrapolate mode
    assert(interp.sample(2200, 0.016f, out));
    assert(out.interp_mode == static_cast<uint8_t>(InterpMode::Extrapolate));

    CoopTelemetry tel{};
    interp.fill_telemetry(tel);
    assert(tel.packets_out_of_order == 1);
    assert(tel.jitter_ms > 0.0f);
    assert(tel.target_delay_ms >= SnapshotInterpolator::kMinDelayMs);
    assert(tel.target_delay_ms <= SnapshotInterpolator::kMaxDelayMs);

    // Teleport (> 18 m jump) must reset history and snap cleanly
    Snapshot tp{};
    tp.seq = 11;
    tp.client_time_ms = 1500;
    tp.recv_time_ms = 1520;
    tp.pos = {500.0f, 500.0f, 20.0f};
    assert(interp.push(tp));
    assert(interp.sample(1600, 0.016f, out));
    assert(std::fabs(out.px - 500.0f) < 1.0f);
    interp.fill_telemetry(tel);
    assert(tel.teleports_snapped >= 1);

    std::printf("[PASS] test_hermite_interpolation_and_jitter (jitter=%.2fms delay=%.1fms)\n",
                tel.jitter_ms, tel.target_delay_ms);
}

static void test_shared_wanted_level() {
    SharedWantedCoordinator host;
    SharedWantedCoordinator guest;
    host.reset();
    guest.reset();
    host.set_is_host(true);
    guest.set_is_host(false);

    uint8_t stars = 0;

    // 1. Guest robs a store -> gets 2 stars -> Host MUST mirror 2 stars immediately
    assert(guest.update_local(2, kWantedCauseRobbery, 1000));
    assert(guest.shared_level() == 2);
    assert(host.apply_remote(guest.shared_level(), guest.local_cause(), guest.event_id(), false, 1025));
    assert(host.consume_pending_apply(stars) && stars == 2);

    // 2. Host escalates to 4 stars -> Guest MUST mirror 4 stars immediately
    assert(host.update_local(4, kWantedCauseCopHit, 1500));
    assert(guest.apply_remote(host.shared_level(), host.local_cause(), host.event_id(), true, 1525));
    assert(guest.consume_pending_apply(stars) && stars == 4);

    // 3. Transient local drop to 0 stars inside hysteresis window MUST be ignored
    assert(!guest.update_local(0, kWantedCauseNone, 1800));
    assert(guest.shared_level() == 4);
    assert(guest.consume_pending_apply(stars) && stars == 4);

    // 4. Host legitimately evades police after hysteresis -> both drop to 0 stars
    assert(host.update_local(0, kWantedCauseCleared, 4000));
    assert(host.shared_level() == 0);
    assert(guest.apply_remote(host.shared_level(), host.local_cause(), host.event_id(), true, 4030));
    assert(guest.consume_pending_apply(stars) && stars == 0);

    std::printf("[PASS] test_shared_wanted_level\n");
}

static void test_partner_contact_guard() {
    PartnerContactGuard guard;
    guard.reset();
    bool notify = false;

    // Inactive outside MP session -> everything allowed
    assert(!guard.should_block_hash(kPersCharLucia, ContactAction::Call, 1000, &notify));
    assert(!guard.should_block_name("Lucia", ContactAction::Text, 1000, &notify));

    // Active as Jason (0): block ONLY Lucia's calls/texts/hangouts
    guard.configure(true, 0);
    assert(guard.should_block_hash(kPersCharLucia, ContactAction::Call, 2000, &notify));
    assert(notify);
    assert(guard.should_block_hash(kPersCharLucia, ContactAction::Text, 2500, &notify));
    assert(!notify); // coalesced inside 2 s cooldown
    assert(guard.should_block_name("lucia", ContactAction::Hangout, 4500, &notify));
    assert(notify);

    // Other contacts (and own hash) remain completely allowed!
    assert(!guard.should_block_hash(kPersCharJason, ContactAction::Text, 4600, &notify));
    assert(!guard.should_block_hash(0x12345678u, ContactAction::Text, 4600, &notify));
    assert(!guard.should_block_name("Cal", ContactAction::Text, 4600, &notify));

    // Extra partner contact alias registered dynamically
    guard.add_partner_contact_hash(0xAABBCCDDu);
    assert(guard.should_block_hash(0xAABBCCDDu, ContactAction::Call, 5000, &notify));

    // Stats check
    const ContactGuardStats st = guard.stats();
    assert(st.active == 1);
    assert(st.partner_protagonist == 1);
    assert(st.blocked_calls == 2);
    assert(st.blocked_texts == 1);
    assert(st.blocked_hangouts == 1);
    assert(st.allowed_other == 5);

    // Disabled on leave -> partner unblocked again
    guard.configure(false, 0);
    assert(!guard.should_block_hash(kPersCharLucia, ContactAction::Text, 6000, &notify));
    std::printf("[PASS] test_partner_contact_guard\n");
}

static void test_partner_ambient_texts_and_mission_guard() {
    PartnerContactGuard guard;
    guard.reset();
    guard.configure(true, 0);
    bool notify = false;

    // Random ambient texts between Jason <-> Lucia are blocked in BOTH directions
    assert(guard.should_block_partner_thread(kPersCharLucia, kPersCharJason, ContactAction::AutoText, 1000, &notify));
    assert(guard.should_block_partner_thread(kPersCharJason, kPersCharLucia, ContactAction::AutoText, 1200, &notify));
    assert(guard.stats().blocked_auto_texts == 2);

    // NPC -> Jason or NPC -> Lucia texts are allowed normally!
    assert(!guard.should_block_partner_thread(0x55551111u, kPersCharJason, ContactAction::AutoText, 1300, &notify));
    assert(!guard.should_block_partner_thread(0x55551111u, kPersCharLucia, ContactAction::AutoText, 1300, &notify));

    // Forced-solo mission guard: Lucia plays, Jason enters FreeRoamStandby (no soft-lock, no kick)
    MissionGuard mg;
    mg.reset();
    mg.set_local_protagonist(0); // Jason
    mg.begin_forced_solo(0xCAFEBABEu, 1, 2000); // Lucia-only mission
    mg.set_mission_zone(100.0f, 200.0f, 10.0f, 45.0f, 85.0f);
    MissionGuardState st = mg.state();
    assert(st.local_is_assigned == 0);
    assert(st.allow_scripted_switch == 1);
    assert(st.standby_mode == static_cast<uint8_t>(PartnerStandbyMode::FreeRoamStandby));
    assert(st.suppress_wanted_sync == 1);
    assert(st.block_new_story_missions == 1);
    assert(st.ghost_partner_in_zone == 1);

    // Zone proximity checks keep free-roaming player from breaking the mission
    assert(mg.evaluate_freeroam_position(300.0f, 200.0f, 10.0f) == ZoneProximity::Clear);
    assert(mg.evaluate_freeroam_position(165.0f, 200.0f, 10.0f) == ZoneProximity::NearMissionZone);
    assert(mg.evaluate_freeroam_position(120.0f, 200.0f, 10.0f) == ZoneProximity::InsideMissionZone);

    // Wanted-level isolation prevents free-roam crimes from failing the solo mission
    SharedWantedCoordinator mission_wanted;
    mission_wanted.reset();
    mission_wanted.set_solo_mission_isolation(true);
    assert(!mission_wanted.apply_remote(4, kWantedCauseRobbery, 9, false, 3000));
    assert(mission_wanted.shared_level() == 0);
    mission_wanted.set_solo_mission_isolation(false);
    assert(mission_wanted.apply_remote(4, kWantedCauseRobbery, 10, false, 6000));
    assert(mission_wanted.shared_level() == 4);

    // Even during cutscenes, non-assigned player stays allowed to free roam
    mg.set_cutscene_active(true, 2500);
    st = mg.state();
    assert(st.standby_mode == static_cast<uint8_t>(PartnerStandbyMode::FreeRoamStandby));

    // After mission ends, full 2-player lock resumes
    mg.set_cutscene_active(false, 5000);
    mg.end_forced_solo(5000);
    st = mg.state();
    assert(st.local_is_assigned == 1);
    assert(st.allow_scripted_switch == 0);
    assert(st.standby_mode == static_cast<uint8_t>(PartnerStandbyMode::Active));

    // Free Roam sandbox disables all story mechanisms & selects end-of-story last safehouse spawn
    mg.enter_free_roam_sandbox();
    st = mg.state();
    assert(st.story_disabled == 1);
    assert(st.disable_story_cutscenes == 1);
    assert(st.disable_story_calls_texts == 1);
    assert(st.block_new_story_missions == 1);
    assert(st.allow_scripted_switch == 0);
    assert(st.spawn_policy == static_cast<uint8_t>(SpawnPolicy::EndOfStoryLastSafehouse));

    std::printf("[PASS] test_partner_ambient_texts_and_mission_guard\n");
}

static void test_chapter_injury_and_escort_sequences() {
    ChapterRulesEngine jason;
    ChapterRulesEngine lucia;
    jason.reset();
    lucia.reset();

    // Chapter 2 Recovery: Lucia leads with normal stats; Jason plays injured
    jason.set_chapter(StoryChapter::Ch2Recovery, 0);
    lucia.set_chapter(StoryChapter::Ch2Recovery, 1);

    const ProtagonistModifiers jm = jason.current_modifiers();
    const ProtagonistModifiers lm = lucia.current_modifiers();
    assert(jm.is_injured == 1 && jm.can_lead_story == 0);
    assert(jm.max_health_scale < 0.5f && jm.max_stamina_scale < 0.5f);
    assert(jm.max_vehicle_speed_mps <= 16.0f);
    assert(lm.is_injured == 0 && lm.can_lead_story == 1);

    // Sprinting briefly is free; sprinting past 1.8 s drains HP
    assert(jason.tick_sprint_injury_drain(true, 1.0f) == 0.0f);
    assert(jason.tick_sprint_injury_drain(true, 0.5f) == 0.0f);
    const float drain = jason.tick_sprint_injury_drain(true, 1.0f);
    assert(drain > 2.0f); // ~0.7 s past grace * 4 hp/s = 2.8 hp
    // Lucia never takes sprint injury drain
    assert(lucia.tick_sprint_injury_drain(true, 5.0f) == 0.0f);

    // Wheelchair shooting escape: Jason aims/shoots while Lucia seamlessly enters InCharacterSpectate
    // (watches through Lucia's own view while AI drives the wheelchair; no move/shoot/steer/interact).
    jason.begin_scripted_sequence(0, 1, 1000, true);
    lucia.begin_scripted_sequence(0, 1, 1000, true);
    assert(jason.control_mode() == ControlMode::AimAndShootOnly);
    assert(lucia.control_mode() == ControlMode::InCharacterSpectate);

    SpectateState sp = lucia.spectate_state();
    assert(sp.phase == static_cast<uint8_t>(SpectatePhase::BlendingIn));
    assert(sp.lock_move == 1 && sp.lock_shoot == 1 && sp.lock_steer == 1 && sp.lock_interact == 1);
    assert(sp.ai_owns_partner_ped == 1 && sp.camera_owner_protagonist == 1 && sp.allow_voice_chat == 1);

    // Advance past 0.45 s blend -> fully Spectating
    lucia.tick(1600, 0.50f);
    sp = lucia.spectate_state();
    assert(sp.phase == static_cast<uint8_t>(SpectatePhase::Spectating) && sp.blend_t >= 0.99f);

    // Sequence ends -> smooth 0.45 s blend back out to FullControl
    jason.end_scripted_sequence();
    lucia.end_scripted_sequence();
    assert(jason.control_mode() == ControlMode::FullControl);
    assert(lucia.spectate_state().phase == static_cast<uint8_t>(SpectatePhase::BlendingOut));
    lucia.tick(2200, 0.50f);
    assert(lucia.control_mode() == ControlMode::FullControl);
    assert(lucia.spectate_state().phase == static_cast<uint8_t>(SpectatePhase::None));
    assert(lucia.spectate_state().lock_move == 0 && lucia.spectate_state().lock_shoot == 0);

    // Chapter 1 Intro: Lucia stays free-roamable with normal stats
    lucia.set_chapter(StoryChapter::Ch1Intro, 1);
    assert(lucia.current_modifiers().allow_partner_freeroam == 1);
    assert(lucia.current_modifiers().is_injured == 0);

    std::printf("[PASS] test_chapter_injury_and_escort_sequences\n");
}

static void test_vehicle_sync() {
    VehicleSyncManager vm;
    vm.reset();

    const uint32_t id = vm.register_vehicle(0xABCD1234u, {10.0f, 20.0f, 5.0f}, 0, 1000);
    assert(id != 0);

    // Jason enters driver seat; Lucia enters passenger seat
    assert(vm.request_seat(id, 0, kSeatDriver, 1100) == SeatResult::Granted);
    assert(vm.request_seat(id, 1, kSeatDriver, 1150) == SeatResult::Occupied);
    assert(vm.request_seat(id, 1, kSeatFrontRight, 1160) == SeatResult::Granted);

    // Jason exits driver -> Lucia takes driver seat -> epoch increments atomically
    vm.leave_vehicle(id, 0, 1200);
    assert(vm.request_seat(id, 1, kSeatDriver, 1250) == SeatResult::Granted);
    const SharedVehicleState* st = vm.get(id);
    assert(st && st->owner_protagonist == 1 && st->ownership_epoch == 2);

    // Stale epoch update is rejected
    VehicleControls ctl{};
    ctl.steer_angle = 0.5f;
    assert(!vm.apply_state(id, 1, {0, 0, 0}, {0, 0, 0}, 90.0f, 0, 0, ctl, 1300));
    assert(vm.apply_state(id, 2, {12, 24, 5}, {10, 0, 0}, 90.0f, 0, 0, ctl, 1350));

    // Damage merges monotonically and explosion fires only once
    VehicleDamage dmg{};
    dmg.engine_health = 400.0f;
    dmg.tyres_burst_mask = 0x05;
    dmg.exploded = 1;
    bool newly_exploded = false;
    assert(vm.merge_damage(id, dmg, 1400, &newly_exploded) && newly_exploded);
    vm.merge_damage(id, dmg, 1450, &newly_exploded);
    assert(!newly_exploded);
    assert(vm.stats().explosion_deduped == 1);

    // Repair clears explosion & restores engine
    assert(vm.repair_vehicle(id, 1500));
    assert(vm.get(id)->damage.exploded == 0 && vm.get(id)->damage.engine_health == 1000.0f);
    std::printf("[PASS] test_vehicle_sync\n");
}

static void test_combat_and_revive() {
    CombatSyncManager cm;
    cm.reset();

    // Friendly fire defaults OFF
    assert(cm.apply_damage(1, 50.0f, kPersCharJason, true, 1000) == 0.0f);
    assert(cm.vitals(1).health == 100.0f);
    assert(cm.stats().friendly_hits_blocked == 1);

    // Chapter 2 injury cap on Jason
    cm.set_max_health_scale(0, 0.45f);
    assert(std::fabs(cm.vitals(0).max_health - 45.0f) < 0.01f);

    // Enemy downs Jason -> Lucia revives within 3.5 m over 2.5 s
    cm.apply_damage(0, 60.0f, 0x9999u, false, 1500);
    assert(cm.vitals(0).life_state == LifeState::DownedBleedout);
    assert(!cm.tick_revive_and_bleedout(0, true, {0, 0, 0}, {10, 0, 0}, 1.0f)); // too far
    assert(!cm.tick_revive_and_bleedout(0, true, {0, 0, 0}, {1, 0, 0}, 1.5f));  // in progress
    assert(cm.tick_revive_and_bleedout(0, true, {0, 0, 0}, {1, 0, 0}, 1.2f));   // completed
    assert(cm.vitals(0).life_state == LifeState::Alive && cm.vitals(0).health > 1.0f);

    // Shot deduplication
    CombatShotEvent s{};
    s.event_id = 7;
    s.weapon_hash = 0x1111u;
    assert(cm.push_shot(s));
    assert(!cm.push_shot(s)); // duplicate rejected
    assert(cm.stats().shots_deduped == 1);
    std::printf("[PASS] test_combat_and_revive\n");
}

static void test_world_events_and_pings() {
    WorldEventsManager wm;
    wm.reset();

    wm.set_host_clock(23, 55, 0, 1.0f);
    wm.sync_remote_clock(0, 2, 0); // wraps across midnight smoothly
    wm.begin_weather_transition(0x55AAu);
    wm.tick(5.0f, 5000);
    assert(wm.clock().weather_blend > 0.4f && wm.clock().weather_blend < 0.6f);

    // Rate-limited pings
    const uint32_t p1 = wm.place_ping(0, 2, {10, 20, 30}, 10000, 2000);
    assert(p1 != 0);
    assert(wm.place_ping(0, 2, {11, 21, 31}, 10500, 2000) == 0); // cooldown
    wm.tick(0.0f, 13000); // TTL expired
    assert(wm.active_ping(0) == nullptr);

    // Deterministic 50/50 split with odd dollar going to host
    const CashSplit sp = WorldEventsManager::split_payout(1001);
    assert(sp.host_share == 501 && sp.guest_share == 500);
    std::printf("[PASS] test_world_events_and_pings\n");
}

static void test_session_health_and_scene_catalog() {
    SessionHealthMonitor hm;
    hm.reset();

    const uint32_t pid = hm.record_ping_sent(1000);
    assert(hm.record_pong_received(pid, 1018));
    auto snap = hm.snapshot(0.1f);
    assert(snap.link_grade == static_cast<uint8_t>(LinkGrade::Excellent));

    // Malformed packet circuit breaker
    for (uint32_t i = 0; i < SessionHealthMonitor::kMalformedTripLimit; ++i) {
        hm.record_malformed_packet(2000 + i);
    }
    assert(hm.snapshot(0.0f).circuit_tripped == 1);
    assert(!hm.allow_incoming_packet(3000));

    // Exponential backoff reconnect
    hm.on_disconnected(5000);
    assert(!hm.should_attempt_reconnect(5200));
    assert(hm.should_attempt_reconnect(5600));

    // Scene catalog template resolution + custom override
    SceneCatalog cat;
    cat.reset();
    auto wc = SceneCatalog::template_for(SceneKind::WheelchairEscape);
    assert(wc.shooter_protagonist == 0 && wc.escort_protagonist == 1);
    wc.mission_hash = 0xFEEDFACEu;
    assert(cat.register_scene(wc));
    assert(cat.resolve(0xFEEDFACEu).kind == SceneKind::WheelchairEscape);
    std::printf("[PASS] test_session_health_and_scene_catalog\n");
}

static void test_economy_and_loadout() {
    EconomyInventorySync eco;
    eco.reset();

    CashSplit sp{};
    assert(eco.credit_shared_payout(1, 2501, &sp));
    assert(sp.host_share == 1251 && sp.guest_share == 1250);
    assert(!eco.credit_shared_payout(1, 2501, &sp)); // duplicate tx rejected
    assert(eco.duplicates_rejected() == 1);
    assert(eco.cash(0) == 1251 && eco.cash(1) == 1250);

    LoadoutSnapshot lo{};
    lo.equipped_weapon_hash = 0x2222u;
    lo.outfit_hash = 0x3333u;
    lo.slot_count = 1;
    lo.slots[0] = {0x2222u, 120, 30};
    assert(eco.update_loadout(0, lo));
    assert(!eco.update_loadout(0, lo)); // unchanged -> false
    std::printf("[PASS] test_economy_and_loadout\n");
}

static void test_robbery_sync() {
    RobberySyncManager rm;
    EconomyInventorySync eco;
    SharedWantedCoordinator wanted;
    rm.reset(); eco.reset(); wanted.reset();

    const uint32_t store = 0x5102E001u;
    assert(rm.register_store(store, {50.0f, 50.0f, 10.0f}, 18.0f, 1500, 3));
    assert(rm.begin_robbery(store, 0, 1000));
    assert(!rm.begin_robbery(store, 1, 1050)); // already active
    assert(rm.assign_role(store, 1, RobberyRole::Bagger));
    assert(rm.link_getaway_vehicle(store, 7));

    // Intimidate -> open register -> fill bag -> alarm & escaping
    for (int i = 0; i < 40; ++i) {
        rm.tick_store(store, true, true, true, true, 0.5f, 1000 + static_cast<uint64_t>(i) * 500, &wanted);
    }
    const StoreRobberyState* st = rm.get_store(store);
    assert(st && st->phase == RobberyPhase::Escaping);
    assert(st->alarm_tripped == 1);
    assert(wanted.shared_level() == 3);

    // Loot bag handoff check
    const uint32_t bag = rm.spawn_loot_bag(store, 1500, {50.0f, 50.0f, 10.0f}, 0);
    assert(bag != 0);
    assert(rm.drop_bag(bag, {52.0f, 50.0f, 10.0f}));
    assert(!rm.pickup_bag(bag, 1, {80.0f, 50.0f, 10.0f})); // too far
    assert(rm.pickup_bag(bag, 1, {53.0f, 50.0f, 10.0f}));  // close enough

    // Complete robbery -> deterministic 50/50 split + cooldown blocks restart
    CashSplit split{};
    assert(rm.complete_robbery(store, 30000, &eco, &split));
    assert(split.host_share == 750 && split.guest_share == 750);
    assert(eco.cash(0) == 750 && eco.cash(1) == 750);
    assert(!rm.begin_robbery(store, 0, 35000)); // on cooldown
    std::printf("[PASS] test_robbery_sync\n");
}

static void test_npc_actor_pool() {
    ActorSyncPool pool;
    pool.reset();

    const uint32_t cop = pool.register_actor(0xC0900001u, ActorKind::Cop, {0, 0, 0}, 0, 1000);
    assert(cop != 0);

    // Guest is 15 m closer than host -> ownership transfers with epoch bump
    assert(pool.evaluate_authority(cop, {30, 0, 0}, {5, 0, 0}, 3000) == 1);
    ActorWireState w{};
    assert(pool.pack_actor(cop, w) && w.ownership_epoch == 2 && w.owner == 1);

    // Stale epoch update is dropped
    ActorWireState stale = w;
    stale.ownership_epoch = 1;
    assert(!pool.apply_wire(stale, 3100));

    // Actor death is irreversible (no resurrection)
    w.health_pct = 0;
    w.ai_state = static_cast<uint8_t>(ActorAIState::Dead);
    assert(pool.apply_wire(w, 3200));
    w.health_pct = 100;
    w.ai_state = static_cast<uint8_t>(ActorAIState::Combat);
    assert(pool.apply_wire(w, 3300));
    assert(pool.get(cop)->ai_state == ActorAIState::Dead && pool.get(cop)->health_pct == 0);
    std::printf("[PASS] test_npc_actor_pool\n");
}

static void test_animation_sync() {
    AnimationSyncBlender blender;
    blender.reset();

    AnimState src{};
    src.stance = StanceState::InCover;
    src.action = ActionAnim::Reloading;
    src.action_progress = 0.5f;
    src.cover_side = -1;
    src.move_speed_mps = 4.25f;
    src.aim_pitch_deg = 12.5f;
    src.aim_yaw_deg = 175.0f;
    src.aiming = true;
    src.peeking = true;

    const AnimWireState wire = AnimationSyncBlender::pack(src);
    assert(sizeof(wire) == 16);
    assert(blender.push_remote(wire, 1000));
    const AnimState cur = blender.step(0.016f);
    assert(cur.stance == StanceState::InCover && cur.cover_side == -1);
    assert(cur.aiming && cur.peeking);
    assert(std::fabs(cur.move_speed_mps - 4.25f) < 0.05f);

    // Emote cooldown check
    AnimState em{};
    em.action = ActionAnim::Emote;
    em.emote_id = 42;
    blender.push_remote(AnimationSyncBlender::pack(em), 2000);
    assert(blender.step(0.016f).emote_id == 42);
    blender.push_remote(AnimationSyncBlender::pack(em), 2500); // inside 1.5 s cooldown
    assert(blender.step(0.016f).action == ActionAnim::None);
    std::printf("[PASS] test_animation_sync\n");
}

static void test_voice_dsp_and_jitter() {
    VoiceDSPProcessor dsp;
    VoiceJitterBuffer jb;
    dsp.reset(); jb.reset();

    std::array<int16_t, 320> silence{};
    assert(!dsp.process_capture(silence.data(), silence.size()));

    std::array<int16_t, 320> tone{};
    for (size_t i = 0; i < tone.size(); ++i) {
        tone[i] = static_cast<int16_t>(std::sin(static_cast<double>(i) * 0.2) * 8000.0);
    }
    assert(dsp.process_capture(tone.data(), tone.size()));

    // Prime jitter buffer with frames 1, 2, 3, skip 4 (PLC), then push 5
    jb.push_frame(1, tone.data(), tone.size());
    jb.push_frame(2, tone.data(), tone.size());
    jb.push_frame(3, tone.data(), tone.size());
    jb.push_frame(5, tone.data(), tone.size());

    std::array<int16_t, 320> out{};
    assert(jb.pop_frame(out.data())); // 1
    assert(jb.pop_frame(out.data())); // 2
    assert(jb.pop_frame(out.data())); // 3
    assert(jb.pop_frame(out.data())); // 4 missing -> PLC fade-out
    assert(jb.stats().plc_concealed_frames == 1);
    assert(jb.pop_frame(out.data())); // 5
    std::printf("[PASS] test_voice_dsp_and_jitter\n");
}

static void test_interest_and_reliable_channel() {
    InterestManager im;
    im.reset();

    assert(InterestManager::classify_distance({0, 0, 0}, {10, 0, 0}) == DistanceTier::Close);
    assert(InterestManager::classify_distance({0, 0, 0}, {80, 0, 0}) == DistanceTier::Medium);
    assert(InterestManager::classify_distance({0, 0, 0}, {250, 0, 0}) == DistanceTier::Far);
    assert(InterestManager::classify_distance({0, 0, 0}, {600, 0, 0}) == DistanceTier::Distant);

    // Congestion scales down smoothly and voice/reliable stay unthrottled
    im.update_congestion(240.0f, 8.0f);
    assert(im.allow_send(NetChannel::Voice, 100000, 1000));
    assert(im.allow_send(NetChannel::Reliable, 100000, 1000));

    ReliableEventChannel tx, rx;
    tx.reset(); rx.reset();
    ReliableMessage m1{}, m2{}, rtx{};
    uint32_t payload = 0x12345678u;
    assert(tx.enqueue(ReliableEventType::RobberyPayout, EventPriority::Critical, &payload, sizeof(payload), 1000, m1));
    assert(rx.on_receive(m1, 1020));
    assert(!rx.on_receive(m1, 1030)); // duplicate ignored
    assert(rx.stats().duplicates_ignored == 1);

    // Retransmit before ACK
    assert(tx.next_retransmit(1300, rtx) && rtx.header.seq == m1.header.seq);

    // Remote ACKs m1 -> retires cleanly
    assert(rx.enqueue(ReliableEventType::WantedEscalated, EventPriority::Normal, nullptr, 0, 1320, m2));
    assert(tx.on_receive(m2, 1340));
    assert(tx.stats().acked == 1 && tx.stats().in_flight == 0);
    std::printf("[PASS] test_interest_and_reliable_channel\n");
}

static void test_save_manifest_and_diagnostics() {
    MultiplayerSaveManifest man;
    man.reset();

    const SaveCheckpoint c1 = man.create_checkpoint(0, 2, 12, 0xAAAAu, 5000, 5000, 1000);
    assert(MultiplayerSaveManifest::verify_checksum(c1));

    SaveCheckpoint guest_same = c1;
    assert(MultiplayerSaveManifest::compare(c1, guest_same) == SaveCompareResult::InSync);

    SaveCheckpoint guest_cash = man.create_checkpoint(0, 2, 12, 0xAAAAu, 5000, 4900, 1000);
    assert(MultiplayerSaveManifest::compare(c1, guest_cash) == SaveCompareResult::CashMismatch);

    SaveCheckpoint corrupted = c1;
    corrupted.host_cash += 1;
    assert(MultiplayerSaveManifest::compare(c1, corrupted) == SaveCompareResult::ChecksumCorrupted);

    CoopDiagnosticsAggregator diag;
    diag.reset();
    CoopTelemetry net{}; net.jitter_ms = 5.0f; net.packet_loss_pct = 6.0f;
    SessionHealthSnapshot h{}; h.rtt_ms = 180.0f; h.link_grade = static_cast<uint8_t>(LinkGrade::Poor);
    BandwidthSnapshot bw{}; bw.total_bytes_per_sec = 12000; bw.congested = 1;
    const auto d = diag.capture(2000, net, h, bw, {}, {}, {}, {}, {}, {}, {}, man.count(), 2, true);
    assert((d.alerts_mask & static_cast<uint16_t>(DiagAlert::HighLatency)) != 0);
    assert((d.alerts_mask & static_cast<uint16_t>(DiagAlert::HighPacketLoss)) != 0);
    assert((d.alerts_mask & static_cast<uint16_t>(DiagAlert::SaveDiverged)) != 0);
    std::printf("[PASS] test_save_manifest_and_diagnostics\n");
}

static void test_reconciler_abi_and_input_filter() {
    PredictionReconciler rec;
    rec.reset();
    rec.record({1, 0.016f, 1.0f, 0.0f, 0, 0, 0, 0}, {1, {10.0f, 0.0f, 0.0f}, {5.0f, 0.0f, 0.0f}, 90.0f, true});
    // Small drift -> soft correction (no hard snap)
    assert(!rec.reconcile(1, {10.8f, 0.0f, 0.0f}, {5.0f, 0.0f, 0.0f}, 92.0f));
    assert(rec.stats().reconciles_soft == 1);
    rec.step_decay(0.05f);
    assert(rec.stats().current_offset_m > 0.0f && rec.stats().current_offset_m < 0.8f);
    // Large jump -> hard snap
    rec.record({2, 0.016f, 1.0f, 0.0f, 0, 0, 0, 0}, {2, {12.0f, 0.0f, 0.0f}, {5.0f, 0.0f, 0.0f}, 92.0f, true});
    assert(rec.reconcile(2, {25.0f, 0.0f, 0.0f}, {0.0f, 0.0f, 0.0f}, 90.0f));
    assert(rec.stats().reconciles_hard == 1);

    // ABI negotiation
    CoopAbiDescriptor local{}, peer{};
    assert(validate_peer_abi(local, peer) == AbiCheckResult::Compatible);
    peer.sync_packet_bytes = 48;
    assert(validate_peer_abi(local, peer) == AbiCheckResult::LayoutMismatch);

    // Input filter locks during InCharacterSpectate while keeping camera look live
    CoopInputFilter flt;
    flt.reset();
    const auto f = flt.filter(1.0f, 1.0f, 0.5f, 1.0f, 0.0f, 0.8f, 0.0f, true, true, true,
                              true, ControlMode::InCharacterSpectate, LifeState::Alive, false, 1000);
    assert(f.move_x == 0.0f && f.move_y == 0.0f && f.steer == 0.0f && f.shoot_pressed == 0 && f.aim_pressed == 0);
    assert(f.look_x > 0.5f);
    assert((f.blocked_mask & kCtrlCharWheel) != 0);

    // AimAndShootOnly keeps shooting enabled while locking steering/movement
    const auto s = flt.filter(1.0f, 1.0f, 0.5f, 1.0f, 0.0f, 0.0f, 0.0f, true, true, false,
                              true, ControlMode::AimAndShootOnly, LifeState::Alive, false, 1500);
    assert(s.move_x == 0.0f && s.steer == 0.0f && s.aim_pressed == 1 && s.shoot_pressed == 1);
    std::printf("[PASS] test_reconciler_abi_and_input_filter\n");
}

static void test_split_screen_coordinator() {
    SplitScreenCoordinator ss;
    ss.reset();

    // Reject duplicate protagonist
    assert(SplitScreenCoordinator::validate(
        {0, InputDeviceKind::KeyboardMouse, -1},
        {0, InputDeviceKind::Controller, 0}, 1
    ) == SplitValidationResult::DuplicateProtagonist);

    // Reject 2x Keyboard & Mouse (single cursor constraint on macOS)
    assert(SplitScreenCoordinator::validate(
        {0, InputDeviceKind::KeyboardMouse, -1},
        {1, InputDeviceKind::KeyboardMouse, -1}, 1
    ) == SplitValidationResult::BothKeyboardMouse);

    // Reject same controller index on both players
    assert(SplitScreenCoordinator::validate(
        {0, InputDeviceKind::Controller, 0},
        {1, InputDeviceKind::Controller, 0}, 2
    ) == SplitValidationResult::DuplicateController);

    // Reject controller index that isn't connected
    assert(SplitScreenCoordinator::validate(
        {0, InputDeviceKind::KeyboardMouse, -1},
        {1, InputDeviceKind::Controller, 1}, 1
    ) == SplitValidationResult::InvalidController);

    // Valid Side-by-Side start: KB+M (Jason) + Controller 0 (Lucia)
    assert(ss.start(
        {0, InputDeviceKind::KeyboardMouse, -1},
        {1, InputDeviceKind::Controller, 0},
        SplitLayout::SideBySide, 1
    ) == SplitValidationResult::Ok);
    assert(ss.state().active == 1 && ss.state().swap_locked == 1 && ss.state().block_partner_contacts == 1);
    assert(std::fabs(ss.state().v1.w - 0.5f) < 1e-4f && std::fabs(ss.state().v2.x - 0.5f) < 1e-4f);

    // Switch layout to Top/Bottom
    ss.set_layout(SplitLayout::TopBottom);
    assert(std::fabs(ss.state().v1.h - 0.5f) < 1e-4f && std::fabs(ss.state().v2.y - 0.5f) < 1e-4f);

    ss.stop();
    assert(ss.state().active == 0 && ss.state().swap_locked == 0);
    std::printf("[PASS] test_split_screen_coordinator\n");
}

int main() {
    test_protocol_and_crc();
    test_hermite_interpolation_and_jitter();
    test_shared_wanted_level();
    test_partner_contact_guard();
    test_partner_ambient_texts_and_mission_guard();
    test_chapter_injury_and_escort_sequences();
    test_vehicle_sync();
    test_combat_and_revive();
    test_world_events_and_pings();
    test_session_health_and_scene_catalog();
    test_economy_and_loadout();
    test_robbery_sync();
    test_npc_actor_pool();
    test_animation_sync();
    test_voice_dsp_and_jitter();
    test_interest_and_reliable_channel();
    test_save_manifest_and_diagnostics();
    test_reconciler_abi_and_input_filter();
    test_split_screen_coordinator();
    std::printf("All 19 co-op netcode tests PASSED.\n");
    return 0;
}
