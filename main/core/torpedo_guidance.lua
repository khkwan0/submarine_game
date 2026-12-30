-- Universal, class-agnostic Torpedo Guidance, Intercept Solver, Dual-Spool Wire Physics,
-- and Asymmetric Multi-Beam Phased-Array Nose Sonar Cone.
-- Shared identically by player-fired and AI-fired torpedoes.
local tma = require("main.core.tma")
local level_loader = require("main.levels.level_loader")

local M = {}

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function wrap_rad(a)
    return math.atan2(math.sin(a), math.cos(a))
end

-- Convert compass heading [0..360) (000=+Z North, 090=-X East) & speed_fps to world velocity (vx, vz)
function M.heading_to_vel(heading_deg, speed_fps)
    local yaw = -math.rad(heading_deg or 0.0)
    local spd = speed_fps or 0.0
    return math.sin(yaw) * spd, math.cos(yaw) * spd
end

-- Convert world delta (dx, dz) to compass bearing [0..360)
function M.world_bearing_deg(dx, dz)
    return (-math.deg(math.atan2(dx, dz))) % 360.0
end

-- Solve 3D lead-intercept point: |(P_t + V_t * t) - P_w| = v_w * t
-- Returns: intercept_pos (vector3), time_to_intercept (number), used_lead (bool)
function M.compute_intercept(torp_pos, torp_speed_fps, target_pos, target_vel, max_lead_sec)
    local vx = target_vel and target_vel.x or 0.0
    local vy = target_vel and target_vel.y or 0.0
    local vz = target_vel and target_vel.z or 0.0
    local v_t_sq = vx * vx + vy * vy + vz * vz
    local v_w = math.max(10.0, torp_speed_fps or 70.0)

    local rx = target_pos.x - torp_pos.x
    local ry = target_pos.y - torp_pos.y
    local rz = target_pos.z - torp_pos.z
    local dist = math.sqrt(rx * rx + ry * ry + rz * rz)

    if v_t_sq < 0.25 then
        return vmath.vector3(target_pos.x, target_pos.y, target_pos.z), dist / v_w, false
    end

    local a = v_t_sq - v_w * v_w
    local b = 2.0 * (rx * vx + ry * vy + rz * vz)
    local c = rx * rx + ry * ry + rz * rz

    local t_hit = nil
    if math.abs(a) < 1e-4 then
        if b < -1e-4 then
            t_hit = -c / b
        end
    else
        local disc = b * b - 4.0 * a * c
        if disc >= 0.0 then
            local sq = math.sqrt(disc)
            local t1 = (-b - sq) / (2.0 * a)
            local t2 = (-b + sq) / (2.0 * a)
            if t1 > 0.05 and t2 > 0.05 then
                t_hit = math.min(t1, t2)
            elseif t1 > 0.05 then
                t_hit = t1
            elseif t2 > 0.05 then
                t_hit = t2
            end
        end
    end

    if not t_hit or t_hit <= 0.0 then
        -- Target outrunning or no analytic closure: pursue closing projection
        t_hit = math.min(max_lead_sec or 180.0, dist / v_w)
    else
        t_hit = math.min(max_lead_sec or 240.0, t_hit)
    end

    return vmath.vector3(
        target_pos.x + vx * t_hit,
        clamp(target_pos.y + vy * t_hit, -2000.0, -25.0),
        target_pos.z + vz * t_hit
    ), t_hit, true
end

