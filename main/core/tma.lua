-- Universal Target Motion Analysis (TMA), passive acoustics & 3-stage contact tracker
-- Used identically by player sensors (via game_controller) and AI submarines (symmetric rules).
local M = {}

local SENSOR_BASE_UNCERTAINTY_FT = {
    active    = 200.0,   -- two-way active echo: crisp range + bearing + depth, exposes pinger
    intercept = 1600.0,  -- one-way received ping: exact bearing, rough range estimate only
    passive   = 1100.0,  -- bearing-only solution improves via TMA legs & transients
    sonobuoy  = 500.0,
    mad       = 250.0,
    visual    = 150.0,
}

local TRANSIENT_NOISE_SPIKE = {
    WINCH   = 0.06,
    TRIM    = 0.28,
    FLOW    = 0.35,
    CLANK   = 0.45,
    VENT    = 0.48,
    HATCH   = 0.50,
    BALLAST = 0.55,
    KNUCKLE = 0.65,
    LAUNCH  = 1.25,
    SNORKEL = 1.15,
    PING    = 1.20,
}

-- Default per-vessel 3-pillar acoustic profile (overridden by specs.acoustics)
local DEFAULT_ACOUSTICS = {
    propulsion = "nuclear",          -- "nuclear" | "diesel_electric"
    flow_onset_kts = 9.5,            -- hull flow noise rises above 8-12 kts
    flow_noise_gain = 0.055,         -- broadband flow noise per kt above onset
    reactor_pump_onset_kts = 7.5,    -- natural circulation below; main coolant pumps spin up above
    reactor_pump_level = 0.24,       -- distinct low-frequency hum when coolant pumps run
    snorkel_noise_level = 1.20,      -- diesel-electric snorkeling near surface
    degradation_level = 0.0,         -- 0..1 worn bearing / loose tile / shaft rattle
    narrowband_level = 0.15,         -- steady machinery tonals (generators, AC, aux)
    narrowband_freq_hz = 60.0,       -- characteristic tonal line frequency
}

-- Constant decibel cost of discrete acoustic cues (scaled by each vessel's sonar_array_mult)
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
    narrowband_min_snr = 0.28,
    focus_min_snr = 0.28,
    focus_beam_gain = 1.55,
    focus_passive_cap = 0.24,
    focus_rate_per_sec = 0.012,
    bubble_threshold = 0.20,
    solution_threshold = 0.65,
    class_reveal_threshold = 0.65,
    leg_turn_deg = 25.0,
    leg_hold_sec = 4.0,
    leg_max_turn_rate_dps = 0.8,
    leg_gain = 0.24,
    doppler_hdg_deg = 20.0,
    doppler_spd_kts = 4.0,
    doppler_notice_sec = 3.5,
    blade_rate_min_snr = 0.75,
    blade_rate_min_kts = 5.0,
    blade_rate_hold_mult = 0.65,
    baffle_half_angle_deg = 25.0,
}

local function angle_diff_deg(a, b)
    return ((a - b + 540.0) % 360.0) - 180.0
end

function M.angle_diff_deg(a, b)
    return angle_diff_deg(a, b)
end

-- Ownship self-noise: quiet in natural circulation (<= 14 kts / Ahead 2/3), mild rise 14-17 kts, degrades steeply > 17 kts
function M.self_noise(speed_kts, cavitation, own_transient)
    local spd = math.abs(speed_kts or 0.0)
    local cav = math.max(0.0, cavitation or 0.0)
    local trans_pen = (own_transient ~= nil) and 0.22 or 0.0
    local flow_mild = math.max(0.0, spd - 14.0) * 0.015
    local flow_heavy = math.max(0.0, spd - 17.0) * 0.045
    return 0.09 + flow_mild + flow_heavy + cav * 0.65 + trans_pen
end

