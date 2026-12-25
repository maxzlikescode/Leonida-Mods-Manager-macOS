-- Leonida Mod Loader Discord Rich Presence (ViceLua)
-- Runs natively inside ViceHook's built-in ViceLua host (no VISE required).
-- Writes live game telemetry to telemetry.json every 2 seconds.

local PERSCHAR_JASON = 0x072B3FF4
local PERSCHAR_LUCIA = 0xD058819F
local MODEL_JASON = "0xC2EF4E3028B7EF11"
local MODEL_LUCIA = "0x0D55AC9A19F4487A"

local RADIO_STATION_BY_HASH = {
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

local RADIO_STATION_BY_INDEX = {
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

local beat = 0

local function try(fn, ...)
    local ok, a, b, c = pcall(fn, ...)
    if ok then return a, b, c end
    return nil
end

local function native(name, ...)
    return try(vh.native, name, ...)
end

local function u32(v)
    if type(v) ~= "number" then return 0 end
    return math.floor(v) & 0xFFFFFFFF
end

local function hex64(v)
    if type(v) == "string" then
        local up = v:upper()
        if up:sub(1, 2) == "0X" then return "0x" .. up:sub(3) end
        return up
    end
    if type(v) == "number" then
        return string.format("0x%016X", math.floor(v))
    end
    return ""
end

local function resolve_protagonist(me)
    local ch = native("PLAYER::_GET_PLAYER_CHARACTER_HASH", 0)
    if type(ch) == "number" then
        local u = u32(ch)
        if u == PERSCHAR_JASON then return "Jason", ch, nil, nil end
        if u == PERSCHAR_LUCIA then return "Lucia", ch, nil, nil end
    end
    local key = try(vh.model_key, me)
    local h = key and hex64(key) or ""
    if h == MODEL_JASON then return "Jason", ch, h, nil end
    if h == MODEL_LUCIA then return "Lucia", ch, h, nil end
    local name = key and tostring(try(vh.model_name, key) or ""):lower() or ""
    if name:find("jason") or name:find("player_zero") or name:find("ig_jason") then return "Jason", ch, h, name end
    if name:find("lucia") or name:find("player_one") or name:find("ig_lucia") then return "Lucia", ch, h, name end
    local is_male = native("PED::IS_PED_MALE", me)
    if is_male == true then return "Jason", ch, h, name end
    if is_male == false then return "Lucia", ch, h, name end
    return "Unknown", ch, h, name
end

local function valid_handle(h)
    return h ~= nil and h ~= 0 and h ~= false and h ~= ""
end

vh.every(2000, function()
    beat = beat + 1
    local t = {
        active = true,
        beat = beat,
        online = false,
        in_world = false,
        loading = false,
        initial_loading = false,
        paused = false,
        radio_station = "",
        radio_hash = 0,
        radio_track_hash = 0,
        radio_song_text_hash = 0,
        radio_track_time = 0,
        radio_track_duration = 0,
    }

    local me = native("PLAYER::PLAYER_PED_ID")
    if not valid_handle(me) then
        vh.write_file("telemetry.json", vh.json.encode(t))
        return
    end

    local at = native("ENTITY::GET_ENTITY_COORDS", me, true)
    local x, y, z = 0, 0, 0
    if type(at) == "table" then
        x = tonumber(at.x or at[1]) or 0
        y = tonumber(at.y or at[2]) or 0
        z = tonumber(at.z or at[3]) or 0
    end

    local valid_pos = (x * x + y * y) > 1.0 and math.abs(x) < 20000 and math.abs(y) < 20000
    t.in_world = valid_pos
    t.online = valid_pos
    t.x, t.y, t.z = x, y, z

    if not valid_pos then
        t.activity = "Main Menu / Loading"
        vh.write_file("telemetry.json", vh.json.encode(t))
        return
    end

    local paused = native("MISC::_GET_PAUSE_STATE_FLAGS")
    t.paused = (paused == true)

    local who, dbg_ch, dbg_key, dbg_name = resolve_protagonist(me)
    t.protagonist = who
    if who ~= "Unknown" then
        t.who = who:lower()
    end

    local interior = native("INTERIOR::GET_INTERIOR_FROM_ENTITY", me)
    t.interior_id = (type(interior) == "number" and interior > 0) and math.floor(interior) or 0

    -- Vehicle & activity detection (try GET_VEHICLE_PED_IS_USING first, matching GTA VI 1.0.2.1)
    local car = native("PED::GET_VEHICLE_PED_IS_USING", me, false)
    local in_veh = valid_handle(car)
    if not in_veh then
        local flag = native("PED::IS_PED_IN_ANY_VEHICLE", me, false)
        if flag == true then
            in_veh = true
            car = native("PED::GET_VEHICLE_PED_IS_IN", me, false)
        end
    end
    t.in_vehicle = in_veh
    t.driving = in_veh

    local dbg_veh_hash = ""
    if in_veh and valid_handle(car) then
        local vkey = try(vh.model_key, car)
        if vkey ~= nil then
            t.vehicle_model = hex64(vkey)
            dbg_veh_hash = t.vehicle_model
            local vname = try(vh.model_name, vkey)
            if type(vname) == "string" and vname ~= "" then t.vehicle = vname end
        else
            local em = native("ENTITY::GET_ENTITY_MODEL", car)
            if em ~= nil then
                t.vehicle_model = hex64(em)
                dbg_veh_hash = t.vehicle_model
            end
        end
        local spd = native("ENTITY::GET_ENTITY_SPEED", car)
        if type(spd) == "number" and spd >= 0 then
            t.speed_mph = math.floor(spd * 2.236936 + 0.5)
            t.speed_kph = math.floor(spd * 3.6 + 0.5)
        end
        if native("PED::IS_PED_IN_ANY_BOAT", me) == true then
            t.activity = "Boating"
        elseif z > 95.0 and (t.speed_mph or 0) >= 25 then
            t.activity = "Flying"
        else
            t.activity = "Driving"
        end
    else
        t.speed_mph = 0
        t.speed_kph = 0
        if native("PED::IS_PED_SWIMMING_UNDER_WATER", me) == true then
            t.activity = "Diving"
        elseif native("PED::IS_PED_SWIMMING", me) == true then
            t.activity = "Swimming"
        elseif native("PED::IS_PED_IN_PARACHUTE_FREE_FALL", me) == true then
            t.activity = "Skydiving"
        else
            t.activity = "On Foot"
        end
    end

    -- Wanted level (try ped handle first, then player index)
    local wanted = native("PLAYER::GET_PLAYER_WANTED_LEVEL", me)
    if type(wanted) ~= "number" then
        local pid = native("PLAYER::PLAYER_ID")
        if pid ~= nil then wanted = native("PLAYER::GET_PLAYER_WANTED_LEVEL", pid) end
    end
    t.wanted_level = (type(wanted) == "number" and wanted >= 0) and math.floor(wanted) or 0
    t.wanted = t.wanted_level

    -- In-game clock
    local ch = native("CLOCK::GET_CLOCK_HOURS")
    local cm = native("CLOCK::GET_CLOCK_MINUTES")
    if type(ch) == "number" then t.clock_h = math.floor(ch) % 24 end
    if type(cm) == "number" then t.clock_m = math.floor(cm) % 60 end

    -- Wasted / Arrested
    t.wasted = (native("ENTITY::IS_ENTITY_DEAD", me) == true)
    if not t.wasted then
        t.busted = (native("PLAYER::IS_PLAYER_BEING_ARRESTED", 0, true) == true)
    end

    -- In-mission
    local on_mission = native("MISC::GET_MISSION_FLAG")
    if type(on_mission) == "boolean" then t.in_mission = on_mission end

    -- Radio station & current track detection
    local active_station_hash = 0
    local r_idx = native("AUDIO::GET_PLAYER_RADIO_STATION_INDEX")
    local has_idx = (type(r_idx) == "number" and r_idx >= 0 and r_idx <= 24)
    local r_on_veh_raw = (in_veh and valid_handle(car)) and native("AUDIO::_GET_ENTITY_RADIO_IS_ON", car, false) or nil
    local r_on_loc_raw = native("AUDIO::_GET_LOCAL_PLAYER_RADIO_IS_ON")
    local er_hash = (in_veh and valid_handle(car)) and u32(native("AUDIO::_GET_ENTITY_RADIO_STATION", car)) or 0
    local p_hash = u32(native("AUDIO::_GET_PLAYER_RADIO_STATION_HASH"))
    local r_hash = (er_hash ~= 0) and er_hash or p_hash
    local radio_active = (in_veh and has_idx) or (r_on_loc_raw == true and has_idx)
    if radio_active then
        local st_name = (r_hash ~= 0) and RADIO_STATION_BY_HASH[r_hash] or nil
        if not st_name and has_idx then st_name = RADIO_STATION_BY_INDEX[r_idx] end
        if st_name then
            t.radio_station = st_name
            active_station_hash = r_hash
        end
    end

    if t.radio_station ~= "" then
        t.radio_hash = active_station_hash
        if active_station_hash ~= 0 then
            local sh_i32 = (active_station_hash >= 0x80000000) and (active_station_hash - 0x100000000) or active_station_hash
            local tr_hash = u32(native("AUDIO::GET_CURRENT_TRACK_SOUND_NAME", sh_i32))
            if tr_hash ~= 0 then t.radio_track_hash = tr_hash end
            local tr_time = native("AUDIO::_GET_CURRENT_TRACK_TIME", active_station_hash)
            if type(tr_time) == "number" and tr_time >= 0 and tr_time < 86400 then
                t.radio_track_time = math.floor(tr_time * 10 + 0.5) / 10
            end
            local tr_dur = native("AUDIO::_GET_CURRENT_TRACK_DURATION", active_station_hash)
            if type(tr_dur) == "number" and tr_dur > 0 and tr_dur < 86400 then
                t.radio_track_duration = math.floor(tr_dur * 10 + 0.5) / 10
            end
        end
        if in_veh and valid_handle(car) then
            local st_hash = u32(native("AUDIO::_FIND_ENTITY_RADIO_SONG_TEXT", car))
            if st_hash ~= 0 then t.radio_song_text_hash = st_hash end
        end
    end

    t._dbg = {
        ch = dbg_ch,
        ped_key = dbg_key,
        ped_name = dbg_name,
        veh_hash = dbg_veh_hash,
        r_idx = r_idx,
        r_hash = r_hash,
        r_veh = r_on_veh_raw,
        r_loc = r_on_loc_raw,
    }

    vh.write_file("telemetry.json", vh.json.encode(t))
end)
