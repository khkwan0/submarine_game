-- Universal Target Motion Analysis (TMA), passive acoustics & 3-stage contact tracker
-- Used identically by player sensors (via game_controller) and AI submarines (symmetric rules).
local M = {}

local SENSOR_BASE_UNCERTAINTY_FT = {
    active   = 200.0,   -- crisp range + bearing, exposes pinger
    passive  = 1100.0,  -- bearing-only solution improves via TMA legs & transients
    sonobuoy = 500.0,
    mad      = 250.0,
    visual   = 150.0,
}

local TRANSIENT_NOISE_SPIKE = {
    WINCH   = 0.06,
    CLANK   = 0.45,
    BALLAST = 0.55,
    FLOW    = 0.55,
    KNUCKLE = 0.65,
    LAUNCH  = 0.85,
    PING    = 1.20,
}

-- Constant decibel cost of acoustic mistakes (scaled by each vessel's sonar_array_mult)
local MISTAKE_FIRST_DB = 8.0
local MISTAKE_SUBSEQUENT_DB = 2.0

local DEFAULT_SONAR = {
    sonar_array_mult = 1.0,
    active_base_gain = 0.20,
    active_quality_gain = 0.55,
    passive_base_gain = 0.08,
    passive_quality_gain = 0.12,
    first_mistake_min = 0.06,
    first_mistake_max = 0.10,
    subsequent_mistake_gain = 0.02,
    max_confidence = 0.95,
    cue_cooldown_sec = 1.5,
    proximity_range_ft = 3000.0,           -- 1,000 yd threshold
    proximity_start_bonus = 0.15,          -- +15% initial bonus at threshold
    proximity_bonus_per_ft = 0.01 / 30.0,  -- +1% per 30 ft (10 yd) closer
    proximity_min_floor = 0.55,
    waterfall_min_snr = 0.18,
    focus_min_snr = 0.30,
    focus_beam_gain = 1.55,
    focus_passive_cap = 0.24,
    focus_rate_per_sec = 0.012,
    bubble_threshold = 0.20,
    solution_threshold = 0.65,
    class_reveal_threshold = 0.65,
    leg_turn_deg = 25.0,
    leg_hold_sec = 4.0,
    leg_gain = 0.24,
    baffle_half_angle_deg = 25.0,
}

local function angle_diff_deg(a, b)
    return ((a - b + 540.0) % 360.0) - 180.0
end

function M.angle_diff_deg(a, b)
    return angle_diff_deg(a, b)
end

-- Ownship self-noise: quiet below 12 kts, degrades above 12 kts and on cavitation/own transients
function M.self_noise(speed_kts, cavitation, own_transient)
    local spd = math.abs(speed_kts or 0.0)
    local cav = math.max(0.0, cavitation or 0.0)
    local trans_pen = (own_transient ~= nil) and 0.25 or 0.0
    return 0.10 + math.max(0.0, spd - 12.0) * 0.042 + cav * 0.65 + trans_pen
end

-- Target radiated acoustic level (baseline machinery + speed + cavitation + discrete transient spike)
function M.target_noise(speed_kts, cavitation, transient, kind)
    if kind == "TORP" then
        return 1.65
    elseif kind == "DECOY" then
        return 1.35
    end
    local spd = math.abs(speed_kts or 0.0)
    local cav = math.max(0.0, cavitation or 0.0)
    local spike = (transient and TRANSIENT_NOISE_SPIKE[transient]) or 0.0
    return 0.18 + (spd / 25.0) * 0.44 + cav * 1.15 + spike
end

-- Rear baffle blind cone attenuation (astern +/- baffle_half_deg -> floor_mult sensitivity)
function M.baffle_factor(observer_hdg_deg, true_bearing_deg, baffle_half_deg, floor_mult)
    local half = baffle_half_deg or DEFAULT_SONAR.baffle_half_angle_deg
    local floor = floor_mult or 0.15
    local rel = angle_diff_deg(true_bearing_deg or 0.0, observer_hdg_deg or 0.0)
    local aft_angle = 180.0 - math.abs(rel)
    if aft_angle <= half then
        return floor, true, rel
    elseif aft_angle < half + 10.0 then
        local k = (aft_angle - half) / 10.0
        return floor + (1.0 - floor) * k, false, rel
    end
    return 1.0, false, rel
end

-- Live towed sonar array effectiveness [0..1] based on deployment state, turn rate, and flow noise
function M.towed_array_effectiveness(observer, towed_specs)
    if not towed_specs or not towed_specs.enabled then
        return 0.0
    end
    if not observer or observer.towed_array_state ~= "deployed" then
        return 0.0
    end
    local tr = math.abs(observer.turn_rate_dps or 0.0)
    local turn_lim = towed_specs.turn_degrade_dps or 1.5
    local turn_k = (tr <= turn_lim) and 1.0 or math.max(0.15, 1.0 - (tr - turn_lim) / 4.0)
    local spd = math.abs(observer.speed_kts or 0.0)
    local max_spd = towed_specs.max_ops_speed_kts or 16.0
    local spd_k = (spd <= max_spd) and 1.0 or math.max(0.10, 1.0 - (spd - max_spd) / 6.0)
    return math.max(0.0, math.min(1.0, turn_k * spd_k))
end

-- Effective rear baffle half-angle (degrees) after accounting for deployed towed array
function M.effective_baffle_half_angle(observer, sonar_specs, towed_specs)
    local s = sonar_specs or DEFAULT_SONAR
    local hull_baf = s.baffle_half_angle_deg or DEFAULT_SONAR.baffle_half_angle_deg
    local eff = M.towed_array_effectiveness(observer, towed_specs)
    if eff > 0.0 and towed_specs then
        local towed_baf = towed_specs.baffle_half_angle_deg or 6.0
        return hull_baf + (towed_baf - hull_baf) * eff, eff
    end
    return hull_baf, 0.0
end

-- Compute passive SNR factoring range, thermocline layer, rear baffles, self-noise, and narrowband focus beam
function M.passive_snr(range_ft, target_noise, self_noise, target_depth_ft, observer_depth_ft, layer_depth_ft, baffle_mult, focus_mult)
    local r = math.max(100.0, range_ft or 10000.0)
    local layer = layer_depth_ft or 300.0
    local td = math.abs(target_depth_ft or 400.0)
    local od = math.abs(observer_depth_ft or 400.0)
    local crosses_layer = (td < layer and od > layer) or (td > layer and od < layer)
    local layer_mult = crosses_layer and 0.42 or 1.0
    local range_atten = 6000.0 / (r + 1200.0)
    local b_mult = baffle_mult or 1.0
    local f_mult = focus_mult or 1.0
    local denom = math.max(0.10, (self_noise or 0.10) * 1.8 + 0.12)
    local snr = ((target_noise or 0.30) * layer_mult * b_mult * f_mult * range_atten) / denom
    return math.max(0.0, snr), crosses_layer
end

function M.new_contact(id, label)
    return {
        id = id,
        label = label or id,
        active = false,
        stage = "waterfall",      -- "waterfall" (<20%) | "bubble" (20-64%) | "solution" (65%+)
        datum_x = 0.0,
        datum_y = 0.0,
        datum_z = 0.0,
        est_heading_rad = 0.0,
        est_speed_fps = 0.0,
        uncertainty_ft = 99999.0,
        confidence = 0.0,         -- [0..1] smoothly eased live probability
        target_confidence = 0.0,  -- [0..1] target probability after cues/legs
        min_floor = 0.0,
        color_kind = "passive",   -- "active" (red) stays red while active track persists
        last_sensor = "none",
        time_since_fix = 9999.0,
        growth_fps = 210.0,       -- bubble expansion / decay rate while coasting (~3.5%/sec)
        max_uncertainty_ft = 6000.0,
        min_confidence = 0.01,
        -- Live acoustic / waterfall telemetry
        bearing_deg = 0.0,
        rel_bearing_deg = 0.0,
        range_ft = 99999.0,
        snr = 0.0,
        across_layer = false,
        in_baffles = false,
        focused = false,
        holding_track = false,
        last_transient = nil,
        transient_flash = 0.0,
        active_mistake_kind = nil,
        mistake_clear_t = 0.0,
        -- TMA course-change leg triangulation state
        leg_ref_hdg = nil,
        leg_turn_deg = 0.0,
        leg_hold_t = 0.0,
        leg_count = 0,
        leg_notice_ttl = 0.0,
        last_leg_gain = 0.0,
    }
end

-- Classify contact into Stage 1 (waterfall), Stage 2 (bubble), or Stage 3 (solution)
function M.get_stage(c, sonar_specs)
    local s = sonar_specs or DEFAULT_SONAR
    local bubble_t = s.bubble_threshold or DEFAULT_SONAR.bubble_threshold
    local sol_t = s.solution_threshold or DEFAULT_SONAR.solution_threshold
    local conf = math.max(c.confidence or 0.0, c.target_confidence or 0.0)
    if c.color_kind == "active" then
        return (conf >= sol_t) and "solution" or "bubble"
    end
    if conf >= sol_t then
        return "solution"
    elseif conf >= bubble_t then
        return "bubble"
    end
    return "waterfall"
end

-- Compute linear proximity probability bonus when within sonar proximity threshold:
-- At range_ft == proximity_range_ft: returns proximity_start_bonus (default 25% at 1,000 yd / 3,000 ft).
-- For every 40 yd (120 ft) closer: adds +1% (proximity_bonus_per_ft = 0.01 / 120.0).
-- Beyond proximity_range_ft: returns 0.0.
function M.proximity_bonus(range_ft, sonar_specs)
    if _G.level_rules and _G.level_rules.enable_proximity_bonus == false then
        return 0.0
    end
    local s = sonar_specs or DEFAULT_SONAR
    local thresh = s.proximity_range_ft or DEFAULT_SONAR.proximity_range_ft
    if not range_ft or range_ft > thresh then
        return 0.0
    end
    local start_bonus = s.proximity_start_bonus or DEFAULT_SONAR.proximity_start_bonus
    local per_ft = s.proximity_bonus_per_ft or DEFAULT_SONAR.proximity_bonus_per_ft
    local max_conf = s.max_confidence or DEFAULT_SONAR.max_confidence
    local bonus = start_bonus + math.max(0.0, thresh - range_ft) * per_ft
    return math.min(max_conf, bonus)
end

-- Compute guaranteed minimum probability floor based on range and installed sonar quality
function M.proximity_floor(range_ft, sonar_specs)
    return M.proximity_bonus(range_ft, sonar_specs)
end

-- Update contact with a fresh discrete sensor cue (active ping, passive transient, etc.)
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

    local cooldown = s.cue_cooldown_sec or DEFAULT_SONAR.cue_cooldown_sec
    local is_fresh = (prev_conf <= 0.0 and (c.target_confidence or 0.0) <= 0.0)
        or (c.time_since_fix >= cooldown)
        or (sensor_kind ~= c.last_sensor)
    if is_fresh then
        local cue_conf
        if sensor_kind == "active" then
            cue_conf = (s.active_quality_gain or DEFAULT_SONAR.active_quality_gain) * q
                     + (s.active_base_gain or DEFAULT_SONAR.active_base_gain)
            c.color_kind = "active"
        elseif sensor_kind == "passive" then
            -- Constant dB mistake cost scaled by the observing vessel's sonar array multiplier
            local mult = s.sonar_array_mult or DEFAULT_SONAR.sonar_array_mult or 1.0
            if prev_conf <= 0.0 and (c.target_confidence or 0.0) <= 0.0 then
                cue_conf = (MISTAKE_FIRST_DB * mult) / 100.0
            else
                cue_conf = (MISTAKE_SUBSEQUENT_DB * mult) / 100.0
            end
        else
            cue_conf = math.max(0.10, math.min(0.60, (1.0 - (new_u / c.max_uncertainty_ft)) * 0.65))
        end
        local base_t = math.max(prev_conf, c.target_confidence or 0.0)
        local limit = max_conf
        if sensor_kind == "passive" and c.last_transient ~= "TORP" then
            if prev_conf <= 0.0 and (c.target_confidence or 0.0) <= 0.0 then
                -- First passive mistake lands in Stage 1 (waterfall only, no bubble)
                limit = (s.bubble_threshold or DEFAULT_SONAR.bubble_threshold) - 0.04
            else
                -- Repeated distinct mistakes can develop into a Stage 2 bubble (capped by TMA parallax progress)
                local single_leg_cap = s.focus_passive_cap or DEFAULT_SONAR.focus_passive_cap
                local leg_step = s.leg_gain or DEFAULT_SONAR.leg_gain
                limit = math.min(max_conf, single_leg_cap + (c.leg_count or 0) * leg_step)
            end
        end
        c.target_confidence = math.max(base_t, math.min(limit, base_t + cue_conf))
        c.time_since_fix = 0.0
    end
    c.uncertainty_ft = (1.0 - (c.confidence or 0.0)) * c.max_uncertainty_ft
    c.last_sensor = sensor_kind or "passive"
    c.stage = M.get_stage(c, s)
end

-- Evaluate passive acoustic telemetry (SNR, thermocline crossing, baffles, bearings, range)
function M.passive_acoustic_state(observer, target, sonar_specs, layer_depth_ft, focus_mult, towed_specs)
    local s = sonar_specs or DEFAULT_SONAR
    local dx = (target.x or 0.0) - (observer.x or 0.0)
    local dy = (target.y or -400.0) - (observer.y or -400.0)
    local dz = (target.z or 0.0) - (observer.z or 0.0)
    local dist_ft = math.sqrt(dx * dx + dy * dy + dz * dz)
    local true_brg = (-math.deg(math.atan2(dx, dz))) % 360.0

    local eff_baf, towed_eff = M.effective_baffle_half_angle(observer, s, towed_specs)
    local baf_floor = 0.15
    local towed_gain = 1.0
    if towed_eff > 0.0 and towed_specs then
        baf_floor = 0.15 + ((towed_specs.baffle_attenuation or 0.45) - 0.15) * towed_eff
        towed_gain = 1.0 + ((towed_specs.passive_snr_gain or 1.20) - 1.0) * towed_eff
    end

    local baffle_mult, in_baffles, rel_brg = M.baffle_factor(observer.heading_deg or 0.0, true_brg, eff_baf, baf_floor)
    local own_n = M.self_noise(observer.speed_kts, observer.cavitation, observer.transient)
    local tgt_n = M.target_noise(target.speed_kts, target.cavitation, target.transient, target.kind)
    local obs_depth = math.abs(observer.y or -400.0)
    local tgt_depth = math.abs(target.y or -400.0)
    local snr, across_layer = M.passive_snr(dist_ft, tgt_n, own_n, tgt_depth, obs_depth, layer_depth_ft, baffle_mult, (focus_mult or 1.0) * towed_gain)
    return snr, across_layer, in_baffles, true_brg, rel_brg, dist_ft
end

-- Evaluate passive acoustics, focus beam integration, and TMA course-change leg triangulation
-- observer: { x, y, z, heading_deg, speed_kts, cavitation, transient, turn_rate_dps, towed_array_state }
-- target:   { id, x, y, z, heading_deg, speed_kts, cavitation, transient, kind }
function M.step_passive_contact(c, observer, target, sonar_specs, layer_depth_ft, is_focused, dt, towed_specs)
    local s = sonar_specs or DEFAULT_SONAR
    local focus_mult = is_focused and (s.focus_beam_gain or DEFAULT_SONAR.focus_beam_gain) or 1.0
    local snr, across_layer, in_baffles, true_brg, rel_brg, dist_ft =
        M.passive_acoustic_state(observer, target, s, layer_depth_ft, focus_mult, towed_specs)

    c.snr = snr
    c.across_layer = across_layer
    c.in_baffles = in_baffles
    c.focused = (is_focused == true)
    c.holding_track = false
    c.transient_flash = math.max(0.0, (c.transient_flash or 0.0) - dt * 1.8)
    c.leg_notice_ttl = math.max(0.0, (c.leg_notice_ttl or 0.0) - dt)

    local wf_min = s.waterfall_min_snr or DEFAULT_SONAR.waterfall_min_snr
    local focus_min = s.focus_min_snr or DEFAULT_SONAR.focus_min_snr
    local max_conf = s.max_confidence or DEFAULT_SONAR.max_confidence
    local tgt_spd_fps = math.abs(target.speed_kts or 0.0) * 1.68781
    local tgt_hdg_rad = math.rad((target.heading_deg or 0.0) % 360.0)

    local prox_floor = (not in_baffles) and M.proximity_floor(dist_ft, s) or 0.0
    local mistake_kind = target.transient
        or ((target.kind == "TORP") and "TORP" or nil)
        or (((target.cavitation or 0.0) > 0.05) and "CAV" or nil)

    if mistake_kind and snr >= wf_min and not in_baffles then
        c.bearing_deg = true_brg
        c.rel_bearing_deg = rel_brg
        c.range_ft = dist_ft
        c.mistake_clear_t = 0.0
        local is_new_event = (not c.active) or (mistake_kind ~= c.active_mistake_kind) or (target.kind == "TORP")
        c.last_transient = mistake_kind
        if mistake_kind == "WINCH" then
            -- Towed array winch noise ramps track probability slowly from 0% to 5% max
            local winch_cap = 0.05
            local winch_rate = winch_cap / 18.0
            c.active = true
            c.datum_x = target.x
            c.datum_y = target.y or -400.0
            c.datum_z = target.z
            c.est_heading_rad = tgt_hdg_rad
            c.est_speed_fps = tgt_spd_fps
            c.last_sensor = "passive"
            c.active_mistake_kind = mistake_kind
            c.transient_flash = math.max(c.transient_flash or 0.0, 0.85)
            local cur_t = math.max(c.confidence or 0.0, c.target_confidence or 0.0)
            if cur_t < winch_cap then
                c.target_confidence = math.min(winch_cap, cur_t + winch_rate * dt)
            end
            c.time_since_fix = 0.0
            c.uncertainty_ft = (1.0 - (c.confidence or 0.0)) * c.max_uncertainty_ft
            c.stage = M.get_stage(c, s)
        elseif is_new_event then
            local q = math.max(0.25, math.min(1.0, snr * 0.65))
            M.update_fix(c, target.x, target.y or -400.0, target.z, tgt_hdg_rad, tgt_spd_fps, "passive", q, s, dt)
            c.active_mistake_kind = mistake_kind
            c.transient_flash = 1.0
        else
            -- Same ongoing mistake (e.g. multi-second CLANK/KNUCKLE/CAV): hold track & keep waterfall bright without stacking duplicate fixes
            c.datum_x = target.x
            c.datum_y = target.y or -400.0
            c.datum_z = target.z
            c.est_heading_rad = tgt_hdg_rad
            c.est_speed_fps = tgt_spd_fps
            c.transient_flash = math.max(c.transient_flash or 0.0, 0.85)
        end
        c.holding_track = true
    else
        if c.active_mistake_kind == "WINCH" then
            c.active_mistake_kind = nil
            c.mistake_clear_t = 0.0
            c.transient_flash = 0.0
            if c.last_transient == "WINCH" and not is_focused and (c.target_confidence or 0.0) <= 0.05 and (c.min_floor or 0.0) <= 0.0 then
                c.target_confidence = 0.0
                c.confidence = 0.0
                c.active = false
            end
        elseif c.active_mistake_kind then
            c.mistake_clear_t = (c.mistake_clear_t or 0.0) + dt
            if c.mistake_clear_t >= 1.5 then
                c.active_mistake_kind = nil
                c.mistake_clear_t = 0.0
            end
        end
        if prox_floor > 0.0 and c.active and snr >= wf_min and not in_baffles then
            c.holding_track = true
        end
    end

    -- Active development: focused narrowband beam + TMA course-change leg triangulation
    if c.active and is_focused and snr >= focus_min and not in_baffles then
        c.bearing_deg = true_brg
        c.rel_bearing_deg = rel_brg
        c.range_ft = dist_ft
        c.holding_track = true
        c.datum_x = target.x
        c.datum_y = target.y or -400.0
        c.datum_z = target.z
        c.est_heading_rad = tgt_hdg_rad
        c.est_speed_fps = tgt_spd_fps

        -- 1. Narrowband beam listening gently improves bearing line up to focus_passive_cap (forces TMA leg / transients for full solution)
        local cap = s.focus_passive_cap or DEFAULT_SONAR.focus_passive_cap
        local cur_t = math.max(c.confidence or 0.0, c.target_confidence or 0.0)
        if cur_t < cap then
            local rate = (s.focus_rate_per_sec or DEFAULT_SONAR.focus_rate_per_sec) * math.min(1.6, snr)
            c.target_confidence = math.min(cap, cur_t + rate * dt)
        end

        -- 2. TMA Course-Change Leg (Parallax Triangulation): turn >= leg_turn_deg and hold steady for leg_hold_sec
        local obs_hdg = (observer.heading_deg or 0.0) % 360.0
        if c.leg_ref_hdg == nil then
            c.leg_ref_hdg = obs_hdg
            c.leg_hold_t = 0.0
        end
        local turned = math.abs(angle_diff_deg(obs_hdg, c.leg_ref_hdg))
        c.leg_turn_deg = turned
        local need_turn = s.leg_turn_deg or DEFAULT_SONAR.leg_turn_deg
        local need_hold = s.leg_hold_sec or DEFAULT_SONAR.leg_hold_sec
        local turn_rate = math.abs(observer.turn_rate_dps or 0.0)
        if turned >= need_turn then
            if turn_rate <= 2.8 then
                c.leg_hold_t = (c.leg_hold_t or 0.0) + dt
                if c.leg_hold_t >= need_hold then
                    local base_gain = s.leg_gain or DEFAULT_SONAR.leg_gain
                    local snr_scale = math.max(0.75, math.min(1.25, snr))
                    local gain = base_gain * snr_scale
                    local prev_t = math.max(c.confidence or 0.0, c.target_confidence or 0.0)
                    c.target_confidence = math.min(max_conf, prev_t + gain)
                    c.leg_ref_hdg = obs_hdg
                    c.leg_turn_deg = 0.0
                    c.leg_hold_t = 0.0
                    c.leg_count = (c.leg_count or 0) + 1
                    c.last_leg_gain = gain
                    c.leg_notice_ttl = 3.5
                end
            end
        else
            c.leg_hold_t = math.max(0.0, (c.leg_hold_t or 0.0) - dt * 0.5)
        end
    elseif not is_focused then
        c.leg_hold_t = 0.0
    end

    -- Apply linear proximity probability bonus when within proximity_range_ft and outside rear baffles
    if c.active and not in_baffles then
        c.min_floor = M.proximity_bonus(dist_ft, s)
    else
        c.min_floor = 0.0
    end

    c.stage = M.get_stage(c, s)
    return snr, across_layer, in_baffles
end

-- Coast contact forward on its motion model while easing/decaying probability
function M.step(c, dt, sonar_specs)
    if not c or not c.active then return end
    c.time_since_fix = c.time_since_fix + dt
    local dist = c.est_speed_fps * dt
    c.datum_x = c.datum_x + math.sin(c.est_heading_rad) * dist
    c.datum_z = c.datum_z + math.cos(c.est_heading_rad) * dist

    local floor = c.min_floor or 0.0
    local decay = ((c.growth_fps + math.abs(c.est_speed_fps) * 0.30) / c.max_uncertainty_ft) * dt
    local target = c.target_confidence or c.confidence or 0.0
    if (c.confidence or 0.0) < target - 0.002 then
        -- Smoothly animate climbing up to the new target probability
        local t = math.min(1.0, 2.2 * dt)
        c.confidence = (c.confidence or 0.0) + (target - (c.confidence or 0.0)) * t
    elseif not c.holding_track then
        target = math.max(floor, target - decay)
        c.target_confidence = target
        c.confidence = target
    else
        c.confidence = target
    end
    c.confidence = math.max(floor, c.confidence)
    c.uncertainty_ft = (1.0 - c.confidence) * c.max_uncertainty_ft
    c.stage = M.get_stage(c, sonar_specs)
    if floor <= 0.0 and c.confidence < (c.min_confidence or 0.01) and target < (c.min_confidence or 0.01) then
        c.active = false
    end
end

-- Step all contacts in a table and remove any that have decayed below the threshold
function M.step_all(contacts, dt, sonar_specs)
    if not contacts then return end
    for id, c in pairs(contacts) do
        M.step(c, dt, sonar_specs)
        if not c.active then
            contacts[id] = nil
        end
    end
end

return M
