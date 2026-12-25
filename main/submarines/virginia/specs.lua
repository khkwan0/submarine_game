-- Virginia-class submarine specifications (1 Defold unit = 1 ft)
local M = {
    name = "Virginia-class SSN",

    -- Kinematics & Propulsion
    top_speed_fps = 33.756,       -- ~20 kts in ft/s
    inertia = 0.65,
    depth_rate = 0.55,
    turn_rate = 0.35,
    rudder_max_rad = 0.45,
    plane_max_rad = 0.42,

    -- Depth & Hull Limits
    creak_depth_ft = 1500.0,
    crush_depth_ft = 2000.0,
    surface_offset_ft = 12.0,     -- keeps shroud submerged at 0 ft

    -- Ballast Tank (All-Stop Buoyancy)
    ballast_rate_fps = 4.5,
    ballast_noise = 0.45,
    all_stop_threshold = 0.03,

    -- Acoustics / Cavitation
    cav_onset_factor = 0.42,

    -- Sonar suite (upgradeable)
    sonar = {
        active_base_gain = 0.20,
        active_quality_gain = 0.55,
        passive_base_gain = 0.10,
        passive_quality_gain = 0.16,
        max_confidence = 0.95,
        cue_cooldown_sec = 1.5,
        proximity_range_ft = 4500.0,
        proximity_min_floor = 0.55,
        -- Passive waterfall, focus beam, baffles & TMA leg development
        waterfall_min_snr = 0.18,
        focus_min_snr = 0.30,
        focus_beam_gain = 1.55,
        focus_passive_cap = 0.38,
        focus_rate_per_sec = 0.025,
        bubble_threshold = 0.20,
        solution_threshold = 0.65,
        leg_turn_deg = 25.0,
        leg_hold_sec = 4.0,
        leg_gain = 0.24,
        baffle_half_angle_deg = 25.0,
    },

    -- Weapons & Torpedo Room
    max_torpedoes = 24,
    tube_reload_sec = 180.0,
    launch_cooldown_sec = 28.0,
    enemy_fire_range_ft = 13500.0, -- 4,500 yd (~4.1 km)
    shutter_open_deg = 28.0,

    -- Torpedo tubes (local Defold Y-up coords before world scale)
    tubes = {
        { id = "port_upper", dir = -1.0, muzzle = vmath.vector3(-5.092, -0.884, -48.777), yaw_offset = math.rad( 15.0) },
        { id = "stbd_upper", dir =  1.0, muzzle = vmath.vector3( 5.092, -0.884, -48.777), yaw_offset = math.rad(-15.0) },
        { id = "port_lower", dir =  1.0, muzzle = vmath.vector3(-4.128, -3.020, -48.777), yaw_offset = math.rad( 15.0) },
        { id = "stbd_lower", dir = -1.0, muzzle = vmath.vector3( 4.199, -3.020, -48.777), yaw_offset = math.rad(-15.0) },
    },
}

return M
