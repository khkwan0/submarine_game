-- Yasen-class (Project 885) submarine specifications (1 Defold unit = 1 ft)
local M = {
    name = "Yasen-class SSN",

    -- Kinematics & Propulsion
    top_speed_fps = 33.756,       -- ~20 kts in ft/s
    inertia = 0.60,
    depth_rate = 0.55,
    turn_rate = 0.35,
    rudder_max_rad = 0.45,
    plane_max_rad = 0.42,

    -- Depth & Hull Limits
    creak_depth_ft = 1500.0,
    crush_depth_ft = 2000.0,
    surface_offset_ft = 12.0,

    -- Ballast Tank (All-Stop Buoyancy)
    ballast_rate_fps = 4.5,
    ballast_noise = 0.45,
    all_stop_threshold = 0.03,

    -- Acoustics / Cavitation
    cav_onset_factor = 0.42,

    -- Sonar suite (upgradeable)
    sonar = {
        active_base_gain = 0.18,
        active_quality_gain = 0.50,
        passive_base_gain = 0.14,
        passive_quality_gain = 0.24,
        max_confidence = 0.95,
        cue_cooldown_sec = 1.5,
        proximity_range_ft = 4000.0,
        proximity_min_floor = 0.48,
    },
}

return M
