-- Directional Bow Sonar Frustum geometry, multi-beam digital receive & acoustic power model
-- Shared class-agnostic module used by submarine scripts, ping_sphere, game_controller, and HUD.
local M = {}

local BASE_BOW_FLIP = vmath.quat_rotation_y(math.pi)

-- Speed of sound in seawater: ~1,500 m/s = 4,921.26 ft/s (1 Defold unit = 1 ft)
M.SOUND_SPEED_FPS = 4921.26

M.DEFAULT_ACTIVE_SONAR = {
    omni_enabled = false,
    directional_enabled = true,
    bow_dome_local = vmath.vector3(0.0, 0.0, -70.0),
    omni_range_ft = 24000.0,
    directional_base_range_ft = 30000.0,
    hfov_min_deg = 3.0,
    hfov_max_deg = 120.0,
    hfov_default_deg = 30.0,
    vfov_min_deg = 15.0,
    vfov_max_deg = 45.0,
    vfov_default_deg = 25.0,
    max_swivel_az_deg = 130.0,
    max_swivel_el_deg = 45.0,
    digital_receive_beams = 48,
    sidelobe_range_ratio = 0.22,
}

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

-- Clamp azimuth/elevation swivel and HFOV/VFOV strictly within a submarine's active_sonar limits
function M.clamp_params(cfg, az_deg, el_deg, hfov_deg, vfov_deg)
    local s = cfg or M.DEFAULT_ACTIVE_SONAR
    local max_az = s.max_swivel_az_deg or M.DEFAULT_ACTIVE_SONAR.max_swivel_az_deg
    local max_el = s.max_swivel_el_deg or M.DEFAULT_ACTIVE_SONAR.max_swivel_el_deg
    local hmin = s.hfov_min_deg or M.DEFAULT_ACTIVE_SONAR.hfov_min_deg
    local hmax = s.hfov_max_deg or M.DEFAULT_ACTIVE_SONAR.hfov_max_deg
    local vmin = s.vfov_min_deg or M.DEFAULT_ACTIVE_SONAR.vfov_min_deg
    local vmax = s.vfov_max_deg or M.DEFAULT_ACTIVE_SONAR.vfov_max_deg
    return clamp(az_deg or 0.0, -max_az, max_az),
           clamp(el_deg or 0.0, -max_el, max_el),
           clamp(hfov_deg or s.hfov_default_deg or 30.0, hmin, hmax),
           clamp(vfov_deg or s.vfov_default_deg or 25.0, vmin, vmax)
end

-- World-space position of the submarine's bow sonar dome
function M.bow_dome_world_pos(sub_pos, sub_rot, sub_scale, bow_dome_local)
    local offset = bow_dome_local or M.DEFAULT_ACTIVE_SONAR.bow_dome_local
    local scaled = vmath.mul_per_elem(offset, sub_scale or vmath.vector3(1.0, 1.0, 1.0))
    return sub_pos + vmath.rotate(sub_rot, scaled)
end

-- World-space rotation quaternion of a bow-mounted swiveled frustum.
-- Local +Z points along beam forward axis, +Y along beam up, +X along beam port (right-handed).
-- Positive az_deg swivels to starboard (clockwise from above); positive el_deg tilts upward (+Y).
function M.beam_world_rotation(sub_rot, az_deg, el_deg)
    local bow_rot = sub_rot * BASE_BOW_FLIP
    local q_az = vmath.quat_rotation_y(-math.rad(az_deg or 0.0))
    local q_el = vmath.quat_rotation_x(-math.rad(el_deg or 0.0))
    return bow_rot * q_az * q_el
end

