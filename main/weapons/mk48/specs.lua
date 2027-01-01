-- Mk 48 ADCAP Torpedo specifications (1 Defold unit = 1 ft)
local M = {
    class = "mk48",
    name = "Mk 48 ADCAP",

    -- Near-surface wake. Heading 0 faces +Z.
    wake = {
        enabled = true,
        beam_ft = 1.15,
        half_len_ft = 3.0,
        foam = 0.90,
        persist_sec = 7.0,
        screws = 1,
        heading = "plus_z",
    },

    -- Radiated acoustic Source Levels (dB re 1 uPa @ 1 m)
    acoustics = {
        broadband_db = 148.0,
        narrowband_db = 136.0,
        narrowband_freq_hz = 120.0,
    },

    -- Propulsion profiles (Otto Fuel II speed vs endurance & radiated noise tradeoff)
    default_speed_profile = "cruise", -- "quiet" | "cruise" | "sprint"
    profiles = {
        quiet = {
            label = "QUIET",
            speed_kts = 28.0,
            speed_fps = 28.0 * 1.68781, -- 47.26 ft/s
            fuel_burn_mult = 0.42,      -- long endurance, quiet transit
            noise_level = 0.72,
            cavitation = 0.15,
        },
        cruise = {
            label = "CRUISE",
            speed_kts = 42.0,
            speed_fps = 42.0 * 1.68781, -- 70.89 ft/s
            fuel_burn_mult = 0.68,
            noise_level = 1.15,
            cavitation = 0.55,
        },
        sprint = {
            label = "SPRINT",
            speed_kts = 65.0,
            speed_fps = 65.0 * 1.68781, -- 109.71 ft/s
            fuel_burn_mult = 1.00,      -- full attack speed, highest fuel burn & noise
            noise_level = 1.65,
            cavitation = 1.00,
        },
    },

    -- Legacy fallback constants
    speed_fps = 109.708,                -- 65 knots in ft/s
    max_range_ft = 38000.0,
    fuel_capacity_sec = 340.0,          -- seconds of full sprint fuel (~12,400 yd sprint / ~13,000+ yd quiet)

    -- Kinematics & Arming
    max_turn_rate_rad = 0.42,           -- ~24 deg/s agile turn rate
    max_pitch_rad = 0.65,               -- ~37 deg max dive/climb angle
    safe_arm_dist_ft = 300.0,           -- 100 yd safe clear distance before arming & homing
    hull_hit_radius_ft = 22.0,
    decoy_hit_radius_ft = 16.0,

    -- Dual-Spool Wire Guidance & Severance Physics
    wire = {
        enabled = true,
        max_length_ft = 36000.0,        -- 12,000 yd combined torpedo + tube spool length
        max_sub_speed_kts = 16.5,       -- sprinting above this stresses the wire at the tube mouth
        max_sub_turn_dps = 3.2,         -- sharp evasive turn stresses wire
        max_sub_pitch_deg = 16.0,       -- rapid dive/climb stresses wire
        break_stress_sec = 4.5,         -- sustained high strain before accidental snap
        snag_clearance_ft = 35.0,       -- seafloor/seamount snag clearance along wire path
        vessel_snag_dist_ft = 90.0,     -- other vessel crossing wire line snags it
    },

    -- Forward-Facing Asymmetric Phased-Array Nose Sonar Cone
    sonar = {
        hfov_deg = 40.0,                -- +/-20 deg horizontal (wider to sweep target paths)
        vfov_deg = 20.0,                -- +/-10 deg vertical (narrower to avoid surface/bottom echoes)
        sub_beams_h = 9,                -- electronically steered horizontal phased-array sub-beams
        sub_beams_v = 3,                -- electronically steered vertical sub-beams
        active_max_range_ft = 4800.0,   -- 1,600 yd dead-ahead active seeker reach
        passive_max_range_ft = 3600.0,  -- 1,200 yd dead-ahead passive reach on noisy targets
        edge_range_taper = 0.52,        -- range tapers to 52% near cone edge vs centerline
        ping_interval_search = 1.6,
        ping_interval_homing = 0.75,
        ping_interval_terminal = 0.30,  -- rapid terminal pinging under 900 ft
        terminal_range_ft = 900.0,
        active_counter_detect_range_ft = 12000.0,
        layer_atten_active = 0.52,      -- thermocline attenuation on active seeker
        layer_atten_passive = 0.40,     -- thermocline attenuation on passive seeker
        decoy_seduction_gain = 2.4,     -- decoys radiate loud broadband seduction signature
    },

    -- Autonomous Search & Re-Attack Patterns
    search = {
        default_pattern = "snake",      -- "snake" | "circle"
        snake_amplitude_deg = 32.0,     -- +/-32 deg S-weave sweeping the narrow cone wide
        snake_period_sec = 14.0,
        circle_turn_rate_rad = 0.20,
        enable_radius_ft = 1800.0,      -- switch from transit to search/active within 600 yd of intercept
        reattack_pullout_sec = 4.5,     -- pull out before circling back on lost lock
    },

    -- Bubble Wake / FX
    ping_interval_sec = 1.0,
    max_bubbles = 90,
    prop_offset_z = -2.85,
    prop_radius = 0.22,
    spawn_rate = 65.0,
}

return M
