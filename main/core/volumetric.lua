-- Centralized volumetric underwater light modes & live tuning state.
-- Shared by settings_ui.lua, underwater.render_script, and lightshaft scripts.

local M = {}

M.MODES = {
    {
        id = "cones_classic",
        label = "CONES CLASSIC",
        short = "CLASSIC",
        desc = "Original additive 3D cones (baseline)",
        uses_cones = true,
        cone_style = 0.0,
        cone_blend = "add",
        blit_mode = 0.0,
    },
    {
        id = "cones_soft",
        label = "CONES SOFT",
        short = "SOFT",
        desc = "Soft-edge parallel-ray cones + screen blend + 360 spawn",
        uses_cones = true,
        cone_style = 1.0,
        cone_blend = "screen",
        blit_mode = 0.0,
    },
    {
        id = "volumetric_3d",
        label = "VOLUMETRIC 3D",
        short = "VOL 3D",
        desc = "Depth-aware 3D world-space raymarched sunbeams",
        uses_cones = false,
        cone_style = 0.0,
        cone_blend = "none",
        blit_mode = 1.0,
    },
    {
        id = "screen_rays",
        label = "SCREEN RAYS",
        short = "RAYS",
        desc = "Screen-space crepuscular rays with real hull shadows",
        uses_cones = false,
        cone_style = 0.0,
        cone_blend = "none",
        blit_mode = 2.0,
    },
    {
        id = "hybrid",
        label = "HYBRID 3D+RAY",
        short = "HYBRID",
        desc = "3D volumetric shafts + real hull shadow rays",
        uses_cones = false,
        cone_style = 0.0,
        cone_blend = "none",
        blit_mode = 3.0,
    },
    {
        id = "off",
        label = "OFF",
        short = "OFF",
        desc = "Volumetric light shafts disabled",
        uses_cones = false,
        cone_style = 0.0,
        cone_blend = "none",
        blit_mode = 0.0,
    },
}

M.DEFAULT_MODE = 5 -- HYBRID 3D+RAY
M.DEFAULT_INTENSITY = 1.0

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

function M.current_index()
    local idx = tonumber(_G.volumetric_mode)
    if not idx then
        idx = M.DEFAULT_MODE
        _G.volumetric_mode = idx
    end
    return clamp(math.floor(idx + 0.5), 1, #M.MODES)
end

function M.current()
    return M.MODES[M.current_index()]
end

function M.set_index(idx)
    local c = clamp(math.floor((tonumber(idx) or M.DEFAULT_MODE) + 0.5), 1, #M.MODES)
    _G.volumetric_mode = c
    return M.MODES[c]
end

function M.cycle(delta)
    local d = delta or 1
    local cur = M.current_index()
    local next_idx = ((cur - 1 + d) % #M.MODES) + 1
    return M.set_index(next_idx)
end

function M.intensity()
    local v = tonumber(_G.volumetric_intensity)
    if v == nil then
        v = M.DEFAULT_INTENSITY
        _G.volumetric_intensity = v
    end
    return clamp(v, 0.0, 2.0)
end

function M.set_intensity(v)
    local c = clamp(tonumber(v) or M.DEFAULT_INTENSITY, 0.0, 2.0)
    _G.volumetric_intensity = c
    return c
end

return M
