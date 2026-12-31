-- Leonida Mod Loader: Jason & Lucia Traits (ViceLua)
-- Reads duo_state.json written by the mod loader and applies relationship
-- and criminal profile (temperament) overrides live inside the game.

local PERSCHAR_JASON = 0x072B3FF4
local PERSCHAR_LUCIA = 0xD058819F

local function try(fn, ...)
    local ok, a, b, c = pcall(fn, ...)
    if ok then return a, b, c end
    return nil
end

local function native(name, ...)
    return try(vh.native, name, ...)
end

local function read_state()
    local ok, raw = pcall(vh.read_file, "duo_state.json")
    if not ok or type(raw) ~= "string" or raw == "" then return nil end
    local ok2, data = pcall(vh.json.decode, raw)
    if ok2 and type(data) == "table" then return data end
    return nil
end

local function valid_handle(h)
    return h ~= nil and h ~= 0 and h ~= false and h ~= ""
end

local last_rev = -1

local function apply_character_profile(char_hash, cfg)
    if type(cfg) ~= "table" then return end

    -- Disable / suppress criminal profile if requested
    if cfg.disable_profile == true then
        native("PLAYER::_SET_STORY_CHARACTER_TEMPERAMENT_SUPPRESSED", char_hash, true)
    elseif cfg.disable_profile == false then
        native("PLAYER::_SET_STORY_CHARACTER_TEMPERAMENT_SUPPRESSED", char_hash, false)
    end

    -- Set exact temperament score (-100 Psycho .. +10 Professional)
    local score = tonumber(cfg.score)
    if score ~= nil then
        native("PLAYER::_SET_STORY_CHARACTER_TEMPERAMENT_VALUE", char_hash, score + 0.0)
    end

    -- Irredeemable condition flag (optional override)
    if cfg.irredeemable ~= nil then
        native("PLAYER::_SET_STORY_CHARACTER_TEMPERAMENT_CONDITION", char_hash, cfg.irredeemable == true)
    end
end

local function apply_relationship(rel)
    if type(rel) ~= "table" then return end

    if rel.clear_bounds == true then
        native("PLAYER::_CLEAR_RELATIONSHIP_VALUE_LOWER_BOUND")
        native("PLAYER::_CLEAR_RELATIONSHIP_VALUE_UPPER_BOUND")
    end

    local val = tonumber(rel.value)
    if val ~= nil then
        native("PLAYER::_SET_RELATIONSHIP_VALUE", val + 0.0)
    end

    local tier = tonumber(rel.tier)
    if tier ~= nil and tier >= 1 and tier <= 4 then
        native("PLAYER::_SET_RELATIONSHIP_STATE", math.floor(tier))
    end

    if rel.locked == true then
        native("PLAYER::_LOCK_PROTAGONIST_RELATIONSHIP_LEVEL", true)
    elseif rel.locked == false then
        native("PLAYER::_LOCK_PROTAGONIST_RELATIONSHIP_LEVEL", false)
    end
end

local function apply_all(force)
    local me = native("PLAYER::PLAYER_PED_ID")
    if not valid_handle(me) then return end

    local state = read_state()
    if not state then return end

    local rev = tonumber(state.rev) or 0
    local changed = (rev ~= last_rev)

    local rel = state.relationship
    local lock_rel = type(rel) == "table" and rel.locked == true
    local jason = state.jason
    local lucia = state.lucia
    local lock_j = type(jason) == "table" and jason.locked == true
    local lock_l = type(lucia) == "table" and lucia.locked == true

    if changed or force or lock_rel then
        apply_relationship(rel)
    end
    if changed or force or lock_j then
        apply_character_profile(PERSCHAR_JASON, jason)
    end
    if changed or force or lock_l then
        apply_character_profile(PERSCHAR_LUCIA, lucia)
    end

    if changed then
        last_rev = rev
    end
end

-- Run frequently enough that locked traits stay pinned against story changes.
vh.every(1500, function()
    apply_all(false)
end)

