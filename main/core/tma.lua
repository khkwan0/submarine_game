-- Universal Target Motion Analysis (TMA), dB passive sonar equation & 3-stage contact tracker
-- Used identically by player sensors (via game_controller) and AI submarines (symmetric rules).
--
-- All underwater acoustic levels use standard decibel units:
--   SL  : Target Source Level (dB re 1 uPa @ 1 m) — power-summed 3-pillar radiated noise
--   TL  : Transmission Loss (dB) — spherical-to-cylindrical spreading + frequency-dependent absorption + thermocline loss
--   NL  : Noise Level (dB re 1 uPa) — power-sum of Sea-State Ambient Noise + Own-Ship Self-Noise
--   DI  : Directivity Index (dB) — hull array gain + towed array gain + focus beam gain + rear baffle loss
--   SNR : Signal-to-Noise Ratio (dB) = SL - TL - NL + DI
local M = {}

local LN10 = math.log(10.0)
local FT_TO_M = 0.3048

local function log10(x)
    return math.log(math.max(1e-12, x)) / LN10
end

-- Incoherent acoustic power summation of two decibel levels: 10*log10(10^(a/10) + 10^(b/10))
function M.sum_db(a, b)
    if not a then return b or -999.0 end
    if not b then return a end
    local hi = math.max(a, b)
    local lo = math.min(a, b)
    if hi - lo > 60.0 then return hi end
    return hi + 10.0 * log10(1.0 + 10.0 ^ ((lo - hi) / 10.0))
end

local SENSOR_BASE_UNCERTAINTY_FT = {
    active    = 200.0,   -- two-way active echo: crisp range + bearing + depth, exposes pinger
    intercept = 1600.0,  -- one-way received ping: exact bearing, rough range estimate only
    passive   = 1100.0,  -- bearing-only solution improves via TMA legs & transients
    sonobuoy  = 500.0,
    mad       = 250.0,
    visual    = 150.0,
}

-- Discrete acoustic transient Source Levels (dB re 1 uPa @ 1 m)
local TRANSIENT_SOURCE_DB = {
    WINCH   = 104.0,     -- towed array reel motor
    TRIM    = 114.0,     -- trim pump impulse
    FLOW    = 116.0,     -- burst flow noise
    CLANK   = 120.0,     -- machinery / hull clank
    VENT    = 121.0,     -- air vent
    HATCH   = 122.0,     -- hatch slam
    BALLAST = 124.0,     -- ballast flood / blow
    KNUCKLE = 127.0,     -- hard rudder wake cavitation knuckle
    CAV     = 132.0,     -- crashback / emergency screw cavitation
    SNORKEL = 138.0,     -- diesel-electric snorkel
    LAUNCH  = 144.0,     -- torpedo tube water-ram launch
    MISSILE = 148.0,     -- VLS Tomahawk missile launch
    PING    = 165.0,     -- active sonar transmit pulse (in-band broadband equivalent)
}

function M.transient_source_db(kind)
    return (kind and TRANSIENT_SOURCE_DB[kind]) or 0.0
end

-- Default per-vessel 3-pillar acoustic profile in dB re 1 uPa @ 1 m (overridden by specs.acoustics)
local DEFAULT_ACOUSTICS = {
    propulsion = "nuclear",          -- "nuclear" | "diesel_electric"
    base_broadband_db = 95.0,        -- quiet natural-circulation hull baseline (dB)
    flow_onset_kts = 10.0,           -- hull flow noise begins rising above this speed
    flow_base_db = 100.0,            -- flow noise reference level just above onset (dB)
    flow_rate = 0.70,                -- excess-speed flow scaling coefficient
    reactor_pump_onset_kts = 8.0,    -- natural circulation below; main coolant pumps spin up above
    reactor_pump_db = 105.0,         -- coolant pump broadband hum (dB)
    reactor_pump_nb_db = 103.0,      -- coolant pump narrowband tonal line (dB)
    cav_base_db = 118.0,             -- cavitation onset floor (dB)
    cav_span_db = 30.0,              -- additional cavitation dB at cav == 1.0 (up to 148 dB)
    snorkel_db = 138.0,              -- diesel-electric snorkeling broadband (dB)
    snorkel_nb_db = 130.0,           -- diesel-electric snorkeling narrowband tonal (dB)
    degradation_level = 0.0,         -- 0..1 worn bearing / loose tile / shaft rattle
    base_narrowband_db = 94.0,       -- steady machinery tonals (generators, AC, aux) (dB)
    narrowband_freq_hz = 60.0,       -- characteristic tonal line frequency (Hz)
}

