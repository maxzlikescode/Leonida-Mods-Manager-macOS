-- SPDX-License-Identifier: GPL-3.0-only
-- Lua port of the presence builder in gta6_rpc.py 1.2.1, Copyright (C) 2026 michaelpopi1.
-- Ported for Leonida Mod Loader. One JSON request per line on stdin, one reply per line on stdout.
local here = arg[0]:match("^(.*)/[^/]*$") or "."
package.path = here .. "/?.lua;" .. package.path
local json = require("json")
local floor, fmt = math.floor, string.format

local function load(name)
    local f = assert(io.open(here .. "/" .. name, "rb"))
    local text = f:read("a"); f:close()
    return json.decode((text:gsub("^\239\187\191", "")))
end

local config, places, map_regions = load("config.json"), load("places.json"), load("map_regions.json")
local WEATHER, PRESETS = load("weather.json"), load("presets.json")
local vehicles = {}
for k, v in pairs(load("vehicles.json")) do
    if v[1] and v[2] and v[1] ~= "" then vehicles[k:upper()] = { v[1], v[2] ~= "" and v[2] or "Driving" } end
end
local raw_radio = load("radio_tracks.json")
local tracks, track_hashes = raw_radio.tracks, {}
for k, v in pairs(raw_radio.hashes) do track_hashes[math.tointeger(tonumber(k))] = v + 1 end

-- Python-like truth, numbers and text
local function truthy(v)
    if v == nil or v == false or v == 0 or v == "" then return false end
    return type(v) ~= "table" or next(v) ~= nil
end
local function num(v) return tonumber(v) or 0 end
local function int(v) local n = num(v); return n < 0 and math.ceil(n) or floor(n) end
local function u32(v) return int(v) & 0xFFFFFFFF end
local function str(v) if v == nil then return "" end return tostring(v) end
local function trim(s) return (str(s):gsub("^%s+", ""):gsub("%s+$", "")) end
local function len(s) return utf8.len(s) or #s end
local function cut(s, n)
    if len(s) <= n then return s end
    return s:sub(1, (utf8.offset(s, n + 1) or (n + 1)) - 1)
