-- Yasen-class (Project 885) submarine specifications (1 Defold unit = 1 ft)
local M = {
    name = "Yasen-class SSN",
    nationality = "Russia",

    -- Surface wake (half-beam / half-length in feet). Heading 0 faces +Z.
    wake = {
        enabled = true,
        beam_ft = 11.2,
        half_len_ft = 142.0,
        foam = 1.0,
        persist_sec = 14.0,
        screws = 1,
        heading = "plus_z",
    },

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
    -- Dive planes / pitch have authority only at or below periscope depth.
    -- Above this, the screw sits too close to the surface to pitch without broaching.
    planes_min_depth_ft = 60.0,

    -- Acoustics / Cavitation & 3-Pillar Radiated Noise Profile (dB re 1 uPa @ 1 m)
    cav_onset_factor = 0.42,
    acoustics = {
        propulsion = "nuclear",             -- "nuclear" | "diesel_electric"
        base_broadband_db = 97.0,           -- quiet natural-circulation hull baseline (dB)
        -- Pillar 1: Operational Necessity (Forced Noise)
        flow_onset_kts = 9.0,               -- hull flow noise rises above ~9 kts
        flow_base_db = 101.0,               -- hydrodynamic flow noise onset reference (dB)
        flow_rate = 0.75,                   -- excess-speed flow scaling
        reactor_pump_onset_kts = 7.0,       -- natural circulation <= 7 kts; main coolant pumps spin up above
        reactor_pump_db = 106.0,            -- distinct coolant pump broadband hum (dB)
        reactor_pump_nb_db = 104.5,         -- coolant pump narrowband tonal line (dB)
        cav_base_db = 119.0,                -- cavitation onset floor (dB)
        cav_span_db = 30.0,                 -- cavitation rise up to 149 dB at full cavitation
        -- Pillar 2: Mechanical Degradation (worn bearing / loose tile / shaft rattle)
        degradation_level = 0.0,            -- 0..1 baseline; hull damage automatically increases this
        -- Pillar 2: Discrete Acoustic Transient Source Levels (dB re 1 uPa @ 1 m)
        transients = {
            WINCH   = 105.0,                -- Irtysh-Amfora towed array reel motor
            TRIM    = 115.0,                -- trim pump impulse
            FLOW    = 117.0,                -- burst flow noise
            HATCH   = 120.0,                -- torpedo shutter / VLS hatch
            CLANK   = 121.0,                -- machinery / hull clank
            VENT    = 122.0,                -- air vent
            BALLAST = 125.0,                -- ballast flood / blow
            KNUCKLE = 128.0,                -- hard rudder wake cavitation knuckle
            CAV     = 133.0,                -- crashback / emergency screw cavitation
            LAUNCH  = 145.0,                -- midships torpedo tube launch
            MISSILE = 150.0,                -- VLS Kalibr/Oniks missile launch
            PING    = 164.0,                -- MGK-600 active sonar transmit pulse
        },
        -- Pillar 3: Narrowband Tonals (LOFARgram "Fingerprint": generators, AC, aux machinery)
        base_narrowband_db = 95.0,          -- steady machinery tonals detectable via LOFAR integration (dB)
        narrowband_freq_hz = 50.0,          -- 50 Hz shipboard electrical/machinery tonal line
    },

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
        -- Passive sonar equation DI & detection thresholds (all in dB)
        array_gain_db = 14.5,               -- MGK-600 Irtysh-Amfora Directivity Index (dB)
        baffle_loss_db = -18.0,             -- hull-only rear baffle attenuation (dB)
        waterfall_min_snr_db = 1.0,         -- broadband SNR (dB) to paint trace on waterfall
        narrowband_min_snr_db = 3.0,        -- narrowband SNR (dB) to integrate LOFAR tonal line
        focus_min_snr_db = 3.5,             -- SNR (dB, with focus beam DI) to build TMA legs
        focus_beam_gain_db = 3.5,           -- narrowband focus beamformer gain (dB)
        focus_passive_cap = 0.22,
        focus_rate_per_sec = 0.010,
        bubble_threshold = 0.40,
        solution_threshold = 0.65,
        class_reveal_threshold = 0.65,
        leg_turn_deg = 25.0,
        leg_hold_sec = 4.5,                 -- Steady-course hold time per TMA leg (tuneable)
        leg_max_turn_rate_dps = 0.8,        -- Max ownship turn rate (deg/s) considered steady (rudder near amidships)
        leg_gain = 0.22,
        doppler_hdg_deg = 20.0,             -- Target heading change that disrupts current leg
        doppler_spd_kts = 4.0,              -- Target speed change that disrupts current leg
        doppler_notice_sec = 3.5,           -- HUD alert duration on Doppler shift
        blade_rate_min_snr_db = 11.0,       -- Min broadband SNR (dB, after Leg 1) to read propeller blade rate
        blade_rate_min_kts = 5.0,           -- Min target speed to count blade rate
        blade_rate_hold_mult = 0.65,        -- Leg hold-time multiplier when blade rate is known
        baffle_half_angle_deg = 28.0,
    },

    -- Towed Sonar Array (Irtysh-Amfora / Pelamida towed array)
    towed_array = {
        enabled = true,
        deploy_time_sec = 22.0,
        retract_time_sec = 18.0,
        max_ops_speed_kts = 15.0,
        baffle_half_angle_deg = 8.0,
        baffle_loss_db = -8.0,
        passive_gain_db = 3.5,
        turn_degrade_dps = 1.5,
        winch_transient = "WINCH",
    },

    -- Active Bow Sonar Array (MGK-600 Irtysh-Amfora spherical bow array)
    -- Directional steerable frustum only (no omnidirectional active transmit mode).
    active_sonar = {
        omni_enabled = false,
        directional_enabled = true,
        bow_dome_local = vmath.vector3(0.0, 0.0, -62.0), -- nose sonar dome in local model coords
        directional_base_range_ft = 28000.0,
        hfov_min_deg = 3.0,
        hfov_max_deg = 110.0,
        hfov_default_deg = 28.0,
        vfov_min_deg = 15.0,
        vfov_max_deg = 45.0,
        vfov_default_deg = 24.0,
        max_swivel_az_deg = 125.0,                       -- ±125° horizontal swivel from bow
        max_swivel_el_deg = 40.0,                        -- ±40° vertical swivel from bow
        digital_receive_beams = 40,                      -- simultaneous digital receive frustums
        sidelobe_range_ratio = 0.24,
    },

    -- Weapons capabilities
    has_vls = true,
}

return M