-- Build a firing solution snapshot from a submarine's TMA contact (strictly respecting what the sub actually knows!)
-- Returns a solution table:
--   { kind = "full" | "datum" | "bearing" | "blind",
--     target_id, confidence, stage,
--     x, y, z, vx, vy, vz, bearing_deg, range_ft, depth_ft }
function M.build_fire_control_solution(shooter_pos, shooter_hdg_deg, tc, target_reg, default_depth_ft)
    local def_dep = math.max(40.0, math.abs(default_depth_ft or (shooter_pos and shooter_pos.y) or 400.0))
    if not tc or not tc.active then
        local yaw = -math.rad(shooter_hdg_deg or 0.0)
        local run_ft = 9000.0
        return {
            kind = "blind",
            target_id = nil,
            confidence = 0.0,
            stage = "none",
            x = shooter_pos.x + math.sin(yaw) * run_ft,
            y = -def_dep,
            z = shooter_pos.z + math.cos(yaw) * run_ft,
            vx = 0.0, vy = 0.0, vz = 0.0,
            bearing_deg = (shooter_hdg_deg or 0.0) % 360.0,
            range_ft = run_ft,
            depth_ft = def_dep,
        }
    end

    local conf = tc.confidence or 0.0
    local stage = tc.stage or "waterfall"
    local has_kinematics = (tc.range_known == true) and (tc.course_known == true) and (tc.speed_known == true) and (tc.depth_known == true)
    local is_full = has_kinematics and ((stage == "solution") or (tc.color_kind == "active" and conf >= 0.65))
    local is_datum = (not is_full) and ((stage == "bubble") or (stage == "solution") or (tc.range_known == true) or (tc.range_estimated == true))

    -- Use live datum (for full/active solution, fire control tracks the contact's solution position + estimated motion)
    local dx_s = (tc.datum_x or shooter_pos.x) - shooter_pos.x
    local dz_s = (tc.datum_z or shooter_pos.z) - shooter_pos.z
    local brg = tc.bearing_deg or M.world_bearing_deg(dx_s, dz_s)

    if is_full then
        -- Full firing solution: bearing, range, course, speed, and depth
        local tx = tc.datum_x or (target_reg and target_reg.x) or shooter_pos.x
        local ty = tc.datum_y or (target_reg and target_reg.y) or -def_dep
        local tz = tc.datum_z or (target_reg and target_reg.z) or shooter_pos.z
        local est_hdg_deg = tc.est_heading_rad and (math.deg(tc.est_heading_rad) % 360.0)
            or (target_reg and target_reg.heading_deg) or 0.0
        local est_spd_fps = tc.est_speed_fps or ((target_reg and target_reg.speed_kts or 0.0) * 1.68781)
        local vx, vz = M.heading_to_vel(est_hdg_deg, est_spd_fps)
        local rng = math.sqrt((tx - shooter_pos.x)^2 + (tz - shooter_pos.z)^2)
        return {
            kind = "full",
            target_id = tc.id,
            label = tc.label,
            confidence = conf,
            stage = stage,
            x = tx, y = ty, z = tz,
            vx = vx, vy = 0.0, vz = vz,
            heading_deg = est_hdg_deg,
            speed_kts = est_spd_fps / 1.68781,
            bearing_deg = brg,
            range_ft = rng,
            depth_ft = math.max(30.0, math.abs(ty)),
        }
    elseif is_datum then
        -- Stage 2 bubble or range/bearing-only ping: approximate position, depth only if known, coarse or zero velocity lead
        local tx = tc.datum_x or shooter_pos.x
        local ty = (tc.depth_known == true and tc.datum_y) and tc.datum_y or -def_dep
        local tz = tc.datum_z or shooter_pos.z
        local vx, vz = 0.0, 0.0
        if tc.course_known and tc.speed_known and tc.est_heading_rad and tc.est_speed_fps then
            vx, vz = M.heading_to_vel(math.deg(tc.est_heading_rad) % 360.0, tc.est_speed_fps * 0.65)
        end
        local rng = math.sqrt((tx - shooter_pos.x)^2 + (tz - shooter_pos.z)^2)
        return {
            kind = "datum",
            target_id = tc.id,
            label = tc.label,
            confidence = conf,
            stage = stage,
            x = tx, y = ty, z = tz,
            vx = vx, vy = 0.0, vz = vz,
            bearing_deg = brg,
            range_ft = rng,
            depth_ft = math.max(30.0, math.abs(ty)),
        }
    else
        -- Stage 1 waterfall: bearing-only launch down the line of bearing at ordered search depth
        local yaw = -math.rad(brg)
        local run_ft = 9000.0
        return {
            kind = "bearing",
            target_id = tc.id,
            label = tc.label,
            confidence = conf,
            stage = stage,
            x = shooter_pos.x + math.sin(yaw) * run_ft,
            y = -def_dep,
            z = shooter_pos.z + math.cos(yaw) * run_ft,
            vx = 0.0, vy = 0.0, vz = 0.0,
            bearing_deg = brg,
            range_ft = run_ft,
            depth_ft = def_dep,
        }
    end
end

-- Point-to-segment minimum 3D distance (used for wire snag checks against passing vessels)
local function dist_point_to_segment(px, py, pz, ax, ay, az, bx, by, bz)
    local abx, aby, abz = bx - ax, by - ay, bz - az
    local ab_len2 = abx * abx + aby * aby + abz * abz
    if ab_len2 < 1.0 then
        local dx, dy, dz = px - ax, py - ay, pz - az
        return math.sqrt(dx * dx + dy * dy + dz * dz), 0.0
    end
    local t = ((px - ax) * abx + (py - ay) * aby + (pz - az) * abz) / ab_len2
    t = clamp(t, 0.0, 1.0)
    local cx, cy, cz = ax + abx * t, ay + aby * t, az + abz * t
    local dx, dy, dz = px - cx, py - cy, pz - cz
    return math.sqrt(dx * dx + dy * dy + dz * dz), t
end

-- Step Dual-Spool Wire Guidance physics:
--   1. Dual-spool payout (torpedo spool + tube spool) -> SPOOL EXHAUSTED
--   2. Shooter evasive maneuver stress (speed, sharp turn, rapid dive) -> MANEUVER SNAP
--   3. Bathymetry seafloor/seamount snag along wire path -> SEAFLOOR SNAG
--   4. Passing third-party vessel crossing the wire path -> VESSEL SNAG
function M.step_wire(wire, shooter, torp_pos, prev_torp_pos, level_state, all_objects, wire_spec, dt)
    if not wire or not wire.intact then
        return wire
    end
    local ws = wire_spec or {}
    local max_len = ws.max_length_ft or 36000.0
    wire.just_broke = false

    -- If firing submarine is gone/destroyed, wire breaks immediately
    if not shooter or shooter.destroyed then
        wire.intact = false
        wire.status = "SNAPPED"
        wire.break_reason = "PLATFORM LOST"
        wire.just_broke = true
        return wire
    end

    local sx, sy, sz = shooter.x or 0.0, shooter.y or -400.0, shooter.z or 0.0

    -- 1. Dual-spool wire payout: wire stays stationary in water, unspooling from both ends
    local torp_step = prev_torp_pos and vmath.length(torp_pos - prev_torp_pos) or 0.0
    local sub_step = 0.0
    if wire.prev_sub_x ~= nil then
        local dxs = sx - wire.prev_sub_x
        local dys = sy - wire.prev_sub_y
        local dzs = sz - wire.prev_sub_z
        sub_step = math.sqrt(dxs * dxs + dys * dys + dzs * dzs)
    end
    wire.prev_sub_x, wire.prev_sub_y, wire.prev_sub_z = sx, sy, sz
    wire.paid_out_ft = (wire.paid_out_ft or 0.0) + torp_step + sub_step * 0.85
    wire.remaining_ft = math.max(0.0, max_len - wire.paid_out_ft)
    wire.straight_dist_ft = math.sqrt((torp_pos.x - sx)^2 + (torp_pos.y - sy)^2 + (torp_pos.z - sz)^2)

    if wire.remaining_ft <= 0.0 then
        wire.intact = false
        wire.status = "EXHAUSTED"
        wire.break_reason = "SPOOL EXHAUSTED"
        wire.stress = 0.0
        wire.just_broke = true
        return wire
    end

    -- 2. Submarine evasive maneuver tension (sharp turn, rapid dive, or sprint pulls wire across tube mouth)
    local spd_kts = math.abs(shooter.speed_kts or 0.0)
    local turn_dps = math.abs(shooter.turn_rate_dps or 0.0)
    local pitch_deg = math.abs(shooter.pitch_deg or 0.0)
    local max_spd = ws.max_sub_speed_kts or 16.5
    local max_turn = ws.max_sub_turn_dps or 3.2
    local max_pitch = ws.max_sub_pitch_deg or 16.0
    local break_sec = ws.break_stress_sec or 4.5

    local strain_rate = 0.0
    if spd_kts > max_spd then
        strain_rate = strain_rate + ((spd_kts - max_spd) / 6.0) * 1.15
    end
    if turn_dps > max_turn then
        strain_rate = strain_rate + ((turn_dps - max_turn) / 3.0) * 1.10
    end
    if pitch_deg > max_pitch then
        strain_rate = strain_rate + ((pitch_deg - max_pitch) / 10.0) * 0.85
    end
    -- Additional sharp angle pull if submarine turns hard at moderate speed (> 10 kts)
    if spd_kts > 10.0 and turn_dps > max_turn * 0.8 then
        local brg_to_torp = M.world_bearing_deg(torp_pos.x - sx, torp_pos.z - sz)
        local rel_aft = math.abs(tma.angle_diff_deg(brg_to_torp, shooter.heading_deg or 0.0))
        if rel_aft > 120.0 then
            strain_rate = strain_rate + 0.45
        end
    end

    local snag_reason = nil
    -- 3. Seafloor / seamount contour snag check along the wire span (only after torpedo has cleared 400 ft)
    if wire.straight_dist_ft > 400.0 and level_state then
        local clear_ft = ws.snag_clearance_ft or 35.0
        for s_idx = 1, 4 do
            local f = s_idx / 5.0
            local mx = sx + (torp_pos.x - sx) * f
            local my = sy + (torp_pos.y - sy) * f
            local mz = sz + (torp_pos.z - sz) * f
            local wire_depth_ft = math.abs(my)
            local floor_ft = level_loader.get_sea_floor_ft(level_state, mx, mz)
            if wire_depth_ft >= (floor_ft - clear_ft) then
                strain_rate = strain_rate + 2.4
                snag_reason = "SEAFLOOR SNAG"
                break
            end
        end
    end

    -- 4. Passing vessel snag check (another ship/sub crosses between shooter and torpedo)
    if wire.straight_dist_ft > 500.0 and all_objects then
        local v_snag = ws.vessel_snag_dist_ft or 90.0
        for oid, obj in pairs(all_objects) do
            if oid ~= shooter.id and not obj.destroyed and (obj.kind == "SUB" or obj.kind == "SHIP") and obj.x and obj.z then
                local d_seg, t_seg = dist_point_to_segment(
                    obj.x, obj.y or -400.0, obj.z,
                    sx, sy, sz,
                    torp_pos.x, torp_pos.y, torp_pos.z
                )
                -- Only counts as crossing BETWEEN shooter and torpedo (not sitting at shooter or target impact)
                if t_seg > 0.08 and t_seg < 0.92 and d_seg <= v_snag then
                    wire.intact = false
                    wire.status = "SNAPPED"
                    wire.break_reason = "VESSEL SNAG"
                    wire.stress = 1.0
                    wire.just_broke = true
                    return wire
                end
            end
        end
    end

    if strain_rate > 0.0 then
        wire.stress = clamp((wire.stress or 0.0) + (strain_rate / break_sec) * dt, 0.0, 1.0)
        wire.status = (wire.stress >= 0.35) and "STRAIN" or "INTACT"
        if wire.stress >= 1.0 then
            wire.intact = false
            wire.status = "SNAPPED"
            wire.break_reason = snag_reason or "MANEUVER SNAP"
            wire.just_broke = true
            return wire
        end
    else
        wire.stress = math.max(0.0, (wire.stress or 0.0) - 0.35 * dt)
        wire.status = (wire.stress >= 0.35) and "STRAIN" or "INTACT"
    end

    return wire
end

-- Evaluate the torpedo's forward-facing asymmetric phased-array nose sonar cone:
--   - Forward-pointing wedge (+Z local), blind aft
--   - Asymmetric horizontal vs vertical FOV (e.g. 40° H x 20° V)
--   - Electronically steered multi-beam sub-beams (h_beam 1..9, v_beam 1..3)
--   - Range vs angle taper (strongest dead-ahead, tapers toward cone edge)
--   - Passive + Active physics with thermocline attenuation & decoy seduction
-- Returns: detections_list, best_target, cm_alert
function M.evaluate_seeker_cone(torp_pos, torp_rot, sonar_spec, active_on, layer_ft, candidates, ignored_ids)
    local s = sonar_spec or {}
    local hfov_half = math.rad((s.hfov_deg or 40.0) * 0.5)
    local vfov_half = math.rad((s.vfov_deg or 20.0) * 0.5)
    local n_h = math.max(1, s.sub_beams_h or 9)
    local n_v = math.max(1, s.sub_beams_v or 3)
    local act_max = s.active_max_range_ft or 4800.0
    local pas_max = s.passive_max_range_ft or 3600.0
    local edge_taper = s.edge_range_taper or 0.52
    local lyr = layer_ft or 300.0
    local lyr_act = s.layer_atten_active or 0.52
    local lyr_pas = s.layer_atten_passive or 0.40
    local decoy_gain = s.decoy_seduction_gain or 2.4

    local inv_rot = vmath.conj(torp_rot)
    local torp_depth = math.abs(torp_pos.y)
    local detections = {}
    local best_target = nil
    local best_score = 0.0
    local cm_alert = false

    for i = 1, #candidates do
        local cand = candidates[i]
        local delta = cand.pos - torp_pos
        local dist = vmath.length(delta)
        if dist > 1.0 and dist <= math.max(act_max, pas_max) * 1.15 then
            -- Transform into torpedo local coordinates (+Z forward nose, +X port, +Y up)
            local lp = vmath.rotate(inv_rot, delta)
            if lp.z > 0.0 then
                local horiz = math.sqrt(lp.x * lp.x + lp.z * lp.z)
                local az = math.atan2(-lp.x, lp.z) -- +starboard, -port
                local el = math.atan2(lp.y, math.max(0.001, horiz)) -- +up, -down
                local nx = az / math.max(0.01, hfov_half)
                local ny = el / math.max(0.01, vfov_half)
                local r_cone = math.sqrt(nx * nx + ny * ny)
                if r_cone <= 1.0 then
                    -- Range vs angle rolloff: longest dead-ahead, tapers toward cone edges
                    local taper = 1.0 - (1.0 - edge_taper) * (r_cone ^ 1.5)
                    local c_depth = math.abs(cand.pos.y)
                    local across_layer = (torp_depth < lyr and c_depth > lyr) or (torp_depth > lyr and c_depth < lyr)

                    local act_eff_rng = active_on and (act_max * taper * (across_layer and lyr_act or 1.0)) or 0.0
                    local pas_noise_db = cand.noise_db or 100.0
                    -- Louder targets & decoys (dB re 1 uPa @ 1 m) are heard further passively; quiet natural-circ subs (~94 dB) require close range or active ping
                    local noise_scale = clamp(0.35 + (pas_noise_db - 94.0) * 0.022, 0.28, 1.40)
                    local pas_eff_rng = pas_max * taper * (across_layer and lyr_pas or 1.0) * noise_scale

                    local det_active = active_on and (dist <= act_eff_rng)
                    local det_passive = (dist <= pas_eff_rng)

                    if det_active or det_passive then
                        local h_beam = clamp(math.floor(((nx + 1.0) * 0.5) * n_h) + 1, 1, n_h)
                        local v_beam = clamp(math.floor(((ny + 1.0) * 0.5) * n_v) + 1, 1, n_v)
                        local brg = M.world_bearing_deg(delta.x, delta.z)
                        local is_decoy = (cand.kind == "DECOY")
                        local is_ignored = (ignored_ids ~= nil) and (ignored_ids[cand.id] == true)

                        -- Signal strength combines mode, angle centering, and acoustic strength (dB)
                        local mode_str = det_active and (1.15 * (1.0 - 0.5 * dist / math.max(1.0, act_eff_rng))) or 0.0
                        local pas_norm = clamp((pas_noise_db - 86.0) / 38.0, 0.20, 1.60)
                        local pas_str = det_passive and (pas_norm * (1.0 - 0.5 * dist / math.max(1.0, pas_eff_rng))) or 0.0
                        local signal = math.max(mode_str, pas_str) * taper
                        local score = (is_decoy and (decoy_gain * (0.65 + signal)) or (0.85 + signal)) / (dist + 180.0)
                        if cand.kind == "SHIP" then
                            score = score * 1.15
                        end

                        -- Onboard computer CM hint: stationary + intense broadband signature flags as suspected decoy
                        local is_cm_suspect = is_decoy
                        if is_cm_suspect then
                            cm_alert = true
                        end

                        local det = {
                            id = cand.id,
                            kind = cand.kind,
                            faction = cand.faction,
                            label = cand.label or cand.kind,
                            x = cand.pos.x,
                            y = cand.pos.y,
                            z = cand.pos.z,
                            vel = cand.vel,
                            bearing_deg = brg,
                            rel_az_deg = math.deg(az),
                            rel_el_deg = math.deg(el),
                            range_ft = dist,
                            h_beam = h_beam,
                            v_beam = v_beam,
                            signal = clamp(signal, 0.1, 1.0),
                            det_mode = det_active and "ACTIVE" or "PASSIVE",
                            is_cm_suspect = is_cm_suspect,
                            ignored = is_ignored,
                            is_locked = false,
                            score = score,
                        }
                        detections[#detections + 1] = det

                        if not is_ignored and score > best_score then
                            best_score = score
                            best_target = det
                        end
                    end
                end
            end
        end
    end

    if best_target then
        best_target.is_locked = true
    end

    table.sort(detections, function(a, b)
        return (a.score or 0.0) > (b.score or 0.0)
    end)

    return detections, best_target, cm_alert
end

-- Compute steering heading (yaw in rad) and target depth for autonomous search or re-attack patterns
function M.compute_search_goal(search_state, cur_pos, cur_yaw, search_spec, dt)
    local ss = search_spec or {}
    local pattern = search_state.pattern or ss.default_pattern or "snake"
    search_state.phase = (search_state.phase or 0.0) + dt

    if search_state.reattack_timer and search_state.reattack_timer > 0.0 then
        -- Re-attack pullout: turn away briefly to open geometry, then swing back onto last seen datum
        search_state.reattack_timer = math.max(0.0, search_state.reattack_timer - dt)
        local pull_yaw = (search_state.reattack_base_yaw or cur_yaw) + (search_state.reattack_sign or 1.0) * math.rad(115.0)
        return pull_yaw, search_state.depth_ft or math.abs(cur_pos.y)
    end

    if pattern == "circle" then
        -- Circle/orbit sweep around the enable point (or current center)
        local cx = search_state.center_x or cur_pos.x
        local cz = search_state.center_z or cur_pos.z
        local dx = cx - cur_pos.x
        local dz = cz - cur_pos.z
        local d = math.sqrt(dx * dx + dz * dz)
        local orbit_r = 1200.0
        local to_center = math.atan2(dx, dz)
        local dir_sign = search_state.circle_sign or 1.0
        if d > orbit_r * 1.45 then
            return to_center, search_state.depth_ft or math.abs(cur_pos.y)
        end
        local tangent = to_center + dir_sign * math.rad(90.0)
        local radial_pull = clamp((d - orbit_r) / orbit_r, -0.75, 0.75)
        local goal_yaw = tangent - dir_sign * radial_pull
        return goal_yaw, search_state.depth_ft or math.abs(cur_pos.y)
    else
        -- Snake search: "S" weave sweeping the narrow forward cone across a wide patch of ocean
        local amp = math.rad(ss.snake_amplitude_deg or 32.0)
        local period = math.max(4.0, ss.snake_period_sec or 14.0)
        local base_yaw = search_state.base_yaw or cur_yaw
        local weave = math.sin((search_state.phase / period) * math.pi * 2.0) * amp
        return wrap_rad(base_yaw + weave), search_state.depth_ft or math.abs(cur_pos.y)
    end
end

return M
