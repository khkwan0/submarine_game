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

    -- Acoustics / Cavitation & 3-Pillar Radiated Noise Profile
    cav_onset_factor = 0.48, -- Shrouded pump-jet delays tip-vortex cavitation vs open screw
    acoustics = {
        propulsion = "nuclear",             -- "nuclear" | "diesel_electric"
        -- Pillar 1: Operational Necessity (Forced Noise)
        flow_onset_kts = 14.5,              -- hull flow noise rises above Ahead 2/3 (~14.5 kts)
        flow_noise_gain = 0.052,            -- broadband flow noise per kt above onset
        reactor_pump_onset_kts = 14.0,      -- natural circulation quiet up through Ahead 2/3 (<= 14 kts); main coolant pumps spin up above
        reactor_pump_level = 0.22,          -- low-frequency coolant pump hum (broadband + narrowband)
        snorkel_noise_level = 1.20,         -- diesel-electric snorkeling (unused on SSN)
        -- Pillar 2: Mechanical Degradation (worn bearing / loose tile / shaft rattle)
        degradation_level = 0.0,            -- 0..1 baseline; hull damage automatically increases this
        -- Pillar 3: Narrowband Tonals (LOFARgram "Fingerprint": generators, AC, aux machinery)
        narrowband_level = 0.13,            -- very quiet US machinery tonals
        narrowband_freq_hz = 60.0,          -- 60 Hz shipboard electrical/machinery tonal line
    },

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
        narrowband_min_snr = 0.26,
        focus_min_snr = 0.30,
        focus_beam_gain = 1.55,
        focus_passive_cap = 0.24,
        focus_rate_per_sec = 0.012,
        bubble_threshold = 0.35,
        solution_threshold = 0.65,
        class_reveal_threshold = 0.65,
        leg_turn_deg = 25.0,
        leg_hold_sec = 4.0,                 -- Steady-course hold time per TMA leg (tuneable)
        leg_max_turn_rate_dps = 0.8,        -- Max ownship turn rate (deg/s) considered steady (rudder near amidships)
        leg_gain = 0.24,
        doppler_hdg_deg = 20.0,             -- Target heading change that disrupts current leg
        doppler_spd_kts = 4.0,              -- Target speed change that disrupts current leg
        doppler_notice_sec = 3.5,           -- HUD alert duration on Doppler shift
        blade_rate_min_snr = 0.75,          -- Min broadband SNR (after Leg 1) to read propeller blade rate
        blade_rate_min_kts = 5.0,           -- Min target speed to count blade rate
        blade_rate_hold_mult = 0.65,        -- Leg hold-time multiplier when blade rate is known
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

    -- Active Bow Sonar Array (AN/BQQ-10 Large Aperture Bow spherical/conformal array)
    -- Supports both 360° omnidirectional transmit and steerable camera-frustum directional beam
    -- with simultaneous multi-beam digital receive frustums.
    active_sonar = {
        omni_enabled = true,
        directional_enabled = true,
        bow_dome_local = vmath.vector3(0.0, 0.0, -78.0), -- nose sonar dome in local model coords
        omni_range_ft = 24000.0,                         -- 8,000 yd omni detection range
        directional_base_range_ft = 30000.0,             -- 10,000 yd at 30°×25°, scales up to ~16k yd at 3°×15°
        hfov_min_deg = 3.0,                              -- telephoto zoom
        hfov_max_deg = 120.0,                            -- ultra-wide transmit pulse
        hfov_default_deg = 30.0,
        vfov_min_deg = 15.0,
        vfov_max_deg = 45.0,
        vfov_default_deg = 25.0,
        max_swivel_az_deg = 135.0,                       -- ±135° horizontal swivel from bow
        max_swivel_el_deg = 45.0,                        -- ±45° vertical swivel from bow
        digital_receive_beams = 48,                      -- simultaneous digital receive frustums
        sidelobe_range_ratio = 0.22,                     -- weak off-beam counter-detection ratio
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