-- Default surface-ship radiated noise (dB re 1 uPa @ 1 m). Ships are loud hotel/machinery
-- plants with open screws; class specs.acoustics override these values.
local DEFAULT_SHIP_ACOUSTICS = {
    propulsion = "diesel_electric",
    base_broadband_db = 128.0,       -- generators / auxiliaries even at all-stop
    flow_onset_kts = 5.0,
    flow_base_db = 134.0,
    flow_rate = 0.85,
    reactor_pump_onset_kts = 999.0,  -- ship hotel load is in the broadband baseline
    reactor_pump_db = 0.0,
    reactor_pump_nb_db = 0.0,
    cav_base_db = 140.0,
    cav_span_db = 28.0,
    cav_onset_kts = 8.0,             -- open-screw cavitation onset
    cav_span_kts = 16.0,             -- cavitation reaches 1.0 this many knots above onset
    snorkel_db = 138.0,
    snorkel_nb_db = 130.0,
    degradation_level = 0.0,
    base_narrowband_db = 122.0,      -- strong machinery / blade-rate tonals
    narrowband_freq_hz = 60.0,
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
    -- Passive sonar equation Directivity Index & Detection Thresholds (all in dB)
    array_gain_db = 15.0,                  -- hull sonar array Directivity Index (DI, dB)
    baffle_loss_db = -18.0,                -- hull rear baffle attenuation (dB)
    waterfall_min_snr_db = 0.0,            -- broadband SNR (dB) to paint trace on waterfall
    narrowband_min_snr_db = 2.0,           -- narrowband SNR (dB) to integrate LOFAR tonal line
    focus_min_snr_db = 2.5,                -- SNR (dB, with focus beam DI) to build TMA legs
    focus_beam_gain_db = 4.0,              -- narrowband beamformer focus gain (dB)
    focus_passive_cap = 0.24,
    focus_rate_per_sec = 0.012,
    bubble_threshold = 0.35,
    solution_threshold = 0.65,
    class_reveal_threshold = 0.65,
    leg_turn_deg = 25.0,
    leg_hold_sec = 4.0,
    leg_max_turn_rate_dps = 0.8,
    leg_gain = 0.24,
    doppler_hdg_deg = 20.0,
    doppler_spd_kts = 4.0,
    doppler_notice_sec = 3.5,
    blade_rate_min_snr_db = 10.0,          -- strong broadband SNR (dB) after Leg 1 for turns-for-knots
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

-- Ambient Ocean Noise Level (NL_amb, dB re 1 uPa) from sea state (Wenz curve approximation) and depth.
-- Returns broadband ambient (dB) and narrowband FFT-bin ambient (dB).
--   sea_state 0..6 -> 46..76 dB broadband baseline (SS2 default = 56 dB)
--   Above thermocline: surface wave noise adds up to +2.5 dB near surface
--   Below thermocline: deep water attenuates surface wave noise by up to -2.0 dB
function M.ambient_noise_db(sea_state, observer_depth_ft, layer_depth_ft, base_ambient_db)
    local ss = math.max(0.0, math.min(6.0, sea_state or _G.sea_state or 2.0))
    local base = base_ambient_db or _G.ambient_noise_db or (46.0 + ss * 5.0)
    local od = math.abs(observer_depth_ft or 400.0)
    local layer = math.max(50.0, layer_depth_ft or _G.layer_depth_ft or 300.0)
    local depth_adj
    if od < layer then
        depth_adj = 2.5 * (1.0 - od / layer)
    else
        depth_adj = -2.0 * math.min(1.0, (od - layer) / 300.0)
    end
    local amb_bb = base + depth_adj
    local amb_nb = amb_bb - 6.0 -- narrowband FFT bin rejects broadband ocean static
    return amb_bb, amb_nb
end

-- Compute combined acoustic/hydrodynamic opening load for a vessel (VLS silos, torpedo shutters, sail mast lids)
function M.open_hatch_load(obj)
    if type(obj) == "number" then
        return math.max(0.0, obj), 0, 0, 0
    end
    local open_silos = (obj and obj.open_silos) or 0
    local open_shutters = (obj and obj.open_shutters) or 0
    local open_mast_lids = (obj and obj.open_mast_lids) or 0
    local raised_masts = (obj and obj.raised_masts) or 0
    local is_player = obj and (obj.id == "submarine" or obj.role == "player" or obj.id == "player" or obj.is_player)
    if is_player then
        if open_silos == 0 then
            if (_G.open_silo_count or 0) > 0 then
                open_silos = _G.open_silo_count
            else
                if _G.fwd_tube_lid_open then open_silos = open_silos + 1 end
                if _G.big_tube_mid_lid_open then open_silos = open_silos + 1 end
                for i = 3, 6 do
                    if _G["silo_" .. tostring(i) .. "_open"] then open_silos = open_silos + 1 end
                end
            end
        end
        if open_shutters == 0 and (_G.open_shutter_count or 0) > 0 then
            open_shutters = _G.open_shutter_count
        end
        if open_mast_lids == 0 and (_G.open_mast_lid_count or 0) > 0 then
            open_mast_lids = _G.open_mast_lid_count
        end
        if raised_masts == 0 and (_G.raised_mast_count or 0) > 0 then
            raised_masts = _G.raised_mast_count
        end
    end
    local load = open_silos * 1.0 + open_shutters * 0.35 + open_mast_lids * 0.05 + raised_masts * 0.25
    return load, open_silos, open_shutters, open_mast_lids, raised_masts
end

-- Own-ship sonar dome self-noise (NL_self, dB re 1 uPa).
-- Below 14 kts (Ahead 2/3), self-noise stays below SS2 ambient (ambient-limited listening).
-- Above 14 kts, hydrodynamic flow across the dome, open hull hatches, cavitation, and transients deafen own sonar.
-- Returns broadband self-noise (dB) and narrowband self-noise (dB).
function M.self_noise_db(speed_kts, cavitation, own_transient, hatch_load_or_obs)
    local spd = math.abs(speed_kts or 0.0)
    local cav = math.max(0.0, cavitation or 0.0)
    local bb
    if spd <= 10.0 then
        bb = 48.0
    elseif spd <= 14.0 then
        bb = 48.0 + (spd - 10.0) * 1.5 -- 48..54 dB (stays ambient-limited at SS2)
    else
        bb = 54.0 + 30.0 * log10(1.0 + (spd - 14.0) * 0.35) -- Std 17kt: 63.4, Full 20kt: 68.7, Flank 27kt: 76.3 dB
    end
    local hatch_load = M.open_hatch_load(hatch_load_or_obs)
    if hatch_load > 0.0 and spd > 2.0 then
        -- Turbulent wake from open VLS doors / shutters washes aft over hull & flank arrays
        local hatch_self = 54.0 + 20.0 * log10(1.0 + hatch_load * (spd - 2.0) * 0.65)
        bb = M.sum_db(bb, hatch_self)
    end
    if cav > 0.001 then
        local cav_mask = 66.0 + 22.0 * (cav ^ 0.55) -- up to 88 dB under heavy cavitation
        bb = M.sum_db(bb, cav_mask)
    end
    if own_transient ~= nil then
        local trans_mask = (own_transient == "PING" or own_transient == "LAUNCH" or own_transient == "MISSILE") and 76.0 or 66.0
        bb = M.sum_db(bb, trans_mask)
    end
    local nb = bb - 4.0
    return bb, nb
end

-- Underwater Transmission Loss (TL, dB):
--   1. Spherical spreading (20*log10(r_m)) out to duct transition range r_t, then cylindrical (10*log10(r_m/r_t))
--   2. Frequency-dependent absorption (alpha * r_km): low-frequency narrowband tonals attenuate far less than broadband
--   3. Thermocline layer loss (+9.0 dB broadband / +6.5 dB narrowband when crossing layer_depth_ft)
function M.transmission_loss_db(range_ft, target_depth_ft, observer_depth_ft, layer_depth_ft, sea_floor_ft, is_narrowband, layer_loss_db)
    local r_m = math.max(1.0, (range_ft or 10000.0) * FT_TO_M)
    local floor_m = math.max(100.0, (sea_floor_ft or _G.sea_floor_ft or 2400.0) * FT_TO_M)
    local r_trans = math.max(150.0, math.min(600.0, floor_m * 0.42))
    local tl_spread
    if r_m <= r_trans then
        tl_spread = 20.0 * log10(r_m)
    else
        tl_spread = 20.0 * log10(r_trans) + 10.0 * log10(r_m / r_trans)
    end
    local alpha_db_per_km = is_narrowband and 0.12 or 0.85
    local tl_abs = alpha_db_per_km * (r_m * 0.001)

    local layer = layer_depth_ft or _G.layer_depth_ft or 300.0
    local td = math.abs(target_depth_ft or 400.0)
    local od = math.abs(observer_depth_ft or 400.0)
    local crosses_layer = (td < layer and od > layer) or (td > layer and od < layer)
    local tl_layer = 0.0
    if crosses_layer then
        local default_loss = is_narrowband and 6.5 or 9.0
        local custom_loss = layer_loss_db or _G.layer_loss_db
        if custom_loss then
            tl_layer = is_narrowband and (custom_loss * 0.72) or custom_loss
        else
            tl_layer = default_loss
        end
    end
    return tl_spread + tl_abs + tl_layer, crosses_layer
end

-- Compute 3-pillar acoustic Source Level breakdown (dB re 1 uPa @ 1 m) for any world object:
--   Pillar 1: Operational Necessity (hull flow noise, cavitation, reactor coolant pumps, snorkeling, open silos, maneuvers)
--   Pillar 2: Mechanical Degradation (worn bearing / hull damage) & Human/Machinery Transients
--   Pillar 3: Narrowband Tonals (steady pure frequencies from generators, AC, coolant pumps)
function M.target_acoustic_breakdown(target, target_acoustics)
    local kind = target and target.kind or "SUB"
    local a = target_acoustics or ((kind == "SHIP") and DEFAULT_SHIP_ACOUSTICS or DEFAULT_ACOUSTICS)
    if kind == "TORP" then
        return {
            broadband_db = 148.0, narrowband_db = 136.0,
            flow_db = 0.0, flow_active = false,
            pumps_on = false, snorkeling = false,
            degradation = 0.0, freq_hz = 120.0,
        }
    elseif kind == "DECOY" then
        return {
            broadband_db = 142.0, narrowband_db = 132.0,
            flow_db = 0.0, flow_active = false,
            pumps_on = false, snorkeling = false,
            degradation = 0.0, freq_hz = 60.0,
        }
    end

    local spd = math.abs((target and target.speed_kts) or 0.0)
    local cav = math.max(0.0, (target and target.cavitation) or 0.0)
    -- Surface ships with open screws cavitate unless the class script published a live value
    if kind == "SHIP" and cav <= 0.001 then
        local ship_a = a
        local onset = ship_a.cav_onset_kts or DEFAULT_SHIP_ACOUSTICS.cav_onset_kts
        local span = ship_a.cav_span_kts or DEFAULT_SHIP_ACOUSTICS.cav_span_kts
        if spd > onset then
            cav = math.min(1.0, (spd - onset) / math.max(1.0, span))
        end
    end
    local trans = target and target.transient or nil

    local bb_db = a.base_broadband_db or DEFAULT_ACOUSTICS.base_broadband_db
    local nb_db = a.base_narrowband_db or DEFAULT_ACOUSTICS.base_narrowband_db

    -- Track the single loudest acoustic contributor (in dB) for HUD diagnosis & telemetry
    local dominant_source = "QUIET"
    local dominant_db = bb_db
    local function consider(src_kind, src_db)
        if src_db and src_db > dominant_db then
            dominant_source = src_kind
            dominant_db = src_db
        end
    end

    -- Pillar 1: Operational Necessity — hydrodynamic hull flow noise
    local flow_onset = a.flow_onset_kts or DEFAULT_ACOUSTICS.flow_onset_kts
    local flow_base = a.flow_base_db or DEFAULT_ACOUSTICS.flow_base_db
    local flow_rate = a.flow_rate or DEFAULT_ACOUSTICS.flow_rate
    local flow_db = 0.0
    if spd > flow_onset then
        local excess = spd - flow_onset
        flow_db = flow_base + 28.0 * log10(1.0 + excess * flow_rate)
        bb_db = M.sum_db(bb_db, flow_db)
        consider("FLOW", flow_db)
    end

    -- Open VLS/VPM silo lids, torpedo shutters, and mast lids break hull streamlining,
    -- radiating speed-scaled broadband cavity flow noise and low-frequency cavity drumming (Rossiter resonance)
    local hatch_load, open_silos, open_shutters, open_mast_lids, raised_masts = M.open_hatch_load(target)
    if hatch_load > 0.0 and spd > 2.0 then
        local cavity_db = 100.0 + 20.0 * log10(hatch_load * (spd - 2.0))
        flow_db = (flow_db > 0.0) and M.sum_db(flow_db, cavity_db) or cavity_db
        bb_db = M.sum_db(bb_db, cavity_db)
        local hatch_src = (open_silos > 0) and "OPEN_SILO"
            or ((open_shutters > 0) and "OPEN_TUBE"
            or ((raised_masts > 0) and "MAST" or "OPEN_HATCH"))
        consider(hatch_src, cavity_db)
    end
    local cav_nb_load = 0.0
    if open_silos > 0 and spd > 2.5 then
        cav_nb_load = cav_nb_load + open_silos * (spd - 2.5)
    end
    if open_shutters > 0 and spd > 4.0 then
        cav_nb_load = cav_nb_load + open_shutters * 0.35 * (spd - 4.0)
    end
    if raised_masts > 0 and spd > 3.5 then
        -- Vortex shedding / singing off raised sail masts
        cav_nb_load = cav_nb_load + raised_masts * 0.25 * (spd - 3.5)
    end
    if cav_nb_load > 0.0 then
        local cavity_nb_db = 96.0 + 16.0 * log10(cav_nb_load)
        nb_db = M.sum_db(nb_db, cavity_nb_db)
    end
    local hatch_flow_active = (open_silos > 0 and spd > 3.0)
        or (open_shutters > 0 and spd > 5.0)
        or (raised_masts > 0 and spd > 4.0)
        or (open_mast_lids > 0 and spd > 8.0)
    local flow_active = (spd >= flow_onset + 1.5) or hatch_flow_active

    -- Pillar 1: Reactor coolant pumps (nuclear)
    local prop = a.propulsion or DEFAULT_ACOUSTICS.propulsion
    local pump_onset = a.reactor_pump_onset_kts or DEFAULT_ACOUSTICS.reactor_pump_onset_kts
    local pumps_on = (prop == "nuclear") and (spd > pump_onset)
    if pumps_on then
        local pump_bb = a.reactor_pump_db or DEFAULT_ACOUSTICS.reactor_pump_db
        bb_db = M.sum_db(bb_db, pump_bb)
        nb_db = M.sum_db(nb_db, a.reactor_pump_nb_db or DEFAULT_ACOUSTICS.reactor_pump_nb_db)
        consider("PUMP", pump_bb)
    end

    -- Pillar 1: Propeller / pump-jet cavitation
    if cav > 0.001 then
        local cav_base = a.cav_base_db or DEFAULT_ACOUSTICS.cav_base_db
        local cav_span = a.cav_span_db or DEFAULT_ACOUSTICS.cav_span_db
        local cav_db = cav_base + cav_span * (cav ^ 0.55)
        bb_db = M.sum_db(bb_db, cav_db)
        consider((cav > 0.55) and "CAV_HEAVY" or "CAV_LIGHT", cav_db)
    end

    -- Pillar 1: Diesel-electric snorkeling
    local snorkeling = (target and target.snorkeling == true)
    if snorkeling then
        local snk_bb = a.snorkel_db or DEFAULT_ACOUSTICS.snorkel_db
        bb_db = M.sum_db(bb_db, snk_bb)
        nb_db = M.sum_db(nb_db, a.snorkel_nb_db or DEFAULT_ACOUSTICS.snorkel_nb_db)
        consider("SNORKEL", snk_bb)
    end

    -- Pillar 2: Mechanical Degradation (base wear + hull damage vibration)
    local base_deg = math.max(0.0, a.degradation_level or 0.0) + math.max(0.0, (target and target.degradation_level) or 0.0)
    local hull = (target and target.hull) or 100.0
    local hull_deg = (hull < 100.0) and math.min(1.0, (100.0 - math.max(0.0, hull)) / 100.0) or 0.0
    local degradation = math.min(1.0, base_deg + hull_deg)
    if degradation > 0.01 then
        local deg_bb = 96.0 + 26.0 * degradation
        bb_db = M.sum_db(bb_db, deg_bb)
        nb_db = M.sum_db(nb_db, 98.0 + 22.0 * degradation)
        if degradation >= 0.15 then
            consider("DEGRADATION", deg_bb)
        end
    end

    -- Pillar 2: Discrete transients
    if trans and TRANSIENT_SOURCE_DB[trans] then
        local trans_db = TRANSIENT_SOURCE_DB[trans]
        bb_db = M.sum_db(bb_db, trans_db)
        consider(trans, trans_db)
    end

    return {
        broadband_db = bb_db,
        narrowband_db = nb_db,
        flow_db = flow_db,
        flow_active = flow_active,
        hatch_flow_active = hatch_flow_active,
        open_silos = open_silos,
        open_shutters = open_shutters,
        open_mast_lids = open_mast_lids,
        pumps_on = pumps_on,
        snorkeling = snorkeling,
        degradation = degradation,
        dominant_source = dominant_source,
        dominant_db = dominant_db,
        freq_hz = a.narrowband_freq_hz or DEFAULT_ACOUSTICS.narrowband_freq_hz,
    }
end

-- Target radiated acoustic broadband Source Level (dB re 1 uPa @ 1 m)
function M.target_noise_db(speed_kts, cavitation, transient, kind, target_acoustics)
    local bd = M.target_acoustic_breakdown({
        speed_kts = speed_kts,
        cavitation = cavitation,
        transient = transient,
        kind = kind,
    }, target_acoustics)
    return bd.broadband_db
end

-- Rear baffle blind cone attenuation in dB (astern +/- baffle_half_deg -> max_loss_db, e.g. -18 dB hull / -7 dB towed)
function M.baffle_loss_db(observer_hdg_deg, true_bearing_deg, baffle_half_deg, max_loss_db)
    local half = baffle_half_deg or DEFAULT_SONAR.baffle_half_angle_deg
    local loss = max_loss_db or DEFAULT_SONAR.baffle_loss_db
    local rel = angle_diff_deg(true_bearing_deg or 0.0, observer_hdg_deg or 0.0)
    local aft_angle = 180.0 - math.abs(rel)
    if aft_angle <= half then
        return loss, true, rel
    elseif aft_angle < half + 10.0 then
        local k = (aft_angle - half) / 10.0
        return loss * (1.0 - k), false, rel
    end
    return 0.0, false, rel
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

-- Passive Sonar Equation: SNR (dB) = SL - TL - NL + DI
function M.passive_snr_db(range_ft, source_level_db, total_noise_db, directivity_db, target_depth_ft, observer_depth_ft, layer_depth_ft, is_narrowband, sea_floor_ft, layer_loss_db)
    local tl_db, crosses_layer = M.transmission_loss_db(
        range_ft, target_depth_ft, observer_depth_ft, layer_depth_ft, sea_floor_ft, is_narrowband, layer_loss_db
    )
    local snr_db = (source_level_db or 95.0) - tl_db - (total_noise_db or 56.0) + (directivity_db or 15.0)
    return snr_db, crosses_layer, tl_db
end

function M.new_contact(id, label)
    return {
        id = id,
        label = label or id,
        active = false,
        stage = "waterfall",      -- "waterfall" (<35%) | "bubble" (35-64%) | "solution" (65%+)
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
        -- Live acoustic / waterfall telemetry (bearing-only on initial passive contact; SNR in dB)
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
        snr = -99.0,              -- effective passive SNR (dB)
        bb_snr = -99.0,           -- broadband passive SNR (dB)
        nb_snr = -99.0,           -- narrowband LOFAR SNR (dB)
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
-- At range_ft == proximity_range_ft: returns proximity_start_bonus (default 15% at 1,000 yd / 3,000 ft).
-- For every 10 yd (30 ft) closer: adds +1% (proximity_bonus_per_ft = 0.01 / 30.0).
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

-- Evaluate passive acoustic telemetry via the full dB Passive Sonar Equation:
--   SNR_bb (dB) = SL_bb - TL_bb - NL_bb + DI
--   SNR_nb (dB) = SL_nb - TL_nb - NL_nb + DI
function M.passive_acoustic_state(observer, target, sonar_specs, layer_depth_ft, focus_gain_db, towed_specs, target_acoustics, env)
    local s = sonar_specs or DEFAULT_SONAR
    local dx = (target.x or 0.0) - (observer.x or 0.0)
    local dy = (target.y or -400.0) - (observer.y or -400.0)
    local dz = (target.z or 0.0) - (observer.z or 0.0)
    local dist_ft = math.sqrt(dx * dx + dy * dy + dz * dz)
    local true_brg = (-math.deg(math.atan2(dx, dz))) % 360.0

    local eff_baf, towed_eff = M.effective_baffle_half_angle(observer, s, towed_specs)
    local hull_baf_loss = s.baffle_loss_db or DEFAULT_SONAR.baffle_loss_db
    local baf_loss_max = hull_baf_loss
    local towed_gain_db = 0.0
    if towed_eff > 0.0 and towed_specs then
        local towed_baf_loss = towed_specs.baffle_loss_db or -7.0
        baf_loss_max = hull_baf_loss + (towed_baf_loss - hull_baf_loss) * towed_eff
        towed_gain_db = (towed_specs.passive_gain_db or 4.0) * towed_eff
    end

    local baf_db, in_baffles, rel_brg = M.baffle_loss_db(observer.heading_deg or 0.0, true_brg, eff_baf, baf_loss_max)
    local obs_depth = math.abs(observer.y or -400.0)
    local tgt_depth = math.abs(target.y or -400.0)
    local sea_state = env and env.sea_state or _G.sea_state
    local base_amb = env and env.ambient_noise_db or _G.ambient_noise_db
    local sea_floor = env and env.sea_floor_ft or _G.sea_floor_ft
    local layer_loss = env and env.layer_loss_db or _G.layer_loss_db

    local amb_bb_db, amb_nb_db = M.ambient_noise_db(sea_state, obs_depth, layer_depth_ft, base_amb)
    local self_bb_db, self_nb_db = M.self_noise_db(observer.speed_kts, observer.cavitation, observer.transient, observer)
    local nl_bb_db = M.sum_db(amb_bb_db, self_bb_db)
    local nl_nb_db = M.sum_db(amb_nb_db, self_nb_db)

    local array_di = s.array_gain_db or DEFAULT_SONAR.array_gain_db
    local di_db = array_di + towed_gain_db + (focus_gain_db or 0.0) + baf_db

    local bd = M.target_acoustic_breakdown(target, target_acoustics)
    local snr_bb_db, across_layer, tl_bb_db = M.passive_snr_db(
        dist_ft, bd.broadband_db, nl_bb_db, di_db, tgt_depth, obs_depth, layer_depth_ft, false, sea_floor, layer_loss
    )
    local snr_nb_db = M.passive_snr_db(
        dist_ft, bd.narrowband_db, nl_nb_db, di_db, tgt_depth, obs_depth, layer_depth_ft, true, sea_floor, layer_loss
    )
    return snr_bb_db, across_layer, in_baffles, true_brg, rel_brg, dist_ft, snr_nb_db, bd, nl_bb_db, tl_bb_db
end

-- Evaluate 3-pillar passive acoustics, LOFARgram narrowband integration, focus beam, and 3-Leg TMA
-- observer: { x, y, z, heading_deg, speed_kts, cavitation, transient, turn_rate_dps, towed_array_state }
-- target:   { id, x, y, z, heading_deg, speed_kts, cavitation, transient, kind, hull, snorkeling, degradation_level }
function M.step_passive_contact(c, observer, target, sonar_specs, layer_depth_ft, is_focused, dt, towed_specs, target_acoustics, env)
    local s = sonar_specs or DEFAULT_SONAR
    local focus_gain_db = is_focused and (s.focus_beam_gain_db or DEFAULT_SONAR.focus_beam_gain_db) or 0.0
    local snr_bb_db, across_layer, in_baffles, true_brg, rel_brg, dist_ft, snr_nb_db, bd =
        M.passive_acoustic_state(observer, target, s, layer_depth_ft, focus_gain_db, towed_specs, target_acoustics, env)

    -- Effective SNR (dB) merges broadband and narrowband (offset slightly so broadband transients dominate display)
    local eff_snr_db = math.max(snr_bb_db, snr_nb_db - 1.5)
    c.snr = eff_snr_db
    c.bb_snr = snr_bb_db
    c.nb_snr = snr_nb_db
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

    local wf_min = s.waterfall_min_snr_db or DEFAULT_SONAR.waterfall_min_snr_db
    local nb_min = s.narrowband_min_snr_db or DEFAULT_SONAR.narrowband_min_snr_db
    local focus_min = s.focus_min_snr_db or DEFAULT_SONAR.focus_min_snr_db
    local max_conf = s.max_confidence or DEFAULT_SONAR.max_confidence
    local tgt_spd_kts = math.abs(target.speed_kts or 0.0)
    local tgt_spd_fps = tgt_spd_kts * 1.68781
    local tgt_hdg_deg = (target.heading_deg or 0.0) % 360.0
    local tgt_hdg_rad = math.rad(tgt_hdg_deg)

    local prox_floor = (not in_baffles) and M.proximity_floor(dist_ft, s) or 0.0

    -- Pillar 3: Narrowband LOFARgram integration (pulls steady machinery tonals out of broadband ocean static)
    if not in_baffles and snr_nb_db >= nb_min then
        local excess_nb = snr_nb_db - nb_min
        local int_rate = math.max(0.025, math.min(0.25, 0.045 + excess_nb * 0.015))
        c.tonal_integration = math.min(1.0, (c.tonal_integration or 0.0) + int_rate * dt)
    else
        c.tonal_integration = math.max(0.0, (c.tonal_integration or 0.0) - 0.12 * dt)
    end
    local tonal_ready = (not in_baffles) and (snr_nb_db >= nb_min) and ((c.tonal_integration or 0.0) >= 0.50)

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
        if cue_kind == "BALLAST" or cue_kind == "KNUCKLE" or cue_kind == "FLOW" or cue_kind == "TRIM" or cue_kind == "LAUNCH" or cue_kind == "MISSILE" or cue_kind == "PING" or cue_kind == "CAV" then
            cue_pillar = "operational"
        else
            cue_pillar = "transient"
        end
    elseif (target.cavitation or 0.0) > 0.05 then
        cue_kind, cue_pillar, cue_is_steady = "CAV", "operational", true
    elseif bd.flow_active and snr_bb_db >= wf_min then
        cue_kind, cue_pillar, cue_is_steady = "FLOW", "operational", true
    elseif bd.pumps_on and (snr_nb_db >= nb_min or snr_bb_db >= wf_min) then
        cue_kind, cue_pillar, cue_is_steady = "PUMP", "operational", true
        c.is_narrowband_line = true
    elseif (bd.degradation or 0.0) >= 0.15 and (snr_bb_db >= wf_min or snr_nb_db >= nb_min) then
        cue_kind, cue_pillar, cue_is_steady = "BEARING", "degradation", true
        c.is_narrowband_line = true
    elseif tonal_ready then
        cue_kind, cue_pillar, cue_is_steady = "TONAL", "narrowband", true
        c.is_narrowband_line = true
    end

    local cue_audible = (cue_kind ~= nil) and not in_baffles and (
        (cue_kind == "TONAL" or cue_kind == "PUMP" or cue_kind == "BEARING") and (snr_nb_db >= nb_min or snr_bb_db >= wf_min)
        or (snr_bb_db >= wf_min)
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
            local nb_scale = math.max(0.4, math.min(1.5, 0.65 + math.max(0.0, snr_nb_db - nb_min) * 0.08))
            local eff_scale = math.max(0.4, math.min(1.6, 0.65 + math.max(0.0, eff_snr_db - wf_min) * 0.08))
            local steady_rate = (cue_kind == "TONAL") and (0.012 * nb_scale) or (0.022 * eff_scale)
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
            local q = math.max(0.25, math.min(1.0, 0.35 + math.max(0.0, eff_snr_db - wf_min) * 0.04))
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
        if prox_floor > 0.0 and c.active and eff_snr_db >= wf_min and not in_baffles then
            c.holding_track = true
        end
    end

    -- Active development: focused narrowband beam + 3-Leg TMA (Leg 1 baseline, Leg 2 parallax, Leg 3 confirmation)
    local base_hold = s.leg_hold_sec or DEFAULT_SONAR.leg_hold_sec
    c.eff_leg_hold_sec = base_hold
    if c.active and is_focused and eff_snr_db >= focus_min and not in_baffles then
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

        -- 1. Acoustic Shortcut: Blade Rate (Turns for Knots) requires Leg 1 baseline + strong broadband propeller SNR (dB)
        local br_min_snr = s.blade_rate_min_snr_db or DEFAULT_SONAR.blade_rate_min_snr_db
        local br_min_kts = s.blade_rate_min_kts or DEFAULT_SONAR.blade_rate_min_kts
        local br_mult = s.blade_rate_hold_mult or DEFAULT_SONAR.blade_rate_hold_mult
        if (c.leg_count or 0) >= 1 and snr_bb_db >= br_min_snr and tgt_spd_kts >= br_min_kts then
            c.blade_rate_kts = tgt_spd_kts
        end
        local need_hold = (c.blade_rate_kts ~= nil) and (base_hold * br_mult) or base_hold
        c.eff_leg_hold_sec = need_hold

        -- 2. Narrowband beam listening gently improves bearing line up to focus_passive_cap
        local cap = s.focus_passive_cap or DEFAULT_SONAR.focus_passive_cap
        local cur_t = math.max(c.confidence or 0.0, c.target_confidence or 0.0)
        if cur_t < cap then
            local excess = math.max(0.0, eff_snr_db - focus_min)
            local rate = (s.focus_rate_per_sec or DEFAULT_SONAR.focus_rate_per_sec) * math.max(0.5, math.min(1.6, 0.70 + excess * 0.07))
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
                    local excess = math.max(0.0, eff_snr_db - focus_min)
                    local snr_scale = math.max(0.80, math.min(1.25, 0.85 + excess * 0.03))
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
    return eff_snr_db, across_layer, in_baffles, snr_nb_db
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
