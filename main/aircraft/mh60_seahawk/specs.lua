-- MH-60R Seahawk Maritime ASW helicopter specifications (1 Defold unit = 1 ft)
local M = {
    name = "MH-60R Seahawk",
    nationality = "USA",
    kind = "AIR",

    -- Model units are meters; collection root scale3 converts meters -> feet
    model_scale = 3.28084,

    -- Flight performance
    cruise_speed_kts = 120.0,
    max_speed_kts = 146.0,
    patrol_altitude_ft = 180.0,
    hover_altitude_ft = 50.0,

    -- Rotors
    main_rotor_rpm = 258.0,
    tail_rotor_rpm = 1190.0,
    tail_rotor_cant_deg = 20.0,
}

return M
