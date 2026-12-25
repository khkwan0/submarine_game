local M = {}

M.MAX_PING_RANGE = 200.0
M.HALF_WIDTH = 40.0 -- 80 yd wide canyon corridor (1 Defold unit = 1 yd)

-- Dead-reckoning canyon route ("Red Route 1") in exact world yards (1 unit = 1 yd).
-- Coordinate system matching flyby.script:
--   +Z = North (000), -X = East (090), -Z = South (180), +X = West (270)
M.LEGS = {
    {
        name = "LEG 1/4",
        order = "HDG 000 N -> z=210 (150 ft)",
        target_hdg = 0,
        target_depth = 45,
        length_yd = 470, -- spans from z = -260 past flyby (z = 60) to turn at z = +210
    },
    {
        name = "LEG 2/4",
        order = "STBD -> HDG 045 NE  180 yd",
        target_hdg = 45,
        target_depth = 65,
        length_yd = 180,
    },
    {
        name = "LEG 3/4",
        order = "PORT -> HDG 315 NW  180 yd",
        target_hdg = 315,
        target_depth = 85,
        length_yd = 180,
    },
    {
        name = "LEG 4/4",
        order = "STBD -> HDG 000 N  EXIT",
        target_hdg = 0,
        target_depth = 60,
        length_yd = 220,
    },
}

local function heading_vec(hdg_deg)
    local r = math.rad(hdg_deg)
    -- Bow vector in world (X, Z)
    return -math.sin(r), math.cos(r)
end

