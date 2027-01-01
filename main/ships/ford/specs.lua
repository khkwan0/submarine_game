-- USS Gerald R. Ford (CVN-78) nuclear carrier specifications (1 Defold unit = 1 ft)
local M = {
    name = "Gerald R. Ford-class CVN",
    nationality = "USA",
    kind = "SHIP",

    -- Surface wake (half-beam / half-length in feet). Heading 0 faces +Z.
    wake = {
        enabled = true,
        beam_ft = 68.0,
        half_len_ft = 550.0,
        foam = 1.25,
        persist_sec = 20.0,
        screws = 4,
        heading = "plus_z",
    },

    -- Model units are meters; collection root scale3 converts meters -> feet
    model_scale = 3.28084,

    -- Catapult launch references in ship-local feet (bow -Z, +X starboard).
    -- start is the holdback, finish is the bow end of the 300 ft stroke.
    -- dir is the unit launch direction in the XZ plane. Bow cats toe in
    -- toward each other. Waist cats follow the angled deck. Painted tracks
    -- in ford_deck_marks.glb come from ford_v2.blend and match this layout.
    catapults = {
        { id = 1, start = { x =  53.49, y = 64.96, z = -215.56 }, finish = { x =  36.75, y = 64.96, z = -515.09 }, dir = { x = -0.0558, z = -0.9984 }, length_ft = 300.0 },
        { id = 2, start = { x = -53.49, y = 64.96, z = -215.56 }, finish = { x = -36.75, y = 64.96, z = -515.09 }, dir = { x =  0.0558, z = -0.9984 }, length_ft = 300.0 },
        { id = 3, start = { x =   5.92, y = 64.96, z =  498.69 }, finish = { x = -28.56, y = 64.96, z =  200.68 }, dir = { x = -0.1149, z = -0.9934 }, length_ft = 300.0 },
        { id = 4, start = { x =  45.29, y = 64.96, z =  498.69 }, finish = { x =  10.81, y = 64.96, z =  200.68 }, dir = { x = -0.1149, z = -0.9934 }, length_ft = 300.0 },
    },

    -- Acoustics: loud nuclear-carrier hotel plant + open-screw propulsion (dB re 1 uPa @ 1 m)
    acoustics = {
        propulsion = "nuclear",
        base_broadband_db = 132.0,          -- reactors, generators, and auxiliaries even at all-stop
        flow_onset_kts = 5.0,
        flow_base_db = 138.0,
        flow_rate = 0.90,
        reactor_pump_onset_kts = 4.0,       -- coolant pumps loaded once the ship is making way
        reactor_pump_db = 136.0,
        reactor_pump_nb_db = 130.0,
        cav_base_db = 144.0,                -- four open screws cavitate early
        cav_span_db = 26.0,
        cav_onset_kts = 8.0,
        cav_span_kts = 16.0,
        degradation_level = 0.0,
        base_narrowband_db = 126.0,         -- strong 60 Hz machinery / blade-rate tonals
        narrowband_freq_hz = 60.0,
    },
}

return M
