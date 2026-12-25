--!strict
-- GTA VI Discord Rich Presence Exporter & Live Config Menu for VISE (1.0.2.1)
-- Copyright (C) 2026 michaelpopi1
-- SPDX-License-Identifier: GPL-3.0-only
--
-- Writes live game telemetry + user display toggles atomically to:
--   <Larp/bin/scripts>/.data/discord_rpc.json
-- via VISE's built-in sandboxed `vise.storage` API (zero game files modified).
--
-- Pair with the companion `gta6_rpc.py` bridge (works with native/Flatpak
-- Equibop, Vesktop, and Discord on Linux & Windows).
--
-- In-game configuration:
--   * Open VISE's overlay menu (`vise.ui.on_menu`) for live checkboxes & preview
--   * Or open `vise-menu` -> Extensions -> "Discord Rich Presence"
--
-- Threading contract:
--   * All `vise.native.*` and `vise.gameui.*` calls happen ONLY in `vise.on_tick`.
--   * UI callbacks only read cached state and flip local flags.

local ViseHelpers = require("vise_helpers")
local VehicleHelpers = require("vehicle_helpers")
local MenuBridge = require("menu_bridge")

-- Binary-verified GTA VI 1.0.2.1 protagonist persCharHash constants (joaat32)
local PERSCHAR_JASON = 0x072B3FF4
local PERSCHAR_LUCIA = 0xD058819F

local POLL_INTERVAL_S = 2.0
local HEARTBEAT_INTERVAL_S = 6.0

