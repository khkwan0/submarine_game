local M = {}

M.PRESETS = {
    {
        name = "LOW",
        max_shafts = 3,
        shaft_ahead = 180.0,
        shaft_cull_depth = 105.0,
        max_bubbles = 45,
        bubble_rate_mult = 0.55,
        bubble_cull_dist = 140.0,
        snow_density = 0.28, -- ~250 specks
        snow_max_dist = 80.0,
        caustics_detail = 0.0, -- skips caustic shader math
        default_aa = 0,
    },
    {
        name = "MEDIUM",
        max_shafts = 6,
        shaft_ahead = 230.0,
        shaft_cull_depth = 135.0,
        max_bubbles = 100,
        bubble_rate_mult = 0.90,
        bubble_cull_dist = 185.0,
        snow_density = 0.55, -- ~500 specks
        snow_max_dist = 105.0,
        caustics_detail = 0.75,
        default_aa = 1,
    },
    {
        name = "HIGH",
        max_shafts = 10,
        shaft_ahead = 290.0,
        shaft_cull_depth = 165.0,
        max_bubbles = 180,
        bubble_rate_mult = 1.30,
        bubble_cull_dist = 240.0,
        snow_density = 0.80, -- ~720 specks
        snow_max_dist = 125.0,
        caustics_detail = 1.0,
        default_aa = 2,
    },
    {
        name = "ULTRA",
        max_shafts = 16,
        shaft_ahead = 360.0,
        shaft_cull_depth = 195.0,
        max_bubbles = 320,
        bubble_rate_mult = 1.90,
        bubble_cull_dist = 320.0,
        snow_density = 1.0, -- all 900 specks
        snow_max_dist = 150.0,
        caustics_detail = 1.35,
        default_aa = 3,
    },
}

-- Default to ULTRA fidelity
_G.quality_index = _G.quality_index or 4

function M.current()
    return M.PRESETS[_G.quality_index or 4]
end

function M.cycle()
    _G.quality_index = ((_G.quality_index or 4) % #M.PRESETS) + 1
    return M.current()
end

return M