end
local function has(s, part) return s:find(part, 1, true) ~= nil end
local function starts(s, p) return s:sub(1, #p) == p end
local function any(s, list) for _, k in ipairs(list) do if has(s, k) then return true end end return false end
local function one_of(v, ...) for _, x in ipairs({ ... }) do if v == x then return true end end return false end
local function either(a, b) if truthy(a) then return a end return b end

local ALIASES = { ["Jason's Keys House"] = "Jason's House" }
local function alias(p) return ALIASES[p] or p end

local function precise_name(place, region)
    local clean = alias(place)
    local i, j = clean:find(" - ", 1, true)
    if i then return clean:sub(1, i - 1) .. " in " .. clean:sub(j + 1) end
    if region ~= "" and not has(clean:lower(), region:lower()) then return clean .. " in " .. region end
    return clean
end

local function lookup_place(x, y, z, max_xy)
    local best, score = nil, math.huge
    max_xy = max_xy or 35.0
    for _, p in ipairs(places) do
        local name, tier, px, py, pz = p[1], p[2], p[3], p[4], p[5]
        local d2 = (x - px) ^ 2 + (y - py) ^ 2
        local limit = tier == 1 and max_xy * max_xy or 784.0
        if d2 <= limit and math.abs(z - pz) <= 16.0 then
            local s = math.sqrt(d2) + (tier - 1) * 6.0
            if s < score then score, best = s, name end
        end
    end
    return best
end

local function lookup_region(x, y)
    for _, r in ipairs(map_regions) do
        local b, poly = r[4], r[5]
        if b[1] <= x and x <= b[2] and b[3] <= y and y <= b[4] then
            local inside, j = false, #poly
            for i = 1, #poly do
                local xi, yi, xj, yj = poly[i][1], poly[i][2], poly[j][1], poly[j][2]
                if (yi > y) ~= (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi + 1e-12) + xi then inside = not inside end
                j = i
            end
            if inside then return trim(r[1]), trim(r[3]) end
        end
    end
end

local function is_gun(p) return any(p:lower(), { "gun store", "gun supply", "guns aplenty", "guns & ammo", "tequesta guns",
    "tactical outlet guns", "ammu-nation", "firearms", "hunting supplies", "richardson hunting", "pawn & gun", "gun & pawn" }) end
local function is_clothing(p) return any(p:lower(), { "clothes store", "clothing", "boutique", "suburban", "swimwear",
    "island wear", "shoe store", "we have shoes" }) end
local function is_garage(p) return has(p:lower(), "garage") end
local function is_mod_shop(p)
    local low = p:lower()
    if has(low, "food store") or low:sub(-4) == " gas" then return false end
    return any(low, { "pay 'n' spray", "mod shop", "customs", "auto care", "autocare", "auto repair", "auto shop" })
end
local function is_wash(p) return has(p:lower(), "car wash") end

local function article(name)
    local s = trim(name)
    if s == "" then return "a" end
    local yr, after = s:match("^'(%d%d)(.?)")
    if yr and not after:match("[%w_]") then
        return (starts(yr, "0") or starts(yr, "8") or yr == "11" or yr == "18") and "an" or "a"
    end
    local d = s:match("^(%d+)")
    if d then
        if starts(d, "0") or starts(d, "8") then return "an" end
        if d == "11" or d == "18" or (#d == 4 and one_of(d:sub(1, 2), "11", "18")) then return "an" end
        return "a"
    end
    local tok = s:match("^[^%s%-/]+") or ""
    if tok:find("%a") and tok == tok:upper() and tok:sub(1, 1):match("[FHLMNRSX]") and #tok <= 4 then
        if tok:find("%d") or #tok <= 2 or not tok:find("[AEIOUY]") or one_of(tok, "SUV", "ATV", "MPV", "HEV", "MUV") then
            return "an"
        end
    end
    local low = s:lower()
    if low:sub(1, 1):match("[aeiou]") then
        if starts(low, "uni") or starts(low, "eu") or starts(low, "use") or starts(low, "one ") or starts(low, "one-") then return "a" end
        return "an"
    end
    return "a"
end

local function vehicle_phrase(verb, name)
    local clean = trim(name)
    local art = article(clean)
    if verb == "Boating" then return "Boating in " .. art .. " " .. clean end
    if verb == "Cycling" then return "Cycling on " .. art .. " " .. clean end
    return verb .. " " .. art .. " " .. clean
end

local SERVICES = {
    { "Spotify", "https://open.spotify.com/search/" }, { "YouTube Music", "https://music.youtube.com/search?q=" },
    { "Apple Music", "https://music.apple.com/us/search?term=" }, { "YouTube", "https://www.youtube.com/results?search_query=" },
    { "SoundCloud", "https://soundcloud.com/search?q=" } }
local SERVICE_ALIASES = { spotify = 1, youtube_music = 2, youtubemusic = 2, ytm = 2, yt_music = 2, apple_music = 3,
    applemusic = 3, apple = 3, youtube = 4, yt = 4, soundcloud = 5, sc = 5 }

local function song_service(v)
    if type(v) == "number" and int(v) >= 1 and int(v) <= 5 then return int(v) end
    if type(v) == "string" then
        local key = trim(v):lower():gsub("[ %-]", "_")
        local n = tonumber(key:match("^%d+$"))
        if n and n >= 1 and n <= 5 then return math.tointeger(n) end
        if SERVICE_ALIASES[key] then return SERVICE_ALIASES[key] end
    end
    return 1
end

local function song_button(title, artist, service)
    local query = trim(trim(title) .. " " .. trim(artist))
    if query == "" then return nil end
    local svc = SERVICES[song_service(service)]
    local encoded = query:gsub("[^%w_%.%-~]", function(c) return fmt("%%%02X", c:byte()) end)
    return { label = cut("Listen on " .. svc[1], 32), url = svc[2] .. encoded }
end

local function lookup_track(a, b)
    for _, raw in ipairs({ a or 0, b or 0 }) do
        local h = u32(raw)
        local i = h ~= 0 and track_hashes[h]
        if i and tracks[i] then
            local t = tracks[i]
            return { trim(t[1]), trim(t[2]), num(t[3]) }
        end
    end
end

local function clock(h, m, twelve)
    h, m = int(h) % 24, int(m) % 60
    if twelve then
        local h12 = h % 12
        return fmt("%d:%02d %s", h12 == 0 and 12 or h12, m, h < 12 and "AM" or "PM")
    end
    return fmt("%02d:%02d", h, m)
end

local function commas(n)
    local s = tostring(n):reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (s:gsub("^,", ""))
end

local MAX = 33

local function build(display, live, save, log_activity, session_start, now, vise_installed, track_clock, covers, runner)
    if display.enabled ~= nil and not truthy(display.enabled) then return nil end
    local assets_cfg, buttons_cfg, runners = config.assets, config.buttons, config.runners
    local v = live or {}
    local demo = truthy(v.demo)
    local function on(key, default, demo_key)
        local value = display[key]
        if value == nil then value = default end
        return truthy(value) or (demo_key ~= nil and demo and truthy(v[demo_key]))
    end
    local show_mission, show_chapter = on("show_mission", true), on("show_chapter", false)
    local show_progress = on("show_progress", true, "demo_show_progress")
    local show_location, show_precise = on("show_location", true), on("show_precise_location", true)
    local show_character = on("show_character", true, "demo_show_character")
    local show_activity, show_vehicle = on("show_activity", true), on("show_vehicle", true)
    local show_menu, show_wanted = on("show_menu_state", true), on("show_wanted", true)
    local show_radio = on("show_radio", false, "demo_show_radio")
    local listening_mode = on("radio_listening_mode", false, "demo_listening_mode")
    local station_icon = on("radio_station_icon", false, "demo_radio_station_icon")
    local cover_art, want_song_btn = on("show_song_cover_art", false), on("show_song_button", false)
    local service = song_service(display.song_button_service or 1)
    local show_clock = on("show_clock", false, "demo_show_clock")
    local twelve = on("use_12h_clock", true)
    local show_weather = on("show_weather", false, "demo_show_weather")
    local show_money = on("show_money", false)
    local show_speed = on("show_speed", false, "demo_show_speed")
    local show_elapsed, mph = on("show_elapsed", true), on("use_mph", true)

    local online = truthy(v.online)
    local function flag(k) return online and truthy(v[k]) end
    local function text(k) return online and trim(v[k]) or "" end
    local in_mission, paused = truthy(v.in_mission), truthy(v.paused)
    local loading, initial = truthy(v.loading), truthy(v.initial_loading)
    local phone, call = flag("phone_open"), flag("on_call")
    local switching, wasted, busted = flag("switching_char"), flag("wasted"), flag("busted")
    local shootout, melee = flag("in_shootout"), flag("in_melee")
    local minigame = text("minigame")
    if minigame == "Watching TV" and in_mission then minigame = "On the JoySystem" end
    local weather = ""
    if online and show_weather then weather = WEATHER[tostring(u32(v.weather_hash))] or "" end
    local station, region, postcard = text("radio_station"), text("region"), ""
    if online and v.x ~= nil and v.y ~= nil then
        local mx, my = tonumber(v.x), tonumber(v.y)
        if mx and my and (mx ~= 0 or my ~= 0) then
            local name, key = lookup_region(mx, my)
            if name then region, postcard = name, key end
        end
    end

    local veh_name, veh_verb = "", ""
    if flag("in_vehicle") and type(v.vehicle_model) == "string" then
        local hit = vehicles[trim(v.vehicle_model):upper()]
        if hit then veh_name, veh_verb = hit[1], hit[2] end
    end
    local protagonist = text("protagonist")
    local together = flag("together")
    local wanted = online and int(v.wanted_level) or 0

    local eff_log = log_activity
    if demo then eff_log = nil end
    local label = ""
    if eff_log == "In a Cutscene" then label = eff_log
    elseif eff_log == "Flying" or eff_log == "Riding as Passenger" then label = eff_log
    elseif veh_verb ~= "" then label = veh_verb
    elseif online and truthy(v.activity) then label = str(v.activity)
    elseif truthy(eff_log) then label = eff_log end

    local save_mission, pct = save.mission, tonumber(save.completion_pct)
    local active, last = text("active_mission"), text("last_mission")
    local chapter_n = online and int(v.story_chapter) or 0
    -- If in an active mission without a live mission title from the script (e.g. ViceLua),
    -- do not show the previous autosave's completed mission name as if it were the current quest.
    local mission = ""
    if in_mission then
        mission = active
    else
        mission = either(either(last, save_mission), "")
    end
    local chapter = (show_chapter and chapter_n >= 1 and chapter_n <= 5) and ("Chapter " .. chapter_n) or ""

    local age = math.max(0, now - session_start)
    local has_world_pos = type(v.x) == "number" and type(v.y) == "number" and (v.x * v.x + v.y * v.y) > 1.0
    local in_world = online and has_world_pos and (truthy(v.in_vehicle) or (tonumber(v.speed_mph) or 0) > 0
        or int(v.interior_id) > 0 or (text("protagonist") ~= "" and not one_of(text("protagonist"), "Unknown", "None", "Offline")))
    if in_world and initial then initial = false end
    local booting = live == nil and log_activity == nil and age <= (vise_installed and 180 or 45)
    local main_or_boot = (live ~= nil and (not online or initial)) or booting
    local menu_override = show_menu and (main_or_boot or loading or paused)
    local char_label = ""
    if show_character and protagonist ~= "" and not one_of(protagonist, "Unknown", "None", "Offline") then
        char_label = together and "Jason & Lucia" or protagonist
    end

    local interior = online and int(v.interior_id) or 0
    local in_vehicle = flag("in_vehicle")
    local speed = online and int(v.speed_mph) or 0

    local place
    if show_location and show_precise and online then
        local px, py, pz = num(v.x), num(v.y), num(v.z)
        if not in_vehicle then
            place = lookup_place(px, py, pz)
        elseif speed <= 5 then
            local cand = lookup_place(px, py, pz, interior > 0 and 26.0 or 14.0)
            if cand and (is_wash(cand) or (speed <= 2 and (is_mod_shop(cand) or is_garage(cand)))) then place = cand end
        end
    end
    if switching and in_vehicle and place and (is_mod_shop(place) or is_garage(place) or is_wash(place)) then switching = false end

    local char_to_state, region_to_state, short_details = false, false, nil
    local console = minigame ~= "" and (has(minigame, "JoySystem") or has(minigame, "Bang For Your Buck"))
    local has_loc = show_location and region ~= ""
    local short_place = ""
    if show_location and place then
        local clean = alias(place)
        local i = clean:find(" - ", 1, true)
        short_place = i and trim(clean:sub(1, i - 1)) or clean
    end
    local details

    local function add_character()
        if char_label == "" or has(details:lower(), char_label:lower()) then return end
        local with = details .. " as " .. char_label
        if len(with) <= MAX then
            details = with
        elseif short_details and len(short_details .. " as " .. char_label) <= MAX then
            if has_loc and not has(short_details:lower(), region:lower()) then region_to_state = true end
            details = short_details .. " as " .. char_label
        else
            char_to_state = true
        end
    end
    local function with_place(prefix)
        if short_place ~= "" then
            local cand = prefix .. " at " .. short_place
            if len(cand) <= MAX + 4 then return cand, prefix end
        end
        if has_loc then return prefix .. " in " .. region, prefix end
        return prefix, prefix
    end
    local function fits(s) return len(s) <= MAX + 4 end

    if show_menu and main_or_boot then details = "Main Menu / Loading"
    elseif show_menu and loading then details = "Loading Screen"
    elseif show_menu and paused then details = "In Menu"
    elseif show_activity and switching then details = "Switching Characters"
    elseif show_activity and console then details = minigame
    elseif show_activity and minigame ~= "" then
        local low = minigame:lower()
        local echo = one_of(short_place:lower(), "tattoo parlor", "barbershop", "clothes store", "gun store", "garage")
        if short_place ~= "" and not echo and not has(low, " at ") and not starts(low, "at ") and fits(minigame .. " at " .. short_place) then
            details = minigame .. " at " .. short_place
        elseif has_loc then details = minigame .. " in " .. region
        else details = minigame end
        short_details = minigame
        add_character()
    elseif show_activity and label == "In a Cutscene" then details = "In a Cutscene"
    else
        if show_activity and wasted then details, short_details = with_place("Wasted")
        elseif show_activity and busted then details, short_details = with_place("Busted")
        elseif show_activity and shootout then details, short_details = with_place("In a Shootout")
        elseif show_activity and melee then details, short_details = with_place("In a Fight")
        elseif show_activity and call then details, short_details = with_place("On a Phone Call")
        elseif show_activity and phone then details, short_details = with_place("On the Phone")
        elseif show_mission and online and in_mission then
            if show_location and place then
                details = "On a Mission at " .. precise_name(place, region)
                short_details = "On a Mission at " .. alias(place)
            elseif has_loc then details = "On a Mission in " .. region
            else details = "On a Mission" end
        elseif place and in_vehicle and is_mod_shop(place) and show_activity then
            if show_vehicle and veh_name ~= "" then
                local phrase = "Customizing " .. article(veh_name) .. " " .. veh_name
                short_details = phrase
                if fits(phrase .. " at " .. short_place) then details = phrase .. " at " .. short_place
                else details = phrase; region_to_state = true end
            elseif fits("Customizing at " .. short_place) then
                details, short_details = "Customizing at " .. short_place, "Customizing a Vehicle"
            else details, short_details = "Customizing a Vehicle", "Customizing a Vehicle" end
        elseif place and is_garage(place) and (interior > 0 or (in_vehicle and speed <= 2)) then
            if short_place:lower() == "garage" then
                details = region ~= "" and ("In a Garage in " .. region) or "In a Garage"
                short_details = "In a Garage"
            else
                details, short_details = "In " .. precise_name(place, region), "In " .. short_place
            end
        elseif place and in_vehicle and is_wash(place) then
            details, short_details = "At " .. precise_name(place, region), "At " .. short_place
        elseif place and not in_vehicle and interior > 0 and show_activity and is_gun(place) then
            short_details = "Buying Guns"
            if short_place ~= "" and short_place:lower() ~= "gun store" and fits("Buying Guns at " .. short_place) then
                details = "Buying Guns at " .. short_place
            elseif region ~= "" then details = "Buying Guns in " .. region
            else details = "Buying Guns" end
        elseif place and not in_vehicle and interior > 0 and show_activity and is_clothing(place) then
            short_details = "Shopping for Clothes"
            if short_place ~= "" and not one_of(short_place:lower(), "clothes store", "shoe store") and fits("Shopping for Clothes at " .. short_place) then
                details = "Shopping for Clothes at " .. short_place
            elseif region ~= "" then details = "Shopping for Clothes in " .. region
            else details = "Shopping for Clothes" end
        elseif place and not one_of(label, "Diving", "Swimming", "Boating", "Skydiving", "Parachuting", "Flying", "Riding", "Cycling") then
            details, short_details = "At " .. precise_name(place, region), "At " .. alias(place)
        elseif show_activity and show_vehicle and veh_name ~= "" and label ~= "Riding as Passenger" then
            local phrase = vehicle_phrase(veh_verb ~= "" and veh_verb or "Driving", veh_name)
            details = phrase
            if has_loc then
                local full = phrase .. (veh_verb == "Flying" and " over " or " in ") .. region
                if veh_verb ~= "Boating" and len(full) <= MAX then details, short_details = full, phrase
                else region_to_state = true end
            end
        elseif show_activity and label ~= "" then
            if has_loc then
                if label == "Flying" or label == "Skydiving" or label == "Parachuting" then details = label .. " over " .. region
                elseif label == "Boating" or label == "Diving" or label == "Swimming" then
                    if region == "Leonida" then details = label .. (label == "Boating" and " on the Ocean" or " in the Ocean")
                    else details = label .. " in " .. region end
                elseif one_of(label, "Driving", "Riding", "Cycling") then details = label .. " in " .. region
                elseif label == "Riding as Passenger" then details = "Riding in " .. region
                else details = "Exploring " .. region end
            else
                details = label == "On Foot" and "Exploring Leonida" or label
            end
        elseif has_loc then details = "In " .. region
        else details = "Exploring Leonida" end
        add_character()
    end

    if not menu_override and not wasted and not busted and show_speed and show_activity and online and truthy(v.in_vehicle) then
        local spd
        if mph then spd = v.speed_mph else spd = v.speed_kph end
        local tag = " (" .. str(spd or 0) .. " " .. (mph and "MPH" or "KM/H") .. ")"
        local with = details .. tag
        if len(with) > MAX + 2 and short_details and len(short_details .. tag) <= MAX + 2 then
            if has_loc and not has(short_details:lower(), region:lower()) then region_to_state = true end
            details = short_details .. tag
        else details = with end
    end

    local parts = {}
    local function add(s) parts[#parts + 1] = s end
    if region_to_state and region ~= "" then add(region) end
    if char_to_state and char_label ~= "" then add(char_label) end
    local done = pct and fmt("%.1f%%", pct)
    local named = show_mission and mission ~= ""
    if chapter ~= "" and named and show_progress and pct then add(chapter); add(mission .. " (" .. done .. ")")
    elseif chapter ~= "" and named then add(chapter); add(mission)
    elseif chapter ~= "" and show_progress and pct then add(chapter .. " (" .. done .. ")")
    elseif chapter ~= "" then add(chapter)
    elseif named and show_progress and pct then add(mission .. " (" .. done .. ")")
    elseif named then add(mission)
    elseif show_progress and pct then add(done .. " Complete") end

    if not menu_override and show_wanted and wanted > 0 then add(string.rep("★", math.min(5, wanted)) .. " Wanted") end
    if not menu_override and not wasted and not busted and (show_radio or listening_mode) and station ~= "" then add("♪ " .. station) end
    if show_clock and online then add(clock(v.clock_h, v.clock_m, twelve)) end
    if not menu_override and show_weather and weather ~= "" then add(weather) end
    if not menu_override and show_money and online and type(v.money) == "number" and v.money >= 0 then add("$" .. commas(floor(v.money))) end
    if #parts == 0 and (runner == "ps5_leonida" or runner == "ps5_etahen") then add("Playing on PS5") end
    local state = #parts > 0 and table.concat(parts, " • ") or nil

    local listening, song = false, nil
    if (listening_mode or cover_art or want_song_btn) and station ~= "" and online and not menu_override and not paused
        and not loading and not initial and not wasted and not busted and not switching and label ~= "In a Cutscene" then
        song = lookup_track(v.radio_track_hash, v.radio_song_text_hash)
        listening = listening_mode and song ~= nil
    end

    local activity
    if listening then
        local title, artist, catalog = song[1], song[2], song[3]
        activity = { type = 2, status_display_type = 2, details = cut(title, 128) }
        if artist ~= "" then activity.state = cut(artist, 128) elseif station ~= "" then activity.state = cut(station, 128) end
        if show_elapsed then
            local pos, dur = num(v.radio_track_time), num(v.radio_track_duration)
            if dur <= 5 and catalog > 5 then dur = catalog end
            if dur > 5 and pos >= 0 and pos <= dur + 5 then
                local s = int(now - pos)
                local e = int(s + dur)
                local key = table.concat({ title, artist, station, tostring(demo) }, "\0")
                if track_clock.key ~= key or math.abs(s - (track_clock.start or 0)) > 4 then
                    track_clock.key, track_clock.start, track_clock.finish = key, s, e
                end
                activity.timestamps = { start = track_clock.start, ["end"] = track_clock.finish }
            else
                activity.timestamps = { start = session_start }
            end
        end
    else
        track_clock.key = nil
        activity = { type = 0, details = cut(details, 128) }
        if state then activity.state = cut(state, 128) end
        if show_elapsed then activity.timestamps = { start = session_start } end
    end

    local char_icon, official = on("show_character_icon", true), on("use_official_app_id", false)
    local raw_opt = demo and v.demo_icon_option or nil
    if not (type(raw_opt) == "number" and int(raw_opt) >= 1 and int(raw_opt) <= 5) then raw_opt = display.icon_option or 1 end
    local icon = (type(raw_opt) == "number" and int(raw_opt) >= 1 and int(raw_opt) <= 5) and int(raw_opt) or 1

    local assets = {}
    local imgs = {}
    for i = 1, 4 do imgs[i] = trim(assets_cfg["large_image_" .. i]) end
    local hover = trim(assets_cfg.large_text)
    local demo_runner = demo and truthy(v.demo_show_runner_logo)
    local eff_runner = runner or (demo_runner and "larp" or nil)
    local meta = eff_runner and runners[eff_runner] or nil
    local runner_logo = on("show_runner_logo", false)
    if demo then runner_logo = demo_runner end

    local large = ""
    if cover_art and song and not menu_override then
        local url = covers[song[1] .. "|" .. song[2]]
        if truthy(url) then
            large = url
            if not listening then hover = song[2] ~= "" and (song[1] .. " — " .. song[2]) or song[1] end
        end
    end
    if large == "" and not official and listening and station_icon and station ~= "" then
        local slug = station:lower():gsub("[^a-z0-9]+", "_"):gsub("^_+", ""):gsub("_+$", "")
        large = trim(either(assets_cfg.radio_images[slug], assets_cfg.radio_images[station]))
    end
    if large == "" and not official and console and not menu_override then
        local low = minigame:lower()
        for _, g in ipairs({ { "tenebrae", "tenebrae_lux", "Tenebrae Lux • JoySystem" },
            { "street trash", "street_trash_3", "Street Trash III • JoySystem" },
            { "time jackers", "time_jackers", "Time Jackers: Rewind • JoySystem" } }) do
            if has(low, g[1]) then
                large = trim(assets_cfg.minigame_images[g[2]])
                if large ~= "" then hover = g[3] end
                break
            end
        end
    end
    if large == "" and runner_logo and meta then
        local img, fallback = trim(meta.image), trim(meta.fallback_image)
        if official then
            if not starts(img, "https://") then img = starts(fallback, "https://") and fallback or "" end
        elseif img == "" then img = fallback end
        if img ~= "" then
            large = img
            local name = trim(either(meta.name, runner))
            if name ~= "" then hover = "Running on " .. name .. " • Grand Theft Auto VI" end
        end
    end
    if large == "" and not official and icon == 5 and online and region ~= "" and not menu_override and not console then
        local key = postcard
        if key == "" then
            local low = region:lower()
            if any(low, { "key", "strait" }) then key = "leonida_keys"
            elseif any(low, { "grassriver", "watson" }) then key = "grassrivers"
            elseif has(low, "gellhorn") then key = "port_gellhorn"
            elseif has(low, "ambrosia") then key = "ambrosia"
            elseif any(low, { "kalaga", "northern" }) then key = "mount_kalaga"
            elseif any(low, { "vice", "beach", "waning", "south coast", "hamlet" }) then key = "vice_city" end
        end
        if key ~= "" then
            large = trim(assets_cfg.region_images[key])
            if large ~= "" then hover = region .. " • Grand Theft Auto VI" end
        end
    end
    if large == "" and not official then
        large = imgs[icon <= 4 and icon or 1]
        if large == "" then for i = 1, 4 do if imgs[i] ~= "" then large = imgs[i] break end end end
    end
    if large ~= "" then
        assets.large_image = large
        if listening then hover = (station ~= "" and song[2] ~= "") and station or "Grand Theft Auto VI Radio" end
        if hover ~= "" then assets.large_text = cut(hover, 128) end
    end

    local chars = assets_cfg.character_images
    local small, small_text = "", ""
    local who = protagonist:lower()
    if not official and char_icon and (who == "jason" or who == "lucia") then
        if together then
            small = trim(chars.together)
            if small == "" then small = trim(chars[who]) end
            if small ~= "" then small_text = "Jason & Lucia together" end
        else
            small = trim(chars[who])
            if small ~= "" then small_text = "Playing as " .. protagonist end
        end
    end
    if not official and small == "" then
        small = trim(assets_cfg.fallback_small_image)
        small_text = trim(assets_cfg.fallback_small_text)
    end
    if small ~= "" then
        assets.small_image = small
        if small_text ~= "" then assets.small_text = cut(small_text, 128) end
    end
    if next(assets) then activity.assets = assets end

    if not truthy(v.demo_hide_buttons) then
        local out = {}
        local toggles = { on("show_button_1", true), on("show_button_2", false, "demo_show_button_2") }
        local list = { buttons_cfg[1], buttons_cfg[2] }
        if on("button_2_use_runner", true) and meta then
            local l, u = trim(meta.button_label), trim(meta.button_url)
            if l ~= "" and (starts(u, "http://") or starts(u, "https://")) then
                list[1] = list[1] or {}
                list[2] = { label = l, url = u }
            end
        end
        for i = 1, 2 do
            local b = list[i]
            if toggles[i] and b then
                local l, u = cut(trim(b.label), 32), trim(b.url)
                if l ~= "" and (starts(u, "http://") or starts(u, "https://")) and not has(u, "YOUR_USERNAME") then
                    out[#out + 1] = { label = l, url = u }
                end
            end
        end
        if want_song_btn and song then
            local b = song_button(song[1], song[2], service)
            if b then
                if #out < 2 then out[#out + 1] = b else out[2] = b end
            end
        end
        if #out > 0 then activity.buttons = out end
    end

    local wanted_cover = (cover_art and song) and { title = song[1], artist = song[2] } or nil
    return activity, wanted_cover
end

-- ---- VISE state file (mods/scripts/.data/discord_rpc.json) ----
local BOOLS = { "enabled", "show_mission", "show_chapter", "show_progress", "show_location", "show_precise_location",
    "show_character", "show_character_icon", "use_official_app_id", "show_runner_logo", "show_activity", "show_vehicle",
    "show_menu_state", "show_button_1", "show_button_2", "button_2_use_runner", "show_wanted", "show_radio",
    "radio_listening_mode", "radio_station_icon", "show_song_cover_art", "show_song_button", "show_clock",
    "use_12h_clock", "show_weather", "show_money", "show_speed", "show_elapsed", "use_mph" }

local function read_state(text, mtime, min_mtime, now)
    local ok, raw = pcall(json.decode, ((text or ""):gsub("^\239\187\191", "")))
    if not ok or type(raw) ~= "table" then return nil, {} end
    local store = raw
    for _, wrapper in ipairs({ "values", "entries", "data" }) do
        if type(raw[wrapper]) == "table" and raw[wrapper].live ~= nil then store = raw[wrapper] break end
    end
    local live = type(store.live) == "table" and store.live or nil
    local overrides = {}
    for _, k in ipairs(BOOLS) do
        if type(store["cfg_" .. k]) == "boolean" then overrides[k] = store["cfg_" .. k] end
    end
    local icon = store.cfg_icon_option
    if type(icon) == "number" and int(icon) >= 1 and int(icon) <= 5 then overrides.icon_option = int(icon) end
    if store.cfg_song_button_service ~= nil then overrides.song_button_service = song_service(store.cfg_song_button_service) end
    if live then
        if live.active == false or (min_mtime and mtime < min_mtime) then
            live = nil
        elseif now - mtime > 9 and truthy(live.online) and not truthy(live.loading)
            and not truthy(live.initial_loading) and not truthy(live.demo) then
            live.paused = true
        end
    end
    return live, overrides
end

-- ---- cover art matching (the app downloads, Lua picks) ----
local function tokens(text)
    local s = text:lower():gsub("%([^)]*%)", " "):gsub("%[[^%]]*%]", " ")
    local skip = { feat = 1, ft = 1, featuring = 1, remastered = 1, remaster = 1, edit = 1, mix = 1, version = 1 }
    s = s:gsub("%f[%w_]radio edit%f[^%w_]", " "):gsub("[%w_]+", function(w) if skip[w] then return " " end end)
    local set, n = {}, 0
    for w in s:gmatch("[a-z0-9]+") do
        if #w >= 2 and not set[w] then set[w] = true; n = n + 1 end
    end
    return set, n
end

local function score(title, artist, got_title, got_artist)
    local wt, nw = tokens(title)
    local gt, ng = tokens(got_title)
    local overlap = 0
    for w in pairs(wt) do if gt[w] then overlap = overlap + 1 end end
    if overlap == 0 then return 0 end
    local s = overlap * 3
    if overlap == nw and nw == ng then s = s + 6 elseif overlap == nw then s = s + 3 end
    local wa, na = tokens(artist)
    local ga, nga = tokens(got_artist)
    if na > 0 then
        local a = 0
        for w in pairs(wa) do if ga[w] then a = a + 1 end end
        if a == 0 then return 0 end
        s = s + a * 4
        if a == na then s = s + 4 end
    end
    if any((got_title .. " " .. got_artist):lower(), { "karaoke", "tribute", "ringtone", "lullaby", "8-bit", "8 bit" }) then s = s - 8 end
    return s
end

local function pick_cover(title, artist, source, payload)
    local ok, data = pcall(json.decode, payload)
    if not ok or type(data) ~= "table" then return nil end
    local best, best_score = nil, 0
    local list = source == "itunes" and data.results or data.data
    for _, item in ipairs(list or {}) do
        local art, t, a
        if source == "itunes" then
            art, t, a = trim(either(item.artworkUrl100, item.artworkUrl60)), str(item.trackName), str(item.artistName)
        else
            local album = item.album or {}
            art, t, a = trim(either(album.cover_big, album.cover_medium)), str(item.title), str((item.artist or {}).name)
        end
        if starts(art, "https://") then
            local sc = score(title, artist, t, a)
            if sc > best_score then
                if source == "itunes" then art = art:gsub("/%d+x%d+bb%.", "/600x600bb.") end
                if #art <= 256 then best, best_score = art, sc end
            end
        end
    end
    if best_score >= 3 then return best end
end

-- ---- sample scenes for the preview while the game is closed ----
local base = { online = true, protagonist = "Jason", x = 1650, y = 750, z = 5, region = "Ocean Beach", clock_h = 21,
    clock_m = 14, money = 24500, story_chapter = 2, last_mission = "Sample Mission" }
local SAMPLES = {
    on_foot = { activity = "On Foot" },
    driving = { in_vehicle = true, activity = "Driving", speed_mph = 62, speed_kph = 100, wanted_level = 2 },
    mission = { in_mission = true, active_mission = "Sample Mission", activity = "On Foot", protagonist = "Lucia", together = true },
    radio = { in_vehicle = true, activity = "Driving", speed_mph = 40, speed_kph = 64, radio_station = "V-Rock", radio_track_time = 45 },
    menu = { paused = true },
}

local function sample(name)
    local out = {}
    for k, v in pairs(base) do out[k] = v end
    for k, v in pairs(SAMPLES[name] or SAMPLES.on_foot) do out[k] = v end
    if out.in_vehicle then
        local keys = {}
        for k, v in pairs(vehicles) do if v[2] == "Driving" then keys[#keys + 1] = k end end
        table.sort(keys)
        out.vehicle_model = keys[1]
    end
    if name == "radio" then
        local ids = {}
        for h in pairs(track_hashes) do ids[#ids + 1] = h end
        table.sort(ids)
        out.radio_track_hash = ids[1]
    end
    return out
end

local clocks = { live = {}, preview = {} }

local function handle(req)
    if req.op == "defaults" then
        return { display = config.display, presets = PRESETS, client_id = config.application_id }
    elseif req.op == "cover" then
        return { url = pick_cover(req.title, req.artist, req.source, req.payload) }
    end
    local display = {}
    for k, v in pairs(config.display) do display[k] = v end
    for k, v in pairs(req.settings or {}) do display[k] = v end
    local live, overrides
    if req.sample then
        live, overrides = sample(req.sample), {}
    else
        live, overrides = read_state(req.state, req.mtime or 0, req.min_mtime, req.now)
        if req.prefer_ingame then for k, v in pairs(overrides) do display[k] = v end end
    end
    local activity, cover = build(display, live, req.save or {}, req.log, req.session_start, req.now,
        req.vise_installed, clocks[req.sample and "preview" or "live"], req.covers or {}, req.runner)
    local app_id = truthy(display.use_official_app_id) and "1445160676522856458" or config.application_id
    return { activity = activity, cover = cover, app_id = app_id, has_live = live ~= nil }
end

if ... ~= "module" then
    for line in io.lines() do
        local ok, out = pcall(function() return handle(json.decode(line)) end)
        io.write(json.encode(ok and out or { error = tostring(out) }), "\n")
        io.flush()
    end
end
return { handle = handle, build = build }
