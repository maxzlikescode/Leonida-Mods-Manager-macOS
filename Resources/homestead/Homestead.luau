--!strict
-- Homestead (In-Game Native UI via VISE UI kit)
-- Press F12 (or LB + D-Pad Down on controller) in free roam to open the Homestead menu.
-- Buy, sell, teleport to, and set waypoints for all 13 homes directly inside the game.
-- No Homestead.exe or Windows launcher profile required.

local UI = require("ui_kit")

type Property = {
    id: string,
    name: string,
    price: number,
    x: number,
    y: number,
    z: number,
}

local PROPERTIES: { Property } = {
    { id = "4c4e5260", name = "10th Ave Apartment",  price = 5500,   x = -1001.5, y = 1070.5,  z = 6.1  },
    { id = "d12694f8", name = "Hamlet Cottage",      price = 9500,   x = -2668.8, y = -3226.7, z = 6.7  },
    { id = "28f9b969", name = "Southside House",     price = 14500,  x = -1874.5, y = -2074.7, z = 5.8  },
    { id = "fdbe4eb2", name = "9th Ave House",       price = 18000,  x = -778.7,  y = 1470.7,  z = 4.0  },
    { id = "0ce641d5", name = "Salton House",        price = 22500,  x = -1355.2, y = -727.7,  z = 3.6  },
    { id = "7260b9a4", name = "Lake Tallaloko Cabin",price = 24500,  x = -1958.5, y = 7047.4,  z = 44.8 },
    { id = "73d16432", name = "Belville House",      price = 27500,  x = -1444.0, y = 2986.4,  z = 15.2 },
    { id = "bf423ee1", name = "Kelly County House",  price = 36500,  x = -2585.3, y = 4244.0,  z = 23.2 },
    { id = "3bd46e8b", name = "Watson Lake House",   price = 42500,  x = -4578.9, y = -2939.8, z = 6.3  },
    { id = "a3291a6f", name = "Lake Bonner House",   price = 52500,  x = -15.9,   y = 3507.9,  z = 3.7  },
    { id = "b577b050", name = "Leaf Links Mansion",  price = 85000,  x = 537.4,   y = 2288.2,  z = 4.3  },
    { id = "7dbeff7e", name = "Capri Mansion",       price = 100000, x = -6661.0, y = -263.7,  z = 5.7  },
    { id = "d320f240", name = "Star Island Mansion", price = 150000, x = 595.1,   y = 378.9,   z = 4.8  },
}

local owned: { [string]: boolean } = {}
local blips: { [string]: any } = {}

local function format_money(n: number): string
    local s = tostring(math.floor(n))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    if out:sub(1, 1) == "," then
        out = out:sub(2)
    end
    return "$" .. out
end

local function load_owned()
    if not (vise and vise.storage and vise.storage.get) then return end
    for _, p in PROPERTIES do
        local ok, v = pcall(vise.storage.get, "homestead_owned_" .. p.id)
        if ok and v == true then
            owned[p.id] = true
        end
    end
end

local function save_owned(id: string, state: boolean)
    owned[id] = state or nil
    if vise and vise.storage and vise.storage.set then
        pcall(vise.storage.set, "homestead_owned_" .. id, state)
    end
end

local function call_native(name: string, ...: any): any
    if not (vise and vise.native and vise.native.available and vise.native.available()) then
        return nil
    end
    local ok, res = pcall(vise.native.call, name, ...)
    if ok then return res end
    return nil
end

local function set_waypoint(p: Property)
    call_native("HUD::SET_NEW_WAYPOINT", p.x, p.y)
    UI.notify("Waypoint set: " .. p.name)
end

local function teleport_to(p: Property)
    local me = call_native("PLAYER::PLAYER_PED_ID")
    if not me or me == 0 then
        UI.notify("Player not ready yet.")
        return
    end
    local car = call_native("PED::GET_VEHICLE_PED_IS_USING", me, false)
    local target = (car and car ~= 0) and car or me
    call_native("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", target, p.x, p.y, p.z + 0.8, false, false, false)
    call_native("HUD::SET_NEW_WAYPOINT", p.x, p.y)
    UI.notify("Teleported to " .. p.name)
end

local function update_blip(p: Property)
    if not (vise and vise.native and vise.native.available and vise.native.available()) then return end
    local existing = blips[p.id]
    if existing and existing ~= 0 then
        call_native("HUD::REMOVE_BLIP", existing)
        blips[p.id] = nil
    end
    local blip = call_native("HUD::ADD_BLIP_FOR_COORD", p.x, p.y, p.z)
    if blip and blip ~= 0 then
        -- Sprite 40 = safehouse/home; colour 2 = green (owned), 0 = white (for sale)
        call_native("HUD::SET_BLIP_SPRITE", blip, 40)
        call_native("HUD::SET_BLIP_COLOUR", blip, if owned[p.id] then 2 else 0)
        call_native("HUD::SET_BLIP_AS_SHORT_RANGE", blip, true)
        blips[p.id] = blip
    end
