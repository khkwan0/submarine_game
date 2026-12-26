-- Example Level 01: North Atlantic Transit
local level = {
    id = "level_01",
    name = "North Atlantic Transit",
    briefing = "Locate and track the hostile Yasen-class submarine while protecting the carrier.",
    rules = {
        allow_enemy_search_ping = false, -- Testing: enemies only ping before firing a torpedo
        enable_proximity_bonus = false, -- Toggle linear proximity probability bonus on/off per level
        enemy_first_transient_sec = { min = 55.0, max = 100.0 }, -- Quiet opening window before each enemy's first traceable mistake
        enemy_transient_interval = { min = 65.0, max = 120.0 },
        enemy_stealth = 0.85, -- [0..1] 0 = reckless/noisy, 1 = very stealthy
    },

    environment = {
        sea_floor_ft = 2400.0,
        -- Data-driven bathymetry contours (seamounts, ridges, canyons, trenches)
        sea_floor_contours = {
            { kind = "seamount", x = -2500.0, z = -6000.0, radius = 2200.0, height_ft = 1200.0 },
            { kind = "seamount", x =  3200.0, z = -11000.0, radius = 2800.0, height_ft = 1500.0 },
            { kind = "canyon",   x1 = -1000.0, z1 = 1000.0, x2 = 1500.0, z2 = -18000.0, width_ft = 1400.0, depth_ft = 900.0 },
        },
        water_temp_c = 6.0,
        layer_depth_ft = 300.0, -- Thermocline layer depth (attenuates sonar across the layer)
        visibility_ft = 2500.0,
    },

    objectives = {
        main = {
            { id = "locate_yasen", text = "Locate hostile Yasen-class submarine", status = "active" },
            { id = "protect_ford", text = "Prevent attacks on USS Gerald R. Ford", status = "active" },
        },
        side = {
            { id = "silent_running", text = "Maintain silent running (no cavitation) during approach", status = "active" },
        },
    },

    objects = {
        {
            id = "submarine",
            class = "virginia",
            faction = "friendly",
            role = "player",
            posture = "patrol",
            pos = { x = 0.0, y = -400.0, z = -220.0 },
            heading_deg = 0.0,
            throttle = 0.67,
        },
        {
            id = "enemy_sub",
            class = "yasen",
            faction = "hostile",
            role = "ai",
            posture = "search", -- "patrol" | "search" | "attack" | "evade"
            pos = "random",
            min_range_ft = 6000.0,
            max_range_ft = 12000.0,
            heading_deg = 180.0,
            throttle = 0.6,
        },
        {
            id = "enemy_sub_2",
            class = "yasen",
            faction = "hostile",
            role = "ai",
            posture = "patrol",
            pos = "random",
            min_range_ft = 6000.0,
            max_range_ft = 12000.0,
            heading_deg = 135.0,
            throttle = 0.5,
        },
        {
            id = "ford",
            class = "ford",
            faction = "friendly",
            role = "escort_target",
            posture = "transit",
            pos = { x = 0.0, y = 0.0, z = -220.0 },
            heading_deg = 0.0,
            throttle = 0.3,
        },
    },

    events = {
        {
            id = "initial_contact_hint",
            at_sec = 5.0,
            on_trigger = function(ctx)
                _G.level_notice = "SONAR: Passive sweep active. Watch bearing north."
            end,
        },
        {
            id = "enemy_alert",
            at_sec = 120.0,
            condition = function(ctx)
                return (_G.cavitation or 0.0) > 0.5
            end,
            on_trigger = function(ctx)
                _G.enemy_posture = "attack"
            end,
        },
    },
}

return level
