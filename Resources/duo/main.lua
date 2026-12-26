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