-- Multiplayer in-game protagonist swap lock (reads mp_lock.json written by LocalMultiplayerSession).
local CHAR_WHEEL_ACTION = 0x972F8D1E -- character wheel (same hash used by ui_kit_game.luau)
local mp_swap_locked = false
local mp_was_locked = false
local mp_in_forced_solo = false
local mp_disable_story = false
local mp_prev_partner_active = nil

local function read_mp_lock()
    local ok, raw = pcall(vh.read_file, "mp_lock.json")
    if not ok or type(raw) ~= "string" or raw == "" then return false, false, false end
    local ok2, data = pcall(vh.json.decode, raw)
    if ok2 and type(data) == "table" then
        return data.swap_disabled == true, data.in_forced_solo == true, data.disable_story == true
    end
    return false, false, false
end

local function is_real_char_switch()
    if mp_in_forced_solo then return false end
    local sw = native("STREAMING::IS_PLAYER_SWITCH_IN_PROGRESS")
    if sw ~= true then return false end
    local in_cs = native("ANIMSCENE::_IS_CUTSCENE_PLAYING")
    if in_cs == true then return false end
    local sw_type = native("STREAMING::GET_PLAYER_SWITCH_TYPE")
    if type(sw_type) == "number" then
        return sw_type == 1 or sw_type == 2 or sw_type == 4 or sw_type == 5
    end
    return true
end

-- Poll mp_lock.json every 500 ms so disk I/O stays off the per-frame path.
vh.every(500, function()
    mp_swap_locked, mp_in_forced_solo, mp_disable_story = read_mp_lock()
    if mp_swap_locked and not mp_was_locked then
        mp_prev_partner_active = native("PLAYER::_IS_SWITCH_PARTNER_ACTIVE")
        native("PLAYER::_SET_IS_SWITCH_PARTNER_ACTIVE", false)
    elseif not mp_swap_locked and mp_was_locked then
        if mp_prev_partner_active ~= nil then
            native("PLAYER::_SET_IS_SWITCH_PARTNER_ACTIVE", mp_prev_partner_active == true)
            mp_prev_partner_active = nil
        end
    end
    mp_was_locked = mp_swap_locked
end)

-- Disable the in-game character wheel every tick and cancel any real character switch while locked.
vh.every(0, function()
    if not mp_swap_locked then return end
    native("PAD::DISABLE_CONTROL_ACTION", 0, CHAR_WHEEL_ACTION, false)
    if is_real_char_switch() then
        native("STREAMING::STOP_PLAYER_SWITCH")
    end
end)

-- Alternate-frame independent dual-camera split-screen switcher.
-- Reads `split_eye.bin` written by WinMac's Metal split-screen compositor (0 = P1, 1 = P2)
-- and switches between Player 1's gameplay camera and a dedicated Player 2 follow camera.
local split_active = false
local split_layout = "shared_screen"
local split_p2_cam = nil
local split_last_eye = -1
local split_p2_ped_hash = nil

local function read_split_lock()
    local ok, raw = pcall(vh.read_file, "split_screen.json")
    if not ok or type(raw) ~= "string" or raw == "" then
        ok, raw = pcall(vh.read_file, "mp_lock.json")
    end
    if not ok or type(raw) ~= "string" or raw == "" then return false, "shared_screen", nil end
    local ok2, data = pcall(vh.json.decode, raw)
    if ok2 and type(data) == "table" then
        local layout = type(data.split_layout) == "string" and data.split_layout or "shared_screen"
        local p2 = data.p2_protagonist
        return data.split_screen == true and (layout == "side_by_side" or layout == "top_bottom"), layout, p2
    end
    return false, "shared_screen", nil
end

local function read_split_eye()
    local ok, raw = pcall(vh.read_file, "split_eye.bin")
    if not ok or type(raw) ~= "string" or #raw < 1 then return 0 end
    local b = string.byte(raw, 1)
    if b == 1 then return 1 end
    return 0
end

local function find_p2_ped(p1)
    -- Prefer the companion protagonist entity handle when available.
    if split_p2_ped_hash ~= nil then
        local partner = native("PED::_GET_PERSCHAR_PED", split_p2_ped_hash)
        if valid_handle(partner) and partner ~= p1 then return partner end
    end
    local alt = (native("PLAYER::_GET_PLAYER_PERSCHAR") == PERSCHAR_JASON) and PERSCHAR_LUCIA or PERSCHAR_JASON
    local partner = native("PED::_GET_PERSCHAR_PED", alt)
    if valid_handle(partner) and partner ~= p1 then return partner end
    return nil
