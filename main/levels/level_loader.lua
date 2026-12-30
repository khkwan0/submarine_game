-- Generic data-driven level loader and runtime state manager
local M = {}

-- Static registry so Defold's bundler includes all level modules
local LEVELS = {
    ["main.levels.level_01"] = require("main.levels.level_01"),
}

function M.load(level_module)
    local def = LEVELS[level_module]
    if not def then
        error("Unknown level module: " .. tostring(level_module))
    end
    local state = {
        def = def,
        elapsed = 0.0,
        fired_events = {},
        objectives = {
            main = {},
            side = {},
        },
    }

    if def.objectives then
        for i, obj in ipairs(def.objectives.main or {}) do
            state.objectives.main[i] = {
                id = obj.id,
                text = obj.text,
                status = obj.status or "active", -- "active" | "complete" | "failed"
            }
        end
        for i, obj in ipairs(def.objectives.side or {}) do
            state.objectives.side[i] = {
                id = obj.id,
                text = obj.text,
                status = obj.status or "active",
            }
        end
    end

    _G.level = def
    _G.level_state = state
    if def.environment and def.environment.sea_floor_ft then
        _G.sea_floor_ft = def.environment.sea_floor_ft
    end
    _G.layer_depth_ft = (def.environment and def.environment.layer_depth_ft) or 300.0
    _G.sea_state = (def.environment and def.environment.sea_state) or 2
    _G.ambient_noise_db = def.environment and def.environment.ambient_noise_db or nil
    _G.layer_loss_db = def.environment and def.environment.layer_loss_db or nil

    return state
end

function M.update(state, dt, ctx)
    if not state or not state.def then return end
    state.elapsed = state.elapsed + dt

    for i, ev in ipairs(state.def.events or {}) do
        if not state.fired_events[i] then
            local time_ok = (ev.at_sec == nil) or (state.elapsed >= ev.at_sec)
            local cond_ok = (ev.condition == nil) or ev.condition(ctx or state)
            if time_ok and cond_ok then
                state.fired_events[i] = true
                if ev.on_trigger then
                    ev.on_trigger(ctx or state)
                end
            end
        end
    end
end

function M.set_objective_status(state, obj_id, status)
    if not state or not state.objectives then return false end
    for _, list in pairs(state.objectives) do
        for _, obj in ipairs(list) do
            if obj.id == obj_id then
                obj.status = status
                return true
            end
        end
    end
    return false
end

local function eval_contour(c, x, z)
    if c.kind == "seamount" or c.kind == "peak" or c.kind == "ridge" then
        local dx = x - (c.x or 0.0)
        local dz = z - (c.z or 0.0)
        local r = math.max(1.0, c.radius or 2000.0)
        local d2 = (dx * dx + dz * dz) / (r * r)
        if d2 >= 4.0 then return 0.0 end
        return -(c.height_ft or 0.0) * math.exp(-d2 * 1.5)
    elseif c.kind == "canyon" or c.kind == "trench" then
        local x0 = c.x1 or 0.0
        local z0 = c.z1 or 0.0
        local x1 = c.x2 or 0.0
        local z1 = c.z2 or -10000.0
        local vx, vz = x1 - x0, z1 - z0
        local len2 = math.max(1.0, vx * vx + vz * vz)
        local t = math.max(0.0, math.min(1.0, ((x - x0) * vx + (z - z0) * vz) / len2))
        local px, pz = x0 + t * vx, z0 + t * vz
        local dx, dz = x - px, z - pz
        local w = math.max(1.0, c.width_ft or 1200.0)
        local d2 = (dx * dx + dz * dz) / (w * w)
        if d2 >= 4.0 then return 0.0 end
        return (c.depth_ft or 0.0) * math.exp(-d2 * 2.0)
    end
    return 0.0
end

function M.get_sea_floor_ft(state, x, z)
    if not state or not state.def or not state.def.environment then
        return _G.sea_floor_ft or 2500.0
    end
    local env = state.def.environment
    local px, pz = x or 0.0, z or 0.0
    if env.sea_floor_fn then
        return env.sea_floor_fn(px, pz)
    end
    local depth = env.sea_floor_ft or 2500.0
    if env.sea_floor_contours then
        for _, c in ipairs(env.sea_floor_contours) do
            depth = depth + eval_contour(c, px, pz)
        end
    end
    return math.max(50.0, depth)
end

-- Sample a height grid for terrain mesh / sonar rendering
function M.sample_sea_floor_grid(state, min_x, max_x, min_z, max_z, step)
    local s = math.max(50.0, step or 500.0)
    local grid = {}
    for z = min_z, max_z, s do
        local row = {}
        for x = min_x, max_x, s do
            row[#row + 1] = M.get_sea_floor_ft(state, x, z)
        end
        grid[#grid + 1] = row
    end
    return grid
end

-- Resolve an object's starting position (supports explicit {x, y, z} or "random")
function M.resolve_pos(obj, state)
    if obj and type(obj.pos) == "table" then
        return obj.pos.x or 0.0, obj.pos.y or -400.0, obj.pos.z or 0.0
    end
    local min_r = (obj and obj.min_range_ft) or 3500.0
    local max_r = (obj and obj.max_range_ft) or 9000.0
    local angle = math.random() * math.pi * 2.0
    local dist = min_r + math.random() * (max_r - min_r)
    local x = math.sin(angle) * dist
    local z = math.cos(angle) * dist
    local floor_ft = M.get_sea_floor_ft(state, x, z)
    local max_depth = math.min(1200.0, math.max(200.0, floor_ft - 120.0))
    local y = -(180.0 + math.random() * (max_depth - 180.0))
    return x, y, z
end

return M