-- Compute 3-pillar acoustic breakdown for a target:
--   Pillar 1: Operational Necessity (transit flow noise, cavitation, reactor coolant pumps, snorkeling, maneuvers)
--   Pillar 2: Mechanical Degradation (worn bearing / hull damage) & Human/Machinery Transients
--   Pillar 3: Narrowband Tonals (steady pure frequencies from generators, AC, coolant pumps)
function M.target_acoustic_breakdown(target, target_acoustics)
    local a = target_acoustics or DEFAULT_ACOUSTICS
    local kind = target and target.kind or "SUB"
    if kind == "TORP" then
        return {
            broadband = 1.65, narrowband = 0.90,
            flow_noise = 0.0, flow_active = false,
            pumps_on = false, snorkeling = false,
            degradation = 0.0, freq_hz = 120.0,
        }
    elseif kind == "DECOY" then
        return {
            broadband = 1.35, narrowband = 0.75,
            flow_noise = 0.0, flow_active = false,
            pumps_on = false, snorkeling = false,
            degradation = 0.0, freq_hz = 60.0,
        }
    end
    local spd = math.abs((target and target.speed_kts) or 0.0)
    local cav = math.max(0.0, (target and target.cavitation) or 0.0)
    local trans = target and target.transient or nil
    local spike = (trans and TRANSIENT_NOISE_SPIKE[trans]) or 0.0

    -- Pillar 1: Operational Necessity
    local flow_onset = a.flow_onset_kts or DEFAULT_ACOUSTICS.flow_onset_kts
    local flow_gain = a.flow_noise_gain or DEFAULT_ACOUSTICS.flow_noise_gain
    local flow_noise = math.max(0.0, spd - flow_onset) * flow_gain
    -- Open VLS/VPM silo lids break streamlining and create speed-scaled cavity flow noise
    local open_silos = (target and target.open_silos) or 0
    if open_silos == 0 and target and (target.id == "player" or target.is_player) then
        if _G.fwd_tube_lid_open then open_silos = open_silos + 1 end
        if _G.big_tube_mid_lid_open then open_silos = open_silos + 1 end
        for i = 3, 6 do
            if _G["silo_" .. tostring(i) .. "_open"] then open_silos = open_silos + 1 end
        end
    end
    if open_silos > 0 and spd > 2.0 then
        flow_noise = flow_noise + open_silos * (spd - 2.0) * 0.045
    end
    local flow_active = (spd >= flow_onset + 1.5) or (open_silos > 0 and spd > 4.0)

    local prop = a.propulsion or DEFAULT_ACOUSTICS.propulsion
    local pump_onset = a.reactor_pump_onset_kts or DEFAULT_ACOUSTICS.reactor_pump_onset_kts
    local pumps_on = (prop == "nuclear") and (spd > pump_onset)
    local pump_lvl = pumps_on and (a.reactor_pump_level or DEFAULT_ACOUSTICS.reactor_pump_level) or 0.0

    local snorkeling = (target and target.snorkeling == true)
    local snorkel_lvl = snorkeling and (a.snorkel_noise_level or DEFAULT_ACOUSTICS.snorkel_noise_level) or 0.0

    -- Pillar 2: Mechanical Degradation (base wear + hull damage vibration)
    local base_deg = math.max(0.0, a.degradation_level or 0.0) + math.max(0.0, (target and target.degradation_level) or 0.0)
    local hull = (target and target.hull) or 100.0
    local hull_deg = (hull < 100.0) and math.min(1.0, (100.0 - math.max(0.0, hull)) / 100.0) or 0.0
    local degradation = math.min(1.0, base_deg + hull_deg)

    -- Pillar 3: Narrowband Tonals (steady machinery fingerprint)
    local base_nb = a.narrowband_level or DEFAULT_ACOUSTICS.narrowband_level
    local nb_total = base_nb + pump_lvl * 1.15 + degradation * 0.55 + (snorkeling and 0.65 or 0.0)

    -- Broadband total
    local bb_total = 0.10 + flow_noise + cav * 1.15 + pump_lvl * 0.50 + snorkel_lvl + degradation * 0.35 + spike

    return {
        broadband = bb_total,
        narrowband = nb_total,
        flow_noise = flow_noise,
        flow_active = flow_active,
        pumps_on = pumps_on,
        snorkeling = snorkeling,
        degradation = degradation,
        freq_hz = a.narrowband_freq_hz or DEFAULT_ACOUSTICS.narrowband_freq_hz,
    }
end

-- Target radiated acoustic level (broadband compatibility wrapper)
function M.target_noise(speed_kts, cavitation, transient, kind, target_acoustics)
    local bd = M.target_acoustic_breakdown({
        speed_kts = speed_kts,
        cavitation = cavitation,
        transient = transient,
        kind = kind,
    }, target_acoustics)
    return bd.broadband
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

