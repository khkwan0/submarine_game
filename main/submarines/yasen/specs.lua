-- Yasen-class (Project 885) submarine specifications (1 Defold unit = 1 ft)
local M = {
    name = "Yasen-class SSN",
    nationality = "Russia",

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
        passive_base_gain = 0.11,
        passive_quality_gain = 0.17,
        sonar_array_mult = 0.9,             -- Beginning sonar array multiplier vs constant mistake dB cost
        first_mistake_min = 0.05,           -- 5% on first passive mistake
        first_mistake_max = 0.05,
        subsequent_mistake_gain = 0.015,    -- gradual climb on subsequent mistakes
        max_confidence = 0.95,
        cue_cooldown_sec = 1.5,
        proximity_range_ft = 2400.0,        -- 800 yd threshold where proximity bonus starts
        proximity_start_bonus = 0.10,       -- +10% initial bonus at 800 yd
        proximity_bonus_per_ft = 0.01 / 30.0, -- +1% per 30 ft (10 yd) closer
        proximity_min_floor = 0.48,
        -- Passive waterfall, focus beam, baffles & TMA leg development
        waterfall_min_snr = 0.20,
        focus_min_snr = 0.32,
        focus_beam_gain = 1.45,
        focus_passive_cap = 0.22,
        focus_rate_per_sec = 0.010,
        bubble_threshold = 0.40,
        solution_threshold = 0.65,
        class_reveal_threshold = 0.65,
        leg_turn_deg = 25.0,
        leg_hold_sec = 4.5,
        leg_gain = 0.22,
        baffle_half_angle_deg = 28.0,
    },

    -- Towed Sonar Array (Irtysh-Amfora / Pelamida towed array)
    towed_array = {
        enabled = true,
        deploy_time_sec = 22.0,
        retract_time_sec = 18.0,
        max_ops_speed_kts = 15.0,
        baffle_half_angle_deg = 8.0,
        baffle_attenuation = 0.40,
        passive_snr_gain = 1.18,
        turn_degrade_dps = 1.5,
        winch_transient = "WINCH",
    },
}

return M
