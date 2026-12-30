-- ADC Mk 4 Acoustic Decoy specifications (1 Defold unit = 1 ft)
local M = {
    class = "adcmk4",
    name = "ADC Mk 4 Decoy",
    acoustics = {
        broadband_db = 142.0,
        narrowband_db = 132.0,
        narrowband_freq_hz = 60.0,
    },
    max_bubbles = 40,
    prop_offset_z = 1.35,
    prop_radius = 0.10,
    spawn_rate = 24.0,
}

return M