-- Compute narrowband LOFARgram SNR (low-frequency steady tonals cut through broadband ocean static)
function M.narrowband_snr(range_ft, nb_noise, self_noise, target_depth_ft, observer_depth_ft, layer_depth_ft, baffle_mult, focus_mult)
    local r = math.max(100.0, range_ft or 10000.0)
    local layer = layer_depth_ft or 300.0
    local td = math.abs(target_depth_ft or 400.0)
    local od = math.abs(observer_depth_ft or 400.0)
    local crosses_layer = (td < layer and od > layer) or (td > layer and od < layer)
    local layer_mult = crosses_layer and 0.48 or 1.0
    local range_atten = 5400.0 / (r + 1400.0)
    local b_mult = baffle_mult or 1.0
    local f_mult = focus_mult or 1.0
    local denom = math.max(0.11, (self_noise or 0.10) * 1.75 + 0.11)
    local snr = ((nb_noise or 0.15) * layer_mult * b_mult * f_mult * range_atten) / denom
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
        -- Live acoustic / waterfall telemetry (bearing-only on initial passive contact)
        bearing_deg = 0.0,
        prev_bearing_deg = nil,
        bearing_rate_dps = 0.0,
        rel_bearing_deg = 0.0,
        range_ft = nil,
        range_err_ft = nil,
        range_known = false,
        range_estimated = false,
        intercept_range_ft = nil,
        intercept_range_err_ft = nil,
        course_known = false,
        speed_known = false,
        depth_known = false,
        active_range_known = false,
        active_course_known = false,
        active_speed_known = false,
        active_depth_known = false,
        blade_rate_kts = nil,
        snr = 0.0,
        nb_snr = 0.0,
        tonal_integration = 0.0,  -- [0..1] LOFARgram narrowband integration progress
        tonal_freq_hz = nil,
        detection_pillar = nil,   -- "operational" | "transient" | "degradation" | "narrowband" | "active"
        is_narrowband_line = false,
        across_layer = false,
        in_baffles = false,
        focused = false,
        holding_track = false,
        last_transient = nil,
        transient_flash = 0.0,
        active_mistake_kind = nil,
        mistake_clear_t = 0.0,
        -- 3-Leg TMA course-change triangulation & Doppler shift state
        leg_ref_hdg = nil,
        leg_turn_deg = 0.0,
        leg_hold_t = 0.0,
        eff_leg_hold_sec = 4.0,
        leg_count = 0,
        leg_notice_ttl = 0.0,
        last_leg_gain = 0.0,
        doppler_notice_ttl = 0.0,
        tgt_leg_hdg_deg = nil,
        tgt_leg_spd_kts = nil,
    }
end

-- Classify contact into Stage 1 (waterfall / bearing-only), Stage 2 (bubble), or Stage 3 (solution)
function M.get_stage(c, sonar_specs)
    local s = sonar_specs or DEFAULT_SONAR
    local bubble_t = s.bubble_threshold or DEFAULT_SONAR.bubble_threshold
    local sol_t = s.solution_threshold or DEFAULT_SONAR.solution_threshold
    local conf = math.max(c.confidence or 0.0, c.target_confidence or 0.0)
    if c.color_kind == "active" or c.signature_identified then
        return (conf >= sol_t) and "solution" or "bubble"
    end
    local legs = c.leg_count or 0
    local floor = c.min_floor or 0.0
    -- Passive contacts remain bearing-only (Stage 1 waterfall) until Leg 2 completes (or close proximity floor)
    if legs >= 3 or conf >= sol_t then
        return "solution"
    elseif legs >= 2 or (floor >= bubble_t and conf >= bubble_t) then
        return "bubble"
    end
    return "waterfall"
end

-- Estimate rough range and +/- error from a one-way intercepted active ping
-- (only bearing is certain; range is inferred from received pulse strength with real uncertainty).
function M.estimate_intercept_range(true_dist_ft, is_main_lobe, across_layer)
    local dist = math.max(300.0, true_dist_ft or 6000.0)
    local err_frac = (is_main_lobe == false) and 0.45 or 0.25
    if across_layer then
        err_frac = err_frac + 0.12
    end
    -- Attenuated signals (sidelobes or across thermocline) bias intensity-based range slightly farther
    local bias = ((is_main_lobe == false) and 0.12 or 0.0) + (across_layer and 0.10 or 0.0)
    local jitter = (math.random() * 2.0 - 1.0) * err_frac
    local est_ft = math.max(450.0, dist * (1.0 + bias + jitter))
    local err_ft = math.max(300.0, est_ft * err_frac)
    -- Round to nearest 100 yd (300 ft) / 50 yd (150 ft) like an intercept sonar range bracket
    est_ft = math.max(450.0, math.floor(est_ft / 300.0 + 0.5) * 300.0)
    err_ft = math.max(300.0, math.floor(err_ft / 150.0 + 0.5) * 150.0)
    return est_ft, err_ft
end