end

local function sync_all_blips()
    for _, p in PROPERTIES do
        update_blip(p)
    end
end

local function owned_summary(): (number, number)
    local count, value = 0, 0
    for _, p in PROPERTIES do
        if owned[p.id] then
            count += 1
            value += p.price
        end
    end
    return count, value
end

local function build_property_menu(p: Property): any
    local is_owned = owned[p.id] == true
    return UI.menu(p.name, {
        UI.info("Status", if is_owned then "OWNED" else "For Sale"),
        UI.info("Price", format_money(p.price)),
        UI.info("Location", string.format("%.0f, %.0f, %.0f", p.x, p.y, p.z)),
        UI.header("Actions"),
        UI.action(if is_owned then "Sell Home" else "Buy Home", function()
            local next_state = not (owned[p.id] == true)
            save_owned(p.id, next_state)
            update_blip(p)
            refresh_main_menu()
            UI.notify(if next_state then ("Purchased " .. p.name) else ("Sold " .. p.name))
            UI.back()
        end),
        UI.action("Teleport to Home", function()
            teleport_to(p)
        end),
        UI.action("Set GPS Waypoint", function()
            set_waypoint(p)
        end),
    }, {
        footer = "Homestead · In-Game Property Manager",
    })
end

local main_menu: any = nil

local function build_main_menu(): any
    local count, value = owned_summary()
    local rows = {
        UI.info("Portfolio", string.format("%d / %d owned  (%s)", count, #PROPERTIES, format_money(value))),
        UI.header("Properties (13)"),
    }
    for _, p in PROPERTIES do
        local is_owned = owned[p.id] == true
        table.insert(rows, UI.action(p.name, function()
            UI.focus(build_property_menu(p))
        end, {
            badge = if is_owned then "OWNED" else format_money(p.price),
        }))
    end
    table.insert(rows, UI.header("Map"))
    table.insert(rows, UI.action("Refresh Map Blips", function()
        sync_all_blips()
        UI.notify("Homestead map blips refreshed.")
    end))
    return UI.menu("Homestead", rows, {
        footer = "Press F12 (or LB + D-Pad Down) to open/close",
    })
end

local function refresh_main_menu()
    if main_menu then
        local fresh = build_main_menu()
        main_menu.rows = fresh.rows
    end
end

load_owned()

-- Register a native Pause Menu row (under Settings) when VISE game_ui is ready.
local pause_row_id: number? = nil
local pause_row_tried = false
local function try_register_pause_row()
    if pause_row_tried then return end
    local ok, GameUI = pcall(require, "game_ui")
    if not ok or type(GameUI) ~= "table" or type(GameUI.pause) ~= "table" or type(GameUI.pause.row) ~= "function" then
        pause_row_tried = true
        return
    end
    local ok2, id = pcall(GameUI.pause.row, { text = "Homestead (F12)" })
    if ok2 and type(id) == "number" then
        pause_row_id = id
        pause_row_tried = true
        vise.log("Homestead: added pause menu row (id=" .. tostring(id) .. ").")
    end
end

-- Create map blips once the game world is ready.
local blips_initialized = false
local init_ticks = 0

main_menu = build_main_menu()
UI.open_with(main_menu, {
    key = "F12",
    pad = { "LB", "DPAD_DOWN" },
})

vise.log("Homestead in-game loaded! Pause menu row + F12 (or LB + D-Pad Down) ready.")

vise.on_tick(function(dt: number)
    if not blips_initialized and vise.native and vise.native.available and vise.native.available() then
        init_ticks += 1
        if init_ticks >= 120 then
            blips_initialized = true
            pcall(try_register_pause_row)
            pcall(sync_all_blips)
        end
    end
    UI.tick(dt)
end)

if type(vise.on_unload) == "function" then
    pcall(vise.on_unload, function()
        if pause_row_id then
            local ok, GameUI = pcall(require, "game_ui")
            if ok and type(GameUI) == "table" and GameUI.pause and GameUI.pause.remove then
                pcall(GameUI.pause.remove, pause_row_id)
            end
            pause_row_id = nil
        end
        for _, blip in blips do
            if blip and blip ~= 0 then
                call_native("HUD::REMOVE_BLIP", blip)
            end
        end
    end)
end
