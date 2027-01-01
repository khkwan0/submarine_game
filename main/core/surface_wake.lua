-- Class-agnostic surface wake collector.
-- Any registry object whose specs.wake is enabled (or a near-surface torpedo)
-- publishes a hull wake slot and world-space foam stamps for water_surface.
local registry = require("main.core.registry")

-- Static require table so Defold bundles every wake-capable class.
local CLASS_SPECS = {
    virginia     = require("main.submarines.virginia.specs"),
    yasen        = require("main.submarines.yasen.specs"),
    ford         = require("main.ships.ford.specs"),
    mk48         = require("main.weapons.mk48.specs"),
    mh60_seahawk = require("main.aircraft.mh60_seahawk.specs"),
}

local M = {}

M.MAX_WAKES = 4
M.MAX_STAMPS = 16

local TORP_WAKE = {
    enabled = true,
    beam_ft = 1.15,
    half_len_ft = 3.0,
    foam = 0.90,
    persist_sec = 7.0,
    screws = 1,
    heading = "plus_z",
}

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function heading_forward(heading_deg, mode)
    local h = math.rad(heading_deg or 0.0)
    if mode == "minus_z" then
        return math.sin(h), -math.cos(h)
    end
    -- Heading 0 faces +Z (submarines, ships, and torpedoes).
    return -math.sin(h), math.cos(h)
end

local function default_heading_mode(entry, wake)
    if wake and wake.heading then
        return wake.heading
    end
    return "plus_z"
end

local function wake_profile(entry)
    if not entry or entry.destroyed then
        return nil
    end
    if entry.kind == "AIR" or entry.kind == "DECOY" then
        return nil
    end
    local spec = CLASS_SPECS[entry.class or ""]
    local wake = spec and spec.wake or nil
    if (not wake) and entry.kind == "TORP" then
        wake = TORP_WAKE
    end
    if not wake or wake.enabled == false then
        return nil
    end
    return wake
end

local function depth_m_of(entry)
    local y = entry.y or 0.0
    return math.max(0.0, -y) / 3.28084
end

function M.new_state()
    local state = {
        wakes = {},
        stamps = {},
        tracks = {},
        stamp_next = 1,
    }
    for i = 1, M.MAX_WAKES do
        state.wakes[i] = {
            pose = vmath.vector4(0.0, 0.0, 0.0, 1.0),
            params = vmath.vector4(80.0, 0.0, 1.0, 1.0),
            extra = vmath.vector4(0.0, 1.0, 0.0, 1.0),
        }
    end
    for i = 1, M.MAX_STAMPS do
        state.stamps[i] = vmath.vector4(0.0, 0.0, -99.0, 0.0)
    end
    return state
end

local function clear_slot(slot)
    slot.pose.x, slot.pose.y, slot.pose.z, slot.pose.w = 0.0, 0.0, 0.0, 1.0
    slot.params.x, slot.params.y, slot.params.z, slot.params.w = 80.0, 0.0, 1.0, 1.0
    slot.extra.x, slot.extra.y, slot.extra.z, slot.extra.w = 0.0, 1.0, 0.0, 1.0
end

local function emit_stamp(state, x, z, elapsed, energy)
    local stamp = state.stamps[state.stamp_next]
    stamp.x = x
    stamp.y = z
    stamp.z = elapsed
    stamp.w = energy
    state.stamp_next = (state.stamp_next % M.MAX_STAMPS) + 1
end

local function collect_emitters(cam_x, cam_z)
    local list = {}
    for id, entry in pairs(registry.all()) do
        local wake = wake_profile(entry)
        if wake and entry.x and entry.z then
            local depth_m = depth_m_of(entry)
            local beam = wake.beam_ft or 8.0
            local max_d = 4.5 + beam * 2.2
            if depth_m <= max_d + 2.0 then
                local dx = entry.x - cam_x
                local dz = entry.z - cam_z
                local dist = math.sqrt(dx * dx + dz * dz)
                local speed = math.abs(entry.speed_kts or 0.0)
                -- Prefer nearby, fast, large hulls when more than MAX_WAKES are active.
                local score = (beam * 2.0 + speed * 1.4 + 40.0) / (1.0 + dist * 0.0015)
                list[#list + 1] = {
                    id = id,
                    entry = entry,
                    wake = wake,
                    depth_m = depth_m,
                    score = score,
                }
            end
        end
    end
    table.sort(list, function(a, b) return a.score > b.score end)
    return list