-- Refresh contact stage and strictly gate known kinematic fields:
-- One-way received pings (intercept) give exact bearing and an ESTIMATED range only (no heading, speed, or depth).
-- True range requires two-way active echo, Leg 2+ passive TMA, proximity bubble, or signature ID.
function M.refresh_known_fields(c, sonar_specs)
    if not c then return end
    local s = sonar_specs or DEFAULT_SONAR
    c.stage = M.get_stage(c, s)
    local legs = c.leg_count or 0
    local passive_sol = (c.color_kind ~= "active") and (c.stage == "solution")
    local passive_rng = (c.color_kind ~= "active") and (c.stage == "bubble" or c.stage == "solution")
    local sig_id = (c.signature_identified == true)
    c.range_known = (c.active_range_known == true) or (legs >= 2) or passive_rng or sig_id
    c.range_estimated = (not c.range_known) and (c.intercept_range_ft ~= nil)
    c.course_known = (legs >= 2) or passive_sol or (c.active_course_known == true) or sig_id
    c.speed_known = (c.blade_rate_kts ~= nil) or (legs >= 3) or passive_sol or (c.active_speed_known == true) or sig_id
    c.depth_known = (legs >= 3) or passive_sol or (c.active_depth_known == true) or sig_id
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
    if sensor_kind ~= "intercept" or not c.range_known then
        c.datum_x = x
        c.datum_y = y
        c.datum_z = z
    end
    if heading_rad ~= nil then c.est_heading_rad = heading_rad end
    if speed_fps ~= nil then c.est_speed_fps = speed_fps end

    local cooldown = s.cue_cooldown_sec or DEFAULT_SONAR.cue_cooldown_sec
    local is_fresh = (prev_conf <= 0.0 and (c.target_confidence or 0.0) <= 0.0)
        or (c.time_since_fix >= cooldown)
        or (sensor_kind ~= c.last_sensor)
    if is_fresh then
        local cue_conf
        local intercept_cap = nil
        if sensor_kind == "active" then
            cue_conf = (s.active_quality_gain or DEFAULT_SONAR.active_quality_gain) * q
                     + (s.active_base_gain or DEFAULT_SONAR.active_base_gain)
            c.color_kind = "active"
            c.active_range_known = true
        elseif sensor_kind == "intercept" then
            -- One-way received ping: exact bearing + rough range estimate (Stage 2 red bubble, capped below full solution)
            local bubble_t = s.bubble_threshold or DEFAULT_SONAR.bubble_threshold
            local sol_t = s.solution_threshold or DEFAULT_SONAR.solution_threshold
            cue_conf = 0.22 + 0.30 * q
            c.color_kind = "active"
            intercept_cap = math.max(bubble_t + 0.10, sol_t - 0.08)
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
        if intercept_cap then
            limit = math.min(max_conf, intercept_cap)
        elseif sensor_kind == "passive" and c.last_transient ~= "TORP" then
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
    M.refresh_known_fields(c, s)
    if c.range_estimated then
        c.range_ft = c.intercept_range_ft
        c.range_err_ft = c.intercept_range_err_ft
    end
end

-- Evaluate passive acoustic telemetry (broadband SNR, narrowband SNR, thermocline, baffles, bearings, range)
function M.passive_acoustic_state(observer, target, sonar_specs, layer_depth_ft, focus_mult, towed_specs, target_acoustics)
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
    local bd = M.target_acoustic_breakdown(target, target_acoustics)
    local obs_depth = math.abs(observer.y or -400.0)
    local tgt_depth = math.abs(target.y or -400.0)
    local gain = (focus_mult or 1.0) * towed_gain
    local snr, across_layer = M.passive_snr(dist_ft, bd.broadband, own_n, tgt_depth, obs_depth, layer_depth_ft, baffle_mult, gain)
    local nb_snr = M.narrowband_snr(dist_ft, bd.narrowband, own_n, tgt_depth, obs_depth, layer_depth_ft, baffle_mult, gain)
    return snr, across_layer, in_baffles, true_brg, rel_brg, dist_ft, nb_snr, bd
end

