-- Virginia-class submarine specifications (1 Defold unit = 1 ft)
local M = {
    name = "Virginia-class SSN",
    nationality = "USA",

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
        sonar_array_mult = 1.0,             -- Beginning sonar array multiplier vs constant mistake dB cost
        first_mistake_min = 0.06,           -- 6%–10% on first passive mistake
        first_mistake_max = 0.10,
        subsequent_mistake_gain = 0.02,     -- gradual climb on subsequent mistakes
        max_confidence = 0.95,
        cue_cooldown_sec = 1.5,
        proximity_range_ft = 3000.0,        -- 1,000 yd threshold where proximity bonus starts
        proximity_start_bonus = 0.15,       -- +15% initial bonus at 1,000 yd
        proximity_bonus_per_ft = 0.01 / 30.0, -- +1% per 30 ft (10 yd) closer
        proximity_min_floor = 0.55,
        -- Passive waterfall, focus beam, baffles & TMA leg development
        waterfall_min_snr = 0.18,
        focus_min_snr = 0.30,
        focus_beam_gain = 1.55,
        focus_passive_cap = 0.24,
        focus_rate_per_sec = 0.012,
        bubble_threshold = 0.35,
        solution_threshold = 0.65,
        class_reveal_threshold = 0.65,
        leg_turn_deg = 25.0,
        leg_hold_sec = 4.0,
        leg_gain = 0.24,
        baffle_half_angle_deg = 25.0,
    },

    -- Towed Sonar Array (TB-29/TB-34 thin-line towed array)
    towed_array = {
        enabled = true,
        deploy_time_sec = 18.0,        -- seconds to reel out to full operating length
        retract_time_sec = 14.0,       -- seconds to reel back in
        max_ops_speed_kts = 16.0,      -- flow noise degrades array above this speed
        baffle_half_angle_deg = 6.0,   -- tiny endfire cone replaces hull ±25° rear baffles
        baffle_attenuation = 0.45,     -- endfire sensitivity floor (vs 0.15 hull-only)
        passive_snr_gain = 1.25,       -- extra passive SNR gain when deployed & streaming straight
        turn_degrade_dps = 1.5,        -- cable curves above this turn rate, temporarily degrading gain
        winch_transient = "WINCH",     -- acoustic transient emitted while deploying/retracting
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