end

local function update_p2_camera(p2)
    if not valid_handle(p2) then return false end
    local x, y, z = native("ENTITY::GET_ENTITY_COORDS", p2, true)
    local hdg = native("ENTITY::GET_ENTITY_HEADING", p2) or 0.0
    if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then return false end
    local rad = math.rad(hdg)
    -- Third-person chase camera behind & slightly above Player 2
    local dist = 3.8
    local height = 1.65
    local cx = x + math.sin(rad) * dist
    local cy = y - math.cos(rad) * dist
    local cz = z + height
    if not valid_handle(split_p2_cam) or native("CAM::DOES_CAM_EXIST", split_p2_cam) ~= true then
        split_p2_cam = native("CAM::CREATE_CAMERA_WITH_PARAMS", 0x19286A9, cx, cy, cz, -8.0, 0.0, hdg, 55.0, true, 2)
    end
    if not valid_handle(split_p2_cam) then return false end
    native("CAM::SET_CAM_COORD", split_p2_cam, cx, cy, cz)
    native("CAM::POINT_CAM_AT_COORD", split_p2_cam, x, y, z + 0.9)
    native("CAM::SET_CAM_ACTIVE", split_p2_cam, true)
    native("CAM::RENDER_SCRIPT_CAMS", true, false, 0, true, false)
    return true
end

vh.every(500, function()
    local active, layout, p2 = read_split_lock()
    split_active = active
    split_layout = layout
    if p2 == "jason" then
        split_p2_ped_hash = PERSCHAR_JASON
    elseif p2 == "lucia" then
        split_p2_ped_hash = PERSCHAR_LUCIA
    else
        split_p2_ped_hash = nil
    end
    if not split_active and valid_handle(split_p2_cam) then
        native("CAM::RENDER_SCRIPT_CAMS", false, false, 0, true, false)
        native("CAM::DESTROY_CAM", split_p2_cam, false)
        split_p2_cam = nil
        split_last_eye = -1
    end
end)

-- In Same Screen mode (Shared Screen, Side-by-Side, or Top/Bottom), ensure the other
-- protagonist is brought to the same spot once if they are far away (> 25 m).
local split_brought_together = false
vh.every(1000, function()
    local active = false
    local ok, raw = pcall(vh.read_file, "split_screen.json")
    if ok and type(raw) == "string" and raw ~= "" then
        local ok2, data = pcall(vh.json.decode, raw)
        if ok2 and type(data) == "table" then
            active = data.split_screen == true
        end
    end
    if not active then
        split_brought_together = false
        return
    end
    local p1 = native("PLAYER::PLAYER_PED_ID")
    if not valid_handle(p1) then return end
    local p2 = find_p2_ped(p1)
    if not valid_handle(p2) then return end
    local x1, y1, z1 = native("ENTITY::GET_ENTITY_COORDS", p1, true)
    local x2, y2, z2 = native("ENTITY::GET_ENTITY_COORDS", p2, true)
    if type(x1) ~= "number" or type(x2) ~= "number" then return end
    local dx, dy, dz = x1 - x2, y1 - y2, z1 - z2
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    if not split_brought_together or dist > 25.0 then
        native("ENTITY::SET_ENTITY_COORDS", p2, x1 + 1.5, y1, z1, false, false, false, true)
        split_brought_together = true
    end
end)

vh.every(0, function()
    if not split_active then return end
    local eye = read_split_eye()
    local p1 = native("PLAYER::PLAYER_PED_ID")
    if not valid_handle(p1) then return end

    if eye == 1 then
        local p2 = find_p2_ped(p1)
        if p2 ~= nil and update_p2_camera(p2) then
            split_last_eye = 1
            return
        end
    end
    if split_last_eye ~= 0 then
        native("CAM::RENDER_SCRIPT_CAMS", false, false, 0, true, false)
        split_last_eye = 0
    end
end)