-- Evaluate 3-pillar passive acoustics, LOFARgram narrowband integration, focus beam, and 3-Leg TMA
-- observer: { x, y, z, heading_deg, speed_kts, cavitation, transient, turn_rate_dps, towed_array_state }
-- target:   { id, x, y, z, heading_deg, speed_kts, cavitation, transient, kind, hull, snorkeling, degradation_level }
function M.step_passive_contact(c, observer, target, sonar_specs, layer_depth_ft, is_focused, dt, towed_specs, target_acoustics)
    local s = sonar_specs or DEFAULT_SONAR
    local focus_mult = is_focused and (s.focus_beam_gain or DEFAULT_SONAR.focus_beam_gain) or 1.0
    local snr, across_layer, in_baffles, true_brg, rel_brg, dist_ft, nb_snr, bd =
        M.passive_acoustic_state(observer, target, s, layer_depth_ft, focus_mult, towed_specs, target_acoustics)

    local eff_snr = math.max(snr, nb_snr * 0.85)
    c.snr = eff_snr
    c.nb_snr = nb_snr
    c.tonal_freq_hz = bd and bd.freq_hz or nil
    c.across_layer = across_layer
    c.in_baffles = in_baffles
    c.focused = (is_focused == true)
    c.holding_track = false
    c.audible_unfocused = false
    c.unfocused_floor = 0.0
    c.is_narrowband_line = false
    c.transient_flash = math.max(0.0, (c.transient_flash or 0.0) - dt * 1.8)
    c.leg_notice_ttl = math.max(0.0, (c.leg_notice_ttl or 0.0) - dt)
    c.doppler_notice_ttl = math.max(0.0, (c.doppler_notice_ttl or 0.0) - dt)

    local wf_min = s.waterfall_min_snr or DEFAULT_SONAR.waterfall_min_snr
    local nb_min = s.narrowband_min_snr or DEFAULT_SONAR.narrowband_min_snr
    local focus_min = s.focus_min_snr or DEFAULT_SONAR.focus_min_snr
    local max_conf = s.max_confidence or DEFAULT_SONAR.max_confidence
    local tgt_spd_kts = math.abs(target.speed_kts or 0.0)
    local tgt_spd_fps = tgt_spd_kts * 1.68781
    local tgt_hdg_deg = (target.heading_deg or 0.0) % 360.0
    local tgt_hdg_rad = math.rad(tgt_hdg_deg)

    local prox_floor = (not in_baffles) and M.proximity_floor(dist_ft, s) or 0.0

    -- Pillar 3: Narrowband LOFARgram integration (pulls steady machinery tonals out of broadband ocean static)
    if not in_baffles and nb_snr >= nb_min then
        local int_rate = math.max(0.015, (nb_snr - nb_min * 0.80) * 0.12)
        c.tonal_integration = math.min(1.0, (c.tonal_integration or 0.0) + int_rate * dt)
    else
        c.tonal_integration = math.max(0.0, (c.tonal_integration or 0.0) - 0.12 * dt)
    end
    local tonal_ready = (not in_baffles) and (nb_snr >= nb_min) and ((c.tonal_integration or 0.0) >= 0.50)

    -- Classify active acoustic cue across all 3 pillars:
    --   1. Operational Necessity: TORP, SNORKEL, CAV, FLOW, PUMP, BALLAST, KNUCKLE, TRIM
    --   2. Mechanical/Human:      CLANK, HATCH, VENT, WINCH, BEARING (degradation)
    --   3. Narrowband Fingerprint: TONAL (steady machinery line integrated on LOFARgram)
    local cue_kind = nil
    local cue_pillar = nil
    local cue_is_steady = false
    if target.kind == "TORP" then
        cue_kind, cue_pillar = "TORP", "operational"
    elseif bd.snorkeling then
        cue_kind, cue_pillar, cue_is_steady = "SNORKEL", "operational", true
    elseif target.transient then
        cue_kind = target.transient
        if cue_kind == "BALLAST" or cue_kind == "KNUCKLE" or cue_kind == "FLOW" or cue_kind == "TRIM" or cue_kind == "LAUNCH" or cue_kind == "PING" then
            cue_pillar = "operational"
        else
            cue_pillar = "transient"
        end
    elseif (target.cavitation or 0.0) > 0.05 then
        cue_kind, cue_pillar, cue_is_steady = "CAV", "operational", true
    elseif bd.flow_active and snr >= wf_min then
        cue_kind, cue_pillar, cue_is_steady = "FLOW", "operational", true
    elseif bd.pumps_on and (nb_snr >= nb_min * 1.15 or snr >= wf_min) then
        cue_kind, cue_pillar, cue_is_steady = "PUMP", "operational", true
        c.is_narrowband_line = true
    elseif (bd.degradation or 0.0) >= 0.15 and (snr >= wf_min or nb_snr >= nb_min) then
        cue_kind, cue_pillar, cue_is_steady = "BEARING", "degradation", true
        c.is_narrowband_line = true
    elseif tonal_ready then
        cue_kind, cue_pillar, cue_is_steady = "TONAL", "narrowband", true
        c.is_narrowband_line = true
    end

    local cue_audible = (cue_kind ~= nil) and not in_baffles and (
        (cue_kind == "TONAL" or cue_kind == "PUMP" or cue_kind == "BEARING") and (nb_snr >= nb_min or snr >= wf_min)
        or (snr >= wf_min)
    )

    if cue_audible then
        if c.prev_bearing_deg ~= nil and dt > 0.001 then
            local raw_rate = angle_diff_deg(true_brg, c.prev_bearing_deg) / dt
            c.bearing_rate_dps = (c.bearing_rate_dps or 0.0) * 0.85 + raw_rate * 0.15
        end
        c.prev_bearing_deg = true_brg
        c.bearing_deg = true_brg
        c.rel_bearing_deg = rel_brg
        c.mistake_clear_t = 0.0
        local is_new_event = (not c.active) or (cue_kind ~= c.active_mistake_kind) or (target.kind == "TORP")
        c.last_transient = cue_kind
        c.detection_pillar = (c.color_kind == "active") and "active" or cue_pillar

        if cue_kind == "WINCH" then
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
            c.active_mistake_kind = cue_kind
            c.transient_flash = math.max(c.transient_flash or 0.0, 0.70)
            local cur_t = math.max(c.confidence or 0.0, c.target_confidence or 0.0)
            if cur_t < winch_cap then
                c.target_confidence = math.min(winch_cap, cur_t + winch_rate * dt)
            end
            c.time_since_fix = 0.0
            c.uncertainty_ft = (1.0 - (c.confidence or 0.0)) * c.max_uncertainty_ft
            c.stage = M.get_stage(c, s)
        elseif cue_kind == "TONAL" or cue_kind == "PUMP" or cue_kind == "BEARING" or cue_kind == "FLOW" then
            -- Continuous narrowband / operational / degradation signal: smoothly establishes & holds Stage 1 waterfall bearing line
            local bubble_t = s.bubble_threshold or DEFAULT_SONAR.bubble_threshold
            local steady_cap = (cue_kind == "TONAL") and 0.14 or math.min(bubble_t - 0.05, 0.18)
            local steady_rate = (cue_kind == "TONAL") and (0.012 * math.min(1.5, nb_snr * 2.0)) or (0.022 * math.min(1.6, eff_snr * 1.4))
            local was_active = c.active
            c.active = true
            if is_focused or not was_active then
                c.datum_x = target.x
                c.datum_y = target.y or -400.0
                c.datum_z = target.z
                c.est_heading_rad = tgt_hdg_rad
                c.est_speed_fps = tgt_spd_fps
            end
            c.last_sensor = "passive"
            c.active_mistake_kind = cue_kind
            if cue_kind == "FLOW" then
                c.transient_flash = math.max(c.transient_flash or 0.0, 0.35)
            end
            local cur_t = math.max(c.confidence or 0.0, c.target_confidence or 0.0)
            if not was_active and cur_t < 0.02 then
                c.target_confidence = 0.02
                c.confidence = 0.02
            elseif cur_t < steady_cap then
                c.target_confidence = math.min(steady_cap, cur_t + steady_rate * dt)
            end
            c.time_since_fix = 0.0
            c.uncertainty_ft = (1.0 - (c.confidence or 0.0)) * c.max_uncertainty_ft
            c.stage = M.get_stage(c, s)
            if is_focused or cur_t <= steady_cap + 0.005 then
                c.holding_track = true
            else
                c.audible_unfocused = true
                c.unfocused_floor = steady_cap
            end
        elseif is_new_event then
            -- Discrete transient or sudden operational loud noise (CAV / SNORKEL / KNUCKLE / BALLAST / CLANK / HATCH / VENT / TORP)
            local q = math.max(0.25, math.min(1.0, eff_snr * 0.65))
            M.update_fix(c, target.x, target.y or -400.0, target.z, tgt_hdg_rad, tgt_spd_fps, "passive", q, s, dt)
            c.active_mistake_kind = cue_kind
            c.transient_flash = 1.0
            c.holding_track = true
        else
            -- Same ongoing loud operational/transient event: keep waterfall bright; only update kinematics when focused
            if is_focused then
                c.datum_x = target.x
                c.datum_y = target.y or -400.0
                c.datum_z = target.z
                c.est_heading_rad = tgt_hdg_rad
                c.est_speed_fps = tgt_spd_fps
                c.holding_track = true
            else
                c.audible_unfocused = true
                c.unfocused_floor = 0.18
            end
            c.transient_flash = math.max(c.transient_flash or 0.0, cue_is_steady and 0.60 or 0.85)
        end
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
        if prox_floor > 0.0 and c.active and eff_snr >= wf_min and not in_baffles then
            c.holding_track = true
        end
    end

    -- Active development: focused narrowband beam + 3-Leg TMA (Leg 1 baseline, Leg 2 parallax, Leg 3 confirmation)
    local base_hold = s.leg_hold_sec or DEFAULT_SONAR.leg_hold_sec
    c.eff_leg_hold_sec = base_hold
    if c.active and is_focused and eff_snr >= focus_min and not in_baffles then
        if c.prev_bearing_deg ~= nil and dt > 0.001 then
            local raw_rate = angle_diff_deg(true_brg, c.prev_bearing_deg) / dt
            c.bearing_rate_dps = (c.bearing_rate_dps or 0.0) * 0.85 + raw_rate * 0.15
        end
        c.prev_bearing_deg = true_brg
        c.bearing_deg = true_brg
        c.rel_bearing_deg = rel_brg
        c.holding_track = true
        c.datum_x = target.x
        c.datum_y = target.y or -400.0
        c.datum_z = target.z
        c.est_heading_rad = tgt_hdg_rad
        c.est_speed_fps = tgt_spd_fps

        -- 1. Acoustic Shortcut: Blade Rate (Turns for Knots) requires Leg 1 baseline + strong broadband propeller SNR
        local br_min_snr = s.blade_rate_min_snr or DEFAULT_SONAR.blade_rate_min_snr
        local br_min_kts = s.blade_rate_min_kts or DEFAULT_SONAR.blade_rate_min_kts
        local br_mult = s.blade_rate_hold_mult or DEFAULT_SONAR.blade_rate_hold_mult
        if (c.leg_count or 0) >= 1 and snr >= br_min_snr and tgt_spd_kts >= br_min_kts then
            c.blade_rate_kts = tgt_spd_kts
        end
        local need_hold = (c.blade_rate_kts ~= nil) and (base_hold * br_mult) or base_hold
        c.eff_leg_hold_sec = need_hold

        -- 2. Narrowband beam listening gently improves bearing line up to focus_passive_cap
        local cap = s.focus_passive_cap or DEFAULT_SONAR.focus_passive_cap
        local cur_t = math.max(c.confidence or 0.0, c.target_confidence or 0.0)
        if cur_t < cap then
            local rate = (s.focus_rate_per_sec or DEFAULT_SONAR.focus_rate_per_sec) * math.min(1.6, eff_snr)
            c.target_confidence = math.min(cap, cur_t + rate * dt)
        end

        -- 3. Target Maneuver / Doppler Shift Check: if target turns or changes speed mid-TMA, soft-setback by 1 leg
        local obs_hdg = (observer.heading_deg or 0.0) % 360.0
        if c.tgt_leg_hdg_deg == nil then
            c.tgt_leg_hdg_deg = tgt_hdg_deg
            c.tgt_leg_spd_kts = tgt_spd_kts
        elseif (c.leg_count or 0) >= 1 or (c.leg_hold_t or 0.0) > 0.5 then
            local dopp_hdg = s.doppler_hdg_deg or DEFAULT_SONAR.doppler_hdg_deg
            local dopp_spd = s.doppler_spd_kts or DEFAULT_SONAR.doppler_spd_kts
            local tgt_turned = math.abs(angle_diff_deg(tgt_hdg_deg, c.tgt_leg_hdg_deg))
            local tgt_accel = math.abs(tgt_spd_kts - (c.tgt_leg_spd_kts or tgt_spd_kts))
            if tgt_turned >= dopp_hdg or tgt_accel >= dopp_spd then
                c.leg_count = math.max(0, (c.leg_count or 0) - 1)
                c.leg_hold_t = 0.0
                c.leg_ref_hdg = obs_hdg
                c.leg_turn_deg = 0.0
                c.tgt_leg_hdg_deg = tgt_hdg_deg
                c.tgt_leg_spd_kts = tgt_spd_kts
                c.blade_rate_kts = nil
                c.doppler_notice_ttl = s.doppler_notice_sec or DEFAULT_SONAR.doppler_notice_sec
                local min_after = math.max(0.10, c.min_floor or 0.0)
                c.target_confidence = math.max(min_after, (c.target_confidence or 0.0) - 0.15)
                c.confidence = math.min(c.confidence or 0.0, c.target_confidence)
            end
        end

        -- 4. 3-Leg TMA Progression:
        --    Leg 1 (leg_count == 0): Hold steady course for need_hold -> locks baseline bearing rate
        --    Leg 2 & 3 (leg_count >= 1): Turn >= leg_turn_deg from leg_ref_hdg and hold steady for need_hold
        if c.leg_ref_hdg == nil then
            c.leg_ref_hdg = obs_hdg
            c.leg_hold_t = 0.0
        end
        local turned = math.abs(angle_diff_deg(obs_hdg, c.leg_ref_hdg))
        c.leg_turn_deg = turned
        local need_turn = s.leg_turn_deg or DEFAULT_SONAR.leg_turn_deg
        local max_tr = s.leg_max_turn_rate_dps or DEFAULT_SONAR.leg_max_turn_rate_dps
        local turn_rate = math.abs(observer.turn_rate_dps or 0.0)
        local leg_ready = ((c.leg_count or 0) == 0) or (turned >= need_turn)

        if leg_ready then
            if turn_rate <= max_tr then
                c.leg_hold_t = (c.leg_hold_t or 0.0) + dt
                if c.leg_hold_t >= need_hold then
                    local base_gain = s.leg_gain or DEFAULT_SONAR.leg_gain
                    local snr_scale = math.max(0.75, math.min(1.25, eff_snr))
                    local gain = base_gain * snr_scale
                    local prev_t = math.max(c.confidence or 0.0, c.target_confidence or 0.0)
                    c.leg_count = (c.leg_count or 0) + 1
                    -- Enforce clean 3-stage progression:
                    --   Leg 1 stays in Stage 1 (bearing-only), Leg 2 lands in Stage 2 (bubble), Leg 3 unlocks Stage 3 (solution)
                    local bubble_t = s.bubble_threshold or DEFAULT_SONAR.bubble_threshold
                    local sol_t = s.solution_threshold or DEFAULT_SONAR.solution_threshold
                    local next_t = math.min(max_conf, prev_t + gain)
                    if c.leg_count == 1 then
                        next_t = math.min(next_t, math.max(prev_t, bubble_t - 0.02))
                    elseif c.leg_count == 2 then
                        next_t = math.max(next_t, bubble_t + 0.05)
                        next_t = math.min(next_t, math.max(prev_t, sol_t - 0.05))
                    elseif c.leg_count >= 3 then
                        next_t = math.max(next_t, sol_t + 0.05)
                    end
                    c.target_confidence = next_t
                    c.leg_ref_hdg = obs_hdg
                    c.leg_turn_deg = 0.0
                    c.leg_hold_t = 0.0
                    c.tgt_leg_hdg_deg = tgt_hdg_deg
                    c.tgt_leg_spd_kts = tgt_spd_kts
                    c.last_leg_gain = next_t - prev_t
                    c.leg_notice_ttl = 3.5
                end
            end
        else
            c.leg_hold_t = math.max(0.0, (c.leg_hold_t or 0.0) - dt * 0.5)
        end
    elseif not is_focused then
        c.leg_hold_t = 0.0
        -- Target maneuver / Doppler Shift still invalidates stale TMA legs when unfocused
        if c.active and cue_audible and (c.leg_count or 0) >= 1 and c.tgt_leg_hdg_deg ~= nil then
            local dopp_hdg = s.doppler_hdg_deg or DEFAULT_SONAR.doppler_hdg_deg
            local dopp_spd = s.doppler_spd_kts or DEFAULT_SONAR.doppler_spd_kts
            local tgt_turned = math.abs(angle_diff_deg(tgt_hdg_deg, c.tgt_leg_hdg_deg))
            local tgt_accel = math.abs(tgt_spd_kts - (c.tgt_leg_spd_kts or tgt_spd_kts))
            if tgt_turned >= dopp_hdg or tgt_accel >= dopp_spd then
                c.leg_count = math.max(0, (c.leg_count or 0) - 1)
                c.tgt_leg_hdg_deg = tgt_hdg_deg
                c.tgt_leg_spd_kts = tgt_spd_kts
                c.blade_rate_kts = nil
                local min_after = math.max(0.10, c.min_floor or 0.0)
                c.target_confidence = math.max(min_after, (c.target_confidence or 0.0) - 0.15)
                c.confidence = math.min(c.confidence or 0.0, c.target_confidence)
            end
        end
    end

    -- Apply linear proximity probability bonus when within proximity_range_ft and outside rear baffles
    if c.active and not in_baffles then
        c.min_floor = M.proximity_bonus(dist_ft, s)
    else
        c.min_floor = 0.0
    end

    M.refresh_known_fields(c, s)
    if c.range_known then
        if is_focused then
            c.range_ft = dist_ft
        else
            local cdx = (c.datum_x or target.x or 0.0) - (observer.x or 0.0)
            local cdy = (c.datum_y or target.y or -400.0) - (observer.y or -400.0)
            local cdz = (c.datum_z or target.z or 0.0) - (observer.z or 0.0)
            c.range_ft = math.sqrt(cdx * cdx + cdy * cdy + cdz * cdz)
        end
        c.range_err_ft = nil
    elseif c.range_estimated then
        c.range_ft = c.intercept_range_ft
        c.range_err_ft = c.intercept_range_err_ft
        local br = math.rad(c.bearing_deg or true_brg)
        c.datum_x = (observer.x or 0.0) - math.sin(br) * c.intercept_range_ft
        c.datum_y = observer.y or -400.0
        c.datum_z = (observer.z or 0.0) + math.cos(br) * c.intercept_range_ft
    else
        c.range_ft = nil
        c.range_err_ft = nil
    end
    return eff_snr, across_layer, in_baffles, nb_snr