-- Compute the required (az_deg, el_deg) relative to a submarine's bow to aim at target_pos,
-- clamped to the submarine's mechanical/electronic swivel limits.
function M.slew_to_world_pos(sub_rot, dome_pos, target_pos, max_az_deg, max_el_deg)
    local bow_rot = sub_rot * BASE_BOW_FLIP
    local delta = target_pos - dome_pos
    local local_dir = vmath.rotate(vmath.conj(bow_rot), delta)
    local horiz = math.sqrt(local_dir.x * local_dir.x + local_dir.z * local_dir.z)
    -- In bow_rot local space: +Z is bow forward, +X is port, -X is starboard, +Y is up
    local raw_az = math.deg(math.atan2(-local_dir.x, local_dir.z))
    local raw_el = math.deg(math.atan2(local_dir.y, math.max(0.001, horiz)))
    local lim_az = max_az_deg or M.DEFAULT_ACTIVE_SONAR.max_swivel_az_deg
    local lim_el = max_el_deg or M.DEFAULT_ACTIVE_SONAR.max_swivel_el_deg
    local clamped = (math.abs(raw_az) > lim_az) or (math.abs(raw_el) > lim_el)
    return clamp(raw_az, -lim_az, lim_az), clamp(raw_el, -lim_el, lim_el), clamped
end

-- Compute directional detection range & return quality multiplier from HFOV/VFOV energy concentration.
-- Reference beam: 30 deg x 25 deg (750 deg^2) -> 1.0x base range.
-- Narrow telephoto (3 deg x 15 deg) concentrates energy for ~1.57x range; ultra-wide (120 deg x 45 deg) -> ~0.72x.
function M.effective_range_ft(cfg, mode, hfov_deg, vfov_deg)
    local s = cfg or M.DEFAULT_ACTIVE_SONAR
    if mode == "omni" then
        return s.omni_range_ft or M.DEFAULT_ACTIVE_SONAR.omni_range_ft
    end
    local base = s.directional_base_range_ft or M.DEFAULT_ACTIVE_SONAR.directional_base_range_ft
    local omega_ref = 30.0 * 25.0
    local omega = math.max(15.0, (hfov_deg or 30.0) * (vfov_deg or 25.0))
    local gain = clamp((omega_ref / omega) ^ 0.16, 0.70, 1.75)
    return base * gain
end

