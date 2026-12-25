-- Universal Target Motion Analysis (TMA) & probability-bubble contact tracker
local M = {}

local SENSOR_BASE_UNCERTAINTY_FT = {
    active   = 200.0,   -- crisp range + bearing, exposes pinger
    passive  = 1100.0,  -- bearing-only solution improves over time
    sonobuoy = 500.0,
    mad      = 250.0,   -- very tight spatial cue from aircraft MAD
    visual   = 150.0,   -- periscope / wake / mast sighting
}

function M.new_contact(id, label)
    return {
        id = id,
        label = label or id,
        active = false,
        datum_x = 0.0,
        datum_y = 0.0,
        datum_z = 0.0,
        est_heading_rad = 0.0,
        est_speed_fps = 0.0,
        uncertainty_ft = 99999.0,
        confidence = 0.0,         -- [0..1] smoothly eased display/live probability
        target_confidence = 0.0,  -- [0..1] target probability after additive cues
        color_kind = "passive",   -- "active" (red) stays red while active track persists
        last_sensor = "none",
        time_since_fix = 9999.0,
        growth_fps = 120.0,       -- bubble expansion rate while coasting (~2%/sec)
        max_uncertainty_ft = 6000.0,
        min_confidence = 0.01,
    }
end

local DEFAULT_SONAR = {
    active_base_gain = 0.20,
    active_quality_gain = 0.55,
    passive_base_gain = 0.12,
    passive_quality_gain = 0.22,
    max_confidence = 0.95,
    cue_cooldown_sec = 1.5,
    proximity_range_ft = 4500.0,
    proximity_min_floor = 0.55,
}

-- Compute guaranteed minimum probability floor based on range and installed sonar quality
function M.proximity_floor(range_ft, sonar_specs)
    local s = sonar_specs or DEFAULT_SONAR
    local max_r = s.proximity_range_ft or DEFAULT_SONAR.proximity_range_ft
    local max_f = s.proximity_min_floor or DEFAULT_SONAR.proximity_min_floor
    if not range_ft or range_ft >= max_r then
        return 0.0
    end
    local k = 1.0 - (math.max(0.0, range_ft) / math.max(1.0, max_r))
    return max_f * k
end

-- Update contact with a fresh sensor cue (shrinks probability bubble & resets coast timer)
function M.update_fix(c, x, y, z, heading_rad, speed_fps, sensor_kind, quality, sonar_specs, dt)
    local s = sonar_specs or DEFAULT_SONAR
    local q = math.max(0.25, math.min(1.0, quality or 0.5))
    local base_u = SENSOR_BASE_UNCERTAINTY_FT[sensor_kind] or 800.0
    local new_u = math.min(c.max_uncertainty_ft * 0.65, base_u / q)
    local max_conf = s.max_confidence or DEFAULT_SONAR.max_confidence
    local prev_conf = c.active and (c.confidence or 0.0) or 0.0

    c.active = true
    c.datum_x = x
    c.datum_y = y
    c.datum_z = z
    if heading_rad ~= nil then c.est_heading_rad = heading_rad end
    if speed_fps ~= nil then c.est_speed_fps = speed_fps end

    if sensor_kind == "passive" and dt and dt > 0.0 then
        -- Continuous passive noise: gradual smooth ramp instead of stepped jumps
        local base_g = s.passive_base_gain or DEFAULT_SONAR.passive_base_gain
        local qual_g = s.passive_quality_gain or DEFAULT_SONAR.passive_quality_gain
        local rate = (base_g + qual_g * q) * 0.65 -- per-second climb while audible
        if prev_conf < 0.05 and (c.target_confidence or 0.0) < 0.05 then
            c.target_confidence = math.max(0.05, math.min(max_conf, base_g + qual_g * q))
        else
            c.target_confidence = math.max(0.05, math.min(max_conf, (c.target_confidence or prev_conf) + rate * dt))
        end
        c.time_since_fix = 0.0
    else
        -- Discrete sensor cue (active ping, etc.): additive boost eased smoothly upward
        local cooldown = s.cue_cooldown_sec or DEFAULT_SONAR.cue_cooldown_sec
        local is_fresh = (prev_conf <= 0.0 and (c.target_confidence or 0.0) <= 0.0) or (c.time_since_fix >= cooldown) or (sensor_kind ~= c.last_sensor)
        if is_fresh then
            local cue_conf
            if sensor_kind == "active" then
                cue_conf = (s.active_quality_gain or DEFAULT_SONAR.active_quality_gain) * q + (s.active_base_gain or DEFAULT_SONAR.active_base_gain)
                c.color_kind = "active"
            else
                cue_conf = math.max(0.10, math.min(0.60, (1.0 - (new_u / c.max_uncertainty_ft)) * 0.65))
            end
            local base_t = math.max(prev_conf, c.target_confidence or 0.0)
            c.target_confidence = math.max(0.05, math.min(max_conf, base_t + cue_conf))
            c.time_since_fix = 0.0
        end
    end
    c.uncertainty_ft = (1.0 - (c.confidence or 0.0)) * c.max_uncertainty_ft
    c.last_sensor = sensor_kind or "passive"
end

-- Coast contact forward on its motion model while easing/decaying probability
function M.step(c, dt)
    if not c or not c.active then return end
    c.time_since_fix = c.time_since_fix + dt
    local dist = c.est_speed_fps * dt
    c.datum_x = c.datum_x + math.sin(c.est_heading_rad) * dist
    c.datum_z = c.datum_z + math.cos(c.est_heading_rad) * dist

    local floor = c.min_floor or 0.0
    local decay = ((c.growth_fps + math.abs(c.est_speed_fps) * 0.35) / c.max_uncertainty_ft) * dt
    local target = c.target_confidence or c.confidence or 0.0
    if (c.confidence or 0.0) < target - 0.002 then
        -- Smoothly animate climbing up to the new target probability
        local t = math.min(1.0, 2.2 * dt)
        c.confidence = (c.confidence or 0.0) + (target - (c.confidence or 0.0)) * t
    else
        target = math.max(floor, target - decay)
        c.target_confidence = target
        c.confidence = target
    end
    c.confidence = math.max(floor, c.confidence)
    c.uncertainty_ft = (1.0 - c.confidence) * c.max_uncertainty_ft
    if floor <= 0.0 and c.confidence < (c.min_confidence or 0.01) and target < (c.min_confidence or 0.01) then
        c.active = false
    end
end

-- Step all contacts in a table and remove any that have decayed below the threshold
function M.step_all(contacts, dt)
    if not contacts then return end
    for id, c in pairs(contacts) do
        M.step(c, dt)
        if not c.active then
            contacts[id] = nil
        end
    end
end

-- Compute simplified passive SNR (0..1) factoring range, cavitation, self-noise, and thermocline layer
function M.passive_snr(range_ft, target_noise, self_noise, target_depth_ft, observer_depth_ft, layer_depth_ft)
    local r = math.max(100.0, range_ft)
    local layer = layer_depth_ft or 300.0
    local crosses_layer = (target_depth_ft < layer and observer_depth_ft > layer)
                       or (target_depth_ft > layer and observer_depth_ft < layer)
    local layer_penalty = crosses_layer and 0.42 or 1.0
    local signal = (target_noise or 0.3) * layer_penalty * (6000.0 / (r + 1200.0))
    local noise_floor = 0.08 + (self_noise or 0.1) * 0.65
    return math.max(0.0, math.min(1.0, (signal - noise_floor) / 0.85))
end

return M