end

-- Coast contact forward on its motion model while easing/decaying probability
function M.step(c, dt, sonar_specs)
    if not c or not c.active then return end
    c.time_since_fix = c.time_since_fix + dt
    if not c.range_estimated then
        local dist = c.est_speed_fps * dt
        c.datum_x = c.datum_x - math.sin(c.est_heading_rad) * dist
        c.datum_z = c.datum_z + math.cos(c.est_heading_rad) * dist
    end

    local floor = c.min_floor or 0.0
    local decay = ((c.growth_fps + math.abs(c.est_speed_fps) * 0.30) / c.max_uncertainty_ft) * dt
    local target = c.target_confidence or c.confidence or 0.0
    if (c.confidence or 0.0) < target - 0.002 then
        -- Smoothly animate climbing up to the new target probability
        local t = math.min(1.0, 2.2 * dt)
        c.confidence = (c.confidence or 0.0) + (target - (c.confidence or 0.0)) * t
    elseif not c.holding_track then
        local eff_floor = floor
        local eff_decay = decay
        if c.audible_unfocused then
            -- Audible unfocused contact keeps its waterfall bearing line, while its TMA solution gently degrades
            eff_floor = math.max(floor, c.unfocused_floor or 0.0)
            eff_decay = decay * 0.25
        end
        target = math.max(eff_floor, target - eff_decay)
        c.target_confidence = target
        c.confidence = target
    else
        c.confidence = target
    end
    c.confidence = math.max(floor, c.confidence)
    c.uncertainty_ft = (1.0 - c.confidence) * c.max_uncertainty_ft
    M.refresh_known_fields(c, sonar_specs)
    if not c.holding_track and floor <= 0.0 and c.confidence < (c.min_confidence or 0.01) and target < (c.min_confidence or 0.01) then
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