-- Binary-verified 1.0.2.1 Leonida region anchors (sourced from VISE's leonida_tour.luau)
type RegionAnchor = {
    name: string,
    region: string,
    x: number,
    y: number,
    radius: number,
}

local REGION_ANCHORS: { RegionAnchor } = {
    { name = "Ocean Beach", region = "Ocean Beach", x = 1650.0, y = 750.0, radius = 1050.0 },
    { name = "Washington Beach", region = "Washington Beach", x = 1250.0, y = 2350.0, radius = 1050.0 },
    { name = "Vice Beach", region = "Vice Beach", x = 123.0, y = -1632.0, radius = 1500.0 },
    { name = "Downtown Vice City", region = "Downtown Vice City", x = -500.0, y = -500.0, radius = 1200.0 },
    { name = "Vice City Coast", region = "Vice City", x = -1102.0, y = 790.0, radius = 1650.0 },
    { name = "East Vice City", region = "Vice City", x = -488.0, y = 1450.0, radius = 1500.0 },
    { name = "Waning Sands", region = "Waning Sands", x = 100.0, y = 3950.0, radius = 1150.0 },
    { name = "Ambrosia", region = "Ambrosia", x = -2700.0, y = 4050.0, radius = 1450.0 },
    { name = "Hamlet", region = "Hamlet", x = -2650.0, y = -3350.0, radius = 1100.0 },
    { name = "Watson Bay", region = "Watson Bay", x = -4950.0, y = -3400.0, radius = 1200.0 },
    { name = "Vice Keys", region = "Vice Keys", x = -2450.0, y = -5950.0, radius = 1300.0 },
    { name = "Vice Keys East", region = "Vice Keys", x = -1050.0, y = -5700.0, radius = 1250.0 },
    { name = "Vice Keys West", region = "Vice Keys", x = -5700.0, y = -6600.0, radius = 1650.0 },
    { name = "South Coast", region = "South Coast", x = -3067.0, y = -3686.0, radius = 1800.0 },
    { name = "Grassrivers", region = "Grassrivers", x = -4495.0, y = -1800.0, radius = 2400.0 },
    { name = "Port Gellhorn", region = "Port Gellhorn", x = -6374.0, y = 3600.0, radius = 2400.0 },
    { name = "Mount Kalaga", region = "Mount Kalaga", x = -2868.0, y = 6300.0, radius = 3200.0 },
}

-- Binary-verified GTA VI 1.0.2.1 radio stations (JOAAT32 hash + wheel index)
local RADIO_STATION_BY_HASH: { [number]: string } = {
    [0xF3992334] = "AfroBank FM",
    [0xF2082835] = "Back Country Radio",
    [0x5869FB39] = "The Chamber 106.6",
    [0xE3D4F136] = "Circoloco Records Radio",
    [0xA9A65866] = "Cocoteo FM",
    [0xCBC02B72] = "Dirty South Classics",
    [0x6C585BEC] = "Emotion 98.3",
    [0x89290E4E] = "Flash FM",
    [0xBD3EE99F] = "Gloriana Blues Radio",
    [0xBD4F1E73] = "Honey FM",
    [0xEF31C3E4] = "Kaleidoscope FM",
    [0x1E46DD6F] = "Radio La Ola",
    [0x0D1D1DEF] = "Leonida Jazz Radio",
    [0xFD094486] = "Thrillbilly Mud Club Radio",
    [0x2D31AB60] = "Radio On-U",
    [0xCBECB4F9] = "Stockyard FM",
    [0x52D5C2C4] = "Symphony FM",
    [0x914C61B6] = "The Vault",
    [0xCBCA9AA8] = "The Wipe",
    [0xA7E557A1] = "VCRR",
    [0xF7AA5DA0] = "Vice City FM",
    [0xC93A6878] = "V-Rock",
    [0x8AA15692] = "WKTT",
    [0xACBC6409] = "Worldwide FM",
    [0x48548C26] = "Media Player",
}

local RADIO_STATION_BY_INDEX: { [number]: string } = {
    [0] = "AfroBank FM",
    [1] = "Back Country Radio",
    [2] = "The Chamber 106.6",
    [3] = "Circoloco Records Radio",
    [4] = "Cocoteo FM",
    [5] = "Dirty South Classics",
    [6] = "Emotion 98.3",
    [7] = "Flash FM",
    [8] = "Gloriana Blues Radio",
    [9] = "Honey FM",
    [10] = "Kaleidoscope FM",
    [11] = "Radio La Ola",
    [12] = "Leonida Jazz Radio",
    [13] = "Thrillbilly Mud Club Radio",
    [14] = "Radio On-U",
    [15] = "Stockyard FM",
    [16] = "Symphony FM",
    [17] = "The Vault",
    [18] = "The Wipe",
    [19] = "VCRR",
    [20] = "Vice City FM",
    [21] = "V-Rock",
    [22] = "WKTT",
    [23] = "Worldwide FM",
}

-- Verified GTA VI 1.0.2.1 interactive scenario hashes (ragetools/vi-data scenarios.json)
-- Covers gym exercises, backyard bench press/weights, yoga, meditation, fishing, golf, and watching TV
-- NOTE: Only triggers when the player ped is actively using the scenario (never from walking past props).
local SCENARIO_ACTIVITY_BY_HASH: { [number]: string } = {
    -- worldevents_gym interactive exercises
    [0x80FC0E31] = "Working Out",
    [0xD77C16E4] = "Working Out",
    [0xA3C2DB8B] = "Working Out",
    [0x0F6B742E] = "Working Out",
    [0x01273D3F] = "Working Out",
    -- Bench press, weights, pull-up bars, squat rack, treadmill, exercise bike, gym machines, calisthenics
    [0xEC7A3741] = "Working Out", -- megascenarios Workout
    [0x5536868D] = "Working Out", -- prop_benchpress_lift
    [0x81BDCA66] = "Working Out", -- buddy_prop_benchpress_lift
    [0x39A613EC] = "Working Out", -- prop_workoutbench_flat_dumbbellfly
    [0x895F59EF] = "Working Out", -- prop_workoutbench_flat_dumbbellpress
    [0xAAD69EFE] = "Working Out", -- prop_squatrack_squats
    [0x6CD56DAA] = "Working Out", -- buddy_prop_squatrack_squats
    [0x924F0761] = "Working Out", -- prop_pullupbar_pullup_205cm
    [0x8EC5546E] = "Working Out", -- prop_pullupbar_pullup_240cm
    [0x6E9FDFF8] = "Working Out", -- buddy_prop_pullupbar_pullup
    [0x77B9218D] = "Working Out", -- prop_treadmill
    [0x77702E02] = "Working Out", -- buddy_prop_treadmill
    [0xE8E1BA72] = "Working Out", -- prop_exercisebike
    [0x6327F410] = "Working Out", -- buddy_prop_exercisebike
    [0xF3D744AD] = "Working Out", -- prop_dipbar_dips
    [0x50185161] = "Working Out", -- prop_latpulldown
    [0x5D9AAF26] = "Working Out", -- prop_legpress
    [0xEE1E4403] = "Working Out", -- prop_pectoralfly
    [0x16B31DDD] = "Working Out", -- prop_cablecrossovers
    [0xCE5D1B62] = "Working Out", -- sit_bench_curls_rightarm
    [0xAE721438] = "Working Out", -- sit_bench_curls_leftarm
    [0x1C1FF1BA] = "Working Out", -- stand_curls_botharmsalternating
    [0xF468EA13] = "Working Out", -- stand_barbell_bicepcurls
    [0x66013227] = "Working Out", -- stand_dumbbell_frontraises
    [0xF923C1BB] = "Working Out", -- stand_barbell_deadlift
    [0x21DB11A2] = "Working Out", -- stand_dumbbell_shrug
    [0x71B2E70E] = "Working Out", -- stand_lateralraises
    [0x72CD03E6] = "Working Out", -- stand_squats
    [0x281E9F1E] = "Working Out", -- stand_burpee
    [0x65591ABB] = "Working Out", -- stand_stretch
    [0xD9FB3C93] = "Working Out", -- stand_stretch_arms
    [0xB16F0A09] = "Working Out", -- lean_railing_stretch
    [0x3C488CD6] = "Working Out", -- kneel_pushups_ground
    [0x79245B1C] = "Working Out", -- lying_plank
    [0x30CF8238] = "Working Out", -- lying_ground_situps
    [0x3E3AA593] = "Working Out", -- lying_ground_hipthrusts
    [0xCA0D442A] = "Working Out", -- lying_ground_bicyclecrunches
    -- Yoga, meditation & fishing scenarios
    [0xEF7C9ECA] = "Doing Yoga",  -- sit_ground_yoga
    [0x49A7A885] = "Meditating",  -- sit_ground_meditate
    [0x9BD450A8] = "Fishing",     -- stand_fishing
    [0x48B57901] = "Fishing",     -- sit_armchair_fishing
    [0x34F5D032] = "Fishing",     -- sit_ledge_fishing
    [0xF37E3366] = "Playing Basketball", -- stand_basketball_hold
    [0xF9BC476C] = "Playing Golf",       -- stand_golf_scorecard
    [0xD74B1EF9] = "Playing Golf",       -- stand_golf_longiron
    [0xC7D108B4] = "Playing Golf",       -- stand_golf_shortiron
    [0x15D77D4C] = "Playing Golf",       -- stand_golf_driver
    -- Watching TV (only triggers when actually seated in a watch-TV scenario)
    [0xA16BAC02] = "Watching TV",        -- sit_sofa_middle_watchtv
    [0x2ED39A75] = "Watching TV",        -- sit_sofa_rightside_watchtv
    [0x5932996B] = "Watching TV",        -- sit_bed_watchtv
    [0x40AE8C07] = "Watching TV",        -- DPS_sit_sofa_watchtv
    [0x3265F0F6] = "Watching TV",        -- DPS_sit_sofa_rightside_watchtv
    [0xC5F1A2A9] = "Watching TV",        -- DPS_sit_bed_watchtv
    [0x988BA86E] = "Watching TV",        -- tyrone_lite_sit_sofa_rightside_watchtv
}

-- Verified GTA VI 1.0.2.1 sports weapon & carried prop hashes (ragetools/vi-data weapons.json & items.json)
local SPORTS_WEAPON_BY_HASH: { [number]: string } = {
    [0x2CB4FDBE] = "Playing Basketball", -- WEAPON_SPORTS_BASKETBALL
    [0x665A20B5] = "Playing Basketball", -- prop_am_basketball_01a (item id)
    [0xF71EAF88] = "Fishing",            -- WEAPON_SPORTS_FISHINGROD
    [0x0B7318B4] = "Playing Golf",       -- WEAPON_SPORTS_GOLFCLUB
    [0x359273AB] = "Playing Tennis",     -- WEAPON_SPORTS_TENNIS_RACKET
    [0xD5AC2328] = "Playing Volleyball", -- WEAPON_SPORTS_VOLLEYBALL
    [0x056AB8BD] = "Playing Football",   -- WEAPON_SPORTS_AMERICAN_FOOTBALL
    [0x19B78236] = "Playing Frisbee",    -- WEAPON_SPORTS_FLYING_DISC
}

local CARRIED_SPORT_MODEL_BY_HASH: { [string]: string } = {
    [string.upper(vise.mm3_64("prop_am_basketball_01a"))] = "Playing Basketball", -- prop_am_basketball_01a
    [string.upper(vise.mm3_64("w_sports_basketball_01"))] = "Playing Basketball", -- w_sports_basketball_01
    [string.upper(vise.mm3_64("w_sports_fishingrod_01"))] = "Fishing",            -- w_sports_fishingrod_01
    [string.upper(vise.mm3_64("w_me_golf_driver_01"))] = "Playing Golf",          -- w_me_golf_driver_01
    [string.upper(vise.mm3_64("prop_am_tennis_racket_01a"))] = "Playing Tennis",  -- prop_am_tennis_racket_01a
    [string.upper(vise.mm3_64("prop_am_volleyball_01a"))] = "Playing Volleyball", -- prop_am_volleyball_01a
    [string.upper(vise.mm3_64("w_sports_football_02"))] = "Playing Football",     -- w_sports_football_02
    [string.upper(vise.mm3_64("prop_am_flying_disc_01a"))] = "Playing Frisbee",   -- prop_am_flying_disc_01a
}

-- Verified GTA VI 1.0.2.1 gym & home workout prop models (ragetools/vi-data objects.json: recreational/am_gym)
-- Only matched when held in the player's hands, carried, or attached to the player ped (never from walking past).
local WORKOUT_PROP_MODEL_BY_HASH: { [string]: boolean } = {}
do
    local workout_models: { string } = {
        "prop_am_barbell_01a",
        "prop_am_barbell_01b",
        "prop_am_barbell_01c",
        "prop_am_barbell_03a",
        "prop_am_barbell_04a_anim",
        "prop_am_barbell_benchpress_castiron_01a",
        "prop_am_barbell_benchpress_urethane_01a",
        "prop_am_barbell_deadlift_castiron_01a",
        "prop_am_barbell_deadlift_urethane_01a",
        "prop_am_barbell_hipthrust_01a",
        "prop_am_barbell_hipthrust_urethane_01a",
        "prop_am_barbell_squat_castiron_01a",
        "prop_am_barbell_squat_urethane_01a",
        "prop_am_curl_bar_01a",
        "prop_am_dumbbell_01a",
        "prop_am_dumbbell_01b",
        "prop_am_dumbbell_01c",
        "prop_am_dumbbell_01d",
        "prop_am_dumbbell_01e",
        "prop_am_dumbbell_01f",
        "prop_am_dumbbell_01g",
        "prop_am_dumbbell_01h",
        "prop_am_dumbbell_01i",
        "prop_am_dumbbell_01j",
        "prop_am_dumbbell_01k",
        "prop_am_dumbbell_01l",
        "prop_am_dumbbell_01m",
        "prop_am_dumbbell_01n",
        "prop_am_weight_bell_01a",
        "prop_am_weight_bell_01b",
        "prop_am_weight_bell_01c",
        "prop_am_weight_bell_01d",
        "prop_am_weight_bell_01e",
        "prop_am_weight_bell_01f",
        "prop_am_weight_bench_01a",
        "prop_am_weight_bench_01b",
        "prop_am_weight_bench_01d",
        "prop_am_weight_bench_02a",
        "prop_am_incline_weight_bench_01a",
        "prop_am_upright_bench_01a",
        "prop_am_pullup_bar_02a",
        "prop_am_gym_treadmill_01a",
        "prop_am_exercise_bike_01a",
        "prop_am_lat_pulldown_01a",
        "prop_am_leg_press_01",
        "prop_am_stand_dips_01a",
        "prop_am_stand_squat_01a",
        "prop_am_gym_cable_machine_01a",
        "prop_am_gym_fly_machine_01a",
        "prop_am_leg_extension_01a",
        "prop_am_cross_trainer_01",
        "prop_am_gym_rack_power_01a",
        "prop_am_gym_rack_power_02a",
        "prop_am_weight_squat_01a",
        "prop_am_punching_bag_01a",
        "prop_am_punching_bag_01c",
        "prop_am_punching_bag_yardsale_01a",
    }
    for _, model_name in ipairs(workout_models) do
        WORKOUT_PROP_MODEL_BY_HASH[string.upper(vise.mm3_64(model_name))] = true
    end
end

type AnimDictEntry = {
    dict: number,
    clips: { number },
}

type LabeledAnimEntry = {
    label: string,
    dict: number,
    clips: { number },
}

local function hash_list(items: { any }): { number }
    local out: { number } = {}
    for _, v in ipairs(items) do
        if type(v) == "number" then
            table.insert(out, v)
        else
            table.insert(out, vise.joaat(v :: string))
        end
    end
    return out
end

local function build_anim_entries(groups: { { any } }): { AnimDictEntry }
    local out: { AnimDictEntry } = {}
    for _, grp in ipairs(groups) do
        local dlist = grp[1] :: { any }
        local chashes = hash_list(grp[2] :: { any })
        for _, dv in ipairs(dlist) do
            local dh = if type(dv) == "number" then (dv :: number) else vise.joaat(dv :: string)
            table.insert(out, { dict = dh, clips = chashes })
        end
    end
    return out
end

-- Verified GTA VI 1.0.2.1 playable gym & home workout animation dicts + ped clips (ragetools/vi-data)
-- Includes approach, base, idle variations, and exit clips; gated by HAS_ANIM_DICT_LOADED (~0ms when away).
local GYM_WORKOUT_ANIMS: { AnimDictEntry } = build_anim_entries({
    { { "gameplay@sports@gym@treadmill@base" }, { "fast_ped", "fast_tired_ped", "fast_walk_ped", "fast_walk_tired_ped", "medium_ped", "medium_tired_ped", "slow_ped", "slow_tired_ped", "walk_ped", "walk_tired_ped" } },
    { { "scripted@activities@gym@bench_press@approach" }, { "enter_back_lf", "enter_back_rf", "enter_front_lf", "enter_front_rf", "enter_left_lf", "enter_left_rf", "enter_right_lf", "enter_right_rf", "walk_enter_-00l", "walk_enter_-00r", "walk_enter_-135l", "walk_enter_-135r", "walk_enter_-180l", "walk_enter_-180r", "walk_enter_-45l", "walk_enter_-45r", "walk_enter_-90l", "walk_enter_-90r", "walk_enter_00l", "walk_enter_00r", "walk_enter_135l", "walk_enter_135r", "walk_enter_180l", "walk_enter_180r", "walk_enter_45l", "walk_enter_45r", "walk_enter_90l", "walk_enter_90r" } },
    { { "scripted@activities@gym@bench_press@base" }, { "add_high_effort_end_left_ped", "add_high_effort_end_ped", "add_high_effort_end_right_ped", "add_high_effort_start_ped", "add_low_effort_end_left_ped", "add_low_effort_end_ped", "add_low_effort_end_right_ped", "add_low_effort_start_ped", "add_tired_end_ped", "add_tired_start_ped", "exit_ped", "interrupt_lying_ped", "interrupt_work_ped", "lying_idle_ped", "lying_to_exit_ped", "lying_to_ready_top_ped", "ready_top_to_lying_ped", "stamina_low_to_lying_ped", "stamina_low_to_lying_top_ped", "stand_to_sit_ped", "work_end_rep_high_ped", "work_end_rep_left_ped", "work_end_rep_low_ped", "work_end_rep_right_ped", "work_left_ped", "work_ped", "work_quick_drop_ped", "work_right_ped", "work_tired_ped" } },
    { { "scripted@activities@gym@cable_crossover@base" }, { "add_work_end_ped", "add_work_start_ped", "add_work_tired_end_ped", "add_work_tired_start_ped", "enter_idle_ped", "enter_ped", "exit_ped", "quick_exit_ped", "tired_exit_ped", "work_difficult_ped", "work_end_rep_difficult_ped", "work_end_rep_high_difficult_ped", "work_end_rep_high_tired_ped", "work_end_rep_tired_ped", "work_ped", "work_quick_drop_ped", "work_tired_ped" } },
    { { "scripted@activities@gym@curl_bar@base" }, { "add_work_difficult_end_ped", "add_work_difficult_start_ped", "add_work_end_ped", "add_work_start_ped", "add_work_tired_end_ped", "add_work_tired_start_ped", "enter_idle_ped", "enter_ped", "exit_high_ped", "exit_low_ped", "exit_tired_ped", "work_difficult_ped", "work_end_rep_low_ped", "work_end_rep_low_tired_ped", "work_ped", "work_tired_ped" } },
    { { "scripted@activities@gym@dead_lift@base" }, { "add_work_difficult_end_ped", "add_work_difficult_start_ped", "add_work_end_ped", "add_work_start_ped", "add_work_tired_end_ped", "add_work_tired_start_ped", "enter_idle_exit_ped", "enter_idle_ped", "enter_ped", "enter_to_ready_ped", "exit_interrupt_ped", "exit_work_end_ped", "exit_work_mid_ped", "exit_work_start_ped", "work_difficult_ped", "work_ped", "work_quick_drop_ped", "work_tired_ped" } },
    { { "scripted@activities@gym@dips@approach" }, { "bb_enter_00l_ped", "bb_enter_00r_ped", "stand_enter_-135l_ped", "stand_enter_-135r_ped", "stand_enter_-45l_ped", "stand_enter_-45r_ped", "stand_enter_-90l_ped", "stand_enter_-90r_ped", "stand_enter_00l_ped", "stand_enter_00r_ped", "stand_enter_135l_ped", "stand_enter_135r_ped", "stand_enter_45l_ped", "stand_enter_45r_ped", "stand_enter_90l_ped", "stand_enter_90r_ped" } },
    { { "scripted@activities@gym@dips@base" }, { "add_work_end_ped", "add_work_start_ped", "add_work_tired_end_ped", "add_work_tired_start_ped", "enter_162_ped", "enter_202_ped", "enter_idle_ped", "enter_ped", "exit_162_ped", "exit_202_ped", "exit_idle_ped", "exit_low_ped", "exit_ped", "mid_quick_exit_ped", "quick_exit_ped", "work_difficult_ped", "work_end_rep_low_ped", "work_ped", "work_tired_ped" } },
    { { "scripted@activities@gym@dips@idle_variations" }, { "idle_var_01_ped", "idle_var_02_ped", "idle_var_03_ped", "idle_var_04_ped", "idle_var_05_ped", "idle_var_06_ped", "idle_var_07_ped" } },
    { { "scripted@activities@gym@dumbbell@arm_curls@stand@base" }, { "add_high_effort_end_both_ped", "add_high_effort_end_l_ped", "add_high_effort_end_r_ped", "add_high_effort_start_ped", "add_low_effort_end_both_ped", "add_low_effort_end_l_ped", "add_low_effort_end_r_ped", "add_low_effort_start_ped", "add_tired_end_both_ped", "add_tired_end_l_ped", "add_tired_end_r_ped", "add_tired_start_ped", "exit_ped", "quick_exit_ped", "ready_ped", "stand_idle_dumbbells_ped", "tired_ped", "work_both_ped", "work_l_ped", "work_left_to_right_ped", "work_r_ped", "work_right_to_left_ped" } },
    { { "scripted@activities@gym@dumbbell@general@stand@approach" }, { "enter_idle_ped", "enter_idle_short_ped", "exit_from_idle_carousel_ped", "exit_idle_ped", "stand_enter_high_0_rf_ped", "stand_enter_low_0_rf_ped", "stand_enter_mid_0_rf_ped", "stand_exit_high_0_rf_ped", "stand_exit_low_0_rf_ped", "stand_exit_mid_0_rf_ped" } },
    { { "scripted@activities@gym@dumbbell@general@stand@idle" }, { "idle_grip_hold_ped", "idle_ped" } },
    { { "scripted@activities@gym@dumbbell@general@stand@idle_variations" }, { "enter_rack_idle_dumbbells_a_ped", "enter_rack_idle_dumbbells_b_ped", "enter_rack_idle_dumbbells_c_ped", "enter_rack_idle_dumbbells_d_ped", "enter_rack_idle_dumbbells_e_ped", "enter_rack_idle_dumbbells_f_ped" } },
    { { "scripted@activities@gym@dumbbell@shoulder_press@standing@base" }, { "add_difficult_end_l_ped", "add_difficult_end_ped", "add_difficult_end_r_ped", "add_difficult_start_l_ped", "add_difficult_start_ped", "add_difficult_start_r_ped", "add_easy_end_l_ped", "add_easy_end_ped", "add_easy_end_r_ped", "add_easy_start_l_ped", "add_easy_start_ped", "add_easy_start_r_ped", "add_tired_end_l_ped", "add_tired_end_ped", "add_tired_end_r_ped", "add_tired_start_l_ped", "add_tired_start_ped", "add_tired_start_r_ped", "idle_ped", "idle_to_ready_ped", "idle_to_standing_ped", "interrupt_ped", "ready_ped", "ready_tired_ped", "ready_to_idle_ped", "standing_idle_enter_ped", "standing_to_idle_ped", "work_l_ped", "work_l_to_r_ped", "work_ped", "work_r_ped", "work_r_to_l_ped" } },
    { { "scripted@activities@gym@exercise_bike@approach" }, { "left_lf_45_enter_bwd_ped", "left_lf_45_enter_fwd_ped", "left_lf_enter_bwd_ped", "left_lf_enter_fwd_ped", "left_rf_45_enter_bwd_ped", "left_rf_45_enter_fwd_ped", "left_rf_enter_bwd_ped", "left_rf_enter_fwd_ped", "right_lf_45_enter_bwd_ped", "right_lf_45_enter_fwd_ped", "right_lf_enter_bwd_ped", "right_lf_enter_fwd_ped", "right_rf_45_enter_bwd_ped", "right_rf_45_enter_fwd_ped", "right_rf_enter_bwd_ped", "right_rf_enter_fwd_ped", "stand_enter_-00l_ped", "stand_enter_-00r_ped", "stand_enter_-135l_ped", "stand_enter_-135r_ped", "stand_enter_-180l_ped", "stand_enter_-180r_ped", "stand_enter_-45l_ped", "stand_enter_-45r_ped", "stand_enter_-90l_ped", "stand_enter_-90r_ped", "stand_enter_00l_ped", "stand_enter_00r_ped", "stand_enter_135l_ped", "stand_enter_135r_ped", "stand_enter_180l_ped", "stand_enter_180r_ped", "stand_enter_45l_ped", "stand_enter_45r_ped", "stand_enter_90l_ped", "stand_enter_90r_ped", "walk_enter_-00l_ped", "walk_enter_-00r_ped", "walk_enter_-135l_ped", "walk_enter_-135r_ped", "walk_enter_-180l_ped", "walk_enter_-180r_ped", "walk_enter_-45l_ped", "walk_enter_-45r_ped", "walk_enter_-90l_ped", "walk_enter_-90r_ped", "walk_enter_00l_ped", "walk_enter_00r_ped", "walk_enter_135l_ped", "walk_enter_135r_ped", "walk_enter_180l_ped", "walk_enter_180r_ped", "walk_enter_45l_ped", "walk_enter_45r_ped", "walk_enter_90l_ped", "walk_enter_90r_ped" } },
    { { "scripted@activities@gym@exercise_bike@base" }, { "adjust_resistance_ped", "enter_ped", "exit_ped", "exit_right_ped", "exit_tired_ped", "exit_tired_right_ped", "interrupt_ped", "pedal_high_effort_ped", "pedal_normal_add_ped", "pedal_normal_ped", "pedal_tired_add_ped", "pedal_tired_ped", "ready_idle_ped", "ready_intro_ped", "ready_tired_idle_ped", "stand_pedal_enter_ped", "stand_pedal_exit_ped", "stand_pedal_ped" } },
    { { "scripted@activities@gym@fly_machine@base" }, { "add_work_end_ped", "add_work_start_ped", "add_work_tired_end_ped", "add_work_tired_start_ped", "enter_idle_ped", "enter_ped", "exit_ped", "tired_exit_ped", "work_difficult_ped", "work_ped", "work_tired_ped" } },
    { { "scripted@activities@gym@hip_thrusters@base" }, { "add_work_difficult_end_ped", "add_work_difficult_start_ped", "add_work_end_ped", "add_work_start_ped", "add_work_tired_end_ped", "add_work_tired_start_ped", "enter_idle_ped", "enter_idle_to_ready_ped", "enter_ped", "exit_from_enter_idle_ped", "ready_idle_to_enter_idle_ped", "tired_exit_ped", "work_difficult_ped", "work_end_rep_high_ped", "work_end_rep_low_ped", "work_ped", "work_quick_drop_ped", "work_tired_ped" } },
    { { "scripted@activities@gym@hip_thrusters@idle_var" }, { "idle_var01_ped" } },
    { { "scripted@activities@gym@kettle_bell@swings@approach" }, { "enter_lf_ped", "enter_rf_ped" } },
    { { "scripted@activities@gym@kettle_bell@swings@base" }, { "enter_heavy_ped", "enter_idle_heavy_ped", "enter_idle_ped", "enter_idle_to_work_heavy_ped", "enter_idle_to_work_ped", "enter_ped", "exit_heavy_ped", "exit_ped", "exit_tired_heavy_ped", "exit_tired_ped", "pre_enter_ped", "ready_idle_heavy_ped", "ready_idle_ped", "ready_idle_to_enter_idle_heavy_ped", "ready_idle_to_enter_idle_ped", "ready_idle_to_work_heavy_ped", "ready_idle_to_work_ped", "work_difficult_high_heavy_ped", "work_difficult_high_ped", "work_difficult_low_heavy_ped", "work_difficult_low_ped", "work_difficult_mid_heavy_ped", "work_difficult_mid_ped", "work_high_heavy_ped", "work_high_ped", "work_high_to_enter_idle_heavy_ped", "work_high_to_enter_idle_ped", "work_high_to_enter_idle_tired_heavy_ped", "work_high_to_enter_idle_tired_ped", "work_low_heavy_ped", "work_low_ped", "work_low_to_enter_idle_heavy_ped", "work_low_to_enter_idle_ped", "work_low_to_enter_idle_tired_heavy_ped", "work_low_to_enter_idle_tired_ped", "work_mid_heavy_ped", "work_mid_ped", "work_mid_to_enter_idle_heavy_ped", "work_mid_to_enter_idle_ped", "work_mid_to_enter_idle_tired_heavy_ped", "work_mid_to_enter_idle_tired_ped", "work_swing_up_high_heavy_ped", "work_swing_up_high_ped", "work_swing_up_low_heavy_ped", "work_swing_up_low_ped", "work_swing_up_mid_heavy_ped", "work_swing_up_mid_ped", "work_tired_high_heavy_ped", "work_tired_high_ped", "work_tired_low_heavy_ped", "work_tired_low_ped", "work_tired_mid_heavy_ped", "work_tired_mid_ped", "work_to_enter_idle_heavy_ped", "work_to_enter_idle_ped", "work_to_enter_idle_tired_ped", "work_to_ready_idle_heavy_ped", "work_to_ready_idle_ped", "work_to_ready_idle_quick_heavy_ped", "work_to_ready_idle_quick_ped" } },
    { { "scripted@activities@gym@lat_pulldown@base" }, { "add_work_end_ped", "add_work_start_ped", "add_work_tired_end_ped", "add_work_tired_start_ped", "enter_idle_ped", "enter_ped", "exit_ped", "tired_exit_ped", "work_difficult_ped", "work_end_rep_low_ped", "work_ped", "work_quick_drop_ped", "work_tired_ped" } },
    { { "scripted@activities@gym@leg_extension@base" }, { "add_work_difficult_end_ped", "add_work_difficult_start_ped", "add_work_end_ped", "add_work_start_ped", "add_work_tired_end_ped", "add_work_tired_start_ped", "enter_idle_ped", "enter_ped", "exit_ped", "tired_exit_ped", "work_difficult_ped", "work_ped", "work_quick_drop_ped", "work_tired_ped" } },
    { { "scripted@activities@gym@leg_extension@idle_var" }, { "idle_var01_ped", "idle_var02_ped" } },
    { { "scripted@activities@gym@leg_press@approach" }, { "enter_left_lf_ped", "enter_left_ped", "enter_left_rf_ped", "enter_right_lf_ped", "enter_right_ped", "enter_right_rf_ped" } },
    { { "scripted@activities@gym@leg_press@base" }, { "add_work_difficult_end_ped", "add_work_difficult_start_ped", "add_work_end_ped", "add_work_start_ped", "add_work_tired_end_ped", "add_work_tired_start_ped", "enter_idle_ped", "enter_ped", "exit_from_enter_idle_ped", "exit_from_enter_idle_right_ped", "exit_from_enter_idle_tired_ped", "exit_from_enter_idle_tired_right_ped", "idle_to_ready_ped", "ready_idle_to_enter_idle_ped", "work_difficult_ped", "work_ped", "work_quick_drop_ped", "work_tired_ped" } },
    { { "scripted@activities@gym@pullups@approach" }, { "stand_enter_-45l_ped", "stand_enter_-45r_ped", "stand_enter_00l_ped", "stand_enter_00r_ped", "stand_enter_45l_ped", "stand_enter_45r_ped", "stand_enter_near_-45l_ped", "stand_enter_near_-45r_ped", "stand_enter_near_00l_ped", "stand_enter_near_00r_ped", "stand_enter_near_45l_ped", "stand_enter_near_45r_ped" } },
    { { "scripted@activities@gym@pullups@male@base" }, { "add_work_end_ped", "add_work_start_ped", "add_work_tired_end_ped", "add_work_tired_start_ped", "enter_162_high_bar_ped", "enter_162_mid_bar_ped", "enter_202_high_bar_ped", "enter_202_mid_bar_ped", "enter_ped", "exit_162_high_bar_ped", "exit_162_mid_bar_ped", "exit_202_high_bar_ped", "exit_202_mid_bar_ped", "exit_ped", "from_top_exit_162_high_bar_ped", "from_top_exit_162_mid_bar_ped", "from_top_exit_202_high_bar_ped", "from_top_exit_202_mid_bar_ped", "mid_quick_exit_ped", "quick_exit_ped", "work_difficult_ped", "work_ped", "work_tired_ped" } },
    { { "scripted@activities@gym@squat@base" }, { "add_work_difficult_end_ped", "add_work_difficult_start_ped", "add_work_end_ped", "add_work_start_ped", "add_work_tired_end_ped", "add_work_tired_start_ped", "enter_idle_ped", "enter_ped", "enter_to_ready_ped", "exit_from_rack_ped", "exit_ped", "exit_tired_ped", "qucik_exit_ped", "work_difficult_ped", "work_end_rep_high_ped", "work_end_rep_low_ped", "work_ped", "work_quick_drop_ped", "work_tired_ped" } },
    { { "scripted@activities@gym@treadmill@base" }, { "button_press_to_ready_ped", "exit_run_fast_ped", "exit_run_slow_ped", "exit_walk_fast_ped", "exit_walk_slow_ped", "fast_difficult_ped", "fast_exit_ped", "fast_exit_to_walk_ped", "fast_fail_rhythm_ped", "fast_ped", "fast_tired_ped", "interrupt_work_fast_ped", "interrupt_work_ped", "interrupt_work_to_walk_ped", "jog_press_button_ped", "medium_difficult_ped", "medium_fail_rhythm_ped", "medium_ped", "medium_tired_ped", "ready_difficult_ped", "ready_enter_ped", "ready_exit_ped", "ready_idle_button_press_ped", "ready_idle_ped", "ready_idle_to_exit_ped", "ready_ped", "ready_press_button_ped", "ready_tired_ped", "run_ready_enter_ped", "slow_difficult_ped", "slow_fail_rhythm_ped", "slow_ped", "slow_tired_ped", "sprint_press_button_ped", "walk_fail_rhythm_ped", "walk_press_button_ped", "walk_slow_fail_rhythm_ped" } },
    { { "scripted@activities@gym@tyre_lift@base" }, { "left_add_idle_end", "left_add_idle_start", "left_add_tired_end", "left_add_tired_start", "left_enter", "left_exit_high_no_push_over", "left_exit_high_reset", "left_exit_high_with_push_over", "left_exit_low", "left_exit_mid", "left_exit_mid_reset", "left_ready_idle", "left_work", "left_work_difficult", "left_work_tired", "right_add_idle_end", "right_add_idle_start", "right_add_tired_end", "right_add_tired_start", "right_enter", "right_exit_high_no_push_over", "right_exit_high_reset", "right_exit_high_with_push_over", "right_exit_low", "right_exit_mid", "right_exit_mid_reset", "right_ready_idle", "right_work", "right_work_difficult", "right_work_tired", "walk_fast_left_to_right", "walk_fast_right_to_left" } },
    { { 0xC63D87E1 }, { 0x06BCB3FE, 0xEED62018, 0xCA4502BA, 0xD66540EA, 0x0194EB10, 0x1C23EB59, 0xF0D71DC4, 0xD5305B6F, 0xF6669538, 0x7AB81C9E, 0x5616B96E, 0xE420EB45, 0xCDFE06D5, 0x390101C3, 0xC3A300A9, 0x0439A80D, 0xE794C9FC, 0x67E89CB0, 0xA5AB0B29, 0xA28B7561, 0x48CCDF16, 0x36D3DE62, 0x71AE1EE1, 0xAE218277, 0xA824B2D1, 0xCF37B023, 0x94790E48, 0x20C89296, 0x4CEE7972, 0x8DE399D0, 0x7ABECD86, 0x96652A4E, 0x37FD4CEA } }, -- home workout
    { { 0x24D4E43D }, { 0xBC264A82, 0x24ED08D8, 0xAF9BB880, 0xEF0416AD, 0x54473C76, 0x9D3710B2, 0x3A3F6260 } }, -- home workout
    { { 0x3254B6B4 }, { 0xFA84C3FC, 0xBC264A82, 0x24ED08D8 } }, -- home workout
    { { 0xAF9CC418 }, { 0xF580D42F, 0x692085F3, 0xA3EED520, 0xCAB6F877, 0x3E6A72B9, 0x349FFB5E, 0x0C84ACC8, 0x4DFE9D39, 0x39CBF242, 0x7DEC5335, 0xEA73C7BC, 0x510341EF, 0x6049629F, 0xAC5B1029, 0xA0653F9D } }, -- home workout
})

-- Verified GTA VI 1.0.2.1 punching bag melee dicts (polled at 4 Hz so brief jabs count as Working Out)
local PUNCHING_BAG_ANIMS: { AnimDictEntry } = build_anim_entries({
    { { "gameplay@melee@unarmed@chr_base_female@vs_punching_bag" }, { "gym_bag_att_ra_frontkick_v1", "gym_bag_att_ra_hook_v1", "gym_bag_att_ra_hookbody_v1", "gym_bag_att_ra_jab_v1", "gym_bag_att_ra_jab_v1_followup_a", "gym_bag_att_ra_jab_v1_followup_b", "gym_bag_att_ra_jab_v1_followup_c", "gym_bag_att_ra_sidekick_v1", "gym_bag_att_ra_sidekick_v1_followup_a", "gym_bag_att_ra_straight_v1", "gym_bag_att_rb_hook_v1", "gym_bag_att_rb_hookbody_v1" } },
    { { "gameplay@melee@unarmed@chr_base_male@vs_punching_bag" }, { "att_combo_d1_ra_hook_hook_mid_v1", "att_combo_d2_rb_jab_jab_high_v1", "att_combo_d2_rb_jab_straight_high_v1", "att_combo_d2_rb_jab_straight_high_v2", "att_d1_ra_elbow_high_v1", "att_d1_ra_hook_high_v1", "att_d1_ra_uppercut_high_v1", "att_d1_ra_uppercut_mid_v1", "att_d2_heavy_ra_hook_mid_v1", "att_d2_ra_hook_high_v1", "att_d2_ra_hook_mid_v1", "att_d2_ra_jumppunch_high_v1", "att_d2_ra_straight_high_v1", "att_d2_rb_combo_high_v1", "att_d2_rb_hook_high_v1", "att_d2_rb_hook_high_v2", "att_d2_rb_jab_high_v1", "att_d2_rb_jab_high_v2", "att_d2_rb_jab_high_v3", "att_d2_rb_uppercut_high_v1", "att_strafe_d2_left_hook_high_v1", "att_strafe_d2_left_hook_mid_v1", "att_strafe_d2_right_hook_high_v1", "att_strafe_d2_right_hook_mid_v1" } },
})

-- Verified GTA VI 1.0.2.1 shop, grooming, wardrobe, gun locker, stash, and refueling animations
local INTERACTION_ANIMS: { LabeledAnimEntry } = {}
do
    local raw_interactions: { { any } } = {
        { "Getting a Tattoo", { "scripted@businesses@store@generic@tattoos@ho_par_tattoo_ig1_partner_switch" }, { "jason_enter_jason", "jason_enter_lucia", "jason_left_enter_jason", "jason_left_enter_lucia", "lucia_enter_jason", "lucia_enter_lucia", "lucia_right_enter_jason", "lucia_right_enter_lucia" } },
        { "Getting a Tattoo", { "scripted@businesses@store@generic@tattoos@shp_ts_ig1_tattoo_sequence@jason" }, { "jason_idle_jason", "jason_idle_transition_jason", "jason_left_enter_jason", "jason_left_exit_jason", "jason_right_enter_jason", "jason_right_exit_jason" } },
        { "Getting a Tattoo", { "scripted@businesses@store@generic@tattoos@shp_ts_ig1_tattoo_sequence@jason@arms" }, { "jason_left_arm_hand_transition_jason", "jason_left_arm_inner_transition_jason", "jason_left_arm_outer_transition_jason", "jason_right_arm_hand_transition_jason", "jason_right_arm_inner_transition_jason", "jason_right_arm_outer_transition_jason", "left_arm_hand_idle_jason", "left_arm_hand_jason", "left_arm_inner_idle_jason", "left_arm_inner_jason", "left_arm_outer_idle_jason", "left_arm_outer_jason", "left_arm_upper_idle_jason", "left_arm_upper_jason", "left_idle_to_upperarm_outer_jason", "right_arm_hand_idle_jason", "right_arm_hand_jason", "right_arm_inner_idle_jason", "right_arm_inner_jason", "right_arm_outer_idle_jason", "right_arm_outer_jason", "right_arm_upper_idle_jason", "right_arm_upper_jason", "right_idle_to_upperarm_outer_jason" } },
        { "Getting a Tattoo", { "scripted@businesses@store@generic@tattoos@shp_ts_ig1_tattoo_sequence@jason@legs" }, { "jason_left_leg_inner_idle_jason", "jason_left_leg_inner_transition_jason", "jason_left_leg_outer_idle_jason", "jason_left_leg_outer_transition_jason", "jason_legs_down_transition_lucia", "jason_legs_up_idle_jason", "jason_legs_up_transition_jason", "jason_right_leg_inner_idle_jason", "jason_right_leg_inner_transition_jason", "jason_right_leg_outer_idle_jason", "jason_right_leg_outer_transition_jason", "jason_sits_up_transition_lucia", "left_leg_inner_jason", "left_leg_outer_jason", "legs_down_transition_f_jason", "legs_down_transition_f_lucia", "legs_down_transition_m_jason", "right_leg_inner_jason", "right_leg_outer_jason", "sits_up_transition_f_jason", "sits_up_transition_f_lucia", "sits_up_transition_m_jason" } },
        { "Getting a Tattoo", { "scripted@businesses@store@generic@tattoos@shp_ts_ig1_tattoo_sequence@jason@torso" }, { "jason_back_idle_jason", "jason_back_transition_jason", "jason_left_side_idle_jason", "jason_left_side_transition_jason", "jason_lying_front_transition_jason", "jason_lying_idle_jason", "jason_right_side_idle_jason", "jason_right_side_transition_jason", "jason_torso_-90_jason", "jason_torso_90_jason", "jason_torso_jason" } },
        { "Getting a Tattoo", { "scripted@businesses@store@generic@tattoos@shp_ts_ig1_tattoo_sequence@lucia" }, { "lucia_idle_lucia", "lucia_idle_transition_lucia", "lucia_left_enter_lucia", "lucia_left_exit_lucia", "lucia_right_enter_lucia", "lucia_right_exit_lucia" } },
        { "Getting a Tattoo", { "scripted@businesses@store@generic@tattoos@shp_ts_ig1_tattoo_sequence@lucia@arms" }, { "left_arm_hand_idle_lucia", "left_arm_hand_lucia", "left_arm_inner_idle_lucia", "left_arm_inner_lucia", "left_arm_outer_idle_lucia", "left_arm_outer_lucia", "left_arm_upper_idle_lucia", "left_arm_upper_lucia", "lucia_left_arm_inner_to_forearm_outer_lucia", "lucia_left_arm_inner_to_upperarm_outer_lucia", "lucia_left_forearm_outer_to_arm_inner_lucia", "lucia_left_forearm_outer_to_upperarm_outer_lucia", "lucia_left_idle_to_arm_hand_lucia", "lucia_left_idle_to_arm_inner_lucia", "lucia_left_idle_to_forearm_outer_lucia", "lucia_left_idle_to_upperarm_outer_lucia", "lucia_left_upperarm_outer_to_arm_inner_lucia", "lucia_left_upperarm_outer_to_forearm_outer_lucia", "lucia_right_arm_inner_to_forearm_outer_lucia", "lucia_right_arm_inner_to_upperarm_outer_lucia", "lucia_right_forearm_outer_to_arm_inner_lucia", "lucia_right_forearm_outer_to_upperarm_outer_lucia", "lucia_right_idle_to_arm_hand_lucia", "lucia_right_idle_to_arm_inner_lucia", "lucia_right_idle_to_forearm_outer_lucia", "lucia_right_idle_to_upperarm_outer_lucia", "lucia_right_upperarm_outer_to_arm_inner_lucia", "lucia_right_upperarm_outer_to_forearm_outer_lucia", "right_arm_hand_idle_lucia", "right_arm_hand_lucia", "right_arm_inner_idle_lucia", "right_arm_inner_lucia", "right_arm_outer_idle_lucia", "right_arm_outer_lucia", "right_arm_upper_idle_lucia", "right_arm_upper_lucia" } },
        { "Getting a Tattoo", { "scripted@businesses@store@generic@tattoos@shp_ts_ig1_tattoo_sequence@lucia@legs" }, { "left_inner_and_right_outer_lucia", "legs_down_transition_f_lucia", "legs_down_transition_m_lucia", "lucia_idle_lucia", "lucia_left_leg_inner_and_right_leg_outer_idle_lucia", "lucia_left_leg_inner_and_right_leg_outer_transition_lucia", "lucia_legs_down_transition_lucia", "lucia_legs_up_idle_lucia", "lucia_legs_up_transition_lucia", "lucia_right_leg_inne_and_left_leg_outer_transition_lucia", "lucia_right_leg_inner_and_left_leg_outer_idle_lucia", "lucia_right_leg_inner_and_left_leg_outer_transition_lucia", "lucia_sits_up_transition_lucia", "right_inner_and_left_outer_lucia", "sits_up_transition_f_lucia", "sits_up_transition_m_lucia" } },
        { "Getting a Tattoo", { "scripted@businesses@store@generic@tattoos@shp_ts_ig1_tattoo_sequence@lucia@torso" }, { "back_transition_lucia", "front_transition_lucia", "left_side_transition_lucia", "lucia_back_idle_lucia", "lucia_idle_lucia", "lucia_left_side_idle_lucia", "lucia_lying_front_idle_lucia", "lucia_right_side_idle_lucia", "lucia_torso_-90_lucia", "lucia_torso_90_lucia", "lucia_torso_lucia", "right_side_transition_lucia" } },
        { "Getting a Haircut", { "scripted@businesses@store@generic@hairdresser" }, { "jason_admiring_idle_jason", "jason_base_idle_jason", "jason_left_enter_jason", "jason_left_exit_jason", "jason_right_enter_jason", "jason_right_exit_jason", "lucia_admiring_idle_lucia", "lucia_base_idle_lucia", "lucia_left_enter_lucia", "lucia_left_exit_lucia", "lucia_right_enter_lucia", "lucia_right_exit_lucia" } },
        { "Getting a Haircut", { "scripted@businesses@store@generic@hairdresser@inspect" }, { "jason_left_lower_to_right_upper_jason", "jason_right_lower_to_left_upper_jason", "lucia_left_lower_to_right_upper_lucia", "lucia_right_lower_to_left_upper_lucia" } },
        { "Getting Nails Done", { "scripted@businesses@store@generic@nail" }, { "idle_lucia", "left_enter_lucia", "left_exit_lucia", "left_hand_down_lucia", "left_hand_left_to_right_lucia", "left_hand_turn_down_lucia", "left_hand_turn_up_lucia", "left_hand_up_lucia", "left_hand_up_to_down_lucia", "left_inspect_idle_lucia", "right_enter_lucia", "right_exit_lucia" } },
        { "Getting Nails Done", { "scripted@businesses@store@generic@nail@prototype" }, { "nail_enter_lucia", "nail_exit_lucia", "nail_loop1_lucia", "nail_loop2_lucia" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@story000@jason@stand@lhand", "scripted@businesses@shop@clothing_interaction@story000@jason@stand@lhand_rf", "scripted@businesses@shop@clothing_interaction@story000@jason@stand@rhand", "scripted@businesses@shop@clothing_interaction@story000@jason@stand@rhand_lf", "scripted@businesses@shop@clothing_interaction@story000@lucia@stand@lhand", "scripted@businesses@shop@clothing_interaction@story000@lucia@stand@lhand_rf", "scripted@businesses@shop@clothing_interaction@story000@lucia@stand@rhand", "scripted@businesses@shop@clothing_interaction@story000@lucia@stand@rhand_lf" }, { "sweep", "sweep_high", "sweep_low" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@story000@jason@stand@back", "scripted@businesses@shop@clothing_interaction@story000@lucia@stand@back" }, { "sweep" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@story000@jason@stand@bl", "scripted@businesses@shop@clothing_interaction@story000@lucia@stand@bl" }, { "bl_to_br", "bl_to_fl", "bl_to_head", "bl_to_idle", "bl_to_larm", "bl_to_rarm", "bl_to_rfoot", "sweep" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@story000@jason@stand@fl", "scripted@businesses@shop@clothing_interaction@story000@lucia@stand@fl" }, { "fl_to_bl", "fl_to_fr", "fl_to_head", "fl_to_idle", "fl_to_larm", "fl_to_rarm", "fl_to_rfoot", "idle_to_fl", "sweep" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@story000@jason@stand@head", "scripted@businesses@shop@clothing_interaction@story000@lucia@stand@head" }, { "head_to_fr", "head_to_idle", "head_to_rfoot", "idle_to_head", "sweep", "sweep_high", "sweep_low" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@story000@jason@stand@idle", "scripted@businesses@shop@clothing_interaction@story000@lucia@stand@idle" }, { "idle" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@story000@jason@stand@larm_rf", "scripted@businesses@shop@clothing_interaction@story000@lucia@stand@larm_rf" }, { "larm_rf_to_idle", "larm_rf_to_larm", "larm_rf_to_rarm", "sweep", "sweep_high", "sweep_low" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@story000@jason@stand@rarm", "scripted@businesses@shop@clothing_interaction@story000@lucia@stand@rarm" }, { "idle_to_rarm", "rarm_to_fl", "rarm_to_fr", "rarm_to_idle", "rarm_to_larm_rf", "rarm_to_rfoot", "sweep", "sweep_high", "sweep_low" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@story000@jason@stand@rarm_lf", "scripted@businesses@shop@clothing_interaction@story000@lucia@stand@rarm_lf" }, { "rarm_lf_to_idle", "rarm_lf_to_larm", "rarm_lf_to_rarm", "sweep", "sweep_high", "sweep_low" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@story000@jason@stand@rfoot", "scripted@businesses@shop@clothing_interaction@story000@lucia@stand@rfoot" }, { "idle_to_rfoot", "rfoot_idle", "rfoot_idle_to_sweep", "rfoot_sweep_to_rfoot_idle", "rfoot_to_fl", "rfoot_to_fr", "rfoot_to_head", "rfoot_to_idle", "rfoot_to_larm", "rfoot_to_rarm", "sweep", "sweep_high", "sweep_low" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@story000@lucia@stand@rfoot_hh", "scripted@businesses@shop@clothing_interaction@story000@lucia@stand@rfoot_mh" }, { "rfoot_idle_to_sweep", "rfoot_sweep_to_rfoot_idle", "sweep" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@jason" }, { "base", "belt_jason", "enter_center_jason", "enter_left_jason", "enter_right_jason", "feet_left_back_jason", "feet_left_side_jason", "feet_right_back_jason", "feet_right_enter_jason", "feet_right_idle_jason", "feet_right_side_jason", "feet_right_sweep_jason", "fullbody_inspect_-180_back_jason", "fullbody_inspect_-90_back_jason", "fullbody_inspect_-90_front_jason", "fullbody_inspect_-90_jason", "fullbody_inspect_180_back_full_jason", "fullbody_inspect_180_back_jason", "fullbody_inspect_180_partial_jason", "fullbody_inspect_90_back_jason", "fullbody_inspect_90_front_jason", "fullbody_inspect_90_jason", "fullbody_inspect_enter_left_back_-45_jason", "fullbody_inspect_enter_left_back_-45_look_left_jason", "fullbody_inspect_enter_left_back_-45_look_right_jason", "fullbody_inspect_enter_left_back_-90_jason", "fullbody_inspect_enter_left_back_-90_look_left_jason", "fullbody_inspect_enter_left_back_-90_look_right_jason", "fullbody_inspect_enter_left_front_-45_jason", "fullbody_inspect_enter_left_front_-90_jason", "fullbody_inspect_enter_right_back_45_jason", "fullbody_inspect_enter_right_back_45_look_left_jason", "fullbody_inspect_enter_right_back_45_look_right_jason", "fullbody_inspect_enter_right_back_90_jason", "fullbody_inspect_enter_right_back_90_look_left_jason", "fullbody_inspect_enter_right_back_90_look_right_jason", "fullbody_inspect_enter_right_front_45_jason", "fullbody_inspect_enter_right_front_90_jason", "fullbody_inspect_exit_left_back_-45_jason", "fullbody_inspect_exit_left_back_-90_jason", "fullbody_inspect_exit_left_front_-45_jason", "fullbody_inspect_exit_left_front_-90_jason", "fullbody_inspect_exit_right_back_45_jason", "fullbody_inspect_exit_right_back_90_jason", "fullbody_inspect_exit_right_front_45_jason", "fullbody_inspect_exit_right_front_90_jason", "fullbody_inspect_idle_back_jason", "fullbody_inspect_idle_back_look_left_jason", "fullbody_inspect_idle_back_look_neutral_jason", "fullbody_inspect_idle_back_look_right_jason", "fullbody_inspect_idle_front_jason", "fullbody_inspect_idle_left_back_-45_jason", "fullbody_inspect_idle_left_back_-90_jason", "fullbody_inspect_idle_left_front_-45_jason", "fullbody_inspect_idle_left_front_-90_jason", "fullbody_inspect_idle_right_back_45_jason", "fullbody_inspect_idle_right_back_90_jason", "fullbody_inspect_idle_right_front_45_jason", "fullbody_inspect_idle_right_front_90_jason", "fullbody_inspect_intro_-180_jason", "fullbody_inspect_intro_-90_jason", "fullbody_inspect_intro_180_back_jason", "fullbody_inspect_intro_90_back_jason", "fullbody_inspect_shift_to_-0_front_jason", "fullbody_inspect_shift_to_-180_back_jason", "fullbody_inspect_shift_to_-90_back_jason", "fullbody_inspect_shift_to_-90_front_jason", "fullbody_inspect_shift_to_0_front_jason", "fullbody_inspect_shift_to_180_back_jason", "fullbody_inspect_shift_to_90_back_jason", "fullbody_inspect_shift_to_90_front_jason", "fullbody_inspect_turn_180_back_jason", "fullbody_inspect_turn_180_front_jason", "fullbody_inspect_turn_180_front_look_left_jason", "fullbody_inspect_turn_180_front_look_right_jason", "fullbody_inspect_turn_full_back_look_left_jason", "fullbody_inspect_turn_full_back_look_right_jason", "fullbody_inspect_turn_full_front_jason", "hat_jason", "head_down_left_jason", "head_down_right_jason", "head_up_left_jason", "head_up_right_jason", "idle_jason", "necklace_jason", "pant_jason", "phone_jason", "ring_lefthand_jason", "ring_righthand_jason", "shirt_jason", "shoes_jason", "watch_enter_lefthand_jason", "watch_enter_righthand_jason", "watch_exit_back_lefthand_jason", "watch_exit_back_righthand_jason", "watch_exit_front_lefthand_jason", "watch_exit_front_righthand_jason", "watch_idle_01_lefthand_jason", "watch_idle_01_righthand_jason", "watch_idle_02_lefthand_jason", "watch_idle_02_righthand_jason", "watch_idle_03_lefthand_jason", "watch_idle_03_righthand_jason", "watch_lefthand_jason", "watch_righthand_jason", "watch_turn_back_lefthand_jason", "watch_turn_back_righthand_jason", "watch_turn_front_lefthand_jason", "watch_turn_front_righthand_jason", "watch_turn_lefthand_jason", "watch_turn_righthand_jason" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@lucia" }, { "base", "belt_lucia", "earring_lucia", "enter_center_lucia", "enter_left_lucia", "enter_right_lucia", "feet_left_back_lucia", "feet_left_side_lucia", "feet_right_back_lucia", "feet_right_enter_lucia", "feet_right_idle_lucia", "feet_right_side_lucia", "feet_right_sweep_lucia", "fullbody_inspect_enter_left_back_-45_lucia", "fullbody_inspect_enter_left_back_-90_lucia", "fullbody_inspect_enter_left_front_-45_lucia", "fullbody_inspect_enter_left_front_-90_lucia", "fullbody_inspect_enter_right_back_45_lucia", "fullbody_inspect_enter_right_back_90_lucia", "fullbody_inspect_enter_right_front_45_lucia", "fullbody_inspect_enter_right_front_90_lucia", "fullbody_inspect_exit_left_back_-45_lucia", "fullbody_inspect_exit_left_back_-90_lucia", "fullbody_inspect_exit_left_front_-45_lucia", "fullbody_inspect_exit_left_front_-90_lucia", "fullbody_inspect_exit_right_back_45_lucia", "fullbody_inspect_exit_right_back_90_lucia", "fullbody_inspect_exit_right_front_45_lucia", "fullbody_inspect_exit_right_front_90_lucia", "fullbody_inspect_idle_back_look_left_lucia", "fullbody_inspect_idle_back_look_right_lucia", "fullbody_inspect_idle_back_lucia", "fullbody_inspect_idle_front_lucia", "fullbody_inspect_idle_left_back_-45_lucia", "fullbody_inspect_idle_left_back_-90_lucia", "fullbody_inspect_idle_left_front_-45_lucia", "fullbody_inspect_idle_left_front_-90_lucia", "fullbody_inspect_idle_right_back_45_lucia", "fullbody_inspect_idle_right_back_90_lucia", "fullbody_inspect_idle_right_front_45_lucia", "fullbody_inspect_idle_right_front_90_lucia", "fullbody_inspect_turn_180_back_lucia", "fullbody_inspect_turn_180_front_look_left_lucia", "fullbody_inspect_turn_180_front_look_right_lucia", "fullbody_inspect_turn_180_front_lucia", "fullbody_inspect_turn_full_back_look_left_lucia", "fullbody_inspect_turn_full_back_look_right_lucia", "fullbody_inspect_turn_full_front_lucia", "hat_lucia", "head_down_left_lucia", "head_down_right_lucia", "head_up_left_lucia", "head_up_right_lucia", "idle_lucia", "necklace_lucia", "pant_lucia", "phone_lucia", "ring_lefthand_lucia", "ring_righthand_lucia", "shirt_lucia", "shoes_lucia", "watch_enter_lefthand_lucia", "watch_enter_righthand_lucia", "watch_exit_back_lefthand_lucia", "watch_exit_back_righthand_lucia", "watch_exit_front_lefthand_lucia", "watch_exit_front_righthand_lucia", "watch_idle_01_lefthand_lucia", "watch_idle_01_righthand_lucia", "watch_idle_02_lefthand_lucia", "watch_idle_02_righthand_lucia", "watch_idle_03_leftthand_lucia", "watch_idle_03_righthand_lucia", "watch_lefthand_lucia", "watch_righthand_lucia", "watch_turn_back_lefthand_lucia", "watch_turn_back_righthand_lucia", "watch_turn_front_lefthand_lucia", "watch_turn_front_righthand_lucia", "watch_turn_lefthand_lucia", "watch_turn_lefthand_lucia_lucia", "watch_turn_righthand_lucia", "watch_turn_righthand_lucia_lucia" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@story000@jason@stand@br" }, { "base", "br_to_bl", "br_to_fr", "br_to_head", "br_to_idle", "br_to_larm", "br_to_rarm", "br_to_rfoot", "sweep", "turn_ccw", "turn_cw" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@story000@jason@stand@f" }, { "base", "idle", "idle_to_fl", "idle_to_fr", "turn_ccw", "turn_cw", "turn_f_to_fr" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@story000@jason@stand@fr" }, { "fr_to_br", "fr_to_fl", "fr_to_head", "fr_to_idle", "fr_to_larm", "fr_to_rarm", "fr_to_rfoot", "idle_to_fr", "sweep" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@story000@jason@stand@larm" }, { "idle_to_larm", "larm_to_fl", "larm_to_fr", "larm_to_idle", "larm_to_rarm_lf", "larm_to_rfoot", "sweep", "sweep_high", "sweep_low" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@story000@lucia@stand@br" }, { "br_to_bl", "br_to_fr", "br_to_head", "br_to_idle", "br_to_larm", "br_to_rarm", "br_to_rfoot", "sweep" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@story000@lucia@stand@fr" }, { "action_01", "action_02", "action_03", "big_action_01", "big_action_02", "big_action_03", "big_action_04", "fr_to_br", "fr_to_fl", "fr_to_head", "fr_to_idle", "fr_to_larm", "fr_to_rarm", "fr_to_rfoot", "idle_to_fr", "sweep" } },
        { "Shopping for Clothes", { "scripted@businesses@shop@clothing_interaction@story000@lucia@stand@larm" }, { "idle_to_larm", "larm_to_fl", "larm_to_idle", "larm_to_rarm_lf", "larm_to_rfoot", "sweep", "sweep_high", "sweep_low" } },
        { "Changing Clothes", { "gameplay@interaction_prop@ambient@outfit_swap@gym_locker_01@door_lft@lh", "gameplay@interaction_prop@ambient@outfit_swap@gym_locker_01@door_rht@rh", "gameplay@interaction_prop@ambient@outfit_swap@gym_locker_01@partner@door_lft@lh", "gameplay@interaction_prop@ambient@outfit_swap@gym_locker_01@partner@door_rht@rh", "gameplay@interaction_prop@ambient@outfit_swap@scuba@ground@rh", "gameplay@interaction_prop@ambient@outfit_swap@scuba@low@rh", "gameplay@interaction_prop@ambient@outfit_swap@scuba@mid@rh", "gameplay@interaction_prop@ambient@outfit_swap@swimbag", "gameplay@interaction_prop@veh_storage@car_sedan@outfit_swap@default@stand@2h@mid", "gameplay@interaction_prop@veh_storage@car_sedan@outfit_swap@default@stand@lh@mid", "gameplay@interaction_prop@veh_storage@car_sedan@outfit_swap@default@stand@rh@mid", "gameplay@interaction_prop@veh_storage@pickup_classic@item@tailgate_down@outfit_swap@default@stand@2h@mid", "gameplay@interaction_prop@veh_storage@pickup_classic@item@tailgate_down@outfit_swap@default@stand@lh@mid", "gameplay@interaction_prop@veh_storage@pickup_classic@item@tailgate_down@outfit_swap@default@stand@rh@mid", "gameplay@interaction_prop@veh_storage@pickup_classic@item@tailgate_up@outfit_swap@default@stand@2h@mid", "gameplay@interaction_prop@veh_storage@pickup_classic@item@tailgate_up@outfit_swap@default@stand@lh@mid", "gameplay@interaction_prop@veh_storage@pickup_classic@item@tailgate_up@outfit_swap@default@stand@rh@mid", "gameplay@interaction_prop@veh_storage@storage@no_tg_60cm@outfit_swap@crouch@2h", "gameplay@interaction_prop@veh_storage@storage@no_tg_60cm@outfit_swap@crouch@lh", "gameplay@interaction_prop@veh_storage@storage@no_tg_60cm@outfit_swap@crouch@rh", "gameplay@interaction_prop@veh_storage@storage@no_tg_60cm@outfit_swap@crouch_rw@lh", "gameplay@interaction_prop@veh_storage@storage@no_tg_60cm@outfit_swap@crouch_rw@rh", "gameplay@interaction_prop@veh_storage@storage@tg_down_90cm@outfit_swap@crouch@2h", "gameplay@interaction_prop@veh_storage@storage@tg_down_90cm@outfit_swap@crouch@lh", "gameplay@interaction_prop@veh_storage@storage@tg_down_90cm@outfit_swap@crouch@rh", "gameplay@interaction_prop@veh_storage@storage@tg_down_90cm@outfit_swap@crouch_rw@lh", "gameplay@interaction_prop@veh_storage@storage@tg_down_90cm@outfit_swap@crouch_rw@rh", "gameplay@interaction_prop@veh_storage@storage@tg_down_90cm@outfit_swap@stand@2h", "gameplay@interaction_prop@veh_storage@storage@tg_down_90cm@outfit_swap@stand@lh", "gameplay@interaction_prop@veh_storage@storage@tg_down_90cm@outfit_swap@stand@rh", "gameplay@interaction_prop@veh_storage@storage@tg_up_60cm@outfit_swap@crouch@2h", "gameplay@interaction_prop@veh_storage@storage@tg_up_60cm@outfit_swap@crouch@lh", "gameplay@interaction_prop@veh_storage@storage@tg_up_60cm@outfit_swap@crouch@rh", "gameplay@interaction_prop@veh_storage@storage@tg_up_60cm@outfit_swap@crouch_rw@lh", "gameplay@interaction_prop@veh_storage@storage@tg_up_60cm@outfit_swap@crouch_rw@rh" }, { "lf_base", "lf_enter", "rf_base", "rf_enter" } },
        { "Changing Clothes", { "gameplay@interaction_prop@ambient@outfit_swap@gym_locker_01@partner@buddy" }, { "outfit_swap" } },
        { "Changing Clothes", { "gameplay@interaction_prop@ambient@outfit_swap@scuba@partial_body" }, { "equip" } },
        { "Changing Clothes", { "scripted@safehouse@wardrobe@prototype" }, { "adjust_jason", "adjust_lucia", "checkout_boot_left_jason", "checkout_boot_left_lucia", "checkout_boot_right_jason", "checkout_boot_right_lucia", "checkout_gloves_both_jason", "checkout_gloves_both_lucia", "checkout_hat_jason", "checkout_hat_lucia", "checkout_pants_v1_jason", "checkout_pants_v1_lucia", "checkout_pants_v2_jason", "checkout_pants_v2_lucia", "checkout_right_glove_jason", "checkout_right_glove_lucia", "checkout_side_jason", "checkout_side_lucia", "checkout_v1_jason", "checkout_v1_lucia", "checkout_v2_jason", "checkout_v2_lucia", "checkout_v3_jason", "checkout_v3_lucia", "different_fit_jason", "different_fit_lucia", "handout_linger_long_jason", "handout_linger_long_lucia", "idle_0_jason", "idle_0_lucia", "idle_180_jason", "idle_180_lucia", "idle_270_jason", "idle_270_lucia", "idle_90_jason", "idle_90_lucia", "idle_v1_jason", "idle_v1_lucia", "idle_v2_jason", "idle_v2_lucia", "new_look_jason", "new_look_lucia", "new_look_v1_jason", "new_look_v1_lucia", "shoulder_roll_double_jason", "shoulder_roll_double_lucia", "shoulder_roll_jason", "shoulder_roll_lucia" } },
        { "In the Gun Locker", { "gameplay@interaction_prop@veh_storage@loadout@car_sedan@wep_handgun@polymer", "gameplay@interaction_prop@veh_storage@loadout@car_sedan@wep_heavy@rpg", "gameplay@interaction_prop@veh_storage@loadout@car_sedan@wep_longarm@carbine", "gameplay@interaction_prop@veh_storage@loadout@car_sedan@wep_longarm@pump" }, { "remove_01", "swap_01" } },
        { "In the Gun Locker", { "gameplay@interaction_prop@veh_storage@loadout@car_sedan@wep_handgun@base", "gameplay@interaction_prop@veh_storage@loadout@car_sedan@wep_heavy@base" }, { "exit", "exit_close", "lf_enter", "lf_open_base", "lf_open_enter", "rf_enter", "rf_open_base", "rf_open_enter" } },
        { "In the Gun Locker", { "gameplay@interaction_prop@ambient@weapon_drawer@drawers_unit_01e" }, { "enter_lf", "enter_rf", "exit", "idle", "pistol_holster", "pistol_holster_exit" } },
        { "In the Gun Locker", { "gameplay@interaction_prop@veh_storage@loadout@car_sedan@action" }, { "exit", "exit_close", "idle", "lf_enter", "lf_open_base", "lf_open_enter", "remove_handgun", "remove_longarm", "remove_rpg", "rf_enter", "rf_open_base", "rf_open_enter" } },
        { "In the Gun Locker", { "gameplay@interaction_prop@veh_storage@loadout@car_sedan@base" }, { "exit", "exit_close", "idle", "lf_enter", "lf_open_base", "lf_open_enter", "rf_enter", "rf_open_base", "rf_open_enter" } },
        { "In the Gun Locker", { "gameplay@interaction_prop@veh_storage@loadout@car_sedan@wep_handgun@action@rh" }, { "exit", "exit_close", "idle", "lf_enter", "lf_open_base", "lf_open_enter", "remove_longarm", "remove_rpg", "rf_enter", "rf_open_base", "rf_open_enter", "stow", "swap_handgun", "swap_longarm" } },
        { "In the Gun Locker", { "gameplay@interaction_prop@veh_storage@loadout@car_sedan@wep_heavy@action@rh" }, { "exit", "exit_close", "idle", "lf_enter", "lf_open_base", "lf_open_enter", "remove_handgun", "remove_longarm", "rf_enter", "rf_open_base", "rf_open_enter", "stow", "swap_handgun", "swap_heavy", "swap_longarm" } },
        { "In the Gun Locker", { "gameplay@interaction_prop@veh_storage@loadout@car_sedan@wep_longarm@action@rh" }, { "exit", "exit_close", "idle", "lf_enter", "lf_open_base", "lf_open_enter", "remove_handgun", "remove_heavy", "rf_enter", "rf_open_base", "rf_open_enter", "stow", "swap_handgun", "swap_longarm" } },
        { "In the Gun Locker", { "gameplay@interaction_prop@veh_storage@loadout@car_sedan@wep_longarm@base" }, { "exit", "exit_close", "lf_enter", "lf_open_enter", "open_base", "rf_enter", "rf_open_enter" } },
        { "Refueling", { "scripted@businesses@shop@gas_refuel@jason" }, { "enter_jason", "enter_jason_02_jason", "exit_jason", "exit_jason_02_jason", "idle_bike_jason", "idle_bike_l_jason", "idle_bike_r_jason", "idle_sedan_jason", "idle_sedan_l_jason", "idle_sedan_r_jason", "idle_suv_jason", "idle_suv_l_jason", "idle_suv_r_jason", "put_nozzle_bike_jason", "put_nozzle_bike_l_jason", "put_nozzle_bike_r_jason", "put_nozzle_sedan_jason", "put_nozzle_sedan_l_jason", "put_nozzle_sedan_r_jason", "put_nozzle_suv_jason", "put_nozzle_suv_l_jason", "put_nozzle_suv_r_jason" } },
        { "Refueling", { "scripted@businesses@shop@gas_refuel@lucia" }, { "enter_lucia", "enter_lucia_02_lucia", "exit_lucia", "exit_lucia_02_lucia", "idle_bike_l_lucia", "idle_bike_lucia", "idle_bike_r_lucia", "idle_sedan_l_lucia", "idle_sedan_left_lucia", "idle_sedan_lucia", "idle_sedan_r_lucia", "idle_suv_l_lucia", "idle_suv_lucia", "idle_suv_r_lucia", "put_nozzle_bike_l_lucia", "put_nozzle_bike_lucia", "put_nozzle_bike_r_lucia", "put_nozzle_sedan_l_lucia", "put_nozzle_sedan_left_lucia", "put_nozzle_sedan_lucia", "put_nozzle_sedan_r_lucia", "put_nozzle_suv_l_lucia", "put_nozzle_suv_lucia", "put_nozzle_suv_r_lucia" } },
        { "Refueling", { "scripted@businesses@shop@gas_refuel@vintagepumps" }, { "jasongrabsnozzlevintage01aleft_jason", "jasongrabsnozzlevintage01aright_jason", "jasongrabsnozzlevintage02aleft_jason", "jasongrabsnozzlevintage02aright_jason", "jasonreplacesnozzlevintage01aleft_jason", "jasonreplacesnozzlevintage01aright_jason", "jasonreplacesnozzlevintage02aleft_jason", "jasonreplacesnozzlevintage02aright_jason", "luciagrabsnozzlevintage01aleft_lucia", "luciagrabsnozzlevintage01aright_lucia", "luciagrabsnozzlevintage02aleft_lucia", "luciagrabsnozzlevintage02aright_lucia", "luciareplacesnozzlevintage01aleft_lucia", "luciareplacesnozzlevintage01aright_lucia", "luciareplacesnozzlevintage02aleft_lucia", "luciareplacesnozzlevintage02aright_lucia" } },
        { "At the Stash", { 0xF88F482A }, { 0x0D21A8B4, 0x3361119A, 0x7D4C3DCE, 0x7377BFD6, 0x0512D563, 0xA661B90B, 0x20278FFE, 0x3CA0211C, 0x478883AC, 0x52615F2E, 0x5F27063A, 0xEB500F7A, 0x0E3A8D40, 0x1621A690, 0x5B594F4A, 0x89A9C8E8, 0xC9BC7589, 0xF7388FD6, 0xB7B3468E, 0x961AFF61, 0x5346A4AC, 0xD477217F, 0x411BDE94, 0x4FD0BACC, 0xCE328DB0, 0x012A751E, 0x18B105DE, 0x4D0D7274, 0x32412542, 0xBF60E2D7 } },
        { "At the Stash", { 0x26FC9585 }, { 0xD9DD195A, 0x70393E7C, 0xF8C4D2A3, 0x50E74461, 0xB6F31CBD, 0x7EC14F2F, 0x227072CC, 0xD5C84B4D, 0x1375122F, 0xEEB378B9, 0x2A2EEF93, 0x6A391791, 0x740DAB42, 0x19E5AC54, 0xC3B42A1F, 0x4C964F76, 0xD155403C, 0x090C0487, 0xE33019E2, 0x2759131F } },
        { "At the Stash", { 0x472C6BC8 }, { 0x74764DAE, 0xAEF7F14F, 0x1D9C0FE8, 0x9E31E3BF, 0x192B5F36, 0xBABEF8A5, 0x1F247C43, 0x1867F35D, 0x363E27CC, 0x8221108B, 0xD93E51B4, 0x8296CC1A, 0x0C0D3F8D, 0xDAB73ADA, 0x10E863D2, 0x459DE027, 0x27E016B1 } },
        { "At the Stash", { 0xC4732101 }, { 0xF8F01152, 0x74764DAE, 0x9E31E3BF, 0xEA9E8C6C, 0xC4B16A48, 0x536E29F7, 0x8221108B, 0xD93E51B4, 0xDAB73ADA, 0x10E863D2, 0x282AA2B5, 0xA8A782A2, 0x4D7DA0B8, 0x8E188FB0, 0xF3193B4E } },
        { "At the Stash", { 0x3D7E7D76 }, { 0xA1C2482C, 0x92C879A3, 0x6440B8D6, 0xAB77B1E4, 0x9E31E3BF, 0x94CAFCAE, 0xAF34CEFF, 0x8221108B, 0xD93E51B4, 0x084495DF, 0x7790031B, 0xDAB73ADA, 0x459DE027, 0x27E016B1 } },
    }
    for _, grp in ipairs(raw_interactions) do
        local lbl = grp[1] :: string
        local dlist = grp[2] :: { any }
        local chashes = hash_list(grp[3] :: { any })
        for _, dv in ipairs(dlist) do
            local dh = if type(dv) == "number" then (dv :: number) else vise.joaat(dv :: string)
            table.insert(INTERACTION_ANIMS, { label = lbl, dict = dh, clips = chashes })
        end
    end
end

local function is_playing_anim_group(ped: any, entries: { AnimDictEntry }): boolean
    for _, entry in ipairs(entries) do
        local ok_dl, loaded = pcall(vise.native.call, "STREAMING::HAS_ANIM_DICT_LOADED", "u32->b", entry.dict)
        if ok_dl and loaded == true then
            for _, clip_hash in ipairs(entry.clips) do
                local ok_pa, playing = pcall(vise.native.call, "ENTITY::IS_ENTITY_PLAYING_ANIM", "h,u32,u32,i32->b", ped, entry.dict, clip_hash, 3)
                if ok_pa and playing == true then
                    return true
                end
            end
        end
    end
    return false
end

local function find_playing_interaction(ped: any): string?
    for _, entry in ipairs(INTERACTION_ANIMS) do
        local ok_dl, loaded = pcall(vise.native.call, "STREAMING::HAS_ANIM_DICT_LOADED", "u32->b", entry.dict)
        if ok_dl and loaded == true then
            for _, clip_hash in ipairs(entry.clips) do
                local ok_pa, playing = pcall(vise.native.call, "ENTITY::IS_ENTITY_PLAYING_ANIM", "h,u32,u32,i32->b", ped, entry.dict, clip_hash, 3)
                if ok_pa and playing == true then
                    return entry.label
                end
            end
        end
    end
    return nil
end

-- Verified GTA VI 1.0.2.1 playable minigame/arcade character ped models (64-bit mm3_64)
local MINIGAME_PED_MODEL_BY_HASH: { [string]: string } = {
    ["0X7FF67E392D62AF11"] = "Playing Tenebrae Lux (JoySystem)", -- vise-validate: model-hash
}

-- ---------------------------------------------------------------------------
-- 1. Persistent user configuration (stored in .data/discord_rpc.json)
-- ---------------------------------------------------------------------------

local function load_bool(key: string, fallback: boolean): boolean
    local v = vise.storage.get(key)
    if type(v) == "boolean" then
        return v
    end
    return fallback
end

local function load_icon_option(): number
    local v = vise.storage.get("cfg_icon_option")
    if type(v) == "number" then
        local n = math.floor(v)
        if n >= 1 and n <= 5 then
            return n
        end
    end
    return 1
end

local function load_song_service(): number
    local v = vise.storage.get("cfg_song_button_service")
    if type(v) == "number" then
        local n = math.floor(v)
        if n >= 1 and n <= 5 then
            return n
        end
    end
    return 1
end

local cfg = {
    enabled = load_bool("cfg_enabled", true),
    show_mission = load_bool("cfg_show_mission", true),
    show_chapter = load_bool("cfg_show_chapter", false),
    show_progress = load_bool("cfg_show_progress", false),
    show_location = load_bool("cfg_show_location", true),
    show_precise_location = load_bool("cfg_show_precise_location", true),
    show_character = load_bool("cfg_show_character", false),
    show_character_icon = load_bool("cfg_show_character_icon", true),
    icon_option = load_icon_option(),
    use_official_app_id = load_bool("cfg_use_official_app_id", false),
    show_runner_logo = load_bool("cfg_show_runner_logo", false),
    show_activity = load_bool("cfg_show_activity", true),
    show_vehicle = load_bool("cfg_show_vehicle", true),
    show_menu_state = load_bool("cfg_show_menu_state", true),
    show_button_1 = load_bool("cfg_show_button_1", true),
    show_button_2 = load_bool("cfg_show_button_2", false),
    button_2_use_runner = load_bool("cfg_button_2_use_runner", true),
    show_wanted = load_bool("cfg_show_wanted", true),
    show_radio = load_bool("cfg_show_radio", true),
    radio_listening_mode = load_bool("cfg_radio_listening_mode", true),
    radio_station_icon = load_bool("cfg_radio_station_icon", true),
    show_song_cover_art = load_bool("cfg_show_song_cover_art", false),
    show_song_button = load_bool("cfg_show_song_button", false),
    song_button_service = load_song_service(),
    show_clock = load_bool("cfg_show_clock", false),
    use_12h_clock = load_bool("cfg_use_12h_clock", true),
    show_weather = load_bool("cfg_show_weather", false),
    show_money = load_bool("cfg_show_money", false),
    show_speed = load_bool("cfg_show_speed", false),
    show_elapsed = load_bool("cfg_show_elapsed", true),
    use_mph = load_bool("cfg_use_mph", true),
    check_updates = load_bool("cfg_check_updates", true),
}

local PRESET_FIELDS: { string } = {
    "show_mission",
    "show_chapter",
    "show_progress",
    "show_location",
    "show_precise_location",
    "show_character",
    "show_character_icon",
    "icon_option",
    "show_runner_logo",
    "show_activity",
    "show_vehicle",
    "show_menu_state",
    "show_button_1",
    "show_button_2",
    "button_2_use_runner",
    "show_wanted",
    "show_radio",
    "radio_listening_mode",
    "radio_station_icon",
    "show_song_cover_art",
    "show_song_button",
    "song_button_service",
    "show_clock",
    "use_12h_clock",
    "show_weather",
    "show_money",
    "show_speed",
    "show_elapsed",
    "use_mph",
}

local SETTINGS_PRESETS: { [string]: { [string]: any } } = {
    default = {
        show_mission = true,
        show_chapter = false,
        show_progress = false,
        show_location = true,
        show_precise_location = true,
        show_character = false,
        show_character_icon = true,
        icon_option = 1,
        use_official_app_id = false,
        show_runner_logo = false,
        show_activity = true,
        show_vehicle = true,
        show_menu_state = true,
        show_button_1 = true,
        show_button_2 = false,
        button_2_use_runner = true,
        show_wanted = true,
        show_radio = true,
        radio_listening_mode = true,
        radio_station_icon = true,
        show_song_cover_art = false,
        show_song_button = false,
        song_button_service = 1,
        show_clock = false,
        use_12h_clock = true,
        show_weather = false,
        show_money = false,
        show_speed = false,
        show_elapsed = true,
        use_mph = true,
    },
    minimal = {
        show_mission = false,
        show_chapter = false,
        show_progress = false,
        show_location = true,
        show_precise_location = false,
        show_character = false,
        show_character_icon = false,
        icon_option = 1,
        use_official_app_id = false,
        show_runner_logo = false,
        show_activity = true,
        show_vehicle = false,
        show_menu_state = true,
        show_button_1 = false,
        show_button_2 = false,
        button_2_use_runner = true,
        show_wanted = false,
        show_radio = false,
        radio_listening_mode = false,
        radio_station_icon = false,
        show_song_cover_art = false,
        show_song_button = false,
        song_button_service = 1,
        show_clock = false,
        use_12h_clock = true,
        show_weather = false,
        show_money = false,
        show_speed = false,
        show_elapsed = true,
        use_mph = true,
    },
    max = {
        show_mission = true,
        show_chapter = true,
        show_progress = true,
        show_location = true,
        show_precise_location = true,
        show_character = true,
        show_character_icon = true,
        icon_option = 5,
        use_official_app_id = false,
        show_runner_logo = false,
        show_activity = true,
        show_vehicle = true,
        show_menu_state = true,
        show_button_1 = true,
        show_button_2 = true,
        button_2_use_runner = true,
        show_wanted = true,
        show_radio = true,
        radio_listening_mode = true,
        radio_station_icon = true,
        show_song_cover_art = true,
        show_song_button = true,
        song_button_service = 1,
        show_clock = true,
        use_12h_clock = true,
        show_weather = true,
        show_money = true,
        show_speed = true,
        show_elapsed = true,
        use_mph = true,
    },
    streamer = {
        show_mission = false,
        show_chapter = false,
        show_progress = false,
        show_location = true,
        show_precise_location = false,
        show_character = false,
        show_character_icon = true,
        icon_option = 1,
        use_official_app_id = false,
        show_runner_logo = false,
        show_activity = true,
        show_vehicle = true,
        show_menu_state = true,
        show_button_1 = true,
        show_button_2 = false,
        button_2_use_runner = true,
        show_wanted = true,
        show_radio = false,
        radio_listening_mode = false,
        radio_station_icon = false,
        show_song_cover_art = false,
        show_song_button = false,
        song_button_service = 1,
        show_clock = false,
        use_12h_clock = true,
        show_weather = false,
        show_money = false,
        show_speed = false,
        show_elapsed = true,
        use_mph = true,
    },
}

local PRESET_ORDER: { { id: string, label: string } } = {
    { id = "default", label = "Default" },
    { id = "minimal", label = "Minimal" },
    { id = "max", label = "Max" },
    { id = "streamer", label = "Streamer" },
}

local reset_confirm_s = 0.0
local pending_save_cfg = false

local function snapshot_cfg(): { [string]: any }
    local snap: { [string]: any } = {}
    for i = 1, #PRESET_FIELDS do
        local f = PRESET_FIELDS[i]
        snap[f] = (cfg :: any)[f]
    end
    return snap
end

local active_preset: string = (function()
    local v = vise.storage.get("cfg_active_preset")
    if v == "minimal" or v == "max" or v == "streamer" or v == "default" then
        return v
    end
    return "default"
end)()

-- Stores the user's editable Default settings so switching to Minimal/Max/Streamer never overwrites them
local user_default_cfg: { [string]: any } = (function()
    local v = vise.storage.get("cfg_user_default")
    if type(v) ~= "table" then
        v = vise.storage.get("cfg_custom_preset")
    end
    if type(v) == "table" then
        local out = snapshot_cfg()
        for i = 1, #PRESET_FIELDS do
            local f = PRESET_FIELDS[i]
            local sv = (v :: any)[f]
            if sv ~= nil then
                out[f] = sv
            end
        end
        return out
    end
    return snapshot_cfg()
end)()

local function apply_settings_preset(id: string)
    if active_preset == "default" and id ~= "default" then
        user_default_cfg = snapshot_cfg()
    end
    local src = if id == "default" then user_default_cfg else SETTINGS_PRESETS[id]
    if src == nil then
        return
    end
    for i = 1, #PRESET_FIELDS do
        local f = PRESET_FIELDS[i]
        local val = src[f]
        if val ~= nil then
            (cfg :: any)[f] = val
        end
    end
    active_preset = id
    reset_confirm_s = 0.0
    pending_save_cfg = true
end

local function restore_factory_defaults()
    local factory = SETTINGS_PRESETS.default
    for i = 1, #PRESET_FIELDS do
        local f = PRESET_FIELDS[i]
        local val = factory[f]
        if val ~= nil then
            (cfg :: any)[f] = val
        end
    end
    cfg.use_official_app_id = false
    user_default_cfg = snapshot_cfg()
    active_preset = "default"
    reset_confirm_s = 0.0
    pending_save_cfg = true
end

local function on_manual_cfg_change()
    if active_preset ~= "default" then
        return
    end
    user_default_cfg = snapshot_cfg()
    pending_save_cfg = true
end

local function active_preset_label(): string
    for i = 1, #PRESET_ORDER do
        if PRESET_ORDER[i].id == active_preset then
            return PRESET_ORDER[i].label
        end
    end
    return "Default"
end

local function persist_config()
    vise.storage.set("cfg_active_preset", active_preset)
    vise.storage.set("cfg_user_default", user_default_cfg)
    vise.storage.set("cfg_enabled", cfg.enabled)
    vise.storage.set("cfg_show_mission", cfg.show_mission)
    vise.storage.set("cfg_show_chapter", cfg.show_chapter)
    vise.storage.set("cfg_show_progress", cfg.show_progress)
    vise.storage.set("cfg_show_location", cfg.show_location)
    vise.storage.set("cfg_show_precise_location", cfg.show_precise_location)
    vise.storage.set("cfg_show_character", cfg.show_character)
    vise.storage.set("cfg_show_character_icon", cfg.show_character_icon)
    vise.storage.set("cfg_icon_option", cfg.icon_option)
    vise.storage.set("cfg_use_official_app_id", cfg.use_official_app_id)
    vise.storage.set("cfg_show_runner_logo", cfg.show_runner_logo)
    vise.storage.set("cfg_show_activity", cfg.show_activity)
    vise.storage.set("cfg_show_vehicle", cfg.show_vehicle)
    vise.storage.set("cfg_show_menu_state", cfg.show_menu_state)
    vise.storage.set("cfg_show_button_1", cfg.show_button_1)
    vise.storage.set("cfg_show_button_2", cfg.show_button_2)
    vise.storage.set("cfg_button_2_use_runner", cfg.button_2_use_runner)
    vise.storage.set("cfg_show_wanted", cfg.show_wanted)
    vise.storage.set("cfg_show_radio", cfg.show_radio)
    vise.storage.set("cfg_radio_listening_mode", cfg.radio_listening_mode)
    vise.storage.set("cfg_radio_station_icon", cfg.radio_station_icon)
    vise.storage.set("cfg_show_song_cover_art", cfg.show_song_cover_art)
    vise.storage.set("cfg_show_song_button", cfg.show_song_button)
    vise.storage.set("cfg_song_button_service", cfg.song_button_service)
    vise.storage.set("cfg_show_clock", cfg.show_clock)
    vise.storage.set("cfg_use_12h_clock", cfg.use_12h_clock)
    vise.storage.set("cfg_show_weather", cfg.show_weather)
    vise.storage.set("cfg_show_money", cfg.show_money)
    vise.storage.set("cfg_show_speed", cfg.show_speed)
    vise.storage.set("cfg_show_elapsed", cfg.show_elapsed)
    vise.storage.set("cfg_use_mph", cfg.use_mph)
    vise.storage.set("cfg_check_updates", cfg.check_updates)
end

-- ---------------------------------------------------------------------------
-- 2. Live telemetry cache (pure data; safe to read in UI render callbacks)
-- ---------------------------------------------------------------------------

local live = {
    active = true,
    online = false,
    protagonist = "Unknown",
    together = false,
    together_in_vehicle = false,
    in_mission = false,
    active_mission = "",
    last_mission = "",
    story_chapter = 0,
    save_write_count = "",
    in_vehicle = false,
    vehicle_model = "",
    paused = false,
    loading = false,
    initial_loading = false,
    phone_open = false,
    on_call = false,
    switching_char = false,
    wasted = false,
    busted = false,
    in_shootout = false,
    in_melee = false,
    minigame = "",
    weather_hash = 0,
    radio_station = "",
    radio_hash = 0,
    radio_track_hash = 0,
    radio_song_text_hash = 0,
    radio_track_time = 0.0,
    radio_track_duration = 0.0,
    activity = "Exploring",
    region = "Leonida",
    landmark = "Leonida",
    interior_id = 0,
    x = 0.0,
    y = 0.0,
    z = 0.0,
    wanted_level = 0,
    money = -1,
    clock_h = 0,
    clock_m = 0,
    speed_mph = 0,
    speed_kph = 0,
    seq = 0,
    uptime_s = 0,
}

local poll_accum_s = POLL_INTERVAL_S
local heartbeat_accum_s = 0.0
local shoot_check_accum_s = 0.0
local shootout_timer_s = 0.0
local basketball_timer_s = 0.0
local workout_timer_s = 0.0
local interaction_timer_s = 0.0
local last_interaction_label = ""
local last_interaction_x = 0.0
local last_interaction_y = 0.0
local call_state_stale = false
local cached_ped: any = nil
local last_load_x = 0.0
local last_load_y = 0.0
local last_load_z = 0.0
local load_ready_polls = 0
local uptime_s = 0.0
local last_signature = ""

-- Dynamic VISE Story Flow catalog (populated at runtime from vise.story.list_missions; zero mission titles hardcoded)
type StoryMissionEntry = {
    title: string,
    category: string,
    chapter: number,
    order: number,
}

local STORY_CATEGORY_PRIORITY: { [string]: number } = {
    Story = 4,
    Contact = 3,
    Character = 2,
    Task = 1,
}

local story_catalog_loaded = false
local story_catalog_next_try_s = 0.0
local story_catalog_by_node: { [number]: StoryMissionEntry } = {}
local freeroam_flow_nodes: { [number]: boolean } = {}
local has_freeroam_baseline = false
local was_in_mission = false
local prev_active_mission = ""
local last_flow_cnt = -1
local last_flow_in_mission = false
local last_flow_scan_s = -999.0
local last_flow_refresh_s = -999.0

local function ensure_story_catalog(story_api: any)
    if story_catalog_loaded or uptime_s < story_catalog_next_try_s then
        return
    end
    if type(story_api) ~= "table" or type(story_api.list_missions) ~= "function" then
        story_catalog_loaded = true
        return
    end
    local ok, list = pcall(story_api.list_missions)
    if ok and type(list) == "table" and #list > 0 then
        local map: { [number]: StoryMissionEntry } = {}
        for i = 1, #list do
            local entry = list[i]
            if type(entry) == "table" and type(entry.node) == "number" and entry.node ~= 0 then
                map[entry.node] = {
                    title = if type(entry.title) == "string" then entry.title else "",
                    category = if type(entry.category) == "string" then entry.category else "",
                    chapter = if type(entry.chapter) == "number" then math.floor(entry.chapter) else 0,
                    order = i,
                }
            end
        end
        story_catalog_by_node = map
        story_catalog_loaded = true
    else
        story_catalog_next_try_s = uptime_s + 10.0
    end
end

local function reset_story_flow_tracking(clear_last_mission: boolean)
    freeroam_flow_nodes = {}
    has_freeroam_baseline = false
    was_in_mission = false
    prev_active_mission = ""
    last_flow_cnt = -1
    last_flow_in_mission = false
    last_flow_scan_s = -999.0
    last_flow_refresh_s = -999.0
    live.active_mission = ""
    live.story_chapter = 0
    if clear_last_mission then
        live.last_mission = ""
    end
end

-- Demo presets for taking screenshots / testing RPC states (0 = real live game; never persisted)
type DemoPreset = {
    label: string,
    short: string,
    protagonist: string,
    together: boolean,
    in_mission: boolean,
    paused: boolean,
    loading: boolean,
    in_vehicle: boolean,
    vehicle_model: string?,
    phone_open: boolean?,
    on_call: boolean?,
    wasted: boolean?,
    busted: boolean?,
    in_shootout: boolean?,
    minigame: string?,
    weather_hash: number?,
    radio_station: string?,
    radio_track_hash: number?,
    radio_track_time: number?,
    radio_track_duration: number?,
    activity: string,
    region: string,
    x: number,
    y: number,
    z: number,
    wanted_level: number,
    clock_h: number?,
    clock_m: number?,
    speed_mph: number,
    speed_kph: number,
    icon_option: number?,
    hide_buttons: boolean?,
    show_runner_logo: boolean?,
    show_button_2: boolean?,
    show_character: boolean?,
    show_progress: boolean?,
    show_clock: boolean?,
    show_weather: boolean?,
    show_speed: boolean?,
    show_radio: boolean?,
    listening_mode: boolean?,
    radio_station_icon: boolean?,
}

local DEMO_PRESETS: { DemoPreset } = {
    {
        label = "Jason • Safehouse + Progress % (Full Logo)",
        short = "Jason",
        protagonist = "Jason",
        together = false,
        in_mission = false,
        paused = false,
        loading = false,
        in_vehicle = false,
        activity = "On Foot",
        region = "Vice Keys",
        x = -2351.7,
        y = -5527.5,
        z = 7.0,
        wanted_level = 0,
        clock_h = 14,
        clock_m = 20,
        speed_mph = 0,
        speed_kph = 0,
        icon_option = 1,
        show_progress = true,
    },
    {
        label = "Lucia • Banshee Chase (VI Logo, No Buttons)",
        short = "Lucia",
        protagonist = "Lucia",
        together = false,
        in_mission = false,
        paused = false,
        loading = false,
        in_vehicle = true,
        vehicle_model = string.upper(vise.mm3_64("banshee")),
        radio_station = "Flash FM",
        activity = "Driving",
        region = "Vice City",
        x = -488.0,
        y = 1252.0,
        z = 6.5,
        wanted_level = 3,
        clock_h = 22,
        clock_m = 45,
        speed_mph = 88,
        speed_kph = 142,
        icon_option = 2,
        hide_buttons = true,
        show_speed = true,
        show_radio = true,
    },
    {
        label = "Jason & Lucia • Mission + Char Text (Cover Art)",
        short = "Duo",
        protagonist = "Jason",
        together = true,
        in_mission = true,
        paused = false,
        loading = false,
        in_vehicle = true,
        vehicle_model = string.upper(vise.mm3_64("tulip")),
        activity = "Driving",
        region = "South Coast",
        x = -3066.5,
        y = -3686.2,
        z = 3.0,
        wanted_level = 0,
        clock_h = 21,
        clock_m = 15,
        speed_mph = 58,
        speed_kph = 93,
        icon_option = 3,
        show_character = true,
        show_progress = true,
        show_clock = true,
    },
    {
        label = "Shootout • Port Gellhorn (LarpCity Logo + 2 Btns)",
        short = "Larp",
        protagonist = "Jason",
        together = false,
        in_mission = false,
        paused = false,
        loading = false,
        in_vehicle = false,
        in_shootout = true,
        activity = "On Foot",
        region = "Port Gellhorn",
        x = -6374.0,
        y = 3600.0,
        z = 12.0,
        wanted_level = 4,
        clock_h = 23,
        clock_m = 40,
        speed_mph = 0,
        speed_kph = 0,
        icon_option = 1,
        show_runner_logo = true,
        show_button_2 = true,
    },
    {
        label = "Boating • Airboat 09 (Leonida Keys Postcard)",
        short = "Keys",
        protagonist = "Jason",
        together = false,
        in_mission = false,
        paused = false,
        loading = false,
        in_vehicle = true,
        vehicle_model = string.upper(vise.mm3_64("airgator")),
        radio_station = "Vice City FM",
        activity = "Boating",
        region = "Vice Keys",
        x = -2450.0,
        y = -5950.0,
        z = 1.0,
        wanted_level = 0,
        clock_h = 17,
        clock_m = 30,
        speed_mph = 34,
        speed_kph = 55,
        icon_option = 5,
        show_clock = true,
        show_radio = true,
    },
    {
        label = "Radio • Listening Mode (Flash FM Logo)",
        short = "Radio",
        protagonist = "Lucia",
        together = false,
        in_mission = false,
        paused = false,
        loading = false,
        in_vehicle = true,
        vehicle_model = string.upper(vise.mm3_64("banshee")),
        radio_station = "Flash FM",
        radio_track_hash = 0xBC358BC2,
        radio_track_time = 48.0,
        radio_track_duration = 190.5,
        activity = "Driving",
        region = "Vice City",
        x = -488.0,
        y = 1252.0,
        z = 6.5,
        wanted_level = 0,
        clock_h = 19,
        clock_m = 20,
        speed_mph = 45,
        speed_kph = 72,
        icon_option = 5,
        listening_mode = true,
        radio_station_icon = true,
    },
    {
        label = "Basketball • Jason's House (Mono VI, No Buttons)",
        short = "Hoops",
        protagonist = "Jason",
        together = false,
        in_mission = false,
        paused = false,
        loading = false,
        in_vehicle = false,
        minigame = "Playing Basketball",
        weather_hash = 0x065B91AE,
        activity = "On Foot",
        region = "Vice Keys",
        x = -2351.7,
        y = -5527.5,
        z = 7.0,
        wanted_level = 0,
        clock_h = 16,
        clock_m = 15,
        speed_mph = 0,
        speed_kph = 0,
        icon_option = 4,
        hide_buttons = true,
        show_weather = true,
    },
    {
        label = "Wasted • Ambrosia (Postcard + 4 Stars)",
        short = "Wasted",
        protagonist = "Lucia",
        together = false,
        in_mission = false,
        paused = false,
        loading = false,
        in_vehicle = false,
        wasted = true,
        activity = "On Foot",
        region = "Ambrosia",
        x = -2700.0,
        y = 4050.0,
        z = 18.0,
        wanted_level = 4,
        clock_h = 2,
        clock_m = 10,
        speed_mph = 0,
        speed_kph = 0,
        icon_option = 5,
        show_character = true,
        show_clock = true,
    },
    {
        label = "JoySystem • Tenebrae Lux (Cover Art)",
        short = "Joy",
        protagonist = "Jason",
        together = false,
        in_mission = false,
        paused = false,
        loading = false,
        in_vehicle = false,
        minigame = "Playing Tenebrae Lux (JoySystem)",
        activity = "On Foot",
        region = "Vice Keys",
        x = -2351.7,
        y = -5527.5,
        z = 7.0,
        wanted_level = 0,
        clock_h = 20,
        clock_m = 30,
        speed_mph = 0,
        speed_kph = 0,
        icon_option = 3,
    },
    {
        label = "Playing Pool • Vice City (Postcard + Storm)",
        short = "Pool",
        protagonist = "Lucia",
        together = true,
        in_mission = false,
        paused = false,
        loading = false,
        in_vehicle = false,
        minigame = "Playing Pool",
        weather_hash = 0x7C1C4A13,
        activity = "On Foot",
        region = "Vice City",
        x = -500.0,
        y = -500.0,
        z = 6.5,
        wanted_level = 0,
        clock_h = 23,
        clock_m = 15,
        speed_mph = 0,
        speed_kph = 0,
        icon_option = 5,
        show_clock = true,
        show_weather = true,
    },
    {
        label = "Phone Call • Port Gellhorn (Full Logo)",
        short = "Phone",
        protagonist = "Lucia",
        together = false,
        in_mission = false,
        paused = false,
        loading = false,
        in_vehicle = false,
        on_call = true,
        activity = "On Foot",
        region = "Port Gellhorn",
        x = -6374.0,
        y = 3600.0,
        z = 12.0,
        wanted_level = 0,
        clock_h = 11,
        clock_m = 5,
        speed_mph = 0,
        speed_kph = 0,
        icon_option = 1,
        show_character = true,
    },
}

local demo_preset_index = 0 -- 0 = Live Game
local demo_icon_override: number? = nil
local demo_radio_icon_override: boolean? = nil

local function current_view()
    if demo_preset_index >= 1 and demo_preset_index <= #DEMO_PRESETS then
        local d = DEMO_PRESETS[demo_preset_index]
        return {
            active = live.active,
            demo = true,
            online = true,
            protagonist = d.protagonist,
            together = d.together,
            together_in_vehicle = d.together and d.in_vehicle,
            in_mission = d.in_mission,
            active_mission = "",
            last_mission = "",
            story_chapter = 0,
            save_write_count = "",
            in_vehicle = d.in_vehicle,
            vehicle_model = d.vehicle_model or "",
            paused = d.paused,
            loading = d.loading,
            initial_loading = false,
            phone_open = d.phone_open == true,
            on_call = d.on_call == true,
            switching_char = false,
            wasted = d.wasted == true,
            busted = d.busted == true,
            in_shootout = d.in_shootout == true,
            in_melee = false,
            minigame = d.minigame or "",
            weather_hash = d.weather_hash or 0,
            radio_station = d.radio_station or "",
            radio_hash = 0,
            radio_track_hash = d.radio_track_hash or 0,
            radio_song_text_hash = 0,
            radio_track_time = d.radio_track_time or 0.0,
            radio_track_duration = d.radio_track_duration or 0.0,
            demo_show_runner_logo = d.show_runner_logo == true,
            demo_show_button_2 = d.show_button_2 == true,
            demo_show_character = d.show_character == true,
            demo_show_progress = d.show_progress == true,
            demo_show_clock = d.show_clock == true,
            demo_show_weather = d.show_weather == true,
            demo_show_speed = d.show_speed == true,
            demo_show_radio = d.show_radio == true,
            demo_listening_mode = d.listening_mode == true,
            activity = d.activity,
            region = d.region,
            landmark = d.region,
            interior_id = 0,
            x = d.x,
            y = d.y,
            z = d.z,
            wanted_level = d.wanted_level,
            money = -1,
            clock_h = d.clock_h or 18,
            clock_m = d.clock_m or 45,
            speed_mph = d.speed_mph,
            speed_kph = d.speed_kph,
        }
    end
    return live
end

-- ---------------------------------------------------------------------------
-- 3. Pure helpers (zero native calls)
-- ---------------------------------------------------------------------------

local function resolve_protagonist(char_hash: number): string
    if char_hash == PERSCHAR_JASON then
        return "Jason"
    elseif char_hash == PERSCHAR_LUCIA then
        return "Lucia"
    end
    return "Unknown"
end

local function resolve_region(x: number, y: number, z: number): (string, string)
    -- Southern open waters below the Vice Keys island chain
    if y < -7350.0 or (x > -3900.0 and y < -6950.0) then
        return "Leonida Straits", "Leonida Straits"
    end

    local best_dist = math.huge
    local best_anchor: RegionAnchor? = nil
    for i = 1, #REGION_ANCHORS do
        local a = REGION_ANCHORS[i]
        local dx = x - a.x
        local dy = y - a.y
        local dist = math.sqrt(dx * dx + dy * dy)
        if dist <= a.radius and dist < best_dist then
            best_dist = dist
            best_anchor = a
        end
    end

    if best_anchor ~= nil then
        return best_anchor.region, best_anchor.name
    end

    -- Coarse geographic fallback across Leonida bounds
    if y < -6900.0 then
        return "Leonida Straits", "Leonida Straits"
    elseif y < -4600.0 then
        return "Vice Keys", "Vice Keys"
    elseif y > 4200.0 then
        return "Northern Leonida", "Northern Leonida"
    elseif x < -4200.0 and y > 1200.0 then
        return "Port Gellhorn", "Port Gellhorn"
    elseif x < -3500.0 and y <= 1200.0 then
        return "Grassrivers", "Grassrivers"
    elseif x > -1800.0 and y > -2400.0 and y < 2200.0 then
        return "Vice City", "Vice City"
    elseif z > 220.0 then
        return "Skies of Leonida", "Skies of Leonida"
    end
    return "Leonida", "Leonida"
end

local function format_clock(h: number, m: number, use_12h: boolean): string
    local hh = math.floor(h) % 24
    local mm = math.floor(m) % 60
    if use_12h then
        local ampm = if hh < 12 then "AM" else "PM"
        local h12 = hh % 12
        if h12 == 0 then
            h12 = 12
        end
        return string.format("%d:%02d %s", h12, mm, ampm)
    end
    return string.format("%02d:%02d", hh, mm)
end

local function format_preview(): (string, string)
    if not cfg.enabled then
        return "(RPC Paused)", "Disabled in VISE menu"
    end

    local v = current_view()
    local eff_character = cfg.show_character or ((v :: any).demo_show_character == true)
    local eff_clock = cfg.show_clock or ((v :: any).demo_show_clock == true)
    local eff_weather = cfg.show_weather or ((v :: any).demo_show_weather == true)
    local eff_speed = cfg.show_speed or ((v :: any).demo_show_speed == true)
    local eff_radio = cfg.show_radio or ((v :: any).demo_show_radio == true)
    local eff_listening = cfg.radio_listening_mode or ((v :: any).demo_listening_mode == true)
    local line1 = "Exploring Leonida"
    local is_menu_override = false
    if cfg.show_menu_state and (not v.online or v.initial_loading) then
        line1 = "Main Menu / Loading"
        is_menu_override = true
    elseif cfg.show_menu_state and v.loading then
        line1 = "Loading Screen"
        is_menu_override = true
    elseif cfg.show_menu_state and v.paused then
        line1 = "In Menu"
        is_menu_override = true
    elseif cfg.show_activity and v.switching_char then
        line1 = "Switching Characters"
        is_menu_override = true
    elseif eff_listening and v.online and not v.paused and not v.loading and not v.initial_loading and not v.wasted and not v.busted and v.radio_station ~= "" and (v.radio_track_hash ~= 0 or v.radio_song_text_hash ~= 0) then
        return "Listening to Radio Song", v.radio_station .. " (live track on Discord)"
    elseif cfg.show_activity and v.wasted then
        line1 = if cfg.show_location and v.region ~= "" then ("Wasted in " .. v.region) else "Wasted"
        if eff_character and v.protagonist ~= "Unknown" then
            line1 = line1 .. " as " .. (if v.together then "Jason & Lucia" else v.protagonist)
        end
    elseif cfg.show_activity and v.busted then
        line1 = if cfg.show_location and v.region ~= "" then ("Busted in " .. v.region) else "Busted"
        if eff_character and v.protagonist ~= "Unknown" then
            line1 = line1 .. " as " .. (if v.together then "Jason & Lucia" else v.protagonist)
        end
    elseif cfg.show_activity and v.minigame ~= "" then
        line1 = v.minigame
    elseif cfg.show_activity and v.in_shootout then
        line1 = if cfg.show_location and v.region ~= "" then ("In a Shootout in " .. v.region) else "In a Shootout"
        if eff_character and v.protagonist ~= "Unknown" then
            line1 = line1 .. " as " .. (if v.together then "Jason & Lucia" else v.protagonist)
        end
    elseif cfg.show_activity and v.in_melee then
        line1 = if cfg.show_location and v.region ~= "" then ("In a Fight in " .. v.region) else "In a Fight"
        if eff_character and v.protagonist ~= "Unknown" then
            line1 = line1 .. " as " .. (if v.together then "Jason & Lucia" else v.protagonist)
        end
    elseif cfg.show_activity and v.on_call then
        line1 = if cfg.show_location and v.region ~= "" then ("On a Phone Call in " .. v.region) else "On a Phone Call"
        if eff_character and v.protagonist ~= "Unknown" then
            line1 = line1 .. " as " .. (if v.together then "Jason & Lucia" else v.protagonist)
        end
    elseif cfg.show_activity and v.phone_open then
        line1 = if cfg.show_location and v.region ~= "" then ("On the Phone in " .. v.region) else "On the Phone"
        if eff_character and v.protagonist ~= "Unknown" then
            line1 = line1 .. " as " .. (if v.together then "Jason & Lucia" else v.protagonist)
        end
    else
        if cfg.show_mission and v.in_mission then
            line1 = if cfg.show_location and v.region ~= "" then ("On a Mission in " .. v.region) else "On a Mission"
        elseif cfg.show_activity then
            if cfg.show_location and v.region ~= "" then
                if v.activity == "Flying" then
                    line1 = "Flying over " .. v.region
                elseif v.activity == "Skydiving" then
                    line1 = "Skydiving over " .. v.region
                elseif v.activity == "Parachuting" then
                    line1 = "Parachuting over " .. v.region
                elseif v.activity == "Boating" then
                    line1 = "Boating in " .. v.region
                elseif v.activity == "Diving" then
                    line1 = if v.region == "Leonida" then "Diving in the Ocean" else ("Diving in " .. v.region)
                elseif v.activity == "Swimming" then
                    line1 = if v.region == "Leonida" then "Swimming in the Ocean" else ("Swimming in " .. v.region)
                elseif v.activity == "Driving" then
                    line1 = "Driving in " .. v.region
                else
                    line1 = "Exploring " .. v.region
                end
            else
                line1 = if v.activity == "On Foot" then "Exploring Leonida" else v.activity
            end
        elseif cfg.show_location and v.region ~= "" then
            line1 = "In " .. v.region
        end
        if eff_character and v.protagonist ~= "Unknown" then
            line1 = line1 .. " as " .. (if v.together then "Jason & Lucia" else v.protagonist)
        end
    end
    if not is_menu_override and not v.wasted and not v.busted and eff_speed and cfg.show_activity and v.in_vehicle then
        local spd = if cfg.use_mph then (tostring(v.speed_mph) .. " MPH") else (tostring(v.speed_kph) .. " KM/H")
        line1 = line1 .. " (" .. spd .. ")"
    end

    local bot_parts: { string } = {}
    if cfg.show_chapter and v.story_chapter >= 1 and v.story_chapter <= 5 then
        table.insert(bot_parts, "Chapter " .. tostring(v.story_chapter))
    end
    if cfg.show_mission then
        local m_txt = if v.in_mission and v.active_mission ~= "" then v.active_mission elseif v.last_mission ~= "" then v.last_mission else ""
        if m_txt ~= "" then
            table.insert(bot_parts, m_txt)
        end
    end
    if not is_menu_override and cfg.show_wanted and v.wanted_level > 0 then
        table.insert(bot_parts, string.rep("*", math.min(5, v.wanted_level)) .. " Wanted")
    end
    if not is_menu_override and not v.wasted and not v.busted and eff_radio and v.radio_station ~= "" then
        table.insert(bot_parts, "Radio: " .. v.radio_station)
    end
    if eff_clock then
        table.insert(bot_parts, format_clock(v.clock_h, v.clock_m, cfg.use_12h_clock))
    end
    if not is_menu_override and eff_weather and v.weather_hash ~= 0 then
        table.insert(bot_parts, "Weather")
    end
    if not is_menu_override and cfg.show_money and type(v.money) == "number" and v.money >= 0 then
        table.insert(bot_parts, "$" .. tostring(math.floor(v.money)))
    end
    local line2 = if #bot_parts > 0 then table.concat(bot_parts, " | ") else "Story Progress"
    return line1, line2
end

local function write_live_snapshot()
    live.seq += 1
    live.uptime_s = math.floor(uptime_s)
    local v = current_view()
    local demo_p = if demo_preset_index >= 1 and demo_preset_index <= #DEMO_PRESETS then DEMO_PRESETS[demo_preset_index] else nil
    vise.storage.set("live", {
        active = live.active,
        demo = demo_p ~= nil,
        demo_hide_buttons = demo_p ~= nil and demo_p.hide_buttons == true,
        demo_show_runner_logo = demo_p ~= nil and demo_p.show_runner_logo == true,
        demo_show_button_2 = demo_p ~= nil and demo_p.show_button_2 == true,
        demo_show_character = demo_p ~= nil and demo_p.show_character == true,
        demo_show_progress = demo_p ~= nil and demo_p.show_progress == true,
        demo_icon_option = if demo_p ~= nil then (demo_icon_override or cfg.icon_option) else 0,
        demo_show_clock = demo_p ~= nil and demo_p.show_clock == true,
        demo_show_weather = demo_p ~= nil and demo_p.show_weather == true,
        demo_show_speed = demo_p ~= nil and demo_p.show_speed == true,
        demo_show_radio = demo_p ~= nil and demo_p.show_radio == true,
        demo_listening_mode = demo_p ~= nil and demo_p.listening_mode == true,
        demo_radio_station_icon = demo_p ~= nil and (if demo_radio_icon_override ~= nil then demo_radio_icon_override else (demo_p.radio_station_icon == true)),
        online = v.online,
        protagonist = v.protagonist,
        together = v.together,
        together_in_vehicle = v.together_in_vehicle,
        in_mission = v.in_mission,
        active_mission = v.active_mission,
        last_mission = v.last_mission,
        story_chapter = v.story_chapter,
        save_write_count = v.save_write_count,
        in_vehicle = v.in_vehicle,
        vehicle_model = v.vehicle_model,
        paused = v.paused,
        loading = v.loading,
        initial_loading = v.initial_loading,
        phone_open = v.phone_open,
        on_call = v.on_call,
        switching_char = v.switching_char,
        wasted = v.wasted,
        busted = v.busted,
        in_shootout = v.in_shootout,
        in_melee = v.in_melee,
        minigame = v.minigame,
        weather_hash = v.weather_hash,
        radio_station = v.radio_station,
        radio_hash = v.radio_hash,
        radio_track_hash = v.radio_track_hash,
        radio_song_text_hash = v.radio_song_text_hash,
        radio_track_time = math.floor(v.radio_track_time * 10.0 + 0.5) / 10.0,
        radio_track_duration = math.floor(v.radio_track_duration * 10.0 + 0.5) / 10.0,
        activity = v.activity,
        region = v.region,
        landmark = v.landmark,
        interior_id = v.interior_id,
        x = math.floor(v.x * 10.0 + 0.5) / 10.0,
        y = math.floor(v.y * 10.0 + 0.5) / 10.0,
        z = math.floor(v.z * 10.0 + 0.5) / 10.0,
        wanted_level = v.wanted_level,
        money = v.money,
        clock_h = v.clock_h,
        clock_m = v.clock_m,
        speed_mph = v.speed_mph,
        speed_kph = v.speed_kph,
        seq = live.seq,
        uptime_s = live.uptime_s,
    })
end

-- ---------------------------------------------------------------------------
-- 4. vise-menu Extensions Bridge (`menu_bridge`)
-- ---------------------------------------------------------------------------

local bridge = MenuBridge.new()
local menu_page = bridge:add_menu(
    "discord_rpc",
    "Discord Rich Presence",
    "Toggle live GTA VI Discord/Equibop Rich Presence fields on or off."
)

local ICON_LABELS: { string } = { "Full Logo", "VI Logo", "Cover Art", "Mono VI", "Postcard" }
local SONG_SERVICE_LABELS: { string } = { "Spotify", "YouTube Music", "Apple Music", "YouTube", "SoundCloud" }

local function demo_label(): string
    if demo_preset_index >= 1 and demo_preset_index <= #DEMO_PRESETS then
        return DEMO_PRESETS[demo_preset_index].label
    end
    return "Off (Live Game)"
end

local last_synced_locked: boolean? = nil
local all_menu_items: { any } = {}
local locked_menu_items: { any } = {}

local function sync_menu_bridge()
    menu_page:set_toggle("enabled", cfg.enabled)
    menu_page:set_toggle("show_mission", cfg.show_mission)
    menu_page:set_toggle("show_chapter", cfg.show_chapter)
    menu_page:set_toggle("show_progress", cfg.show_progress)
    menu_page:set_toggle("show_location", cfg.show_location)
    menu_page:set_toggle("show_precise_location", cfg.show_precise_location)
    menu_page:set_toggle("show_character", cfg.show_character)
    menu_page:set_toggle("show_character_icon", cfg.show_character_icon)
    menu_page:set_toggle("use_official_app_id", cfg.use_official_app_id)
    menu_page:set_toggle("show_runner_logo", cfg.show_runner_logo)
    menu_page:set_label("cycle_preset", "Settings Preset: " .. active_preset_label() .. " (Cycle)")
    menu_page:set_label("preset_locked_notice", "[Locked: " .. active_preset_label() .. " — Switch to Default to edit]")
    menu_page:set_label(
        "restore_factory",
        if reset_confirm_s > 0.0 then "CONFIRM: Click Again to Reset All Defaults" else "Restore Factory Defaults..."
    )
    menu_page:set_label("cycle_icon", "GTA VI Icon: " .. (ICON_LABELS[cfg.icon_option] or ("Option " .. tostring(cfg.icon_option))) .. " (Cycle)")
    menu_page:set_label("cycle_demo", "Demo / Test Mode: " .. demo_label())
    menu_page:set_toggle("show_activity", cfg.show_activity)
    menu_page:set_toggle("show_vehicle", cfg.show_vehicle)
    menu_page:set_toggle("show_menu_state", cfg.show_menu_state)
    menu_page:set_toggle("show_button_1", cfg.show_button_1)
    menu_page:set_toggle("show_button_2", cfg.show_button_2)
    menu_page:set_toggle("button_2_use_runner", cfg.button_2_use_runner)
    menu_page:set_toggle("show_wanted", cfg.show_wanted)
    menu_page:set_toggle("show_radio", cfg.show_radio)
    menu_page:set_toggle("radio_listening_mode", cfg.radio_listening_mode)
    menu_page:set_toggle("radio_station_icon", cfg.radio_station_icon)
    menu_page:set_toggle("show_song_cover_art", cfg.show_song_cover_art)
    menu_page:set_toggle("show_song_button", cfg.show_song_button)
    menu_page:set_label("cycle_song_service", "Song Button Service: " .. (SONG_SERVICE_LABELS[cfg.song_button_service] or "Spotify") .. " (Cycle)")
    menu_page:set_toggle("show_clock", cfg.show_clock)
    menu_page:set_toggle("use_12h_clock", cfg.use_12h_clock)
    menu_page:set_toggle("show_weather", cfg.show_weather)
    menu_page:set_toggle("show_money", cfg.show_money)
    menu_page:set_toggle("show_speed", cfg.show_speed)
    menu_page:set_toggle("show_elapsed", cfg.show_elapsed)
    menu_page:set_toggle("use_mph", cfg.use_mph)
    menu_page:set_toggle("check_updates", cfg.check_updates)
    local is_locked = active_preset ~= "default"
    local force_sync = false
    if #all_menu_items > 0 and last_synced_locked ~= is_locked then
        last_synced_locked = is_locked
        ;(menu_page :: any)._items = if is_locked then locked_menu_items else all_menu_items
        force_sync = true
    end
    bridge:sync(force_sync)
end

local function make_toggle(id: string, label: string, desc: string, field: string)
    menu_page:add_toggle(id, label, desc, (cfg :: any)[field] == true, function(on: boolean)
        if field == "enabled" or field == "use_official_app_id" or field == "check_updates" then
            (cfg :: any)[field] = on
            pending_save_cfg = true
        elseif active_preset == "default" then
            (cfg :: any)[field] = on
            on_manual_cfg_change()
        end
        sync_menu_bridge()
    end)
end

local function make_section(id: string, title: string, desc: string)
    menu_page:add_action(id, "--- " .. title .. " ---", desc, function() end)
end

make_toggle("enabled", "Enable Discord RPC", "Master switch for Discord / Equibop Rich Presence.", "enabled")
make_toggle("use_official_app_id", "Official Discord GTA VI Entry", "Use Discord's official Grand Theft Auto VI game entry (for Recent Activity & Library; hides custom icons/portraits, keeps all live text & Song Cover Art).", "use_official_app_id")
make_toggle("check_updates", "Auto-Check for Updates", "Quietly check GitHub Releases for new mod updates every 12 hours.", "check_updates")
menu_page:add_action(
    "cycle_preset",
    "Settings Preset: " .. active_preset_label() .. " (Cycle)",
    "Switch between Default (editable), Minimal, Max, and Streamer presets without overwriting your Default settings.",
    function()
        local cur_idx = 0
        for i = 1, #PRESET_ORDER do
            if PRESET_ORDER[i].id == active_preset then
                cur_idx = i
                break
            end
        end
        local next_entry = PRESET_ORDER[(cur_idx % #PRESET_ORDER) + 1]
        apply_settings_preset(next_entry.id)
        sync_menu_bridge()
    end
)

make_section("sec_core", "CORE DISPLAY", "Mission, location, character, vehicle, and activity settings.")
make_toggle("show_mission", "Show Mission / Free Roam", "Show live active mission title (via VISE Story Flow) and latest story mission.", "show_mission")
make_toggle("show_chapter", "Show Story Chapter", "Show current GTA VI story chapter (Chapter 1-5) live from VISE Story Flow (spoiler-free; default off).", "show_chapter")
make_toggle("show_progress", "Show Story Progress %", "Show story completion percentage from save header.", "show_progress")
make_toggle("show_location", "Show World Location", "Show current Leonida region (Vice City, Vice Keys, etc.).", "show_location")
make_toggle("show_precise_location", "Precise Location (Houses & Shops)", "Show exact safehouses, shops, and landmarks when nearby (e.g. Jason's House).", "show_precise_location")
make_toggle("show_character", "Show Character Text", "Show whether you are playing as Jason or Lucia in text.", "show_character")
make_toggle("show_character_icon", "Character Small Icon (Jason/Lucia)", "Show Jason or Lucia in the Discord RPC small image badge.", "show_character_icon")
make_toggle("show_activity", "Show Activity", "Show On Foot / Driving / Flying / Minigames state.", "show_activity")
make_toggle("show_vehicle", "Show Vehicle Name", "Show the exact vehicle you are driving, riding, flying, or boating (e.g. Driving a Banshee).", "show_vehicle")
make_toggle("show_menu_state", "Show Paused / Loading State", "Show when you are paused, in the main menu, or on a loading screen.", "show_menu_state")

make_section("sec_buttons", "ICONS & BUTTONS", "Large icon style, runner branding, and clickable profile buttons.")
menu_page:add_action(
    "cycle_icon",
    "GTA VI Icon: " .. (ICON_LABELS[cfg.icon_option] or ("Option " .. tostring(cfg.icon_option))) .. " (Cycle)",
    "Cycle GTA VI Large Icon styles: Full Logo, VI Logo, Cover Art, Mono VI, Dynamic Region Postcards.",
    function()
        if active_preset ~= "default" then
            return
        end
        cfg.icon_option = (cfg.icon_option % 5) + 1
        on_manual_cfg_change()
        sync_menu_bridge()
    end
)
make_toggle("show_runner_logo", "Use Runner Logo as Big Icon (If Available)", "Show the detected runner's logo (LarpCity, VODKA, Project ReVIve, PengVIn) as the main Discord image when available; otherwise uses your GTA VI icon.", "show_runner_logo")
make_toggle("show_button_1", "Show Button 1 (Mod Link)", "Show the first clickable profile button on your Discord card.", "show_button_1")
make_toggle("show_button_2", "Show Button 2 (Runner / VISE)", "Show the second clickable profile button on your Discord card.", "show_button_2")
make_toggle("button_2_use_runner", "Button 2: Link to Runner", "Automatically link Button 2 to the detected runner (falls back to VISE when off or unknown).", "button_2_use_runner")

make_section("sec_extras", "RADIO & EXTRAS", "Wanted stars, radio listening mode, timer, clock, weather, and speed.")
make_toggle("show_wanted", "Show Wanted Stars", "Show active wanted level stars when pursued by police.", "show_wanted")
make_toggle("show_radio", "Show Radio Station", "Show the currently playing Leonida radio station when tuned in.", "show_radio")
make_toggle("radio_listening_mode", "Listening To Radio Song", "Switch Discord status to 'Listening to <Song>' with a progress bar when music plays on the radio.", "radio_listening_mode")
make_toggle("radio_station_icon", "Radio Station as Big Icon", "Show the active radio station logo as the big Discord image while listening (falls back to your GTA VI icon if not uploaded).", "radio_station_icon")
make_toggle("show_song_cover_art", "Song Cover Art as Big Icon", "Look up and display the playing radio song's album cover art on Discord (default off; falls back to radio station logo).", "show_song_cover_art")
make_toggle("show_song_button", "Show Song Link Button (Radio)", "Show a clickable search button on Discord while a radio song is playing (separate from Button 2; default off).", "show_song_button")
menu_page:add_action(
    "cycle_song_service",
    "Song Button Service: " .. (SONG_SERVICE_LABELS[cfg.song_button_service] or "Spotify") .. " (Cycle)",
    "Choose which music platform the Song Link Button opens: Spotify, YouTube Music, Apple Music, YouTube, or SoundCloud.",
    function()
        if active_preset ~= "default" then
            return
        end
        cfg.song_button_service = (cfg.song_button_service % #SONG_SERVICE_LABELS) + 1
        on_manual_cfg_change()
        sync_menu_bridge()
    end
)
make_toggle("show_elapsed", "Show Elapsed Timer", "Show live session elapsed time on Discord.", "show_elapsed")
make_toggle("show_clock", "Show In-Game Clock", "Show current Leonida in-game time.", "show_clock")
make_toggle("use_12h_clock", "Clock Format: 12h (off = 24h)", "Switch displayed in-game clock between 12-hour (6:45 PM) and 24-hour (18:45).", "use_12h_clock")
make_toggle("show_weather", "Show Leonida Weather", "Show current in-game weather (e.g. Clear, Rain, Thunderstorm).", "show_weather")
make_toggle("show_money", "Show Cash / Money", "Show your current cash balance (wallet + bank) on Discord (default off).", "show_money")
make_toggle("show_speed", "Show Vehicle Speed", "Show live speed while in a vehicle.", "show_speed")
make_toggle("use_mph", "Speed Units: MPH (off = KM/H)", "Switch displayed vehicle speed between MPH and KM/H.", "use_mph")

make_section("sec_demo", "DEMO & RESET", "Screenshot presets and factory reset.")
menu_page:add_action(
    "cycle_demo",
    "Demo / Test Mode: " .. demo_label(),
    "Push sample RPC presets to Discord/Equibop for testing & screenshots (cycles back to Live Game).",
    function()
        demo_preset_index = (demo_preset_index + 1) % (#DEMO_PRESETS + 1)
        if demo_preset_index > 0 then
            demo_icon_override = DEMO_PRESETS[demo_preset_index].icon_option or cfg.icon_option
            demo_radio_icon_override = DEMO_PRESETS[demo_preset_index].radio_station_icon == true
        else
            demo_icon_override = nil
            demo_radio_icon_override = nil
        end
        pending_save_cfg = true
        sync_menu_bridge()
    end
)
menu_page:add_action(
    "restore_factory",
    "Restore Factory Defaults...",
    "Requires clicking twice within 5 seconds to reset all Default settings back to factory defaults.",
    function()
        if active_preset ~= "default" then
            return
        end
        if reset_confirm_s > 0.0 then
            restore_factory_defaults()
        else
            reset_confirm_s = 5.0
        end
        sync_menu_bridge()
    end
)
menu_page:add_action(
    "preset_locked_notice",
    "[Locked: " .. active_preset_label() .. " — Switch to Default to edit]",
    "Individual display settings are hidden while using Minimal, Max, or Streamer. Cycle Settings Preset back to Default to customize.",
    function() end
)

-- Build full (Default) vs locked (Minimal/Max/Streamer) item lists for vise-menu
do
    local by_id = (menu_page :: any)._items_by_id
    for _, item in ipairs((menu_page :: any)._items) do
        if item.id ~= "preset_locked_notice" then
            table.insert(all_menu_items, item)
        end
    end
    local locked_ids = { "enabled", "use_official_app_id", "check_updates", "cycle_preset", "preset_locked_notice", "sec_demo", "cycle_demo" }
    for _, id in ipairs(locked_ids) do
        if by_id[id] ~= nil then
            table.insert(locked_menu_items, by_id[id])
        end
    end
    local is_locked = active_preset ~= "default"
    last_synced_locked = is_locked
    ;(menu_page :: any)._items = if is_locked then locked_menu_items else all_menu_items
end

-- Only persist defaults on first-ever run (avoids 28 synchronous disk writes on every game boot)
if vise.storage.get("cfg_enabled") == nil then
    persist_config()
end
bridge:sync(true)

-- ---------------------------------------------------------------------------
-- 5. Safe native sampling (ONLY inside vise.on_tick)
-- ---------------------------------------------------------------------------

local function sample_state()
    if not cfg.enabled then
        return
    end
    if not vise.native.available() then
        live.online = false
        return
    end

    -- Loading / initial main-menu / pause checks (binary-verified 1.0.2.1 signatures)
    local ok_init, init_load = pcall(vise.native.call, "DLC::GET_IS_INITIAL_LOADING_SCREEN_ACTIVE", "->b")
    live.initial_loading = ok_init and init_load == true
    local ok_ld, is_load = pcall(vise.native.call, "DLC::GET_IS_LOADING_SCREEN_ACTIVE", "->b")
    live.loading = ok_ld and is_load == true

    local ped = ViseHelpers.player_ped()
    local has_world_ped = false
    local px_check, py_check, pz_check = 0.0, 0.0, 0.0
    if ped ~= nil and ViseHelpers.entity_exists(ped) then
        local ok_wp, wx, wy, wz = ViseHelpers.entity_coords(ped, true)
        if ok_wp and type(wx) == "number" and type(wy) == "number" and type(wz) == "number" then
            if (wx * wx + wy * wy) > 1.0 and math.abs(wx) < 20000.0 and math.abs(wy) < 20000.0 then
                has_world_ped = true
                px_check, py_check, pz_check = wx, wy, wz
            end
        end
    end

    if live.initial_loading or live.loading then
        -- Some builds/runners keep the loading-screen natives returning true after spawning in.
        -- Confirm actual gameplay via a valid in-world player ped before suppressing live RPC.
        local really_loaded = false
        if has_world_ped then
            load_ready_polls = load_ready_polls + 1
            local dx = px_check - last_load_x
            local dy = py_check - last_load_y
            local dz = pz_check - last_load_z
            local moved = (dx * dx + dy * dy + dz * dz) > 0.04
            local in_veh_now = ViseHelpers.current_vehicle(ped) ~= nil
            local ok_sp0, spd0 = pcall(vise.native.call, "ENTITY::GET_ENTITY_SPEED", "h->f32", ped)
            local moving_now = ok_sp0 and type(spd0) == "number" and spd0 > 0.05
            last_load_x, last_load_y, last_load_z = px_check, py_check, pz_check
            if moved or in_veh_now or moving_now or load_ready_polls >= 3 then
                really_loaded = true
            end
        else
            load_ready_polls = 0
        end

        if really_loaded then
            live.initial_loading = false
            live.loading = false
        else
            cached_ped = nil
            shootout_timer_s = 0.0
            basketball_timer_s = 0.0
            workout_timer_s = 0.0
            interaction_timer_s = 0.0
            last_interaction_label = ""
            call_state_stale = false
            reset_story_flow_tracking(true)
            if live.initial_loading then
                live.online = false
                live.activity = "Main Menu / Loading"
            else
                live.activity = "Loading Screen"
            end
            live.interior_id = 0
            live.in_vehicle = false
            live.vehicle_model = ""
            live.in_shootout = false
            live.in_melee = false
            live.minigame = ""
            live.radio_station = ""
            live.radio_track_hash = 0
            live.radio_song_text_hash = 0
            return
        end
    else
        load_ready_polls = if has_world_ped then math.max(load_ready_polls, 1) else 0
        if has_world_ped then
            last_load_x, last_load_y, last_load_z = px_check, py_check, pz_check
        end
    end
    local ok_p, is_paused = pcall(vise.native.call, "MISC::_GET_PAUSE_STATE_FLAGS", "->b")
    live.paused = ok_p and is_paused == true

    if not ped then
        cached_ped = nil
        shootout_timer_s = 0.0
        basketball_timer_s = 0.0
        workout_timer_s = 0.0
        interaction_timer_s = 0.0
        last_interaction_label = ""
        call_state_stale = false
        reset_story_flow_tracking(true)
        live.online = false
        live.interior_id = 0
        live.in_vehicle = false
        live.vehicle_model = ""
        live.in_shootout = false
        live.in_melee = false
        live.minigame = ""
        live.activity = "Main Menu / Loading"
        return
    end
    cached_ped = ped

    live.online = true

    -- Protagonist (Jason / Lucia)
    local ok_ch, char_hash = pcall(vise.native.call, "PLAYER::_GET_PLAYER_CHARACTER_HASH", "i32->u32", 0)
    if ok_ch and type(char_hash) == "number" then
        live.protagonist = resolve_protagonist(char_hash)
    end

    -- Coordinates, interior ID & Leonida region
    local ok_pos, x, y, z = ViseHelpers.entity_coords(ped, true)
    if ok_pos then
        live.x, live.y, live.z = x, y, z
        live.region, live.landmark = resolve_region(x, y, z)
    end
    local ok_int, int_id = pcall(vise.native.call, "INTERIOR::GET_INTERIOR_FROM_ENTITY", "h->i32", ped)
    live.interior_id = if ok_int and type(int_id) == "number" and int_id > 0 then int_id else 0

    -- Vehicle, water & air activity detection (binary-verified single-handle 1.0.2.1 natives)
    local veh = ViseHelpers.current_vehicle(ped)
    if veh ~= nil then
        live.in_vehicle = true
        if cfg.show_vehicle then
            local ok_vm, vmodel = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", veh)
            live.vehicle_model = if ok_vm and type(vmodel) == "string" then string.upper(vmodel) else ""
        else
            live.vehicle_model = ""
        end
        local ok_sp, spd = pcall(vise.native.call, "ENTITY::GET_ENTITY_SPEED", "h->f32", veh)
        local mps = if ok_sp and type(spd) == "number" then math.max(0.0, spd) else 0.0
        live.speed_mph = math.floor(VehicleHelpers.mps_to_mph(mps) + 0.5)
        live.speed_kph = math.floor(VehicleHelpers.mps_to_kmh(mps) + 0.5)
        local ok_bt, in_boat = pcall(vise.native.call, "PED::IS_PED_IN_ANY_BOAT", "h->b", ped)
        if ok_bt and in_boat == true then
            live.activity = "Boating"
        elseif live.z > 95.0 and live.speed_mph >= 25 then
            live.activity = "Flying"
        else
            live.activity = "Driving"
        end
    else
        live.in_vehicle = false
        live.vehicle_model = ""
        live.speed_mph = 0
        live.speed_kph = 0
        local ok_uw, is_uw = pcall(vise.native.call, "PED::IS_PED_SWIMMING_UNDER_WATER", "h->b", ped)
        if ok_uw and is_uw == true then
            live.activity = "Diving"
        else
            local ok_sw, is_sw = pcall(vise.native.call, "PED::IS_PED_SWIMMING", "h->b", ped)
            if ok_sw and is_sw == true then
                live.activity = "Swimming"
            else
                local ok_ff, is_ff = pcall(vise.native.call, "PED::IS_PED_IN_PARACHUTE_FREE_FALL", "h->b", ped)
                if ok_ff and is_ff == true then
                    live.activity = "Skydiving"
                else
                    local ok_ps, pstate = pcall(vise.native.call, "PED::GET_PED_PARACHUTE_STATE", "h->i32", ped)
                    if ok_ps and type(pstate) == "number" and pstate == 2 then
                        live.activity = "Parachuting"
                    else
                        live.activity = "On Foot"
                    end
                end
            end
        end
    end

    -- Detect whether Jason & Lucia are traveling together (same vehicle or within 45m)
    live.together = false
    live.together_in_vehicle = false
    if live.protagonist == "Jason" or live.protagonist == "Lucia" then
        local ok_pp, partner_ped = pcall(vise.native.call, "PLAYER::_GET_PARTNER_PED", "->h")
        if ok_pp and partner_ped ~= nil and partner_ped ~= ped and ViseHelpers.entity_exists(partner_ped) then
            local pveh = ViseHelpers.current_vehicle(partner_ped)
            if veh ~= nil and pveh ~= nil and pveh == veh then
                live.together = true
                live.together_in_vehicle = true
            else
                local ok_ppos, px, py, pz = ViseHelpers.entity_coords(partner_ped, true)
                if ok_ppos then
                    local dx = live.x - px
                    local dy = live.y - py
                    local dz = live.z - pz
                    if (dx * dx + dy * dy + dz * dz) <= (45.0 * 45.0) then
                        live.together = true
                    end
                end
            end
        end
    end

    -- Wanted stars (only query when enabled)
    if cfg.show_wanted then
        local ok_w, wlvl = ViseHelpers.get_wanted_level(ped)
        if ok_w and type(wlvl) == "number" then
            live.wanted_level = math.max(0, math.floor(wlvl))
        else
            live.wanted_level = 0
        end
    else
        live.wanted_level = 0
    end

    -- In-game clock (only query when enabled)
    if cfg.show_clock then
        local ok_clk, ch, cm = ViseHelpers.get_clock()
        if ok_clk then
            live.clock_h = ch
            live.clock_m = cm
        end
    end

    -- Optional Cash / Money balance (wallet + BuckMe bank in whole dollars; only queried when enabled)
    if cfg.show_money and not live.paused and not live.loading and not live.initial_loading then
        local wallet: number? = nil
        local bank: number? = nil
        local inv_id = ViseHelpers.get_inventory_id_from_ped(ped)
        if inv_id ~= nil then
            local ok_w, w_val = ViseHelpers.get_currency_balance(inv_id, ViseHelpers.CURRENCY_HASHES.PATHSET_PLAYER_CURRENCY)
            if ok_w and type(w_val) == "number" and w_val >= 0 then
                wallet = math.floor(w_val)
            end
        end
        if wallet == nil then
            local ok_aw, aw_val = pcall(vise.native.call, "VISE::_ADD_CASH", "u32,i64->i64", ViseHelpers.CURRENCY_HASHES.PATHSET_PLAYER_CURRENCY, 0)
            if ok_aw and type(aw_val) == "number" and aw_val >= 0 then
                wallet = math.floor(aw_val)
            end
        end
        local ok_bb, bb_val = pcall(vise.native.call, "VISE::_GET_BANK_BALANCE", "u32->i64", 0)
        if ok_bb and type(bb_val) == "number" and bb_val >= 0 then
            bank = math.floor(bb_val)
        elseif inv_id ~= nil then
            local ok_b, b_val = ViseHelpers.get_currency_balance(inv_id, ViseHelpers.CURRENCY_HASHES.PATHSET_PLAYER_CURRENCY_BANK)
            if ok_b and type(b_val) == "number" and b_val >= 0 then
                bank = math.floor(b_val)
            end
        end
        if wallet ~= nil or bank ~= nil then
            live.money = (wallet or 0) + (bank or 0)
        end
    elseif not cfg.show_money then
        live.money = -1
    end

    -- Live weather hash (only query when enabled; off by default)
    if cfg.show_weather then
        local ok_wh, w_hash = pcall(vise.native.call, "MISC::GET_PREV_WEATHER_TYPE_HASH_NAME", "->u32")
        live.weather_hash = if ok_wh and type(w_hash) == "number" then w_hash else 0
    else
        live.weather_hash = 0
    end

    -- Live mission status: prefer VISE 0.6.0+ verified story-flow check (`vise.story.is_mission_active()`),
    -- falling back cleanly to `vise.gameui.mission_flag()` on older VISE builds or before Story Flow binds.
    local mission_resolved = false
    local story_api = (vise :: any).story
    if type(story_api) == "table" and type(story_api.is_mission_active) == "function" then
        local ok_sm, sm_active = pcall(story_api.is_mission_active)
        if ok_sm and type(sm_active) == "boolean" then
            live.in_mission = sm_active
            mission_resolved = true
        end
    end
    if not mission_resolved and vise.gameui and vise.gameui.mission_flag then
        local ok_m, mflag = pcall(vise.gameui.mission_flag)
        if ok_m and type(mflag) == "boolean" then
            live.in_mission = mflag
        end
    end

    -- Save write counter (lets companion bridge re-read ASAV completion % immediately on autosave)
    if cfg.show_progress or cfg.show_mission then
        local ok_sw, sw_cnt = pcall(vise.native.call, "VISE::_STORY_SAVE_WRITE_COUNT", "->u64")
        if ok_sw and sw_cnt ~= nil then
            live.save_write_count = tostring(sw_cnt)
        end
    end

    -- Live active mission name & story chapter via VISE Story Flow (zero mission titles hardcoded)
    if (cfg.show_mission or cfg.show_chapter) and not live.paused and not live.loading and not live.initial_loading then
        ensure_story_catalog(story_api)
        local flow_cnt = 0
        if type(story_api) == "table" and type(story_api.flow_active_count) == "function" then
            local ok_fc, fc = pcall(story_api.flow_active_count)
            if ok_fc and type(fc) == "number" and fc > 0 then
                flow_cnt = math.floor(fc)
            end
        else
            local ok_fc, fc = pcall(vise.native.call, "VISE::_FLOW_ACTIVE_COUNT", "->u32")
            if ok_fc and type(fc) == "number" and fc > 0 then
                flow_cnt = math.floor(fc)
            end
        end

        if flow_cnt == 0 then
            if (uptime_s - last_flow_refresh_s) >= 10.0 then
                last_flow_refresh_s = uptime_s
                if type(story_api) == "table" and type(story_api.flow_refresh) == "function" then
                    pcall(story_api.flow_refresh)
                else
                    pcall(vise.native.call, "VISE::_FLOW_REFRESH", "->b")
                end
            end
        elseif live.in_mission ~= last_flow_in_mission and (uptime_s - last_flow_refresh_s) >= 2.0 then
            last_flow_refresh_s = uptime_s
            if type(story_api) == "table" and type(story_api.flow_refresh) == "function" then
                pcall(story_api.flow_refresh)
            else
                pcall(vise.native.call, "VISE::_FLOW_REFRESH", "->b")
            end
        end

        if flow_cnt > 0 then
            local need_chapter = cfg.show_chapter and live.story_chapter == 0
            local need_mission_title = cfg.show_mission and live.in_mission and live.active_mission == ""
            local need_flow_scan = (
                flow_cnt ~= last_flow_cnt
                or live.in_mission ~= last_flow_in_mission
                or not has_freeroam_baseline
                or need_chapter
                or need_mission_title
                or (uptime_s - last_flow_scan_s) >= 30.0
            )
            if not need_flow_scan then
                if not cfg.show_chapter then
                    live.story_chapter = 0
                end
                if not cfg.show_mission then
                    live.active_mission = ""
                    live.last_mission = ""
                end
            else
                last_flow_cnt = flow_cnt
                last_flow_in_mission = live.in_mission
                last_flow_scan_s = uptime_s
                local current_nodes: { [number]: boolean } = {}
                local best_story_chapter = 0
                local best_any_chapter = 0
                local best_new_title = ""
                local best_new_prio = -1
                local best_new_order = -1
                local best_any_title = ""
                local best_any_prio = -1
                local best_any_order = -1

                local flow_node_fn: any = nil
                if type(story_api) == "table" and type(story_api.flow_active_node) == "function" then
                    flow_node_fn = story_api.flow_active_node
                end
                local native_call = vise.native.call
                local catalog = story_catalog_by_node
                local prio_table = STORY_CATEGORY_PRIORITY
                local check_mission = cfg.show_mission
                local check_baseline = has_freeroam_baseline
                local baseline_nodes = freeroam_flow_nodes
                -- Late-game saves can have 900+ active flow nodes (oldest Ch.1-2 entries first),
                -- so scan up to 2048 nodes with a single hoisted pcall to stay well under VISE's tick budget.
                local lim = math.min(flow_cnt, 2048)
                pcall(function()
                    for idx = 0, lim - 1 do
                        local node_hash = if flow_node_fn ~= nil
                            then flow_node_fn(idx)
                            else native_call("VISE::_FLOW_ACTIVE_NODE", "u32->u32", idx)
                        if type(node_hash) == "number" and node_hash ~= 0 then
                            current_nodes[node_hash] = true
                            local info = catalog[node_hash]
                            if info ~= nil then
                                local ch = info.chapter
                                if ch >= 1 and ch <= 5 then
                                    if info.category == "Story" and ch > best_story_chapter then
                                        best_story_chapter = ch
                                    end
                                    if ch > best_any_chapter then
                                        best_any_chapter = ch
                                    end
                                end
                                if check_mission and info.title ~= "" then
                                    local prio = prio_table[info.category] or 0
                                    if prio > best_any_prio or (prio == best_any_prio and info.order > best_any_order) then
                                        best_any_prio = prio
                                        best_any_order = info.order
                                        best_any_title = info.title
                                    end
                                    if check_baseline and not baseline_nodes[node_hash] then
                                        if prio > best_new_prio or (prio == best_new_prio and info.order > best_new_order) then
                                            best_new_prio = prio
                                            best_new_order = info.order
                                            best_new_title = info.title
                                        end
                                    end
                                end
                            end
                        end
                    end
                end)

                if cfg.show_chapter then
                    local resolved_ch = if best_story_chapter > 0 then best_story_chapter else best_any_chapter
                    if resolved_ch > 0 then
                        live.story_chapter = resolved_ch
                    end
                else
                    live.story_chapter = 0
                end

                if cfg.show_mission then
                    if live.in_mission then
                        local picked = if best_new_title ~= "" then best_new_title else best_any_title
                        if picked ~= "" then
                            live.active_mission = picked
                            prev_active_mission = picked
                        elseif prev_active_mission ~= "" then
                            live.active_mission = prev_active_mission
                        end
                        was_in_mission = true
                    else
                        if was_in_mission then
                            if prev_active_mission ~= "" then
                                live.last_mission = prev_active_mission
                            end
                            prev_active_mission = ""
                            was_in_mission = false
                        end
                        live.active_mission = ""
                        freeroam_flow_nodes = current_nodes
                        has_freeroam_baseline = true
                    end
                else
                    live.active_mission = ""
                    live.last_mission = ""
                    prev_active_mission = ""
                    was_in_mission = false
                end
            end
        else
            last_flow_cnt = 0
            last_flow_in_mission = live.in_mission
            if not cfg.show_chapter then
                live.story_chapter = 0
            end
            if not cfg.show_mission then
                live.active_mission = ""
                live.last_mission = ""
                prev_active_mission = ""
                was_in_mission = false
            elseif not live.in_mission then
                if was_in_mission then
                    if prev_active_mission ~= "" then
                        live.last_mission = prev_active_mission
                    end
                    prev_active_mission = ""
                    was_in_mission = false
                end
                live.active_mission = ""
            end
        end
    elseif not cfg.show_mission and not cfg.show_chapter then
        live.active_mission = ""
        live.last_mission = ""
        live.story_chapter = 0
        prev_active_mission = ""
        was_in_mission = false
    end

    -- In-game phone open, active phone call, and character switching
    -- Guard against VISE's UiCallScreen hook staying stale when a call is cancelled before connecting
    -- (Issue #2): cross-check the game's live ped mobile phone state/task, which resets to -1/false
    -- immediately when the phone is put away.
    live.phone_open = false
    live.on_call = false
    local ped_phone_active = false
    local ped_phone_checked = false
    do
        local ok_ps, p_state = pcall(vise.native.call, "MOBILE::_GET_MOBILE_PHONE_STATE_FOR_PED", "h->i32", ped)
        if ok_ps and type(p_state) == "number" then
            ped_phone_checked = true
            if p_state >= 0 then
                ped_phone_active = true
            end
        end
        if not ped_phone_active then
            local ok_pa, p_act = pcall(vise.native.call, "MOBILE::_IS_PED_MOBILE_PHONE_ACTIVE", "h->b", ped)
            if ok_pa and type(p_act) == "boolean" then
                ped_phone_checked = true
                if p_act == true then
                    ped_phone_active = true
                end
            end
        end
        if not ped_phone_active then
            local ok_pt, p_task = pcall(vise.native.call, "PED::IS_PED_RUNNING_MOBILE_PHONE_TASK", "h,b->b", ped, false)
            if ok_pt and type(p_task) == "boolean" then
                ped_phone_checked = true
                if p_task == true then
                    ped_phone_active = true
                end
            end
        end
    end
    if vise.gameui and vise.gameui.phone then
        if type(vise.gameui.phone.is_open) == "function" then
            local ok_ph, ph_open = pcall(vise.gameui.phone.is_open)
            if ok_ph and ph_open == true then
                live.phone_open = true
            end
        end
        if type(vise.gameui.phone.call_state) == "function" then
            local ok_cs, cs = pcall(vise.gameui.phone.call_state)
            local raw_on_call = ok_cs and type(cs) == "table" and (cs :: any).is_on_call == true and (cs :: any).screen_registered ~= false
            if not raw_on_call then
                call_state_stale = false
            elseif ped_phone_checked and not ped_phone_active and not live.phone_open then
                -- Phone was closed while VISE's cached call_state stayed true (cancelled pre-connect call).
                call_state_stale = true
            elseif call_state_stale then
                -- If VISE's call_state stayed stuck true across a later real call, re-enable once the ped is actively conversing on the phone.
                if ped_phone_active then
                    local ok_cv, in_cv = pcall(vise.native.call, "AUDIO::_IS_PED_IN_ANY_CONVERSATION", "h,b->b", ped, false)
                    if ok_cv and in_cv == true then
                        call_state_stale = false
                        live.on_call = true
                    end
                end
            else
                live.on_call = true
            end
        end
    end
    -- Real character-switch detection: RAGE also sets IS_PLAYER_SWITCH_IN_PROGRESS during short camera/repair/garage
    -- transitions (e.g. Pay 'n' Spray car repair). Filter by switch type (1=long, 2=multi, 4=inter-char, 5=handoff,
    -- or 3=short only when Jason & Lucia are together) and ignore active animscene cutscenes.
    local sw_active = ViseHelpers.is_player_switch_in_progress()
    if sw_active then
        local ok_cs, in_cs = pcall(vise.native.call, "ANIMSCENE::_IS_CUTSCENE_PLAYING", "->b")
        if ok_cs and in_cs == true then
            live.switching_char = false
        else
            local ok_st, sw_type = pcall(vise.native.call, "STREAMING::GET_PLAYER_SWITCH_TYPE", "->i32")
            if ok_st and type(sw_type) == "number" then
                if sw_type == 1 or sw_type == 2 or sw_type == 4 or sw_type == 5 then
                    live.switching_char = true
                elseif sw_type == 3 and live.together then
                    live.switching_char = true
                else
                    live.switching_char = false
                end
            else
                live.switching_char = true
            end
        end
    else
        live.switching_char = false
    end

    -- Wasted / Busted detection (binary-verified 1.0.2.1 natives)
    local ok_ed, ent_dead = pcall(vise.native.call, "ENTITY::IS_ENTITY_DEAD", "h->b", ped)
    local ok_pd, plr_dead = pcall(vise.native.call, "PLAYER::IS_PLAYER_DEAD", "i32->b", 0)
    live.wasted = (ok_ed and ent_dead == true) or (ok_pd and plr_dead == true)
    if live.wasted then
        live.busted = false
    else
        local ok_ar, is_arr = pcall(vise.native.call, "PLAYER::IS_PLAYER_BEING_ARRESTED", "i32,b->b", 0, true)
        live.busted = ok_ar and is_arr == true
    end

    -- Minigame, JoySystem, sports, workouts, grooming & shop interaction detection (read-only; never mutates global script iterators)
    -- Preserves grace timers across brief pauses so pausing/alt-tabbing never cancels a workout or basketball safe window.
    if live.paused then
        live.minigame = ""
    elseif cfg.show_activity and not live.loading and not live.initial_loading and not live.wasted and not live.busted then
        live.minigame = ""
        -- Detect playable JoySystem/arcade minigames via swapped player ped model
        if veh == nil then
            local ok_pm, ped_model = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", ped)
            if ok_pm and type(ped_model) == "string" then
                local pm_lbl = MINIGAME_PED_MODEL_BY_HASH[string.upper(ped_model)]
                if pm_lbl ~= nil then
                    live.minigame = pm_lbl
                end
            end
            -- Guard Tenebrae Lux enter/exit fade-out: the game swaps the ped back to Jason/Lucia for ~1-2s
            -- while still parked in the off-map Gulf arcade pocket (x < -8800, y in [-4500, -1500]).
            if live.minigame == "" and live.x < -8800.0 and live.y > -4500.0 and live.y < -1500.0 then
                live.minigame = "Playing Tenebrae Lux (JoySystem)"
            end
        end
        if live.minigame == "" and veh == nil then
            local ok_wp, wp_hash = pcall(vise.native.call, "WEAPON::GET_SELECTED_PED_WEAPON", "h->u32", ped)
            if ok_wp and type(wp_hash) == "number" then
                local wp_lbl = SPORTS_WEAPON_BY_HASH[wp_hash]
                if wp_lbl ~= nil then
                    live.minigame = wp_lbl
                end
            end
        end
        local function check_prop_entity(ent: any)
            if live.minigame ~= "" or ent == nil or not ViseHelpers.entity_exists(ent) then
                return
            end
            local ok_m, m_hash = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", ent)
            if ok_m and type(m_hash) == "string" then
                local up = string.upper(m_hash)
                local sp_lbl = CARRIED_SPORT_MODEL_BY_HASH[up]
                if sp_lbl ~= nil then
                    live.minigame = sp_lbl
                elseif WORKOUT_PROP_MODEL_BY_HASH[up] then
                    live.minigame = "Working Out"
                end
            end
        end
        if live.minigame == "" and veh == nil then
            local ok_we, we_ent = pcall(vise.native.call, "WEAPON::GET_CURRENT_PED_WEAPON_ENTITY_INDEX", "h,i32->h", ped, 0)
            if ok_we then
                check_prop_entity(we_ent)
            end
        end
        if live.minigame == "" and veh == nil then
            local ok_ce, carried = pcall(vise.native.call, "PED::_GET_FIRST_ENTITY_PED_IS_CARRYING", "h->h", ped)
            if ok_ce then
                check_prop_entity(carried)
            end
        end
        if live.minigame == "" and veh == nil then
            local ok_lh, lh_ent = pcall(vise.native.call, "ENTITY::_GET_ENTITY_ATTACHED_TO_PED_LEFT_HAND", "h->h", ped)
            if ok_lh then
                check_prop_entity(lh_ent)
            end
        end
        if live.minigame == "" and veh == nil then
            local ok_rh, rh_ent = pcall(vise.native.call, "ENTITY::_GET_ENTITY_ATTACHED_TO_PED_RIGHT_HAND", "h->h", ped)
            if ok_rh then
                check_prop_entity(rh_ent)
            end
        end
        if live.minigame == "" and veh == nil then
            local ok_at, is_att = pcall(vise.native.call, "ENTITY::IS_ENTITY_ATTACHED", "h->b", ped)
            if ok_at and is_att == true then
                local ok_ae, att_ent = pcall(vise.native.call, "ENTITY::GET_ENTITY_ATTACHED_TO", "h->h", ped)
                if ok_ae then
                    check_prop_entity(att_ent)
                end
            end
        end
        if live.minigame == "" and veh == nil then
            local ok_sc, using_sc = pcall(vise.native.call, "PED::IS_PED_USING_ANY_SCENARIO", "h,b->b", ped, false)
            local in_sc = ok_sc and using_sc == true
            if not in_sc then
                local ok_as, act_sc = pcall(vise.native.call, "TASK::IS_PED_ACTIVE_IN_SCENARIO", "h,b->b", ped, false)
                in_sc = ok_as and act_sc == true
            end
            if not in_sc then
                local ok_ts, has_sc = pcall(vise.native.call, "TASK::PED_HAS_USE_SCENARIO_TASK", "h->b", ped)
                in_sc = ok_ts and has_sc == true
            end
            if in_sc then
                local ok_st, sc_hash = pcall(vise.native.call, "TASK::_GET_SCENARIO_TYPE_OF_POINT_PED_IS_USING", "h->u32", ped)
                if ok_st and type(sc_hash) == "number" then
                    local sc_lbl = SCENARIO_ACTIVITY_BY_HASH[sc_hash]
                    if sc_lbl ~= nil then
                        live.minigame = sc_lbl
                    end
                end
            end
        end
        if live.minigame == "" and veh == nil and live.activity == "On Foot" then
            -- Playable gym, home workout & punching bag animations (~0ms when away thanks to HAS_ANIM_DICT_LOADED)
            if is_playing_anim_group(ped, GYM_WORKOUT_ANIMS) or is_playing_anim_group(ped, PUNCHING_BAG_ANIMS) then
                live.minigame = "Working Out"
            end
        end
        local matched_interaction: string? = nil
        if live.minigame == "" and veh == nil and live.activity == "On Foot" and shootout_timer_s <= 0.0 and not live.in_melee then
            matched_interaction = find_playing_interaction(ped)
            if matched_interaction ~= nil then
                live.minigame = matched_interaction
            end
        end
        if live.minigame == "Playing Basketball" then
            basketball_timer_s = 15.0
            workout_timer_s = 0.0
            interaction_timer_s = 0.0
        elseif live.minigame == "Working Out" then
            workout_timer_s = 20.0
            basketball_timer_s = 0.0
            interaction_timer_s = 0.0
        elseif matched_interaction ~= nil then
            last_interaction_label = matched_interaction
            interaction_timer_s = 4.0
            last_interaction_x = live.x
            last_interaction_y = live.y
            basketball_timer_s = 0.0
            workout_timer_s = 0.0
        elseif live.minigame ~= "" or veh ~= nil or live.phone_open or live.on_call or shootout_timer_s > 0.0 then
            basketball_timer_s = 0.0
            workout_timer_s = 0.0
            interaction_timer_s = 0.0
            last_interaction_label = ""
        elseif basketball_timer_s > 0.0 then
            live.minigame = "Playing Basketball"
        elseif workout_timer_s > 0.0 then
            live.minigame = "Working Out"
        elseif interaction_timer_s > 0.0 and last_interaction_label ~= "" then
            local dx_i = live.x - last_interaction_x
            local dy_i = live.y - last_interaction_y
            if (dx_i * dx_i + dy_i * dy_i) <= 36.0 then
                live.minigame = last_interaction_label
            else
                interaction_timer_s = 0.0
                last_interaction_label = ""
            end
        end
    else
        live.minigame = ""
        basketball_timer_s = 0.0
        workout_timer_s = 0.0
        interaction_timer_s = 0.0
        last_interaction_label = ""
    end

    -- Combat / Shootout / Melee detection (lightweight 0.25s shooting timer + 2s melee check)
    if live.paused then
        live.in_shootout = false
        live.in_melee = false
    elseif live.loading or live.initial_loading or live.wasted or live.busted or live.minigame ~= "" then
        shootout_timer_s = 0.0
        live.in_shootout = false
        live.in_melee = false
    else
        live.in_shootout = shootout_timer_s > 0.0
        if cfg.show_activity and veh == nil and not live.in_shootout then
            local ok_mc, in_mc = pcall(vise.native.call, "PED::IS_PED_IN_MELEE_COMBAT", "h->b", ped)
            live.in_melee = ok_mc and in_mc == true
        else
            live.in_melee = false
        end
    end

    -- Radio station & currently playing track detection (query when radio display, listening mode, cover art, or song button is enabled)
    live.radio_station = ""
    live.radio_hash = 0
    live.radio_track_hash = 0
    live.radio_song_text_hash = 0
    live.radio_track_time = 0.0
    live.radio_track_duration = 0.0
    if not cfg.show_radio and not cfg.radio_listening_mode and not cfg.show_song_cover_art and not cfg.show_song_button then
        return
    end
    local active_station_hash = 0
    local radio_ent: any = veh
    if veh ~= nil then
        -- Check whether the vehicle's radio is actually ON (or personal headphones on a radio-less bike/boat).
        -- When the player switches the car radio OFF, GET_PLAYER_RADIO_STATION_INDEX / HASH can still retain
        -- the last tuned station, so gate on _GET_ENTITY_RADIO_IS_ON / _GET_LOCAL_PLAYER_RADIO_IS_ON first.
        local ok_vr, has_veh_radio = pcall(vise.native.call, "AUDIO::DOES_PLAYER_VEH_HAVE_RADIO", "->b")
        local ok_eon, ent_radio_on = pcall(vise.native.call, "AUDIO::_GET_ENTITY_RADIO_IS_ON", "h,b->b", veh, false)
        local ok_lon, loc_radio_on = pcall(vise.native.call, "AUDIO::_GET_LOCAL_PLAYER_RADIO_IS_ON", "->b")
        local veh_radio_active = false
        if ok_vr and has_veh_radio == false then
            veh_radio_active = ok_lon and loc_radio_on == true
        elseif ok_eon then
            veh_radio_active = ent_radio_on == true
        else
            veh_radio_active = not (ok_lon and loc_radio_on == false)
        end
        local ok_ri, r_idx = pcall(vise.native.call, "AUDIO::GET_PLAYER_RADIO_STATION_INDEX", "->i32")
        local radio_off = (not veh_radio_active) or (ok_ri and type(r_idx) == "number" and (r_idx == 255 or r_idx < 0))
        if not radio_off then
            local ok_er, er_hash = pcall(vise.native.call, "AUDIO::_GET_ENTITY_RADIO_STATION", "h->u32", veh)
            local ok_rh, p_hash = pcall(vise.native.call, "AUDIO::_GET_PLAYER_RADIO_STATION_HASH", "->u32")
            local r_hash = if ok_er and type(er_hash) == "number" and er_hash ~= 0 then er_hash elseif ok_rh and type(p_hash) == "number" then p_hash else 0
            local st_name = if r_hash ~= 0 then RADIO_STATION_BY_HASH[r_hash] else nil
            if st_name ~= nil then
                live.radio_station = st_name
                active_station_hash = r_hash
            elseif ok_ri and type(r_idx) == "number" then
                local by_idx = RADIO_STATION_BY_INDEX[r_idx]
                if by_idx ~= nil then
                    live.radio_station = by_idx
                    active_station_hash = r_hash
                end
            end
        end
    else
        -- On foot: activate for personal radio (headphones) OR a picked-up / carried portable radio turned on by the player,
        -- never ambient/world radios sitting nearby.
        local ok_ron, radio_on = pcall(vise.native.call, "AUDIO::_GET_LOCAL_PLAYER_RADIO_IS_ON", "->b")
        local ok_ri, r_idx = pcall(vise.native.call, "AUDIO::GET_PLAYER_RADIO_STATION_INDEX", "->i32")
        local valid_personal_idx = ok_ri and type(r_idx) == "number" and r_idx >= 0 and r_idx <= 24
        if ok_ron and radio_on == true and valid_personal_idx then
            local ok_rh, r_hash = pcall(vise.native.call, "AUDIO::_GET_PLAYER_RADIO_STATION_HASH", "->u32")
            local st_name = if ok_rh and type(r_hash) == "number" then RADIO_STATION_BY_HASH[r_hash] else nil
            if st_name ~= nil and type(r_hash) == "number" then
                live.radio_station = st_name
                active_station_hash = r_hash
            elseif type(r_idx) == "number" then
                local by_idx = RADIO_STATION_BY_INDEX[r_idx]
                if by_idx ~= nil then
                    live.radio_station = by_idx
                    if ok_rh and type(r_hash) == "number" then
                        active_station_hash = r_hash
                    end
                end
            end
        end
        if live.radio_station == "" then
            local function check_held_radio(ent: any)
                if live.radio_station ~= "" or ent == nil or not ViseHelpers.entity_exists(ent) then
                    return
                end
                local ok_on, is_on = pcall(vise.native.call, "AUDIO::_GET_ENTITY_RADIO_IS_ON", "h,b->b", ent, false)
                if not ok_on or is_on ~= true then
                    return
                end
                local ok_st, st_hash = pcall(vise.native.call, "AUDIO::_GET_ENTITY_RADIO_STATION", "h->u32", ent)
                local r_hash = if ok_st and type(st_hash) == "number" then st_hash else 0
                if r_hash == 0 or RADIO_STATION_BY_HASH[r_hash] == nil then
                    local ok_tu, tu_hash = pcall(vise.native.call, "AUDIO::_GET_ENTITY_TUNED_RADIO_STATION", "h->u32", ent)
                    if ok_tu and type(tu_hash) == "number" and tu_hash ~= 0 then
                        r_hash = tu_hash
                    end
                end
                local st_name = if r_hash ~= 0 then RADIO_STATION_BY_HASH[r_hash] else nil
                if st_name ~= nil then
                    live.radio_station = st_name
                    active_station_hash = r_hash
                    radio_ent = ent
                end
            end
            local ok_ce, carried = pcall(vise.native.call, "PED::_GET_FIRST_ENTITY_PED_IS_CARRYING", "h->h", ped)
            if ok_ce then
                check_held_radio(carried)
            end
            if live.radio_station == "" then
                local ok_lh, lh_ent = pcall(vise.native.call, "ENTITY::_GET_ENTITY_ATTACHED_TO_PED_LEFT_HAND", "h->h", ped)
                if ok_lh then
                    check_held_radio(lh_ent)
                end
            end
            if live.radio_station == "" then
                local ok_rh, rh_ent = pcall(vise.native.call, "ENTITY::_GET_ENTITY_ATTACHED_TO_PED_RIGHT_HAND", "h->h", ped)
                if ok_rh then
                    check_held_radio(rh_ent)
                end
            end
            if live.radio_station == "" then
                local ok_we, we_ent = pcall(vise.native.call, "WEAPON::GET_CURRENT_PED_WEAPON_ENTITY_INDEX", "h,i32->h", ped, 0)
                if ok_we then
                    check_held_radio(we_ent)
                end
            end
        end
    end

    if live.radio_station ~= "" then
        live.radio_hash = active_station_hash
        if active_station_hash ~= 0 then
            local sh_i32 = if active_station_hash >= 0x80000000 then (active_station_hash - 0x100000000) else active_station_hash
            local ok_tr, tr_hash = pcall(vise.native.call, "AUDIO::GET_CURRENT_TRACK_SOUND_NAME", "i32->u32", sh_i32)
            if ok_tr and type(tr_hash) == "number" and tr_hash ~= 0 then
                live.radio_track_hash = tr_hash
            end
            local ok_tt, tr_time = pcall(vise.native.call, "AUDIO::_GET_CURRENT_TRACK_TIME", "u32->f32", active_station_hash)
            if ok_tt and type(tr_time) == "number" and tr_time >= 0.0 and tr_time < 86400.0 then
                live.radio_track_time = tr_time
            end
            local ok_td, tr_dur = pcall(vise.native.call, "AUDIO::_GET_CURRENT_TRACK_DURATION", "u32->f32", active_station_hash)
            if ok_td and type(tr_dur) == "number" and tr_dur > 0.0 and tr_dur < 86400.0 then
                live.radio_track_duration = tr_dur
            end
        end
        if radio_ent ~= nil then
            local ok_st, st_hash = pcall(vise.native.call, "AUDIO::_FIND_ENTITY_RADIO_SONG_TEXT", "h->u32", radio_ent)
            if ok_st and type(st_hash) == "number" and st_hash ~= 0 then
                live.radio_song_text_hash = st_hash
            end
        end
    end
end

vise.on_tick(function(dt: number)
    local safe_dt = ViseHelpers.safe_dt(dt, 0.25)
    uptime_s += safe_dt
    poll_accum_s += safe_dt
    heartbeat_accum_s += safe_dt
    -- Freeze activity grace timers while paused so pausing/alt-tabbing never expires a safe window
    if not live.paused then
        if shootout_timer_s > 0.0 then
            shootout_timer_s = math.max(0.0, shootout_timer_s - safe_dt)
        end
        if basketball_timer_s > 0.0 then
            basketball_timer_s = math.max(0.0, basketball_timer_s - safe_dt)
        end
        if workout_timer_s > 0.0 then
            workout_timer_s = math.max(0.0, workout_timer_s - safe_dt)
        end
        if interaction_timer_s > 0.0 then
            interaction_timer_s = math.max(0.0, interaction_timer_s - safe_dt)
        end
    end
    if reset_confirm_s > 0.0 then
        reset_confirm_s = math.max(0.0, reset_confirm_s - safe_dt)
        if reset_confirm_s == 0.0 then
            sync_menu_bridge()
        end
    end

    -- Ultra-light 4 Hz check (only while active & unpaused) so brief bursts and punching-bag jabs aren't missed.
    -- Excludes sports equipment (e.g. shooting a basketball uses WEAPON_SPORTS_BASKETBALL!) and unarmed.
    shoot_check_accum_s += safe_dt
    if shoot_check_accum_s >= 0.25 then
        shoot_check_accum_s = 0.0
        if cfg.enabled and cfg.show_activity and live.online and not live.paused and not live.loading and not live.wasted and not live.busted and cached_ped ~= nil and vise.native.available() then
            if not live.in_vehicle and (live.minigame == "" or live.minigame == "Working Out") then
                if is_playing_anim_group(cached_ped, PUNCHING_BAG_ANIMS) then
                    workout_timer_s = 20.0
                    basketball_timer_s = 0.0
                    interaction_timer_s = 0.0
                    live.minigame = "Working Out"
                    live.in_melee = false
                end
            end
            if live.minigame == "" then
                local ok_sh, shooting = pcall(vise.native.call, "PED::IS_PED_SHOOTING", "h->b", cached_ped)
                if ok_sh and shooting == true then
                    local ok_wp, wp_hash = pcall(vise.native.call, "WEAPON::GET_SELECTED_PED_WEAPON", "h->u32", cached_ped)
                    local sport_lbl = if ok_wp and type(wp_hash) == "number" then SPORTS_WEAPON_BY_HASH[wp_hash] else nil
                    if sport_lbl == "Playing Basketball" then
                        basketball_timer_s = 15.0
                        live.minigame = "Playing Basketball"
                    elseif sport_lbl == nil and ok_wp and type(wp_hash) == "number" and wp_hash ~= 0 and wp_hash ~= 0xA2719263 then
                        shootout_timer_s = 12.0
                    end
                end
            end
        end
    end

    if not live.initial_loading and not live.loading then
        bridge:poll()
    end

    if pending_save_cfg then
        pending_save_cfg = false
        persist_config()
        write_live_snapshot()
        heartbeat_accum_s = 0.0
    end

    if poll_accum_s >= POLL_INTERVAL_S then
        poll_accum_s = 0.0
        sample_state()

        local sig = string.format(
            "%s|%s|%s|%s|%s|%s|%d|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%u|%s|%s|%u|%u|%s|%s|%d|%d|%d|%d|%d|%d|%d|%d",
            tostring(live.online),
            live.protagonist,
            tostring(live.together),
            tostring(live.in_mission),
            if cfg.show_mission then live.active_mission else "",
            if cfg.show_mission then live.last_mission else "",
            if cfg.show_chapter then live.story_chapter else 0,
            live.save_write_count,
            tostring(live.paused),
            tostring(live.loading),
            tostring(live.initial_loading),
            tostring(live.phone_open),
            tostring(live.on_call),
            tostring(live.switching_char),
            tostring(live.wasted),
            tostring(live.busted),
            tostring(live.in_shootout),
            tostring(live.in_melee),
            live.minigame,
            if cfg.show_weather then live.weather_hash else 0,
            if cfg.show_vehicle then live.vehicle_model else "",
            if cfg.show_radio or cfg.radio_listening_mode or cfg.show_song_cover_art or cfg.show_song_button then live.radio_station else "",
            if cfg.radio_listening_mode or cfg.show_song_cover_art or cfg.show_song_button then live.radio_track_hash else 0,
            if cfg.radio_listening_mode or cfg.show_song_cover_art or cfg.show_song_button then live.radio_song_text_hash else 0,
            live.activity,
            live.region,
            live.interior_id,
            math.floor(live.x / 20.0),
            math.floor(live.y / 20.0),
            live.wanted_level,
            if cfg.show_money then live.money else -1,
            if cfg.show_clock then live.clock_h * 60 + live.clock_m else 0,
            if cfg.show_speed then live.speed_mph else 0,
            if cfg.enabled then 1 else 0
        )

        if sig ~= last_signature or heartbeat_accum_s >= HEARTBEAT_INTERVAL_S then
            last_signature = sig
            heartbeat_accum_s = 0.0
            write_live_snapshot()
        end
    end
end)

-- ---------------------------------------------------------------------------
-- 6. In-game ImGui overlay configuration window (`vise.ui.on_menu`)
-- ---------------------------------------------------------------------------

local function ui_toggle(label: string, field: string)
    local next_v, changed = vise.ui.checkbox(label, (cfg :: any)[field] == true)
    if changed then
        (cfg :: any)[field] = next_v
        if field == "enabled" or field == "use_official_app_id" or field == "check_updates" then
            pending_save_cfg = true
        else
            on_manual_cfg_change()
        end
        sync_menu_bridge()
    end
end

if vise.ui and vise.ui.on_menu then
    vise.ui.on_menu(function()
        vise.ui.push_color("title_bg", 0.24, 0.12, 0.32, 0.96)
        vise.ui.push_color("border", 0.96, 0.42, 0.68, 0.90)
        vise.ui.push_color("button", 0.30, 0.16, 0.40, 0.92)
        vise.ui.push_color("button_hover", 0.48, 0.24, 0.58, 0.96)

        vise.ui.window("Discord Rich Presence", function()
            ui_toggle("Enable Discord RPC", "enabled")
            ui_toggle("Official Discord GTA VI Entry (Recent Activity)", "use_official_app_id")
            ui_toggle("Auto-Check for Updates (GitHub)", "check_updates")
            vise.ui.separator()

            vise.ui.text("Settings Preset: " .. active_preset_label())
            for i = 1, #PRESET_ORDER do
                if i > 1 then
                    vise.ui.same_line()
                end
                local entry = PRESET_ORDER[i]
                local lbl = if active_preset == entry.id then ("[" .. entry.label .. "]") else entry.label
                if vise.ui.button(lbl) then
                    apply_settings_preset(entry.id)
                    sync_menu_bridge()
                end
            end
            vise.ui.separator()

            if active_preset == "default" then
                vise.ui.text("Core Display:")
                ui_toggle("Mission / Free Roam", "show_mission")
                ui_toggle("Story Chapter (Chapter 1-5)", "show_chapter")
                ui_toggle("Story Progress % (from save)", "show_progress")
                ui_toggle("World Location (Leonida Region)", "show_location")
                ui_toggle("Precise Location (Houses & Shops)", "show_precise_location")
                ui_toggle("Character Text (Jason / Lucia)", "show_character")
                ui_toggle("Character Small Icon (Jason / Lucia)", "show_character_icon")
                ui_toggle("Activity & Minigames", "show_activity")
                ui_toggle("Vehicle Name (e.g. Driving a Banshee)", "show_vehicle")
                ui_toggle("Paused / Main Menu / Loading State", "show_menu_state")

                vise.ui.separator()
                vise.ui.text("Icons & Buttons:")
                local shown_icon = if demo_preset_index > 0 and demo_icon_override ~= nil then demo_icon_override else cfg.icon_option
                vise.ui.text("GTA VI Large Icon: " .. (ICON_LABELS[shown_icon] or ("Option " .. tostring(shown_icon))))
                for opt = 1, 5 do
                    if opt > 1 and opt ~= 4 then
                        vise.ui.same_line()
                    end
                    local name = ICON_LABELS[opt] or ("Icon " .. tostring(opt))
                    local label = if shown_icon == opt then ("[" .. name .. "]") else name
                    if vise.ui.button(label) then
                        if demo_preset_index > 0 then
                            demo_icon_override = opt
                            demo_radio_icon_override = false
                        end
                        if cfg.icon_option ~= opt or demo_preset_index > 0 then
                            cfg.icon_option = opt
                            on_manual_cfg_change()
                            sync_menu_bridge()
                        end
                    end
                end
                ui_toggle("Use Runner Logo as Big Icon (If Available)", "show_runner_logo")
                ui_toggle("Profile Button 1 (Mod Link)", "show_button_1")
                ui_toggle("Profile Button 2 (Runner / VISE Link)", "show_button_2")
                if cfg.show_button_2 then
                    ui_toggle("Button 2: Link to Detected Runner", "button_2_use_runner")
                end

                vise.ui.separator()
                vise.ui.text("Radio & Extras:")
                ui_toggle("Wanted Stars", "show_wanted")
                ui_toggle("Radio Station (When Playing)", "show_radio")
                ui_toggle("Listening To Radio Song (Discord)", "radio_listening_mode")
                if cfg.radio_listening_mode then
                    ui_toggle("Use Radio Station Logo as Big Icon", "radio_station_icon")
                end
                ui_toggle("Song Cover Art as Big Icon (Radio)", "show_song_cover_art")
                ui_toggle("Song Link Button (When Playing)", "show_song_button")
                if cfg.show_song_button then
                    vise.ui.text("Song Link Platform: " .. (SONG_SERVICE_LABELS[cfg.song_button_service] or "Spotify"))
                    for s_idx = 1, #SONG_SERVICE_LABELS do
                        if s_idx > 1 and s_idx ~= 4 then
                            vise.ui.same_line()
                        end
                        local sname = SONG_SERVICE_LABELS[s_idx]
                        local slabel = if cfg.song_button_service == s_idx then ("[" .. sname .. "]") else sname
                        if vise.ui.button(slabel) then
                            if cfg.song_button_service ~= s_idx then
                                cfg.song_button_service = s_idx
                                on_manual_cfg_change()
                                sync_menu_bridge()
                            end
                        end
                    end
                end
                ui_toggle("Elapsed Session Timer", "show_elapsed")
                ui_toggle("In-Game Clock", "show_clock")
                if cfg.show_clock then
                    ui_toggle("Use 12-Hour Clock (unchecked = 24h)", "use_12h_clock")
                end
                ui_toggle("Live Leonida Weather", "show_weather")
                ui_toggle("Cash / Money Balance", "show_money")
                ui_toggle("Vehicle Speed", "show_speed")
                if cfg.show_speed then
                    ui_toggle("Use MPH (unchecked = KM/H)", "use_mph")
                end
            else
                vise.ui.text("Preset locked (" .. active_preset_label() .. ").")
                vise.ui.text("Switch to [Default] to edit individual settings.")
            end

            vise.ui.separator()
            vise.ui.text("Demo / Screenshot Presets: " .. demo_label())
            local live_btn = if demo_preset_index == 0 then "[Live]" else "Live"
            if vise.ui.button(live_btn) then
                if demo_preset_index ~= 0 then
                    demo_preset_index = 0
                    demo_icon_override = nil
                    demo_radio_icon_override = nil
                    pending_save_cfg = true
                    sync_menu_bridge()
                end
            end
            for i = 1, #DEMO_PRESETS do
                if i ~= 4 and i ~= 8 then
                    vise.ui.same_line()
                end
                local p = DEMO_PRESETS[i]
                local lbl = if demo_preset_index == i then ("[" .. p.short .. "]") else p.short
                if vise.ui.button(lbl) then
                    if demo_preset_index ~= i then
                        demo_preset_index = i
                        demo_icon_override = p.icon_option or cfg.icon_option
                        demo_radio_icon_override = p.radio_station_icon == true
                        pending_save_cfg = true
                        sync_menu_bridge()
                    end
                end
            end

            vise.ui.separator()
            local p1, p2 = format_preview()
            vise.ui.text("Live Preview:")
            vise.ui.text("  " .. p1)
            vise.ui.text("  " .. p2)
            vise.ui.text(string.format("Coords: (%.0f, %.0f, %.0f) | %s", live.x, live.y, live.z, live.protagonist))
            if active_preset == "default" then
                vise.ui.separator()
                if reset_confirm_s > 0.0 then
                    vise.ui.text("Reset ALL Default settings to factory values?")
                    if vise.ui.button("Cancel") then
                        reset_confirm_s = 0.0
                        sync_menu_bridge()
                    end
                    vise.ui.same_line()
                    if vise.ui.button("Yes, Reset All") then
                        restore_factory_defaults()
                        sync_menu_bridge()
                    end
                else
                    if vise.ui.button("Restore Factory Defaults...") then
                        reset_confirm_s = 5.0
                        sync_menu_bridge()
                    end
                end
            end
        end, {
            x = 40,
            y = 40,
            w = 340,
            auto_resize = true,
            bg = { 0.08, 0.05, 0.11, 0.92 },
        })

        vise.ui.pop_color(4)
    end)
end

vise.on_unload(function(reason: string)
    live.active = false
    pcall(write_live_snapshot)
    vise.log("discord_rpc: unloaded (" .. tostring(reason) .. ")")
end)

vise.log("discord_rpc: loaded (exporting to scripts/.data/discord_rpc.json)")