-- Effective number of simultaneous digital receive frustums spanning the illuminated pulse
-- (capped by physical aperture floor ~1.5 deg per receive beam, up to the boat's digital_receive_beams)
function M.active_receive_beams(cfg, hfov_deg)
    local s = cfg or M.DEFAULT_ACTIVE_SONAR
    local max_rx = s.digital_receive_beams or M.DEFAULT_ACTIVE_SONAR.digital_receive_beams
    local h = math.max(1.5, hfov_deg or 30.0)
    local by_aperture = math.max(1, math.floor(h / 1.5 + 0.5))
    return math.min(max_rx, by_aperture)
end

-- Test whether world point `target_pos` (with optional hull padding `pad_ft`) lies inside a camera frustum.
-- Returns:
--   inside (bool), dist_ft (number), nx ([-1..1] horiz), ny ([-1..1] vert),
--   rx_beam_idx (1..N digital receive frustum index, or nil), quality ([0.35..1.0])
function M.test_frustum(origin, beam_rot, hfov_deg, vfov_deg, max_range_ft, target_pos, pad_ft, receive_beams)
    local delta = target_pos - origin
    local dist = vmath.length(delta)
    if max_range_ft and dist > (max_range_ft + (pad_ft or 0.0)) then
        return false, dist, 0.0, 0.0, nil, 0.0
    end
    local lp = vmath.rotate(vmath.conj(beam_rot), delta)
    local pad = pad_ft or 0.0
    if lp.z <= -pad then
        return false, dist, 0.0, 0.0, nil, 0.0
    end
    local z_eff = math.max(1.0, lp.z)
    local tan_h = math.tan(math.rad(clamp(hfov_deg or 30.0, 1.0, 165.0) * 0.5))
    local tan_v = math.tan(math.rad(clamp(vfov_deg or 25.0, 1.0, 165.0) * 0.5))
    local half_w = z_eff * tan_h
    local half_h = z_eff * tan_v
    if math.abs(lp.x) > (half_w + pad) or math.abs(lp.y) > (half_h + pad) then
        return false, dist, lp.x / math.max(0.001, half_w), lp.y / math.max(0.001, half_h), nil, 0.0
    end
    local nx = clamp(-lp.x / math.max(0.001, half_w), -1.0, 1.0) -- -1 port .. +1 starboard
    local ny = clamp( lp.y / math.max(0.001, half_h), -1.0, 1.0) -- -1 down .. +1 up
    local n_rx = math.max(1, receive_beams or 1)
    local u = (nx + 1.0) * 0.5
    local rx_idx = clamp(math.floor(u * n_rx) + 1, 1, n_rx)

    -- Return quality: digital multi-beam receive preserves sharp bearing across wide pulses,
    -- while narrower transmit beam + shorter range + centered elevation boost echo SNR.
    local edge_k = 1.0 - 0.18 * math.max(math.abs(nx), math.abs(ny))
    local range_k = max_range_ft and clamp(1.05 - 0.45 * (dist / math.max(1.0, max_range_ft)), 0.45, 1.0) or 1.0
    local focus_k = clamp(0.82 + 0.18 * (1.0 - clamp(((hfov_deg or 30.0) - 3.0) / 117.0, 0.0, 1.0)), 0.80, 1.0)
    local quality = clamp(edge_k * range_k * focus_k, 0.35, 1.0)
    return true, dist, nx, ny, rx_idx, quality
end

-- Evaluate counter-detection when an active ping is transmitted.
-- Returns: heard (bool), is_main_lobe (bool), strength ([0..1])
function M.counter_detection(ping, listener_pos)
    local origin = ping.origin or vmath.vector3(ping.x or 0.0, ping.y or -400.0, ping.z or 0.0)
    local det_range = ping.max_range_ft or 30000.0
    local counter_range = det_range * 2.0 -- active pings carry ~2x one-way detection range

    if ping.mode ~= "directional" or not ping.beam_rot then
        local dist = vmath.length(listener_pos - origin)
        if dist <= counter_range then
            local k = clamp(1.0 - 0.4 * (dist / math.max(1.0, counter_range)), 0.45, 1.0)
            return true, true, k
        end
        return false, false, 0.0
    end

    local inside, dist = M.test_frustum(
        origin,
        ping.beam_rot,
        ping.hfov_deg or 30.0,
        ping.vfov_deg or 25.0,
        counter_range,
        listener_pos,
        80.0,
        1
    )
    if inside then
        local k = clamp(1.0 - 0.35 * (dist / math.max(1.0, counter_range)), 0.55, 1.0)
        return true, true, k
    end

    -- Outside main beam: only weak acoustic sidelobes at a fraction of counter-detection range
    local sl_ratio = ping.sidelobe_range_ratio or M.DEFAULT_ACTIVE_SONAR.sidelobe_range_ratio
    local sl_range = counter_range * sl_ratio
    if dist <= sl_range then
        local k = clamp(0.45 * (1.0 - dist / math.max(1.0, sl_range)), 0.15, 0.45)
        return true, false, k
    end
    return false, false, 0.0
end

-- World compass bearing [0..360) and pitch angle [-90..+90] of a beam rotation quaternion
function M.beam_compass_and_pitch(beam_rot)
    local fwd = vmath.rotate(beam_rot, vmath.vector3(0.0, 0.0, 1.0))
    local brg = (-math.deg(math.atan2(fwd.x, fwd.z))) % 360.0
    local horiz = math.sqrt(fwd.x * fwd.x + fwd.z * fwd.z)
    local pitch = math.deg(math.atan2(fwd.y, math.max(0.0001, horiz)))
    return brg, pitch, fwd
end

return M
