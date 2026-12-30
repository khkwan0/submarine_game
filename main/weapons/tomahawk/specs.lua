-- BGM-109 Tomahawk cruise missile specs
return {
    name = "BGM-109 TOMAHAWK",
    scale = 1.0,
    -- Underwater boosted vertical climb
    boost_speed_fps = 115.0,
    boost_accel_fps2 = 68.0,
    -- Post-breach sequence
    breach_y = 0.0,
    booster_cutoff_delay = 1.1,
    booster_drop_delay = 1.1,
    casing_split_delay = 1.0,
    ignite_delay = 0.35,
    wing_extend_delay = 1.2,
    wing_extend_deg = 75.0,
    wing_extend_dur = 1.8,
    -- Cruise / horizontal flight
    cruise_altitude_ft = 65.0,
    cruise_speed_fps = 240.0,
    pitch_over_dur = 4.2,
    max_lifetime_sec = 45.0,
}