end

function M.step(state, dt, elapsed, cam_x, cam_z)
    cam_x = cam_x or 0.0
    cam_z = cam_z or 0.0
    dt = math.max(dt or 0.0, 0.0)

    local live = {}
    local emitters = collect_emitters(cam_x, cam_z)
    local count = math.min(#emitters, M.MAX_WAKES)

    for i = 1, M.MAX_WAKES do
        clear_slot(state.wakes[i])
    end

    for i = 1, count do
        local item = emitters[i]
        local entry = item.entry
        local wake = item.wake
        local id = item.id
        live[id] = true

        local track = state.tracks[id]
        if not track then
            track = { fx = 0.0, fz = 1.0, last_stamp_x = entry.x, last_stamp_z = entry.z }
            state.tracks[id] = track
        end

        local fx, fz = heading_forward(entry.heading_deg, default_heading_mode(entry, wake))
        if track.prev_x then
            local dx = entry.x - track.prev_x
            local dz = entry.z - track.prev_z
            local moved = math.sqrt(dx * dx + dz * dz)
            if moved > 0.12 then
                fx, fz = dx / moved, dz / moved
            else
                fx, fz = track.fx, track.fz
            end
        end
        track.fx, track.fz = fx, fz
        track.prev_x, track.prev_z = entry.x, entry.z

        local beam = wake.beam_ft or 8.0
        local half_len = wake.half_len_ft or 40.0
        local speed = entry.speed_kts or 0.0
        if entry.role == "player" and _G.current_throttle ~= nil then
            speed = (_G.current_throttle or 0.0) * 20.0
        end
        local foam = wake.foam or 1.0
        local persist = (wake.persist_sec or 12.0) / 12.0
        local turn = math.abs(entry.turn_rate_dps or 0.0) / 8.0
        local screws = wake.screws or 1.0

        local slot = state.wakes[i]
        slot.pose.x = entry.x
        slot.pose.y = entry.z
        slot.pose.z = fx
        slot.pose.w = fz
        slot.params.x = item.depth_m
        slot.params.y = speed
        slot.params.z = beam
        slot.params.w = half_len
        slot.extra.x = foam
        slot.extra.y = persist
        slot.extra.z = clamp(turn, 0.0, 1.5)
        slot.extra.w = screws

        -- Drop world-locked foam at the stern so the trail stays in the water
        -- after the hull moves on, including through turns.
        local abs_spd = math.abs(speed)
        local near_surface = item.depth_m < (2.4 + beam * 0.18)
        if near_surface and abs_spd > 1.1 and not _G.paused then
            local stern_x = entry.x - fx * half_len * 0.82
            local stern_z = entry.z - fz * half_len * 0.82
            local sdx = stern_x - (track.last_stamp_x or stern_x)
            local sdz = stern_z - (track.last_stamp_z or stern_z)
            local energy = foam * clamp(0.28 + abs_spd / 16.0, 0.28, 1.55) * clamp(beam / 10.5, 0.35, 2.4)
            -- Keep stamps overlapping so the lingering trail reads as one slick,
            -- while the hull shader still draws the near-field wash.
            local spacing = math.max(12.0, (5.5 + energy * 7.5) * 0.95)
            if (sdx * sdx + sdz * sdz) >= spacing * spacing then
                emit_stamp(state, stern_x, stern_z, elapsed, energy)
                track.last_stamp_x = stern_x
                track.last_stamp_z = stern_z
            end
        end
    end

    for id, _ in pairs(state.tracks) do
        if not live[id] then
            state.tracks[id] = nil
        end
    end

    -- Expire stamps even when no emitter is currently selected.
    for i = 1, M.MAX_STAMPS do
        local stamp = state.stamps[i]
        local age = elapsed - stamp.z
        if stamp.w > 0.02 and (age < 0.0 or age > 36.0) then
            stamp.w = 0.0
            stamp.z = -99.0
        end
    end

    return state
end

function M.push(state, model_url)
    model_url = model_url or "#model"
    for i = 1, M.MAX_WAKES do
        local slot = state.wakes[i]
        local n = i - 1
        go.set(model_url, "wake" .. n, slot.pose)
        go.set(model_url, "wake" .. n .. "_p", slot.params)
        go.set(model_url, "wake" .. n .. "_q", slot.extra)
    end
    for i = 1, M.MAX_STAMPS do
        go.set(model_url, "wake_s" .. (i - 1), state.stamps[i])
    end
end

return M
