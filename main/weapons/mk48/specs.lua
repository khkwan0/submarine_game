-- Mk 48 ADCAP Torpedo specifications (1 Defold unit = 1 ft)
local M = {
    class = "mk48",
    name = "Mk 48 ADCAP",

    -- Propulsion & Range
    speed_fps = 109.708,       -- 65 knots in ft/s
    max_range_ft = 36000.0,    -- 12,000 yd high-speed fuel range

    -- Sonar
    ping_interval_sec = 1.0,

    -- Bubble Wake / FX
    max_bubbles = 90,
    prop_offset_z = -2.85,
    prop_radius = 0.22,
    spawn_rate = 65.0,
}

return M