-- Build continuous 2D centerline + mitered port (left) and starboard (right) wall segments
local function build_geometry()
    local center = {}
    local cx, cz = 0.0, -260.0
    center[1] = { x = cx, z = cz }

    local leg_dirs = {}
    for i, leg in ipairs(M.LEGS) do
        local fx, fz = heading_vec(leg.target_hdg)
        leg_dirs[i] = { fx = fx, fz = fz }
        cx = cx + fx * leg.length_yd
        cz = cz + fz * leg.length_yd
        center[i + 1] = { x = cx, z = cz }
    end

    -- For each centerline vertex, compute mitered port (+left) and starboard (+right) points.
    -- Given forward (fx, fz):
    --   port (90 deg CCW from bow in world X,Z): (fz, -fx)
    --   Check HDG 000 (0, 1) -> port = (1, 0) = +X (West). Correct!
    --   Check HDG 090 (-1, 0) -> port = (0, 1) = +Z (North). Correct!
    local port_pts = {}
    local stbd_pts = {}
    local hw = M.HALF_WIDTH

    for i = 1, #center do
        local p = center[i]
        local d1 = leg_dirs[math.max(1, i - 1)]
        local d2 = leg_dirs[math.min(#leg_dirs, i)]
        local p1x, p1z = d1.fz, -d1.fx
        local p2x, p2z = d2.fz, -d2.fx
        local mx, mz = p1x + p2x, p1z + p2z
        local ml = math.sqrt(mx * mx + mz * mz)
        if ml < 0.0001 then
            mx, mz = p1x, p1z
        else
            mx, mz = mx / ml, mz / ml
        end
        local denom = mx * p1x + mz * p1z
        local scale = (math.abs(denom) > 0.25) and (hw / denom) or hw
        port_pts[i] = { x = p.x + mx * scale, z = p.z + mz * scale }
        stbd_pts[i] = { x = p.x - mx * scale, z = p.z - mz * scale }
    end

    local segments = {}
    for i = 1, #center - 1 do
        -- Port wall segment
        segments[#segments + 1] = {
            ax = port_pts[i].x, az = port_pts[i].z,
            bx = port_pts[i + 1].x, bz = port_pts[i + 1].z,
        }
        -- Starboard wall segment
        segments[#segments + 1] = {
            ax = stbd_pts[i].x, az = stbd_pts[i].z,
            bx = stbd_pts[i + 1].x, bz = stbd_pts[i + 1].z,
        }
    end

    return center, segments
end

M.CENTER, M.WALLS = build_geometry()

-- 2D ray (ox, oz) + t*(dx, dz) vs line segment (ax, az)-(bx, bz), returning closest t in (0, max_range] or nil
local function raycast_walls(ox, oz, dx, dz, max_range)
    local best = nil
    for _, s in ipairs(M.WALLS) do
        local ex = s.bx - s.ax
        local ez = s.bz - s.az
        local denom = dx * ez - dz * ex
        if math.abs(denom) > 1e-6 then
            local qx = s.ax - ox
            local qz = s.az - oz
            local t = (qx * ez - qz * ex) / denom
            local u = (qx * dz - qz * dx) / denom
            if t > 0.5 and t <= max_range and u >= 0.0 and u <= 1.0 then
                if not best or t < best then
                    best = t
                end
            end
        end
    end
    return best
end

-- Find which leg the submarine is currently closest to in world (X, Z)
function M.get_active_leg(x, z)
    local best_idx = 1
    local best_d2 = math.huge
    for i = 1, #M.LEGS do
        local a = M.CENTER[i]
        local b = M.CENTER[i + 1]
        local abx, abz = b.x - a.x, b.z - a.z
        local len2 = abx * abx + abz * abz
        local t = 0.0
        if len2 > 0.0001 then
            t = math.max(0.0, math.min(1.0, ((x - a.x) * abx + (z - a.z) * abz) / len2))
        end
        local px = a.x + abx * t
        local pz = a.z + abz * t
        local dx, dz = x - px, z - pz
        local d2 = dx * dx + dz * dz
        if d2 < best_d2 then
            best_d2 = d2
            best_idx = i
        end
    end
    return best_idx
end

-- Shortest distance squared from point (px, pz) to segment (ax, az)-(bx, bz)
local function point_seg_dist_sq(px, pz, ax, az, bx, bz)
    local abx, abz = bx - ax, bz - az
    local len2 = abx * abx + abz * abz
    local t = 0.0
    if len2 > 1e-6 then
        t = math.max(0.0, math.min(1.0, ((px - ax) * abx + (pz - az) * abz) / len2))
    end
    local cx = ax + abx * t
    local cz = az + abz * t
    local dx, dz = px - cx, pz - cz
    return dx * dx + dz * dz
end

-- Check if the submarine hull (bow, midship, stern) hits any canyon wall segment
function M.check_wall_hit(x, z, hdg_deg)
    local fx, fz = heading_vec(hdg_deg)
    local radius_sq = 6.5 * 6.5 -- ~6.5 yd half-beam hull clearance
    -- Sample bow (+52 yd), midship (0 yd), and stern (-62 yd)
    local offsets = { 52.0, 0.0, -62.0 }
    for _, off in ipairs(offsets) do
        local px = x + fx * off
        local pz = z + fz * off
        for _, s in ipairs(M.WALLS) do
            if point_seg_dist_sq(px, pz, s.ax, s.az, s.bx, s.bz) <= radius_sq then
                return true
            end
        end
    end
    return false
end

-- True world-space directional sonar ping: casts BOW, PORT, and STBD rays against canyon walls
function M.ping(x, z, depth_m, hdg_deg)
    local leg_idx = M.get_active_leg(x, z)
    local leg = M.LEGS[leg_idx]
    local floor_depth = leg.target_depth + 42.0
    local keel_m = math.max(0.0, floor_depth - depth_m)

    local fx, fz = heading_vec(hdg_deg)
    -- Port = 90 deg CCW from bow; Starboard = 90 deg CW from bow
    local px, pz = fz, -fx
    local sx, sz = -fz, fx

    local bow_ox = x + fx * 52.0
    local bow_oz = z + fz * 52.0
    local bow_yd  = raycast_walls(bow_ox, bow_oz, fx, fz, M.MAX_PING_RANGE)
    local port_yd = raycast_walls(x, z, px, pz, M.MAX_PING_RANGE)
    local stbd_yd = raycast_walls(x, z, sx, sz, M.MAX_PING_RANGE)

    if bow_yd  then bow_yd  = math.max(0.0, bow_yd - 6.5) end
    if port_yd then port_yd = math.max(0.0, port_yd - 6.5) end
    if stbd_yd then stbd_yd = math.max(0.0, stbd_yd - 6.5) end

    return keel_m, bow_yd, port_yd, stbd_yd, leg_idx
end

return M
