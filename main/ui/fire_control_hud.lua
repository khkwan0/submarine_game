-- Fire Control Operator Display:
--   1. Top-Down Tactical Plot (Geo-Plot): high-resolution (384x384) anti-aliased battlespace map,
--      draggable by its header/footer bar, initially docked near the top left of the timer.
--      Shows own sub, seamount contours, tracked contact estimates & track vectors, friendly torpedoes,
--      guidance wire, predicted intercept paths, torpedo forward sonar search cones,
--      torpedo sonar detections/gates, and click-to-steer manual waypoints.
--   2. Torpedo Fire Control & Telemetry Panel: course, speed, depth, fuel/run time, wire status
--      & strain alerts, phase/mode indicators, two-way seeker detections & CM alerts, plus live
--      mid-run wire commands (speed profile, sonar mode, search pattern, depth, steer, CM veto, cut wire).
local registry = require("main.core.registry")

local M = {}

local PLOT_SCALES_YD = { 2000, 5000, 10000, 20000 }
local MAP_PX = 384 -- High-DPI 384x384 anti-aliased tactical Geo-Plot texture

-- Initial position offsets from top-right (cleanly to the left of timer_bg)
local GEO_RIGHT_MARGIN = 233.0
local GEO_TOP_MARGIN   = 116.0
local GEO_PANEL_W = 180.0
local GEO_PANEL_H = 208.0
local GEO_MAP_SZ  = 166.0

local function geo_init_pos()
    return vmath.vector3(gui.get_width() - GEO_RIGHT_MARGIN, gui.get_height() - GEO_TOP_MARGIN, 0)
end

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function smoothstep(edge0, edge1, x)
    local t = (x - edge0) / (edge1 - edge0)
    if t < 0.0 then t = 0.0 elseif t > 1.0 then t = 1.0 end
    return t * t * (3.0 - 2.0 * t)
end

local function make_btn(parent, x, y, w, h, text, scale, bg_col, txt_col)
    local box = gui.new_box_node(vmath.vector3(x, y, 0), vmath.vector3(w, h, 0))
    gui.set_color(box, bg_col or vmath.vector4(0.06, 0.20, 0.28, 0.92))
    if parent then gui.set_parent(box, parent) end
    local lbl = gui.new_text_node(vmath.vector3(0, 0, 0), text or "")
    gui.set_font(lbl, "default")
    local s = scale or 0.56
    gui.set_scale(lbl, vmath.vector3(s, s, 1.0))
    gui.set_color(lbl, txt_col or vmath.vector4(0.86, 0.96, 1.0, 0.96))
    gui.set_parent(lbl, box)
    return box, lbl
end

local function get_friendly_torpedoes()
    local out = {}
    local tlist = _G.active_torpedoes or {}
    for i = 1, #tlist do
        if tlist[i].owner == "sub" and tlist[i].id then
            out[#out + 1] = tlist[i]
        end
    end
    return out
end

local function get_selected_torp(state)
    local list = get_friendly_torpedoes()
    if #list == 0 then
        state.selected_id = nil
        _G.selected_fc_torp_id = nil
        return nil, nil, 0, 0
    end
    local sel_id = state.selected_id or _G.selected_fc_torp_id
    if (_G.focus_kind == "torpedo") and _G.active_torpedo then
        for i = 1, #list do
            if list[i].id == _G.active_torpedo then
                sel_id = _G.active_torpedo
                break
            end
        end
    end
    local sel_idx = 1
    for i = 1, #list do
        if list[i].id == sel_id then
            sel_idx = i
            break
        end
    end
    local te = list[sel_idx]
    state.selected_id = te.id
    _G.selected_fc_torp_id = te.id
    local tel_rec = _G.torpedo_telemetry and _G.torpedo_telemetry[te.id]
    local view = tel_rec and tel_rec.fc or nil
    if (_G.focus_kind == "torpedo") and (_G.active_torpedo == te.id) and tel_rec and tel_rec.live then
        view = tel_rec.live
    end
    return te, view, sel_idx, #list
end

-- ============================================================================
-- High-Resolution Anti-Aliased Dirty-Row Canvas (384x384)
-- Pre-bakes crisp SDF range rings, compass ticks & crosshairs once at init;
-- each frame only restores & re-packs rows touched by dynamic tactical overlays.
-- ============================================================================

local function pack_row(r, g, b, a, row_idx, sz)
    local start_i = row_idx * sz + 1
    local t = {}
    for k = 0, sz - 1 do
        local idx = start_i + k
        t[k + 1] = string.char(r[idx], g[idx], b[idx], a[idx])
    end
    return table.concat(t)
end

local function new_canvas(sz)
    local n = sz * sz
    local br, bg, bb, ba = {}, {}, {}, {}
    local cr, cg, cb, ca = {}, {}, {}, {}
    local half = (sz - 1) * 0.5
    local max_r = half - 8.0

    -- Pre-bake crisp SDF anti-aliased static radar/geo-plot backdrop once
    for y = 0, sz - 1 do
        local dy = y - half
        local row_off = y * sz
        local is_border_y = (y == 0 or y == sz - 1)
        for x = 0, sz - 1 do
            local dx = x - half
            local idx = row_off + x + 1
            local dist = math.sqrt(dx * dx + dy * dy)

            -- Deep naval tactical background with subtle inside-ring tint
            local inside = 1.0 - smoothstep(max_r - 1.0, max_r + 1.0, dist)
            local r = 4.0 + 2.0 * inside
            local g = 14.0 + 4.0 * inside
            local b = 20.0 + 6.0 * inside

            -- Subtle 1-px outer box frame
            if is_border_y or x == 0 or x == sz - 1 then
                r, g, b = 22.0, 62.0, 78.0
            else
                -- Dashed N-S and E-W crosshairs inside the outer ring
                if dist <= max_r - 2.0 then
                    local ax = math.abs(dx)
                    local ay = math.abs(dy)
                    if ax <= 1.2 and ((math.floor(y / 6) % 2) == 0) then
                        local w = (1.0 - smoothstep(0.25, 1.15, ax)) * 0.42
                        r = r + (34.0 - r) * w
                        g = g + (102.0 - g) * w
                        b = b + (126.0 - b) * w
                    end
                    if ay <= 1.2 and ((math.floor(x / 6) % 2) == 0) then
                        local w = (1.0 - smoothstep(0.25, 1.15, ay)) * 0.42
                        r = r + (34.0 - r) * w
                        g = g + (102.0 - g) * w
                        b = b + (126.0 - b) * w
                    end
                end

                -- 4 razor-sharp anti-aliased continuous range rings (25%, 50%, 75%, 100%)
                for ri = 1, 4 do
                    local rr = max_r * (ri * 0.25)
                    local rd = math.abs(dist - rr)
                    local half_w = (ri == 4) and 0.95 or 0.65
                    if rd < half_w + 1.0 then
                        local w = 1.0 - smoothstep(half_w - 0.35, half_w + 0.75, rd)
                        local alpha = (ri == 4) and 0.78 or 0.44
                        local k = w * alpha
                        local tr = (ri == 4) and 58.0 or 38.0
                        local tg = (ri == 4) and 156.0 or 118.0
                        local tb = (ri == 4) and 188.0 or 144.0
                        r = r + (tr - r) * k
                        g = g + (tg - g) * k
                        b = b + (tb - b) * k
                    end
                end

                -- Crisp outer compass tick marks every 15 degrees (longer at 45/90 deg)
                if dist >= max_r - 9.0 and dist <= max_r + 1.5 then
                    local deg = (math.deg(math.atan2(dx, -dy))) % 360.0
                    local nearest15 = math.floor(deg / 15.0 + 0.5) * 15.0
                    local ang_err = math.abs(deg - nearest15)
                    local arc_err = math.rad(ang_err) * dist
                    if arc_err < 1.35 then
                        local is_card = ((nearest15 % 90) == 0)
                        local is_45 = ((nearest15 % 45) == 0)
                        local tick_len = is_card and 8.5 or (is_45 and 6.0 or 3.5)
                        if dist >= max_r - tick_len then
                            local w = (1.0 - smoothstep(0.35, 1.25, arc_err)) * (is_card and 0.85 or (is_45 and 0.65 or 0.45))
                            r = r + (86.0 - r) * w
                            g = g + (196.0 - g) * w
                            b = b + (226.0 - b) * w
                        end
                    end
                end
            end

            local ir = math.min(255, math.floor(r + 0.5))
            local ig = math.min(255, math.floor(g + 0.5))
            local ib = math.min(255, math.floor(b + 0.5))
            br[idx], bg[idx], bb[idx], ba[idx] = ir, ig, ib, 240
            cr[idx], cg[idx], cb[idx], ca[idx] = ir, ig, ib, 240
        end
    end

    local base_rows = {}
    local cur_rows = {}
    for y = 0, sz - 1 do
        local s = pack_row(br, bg, bb, ba, y, sz)
        base_rows[y + 1] = s
        cur_rows[y + 1] = s
    end

    return {
        sz = sz,
        half = half,
        max_r = max_r,
        br = br, bg = bg, bb = bb, ba = ba,
        r = cr, g = cg, b = cb, a = ca,
        base_rows = base_rows,
        cur_rows = cur_rows,
        dirty_list = {},
        dirty_seen = {},
        prev_dirty_rows = {},
        dirty_rows = {},
    }
end

local function reset_canvas(c)
    local br, bg, bb = c.br, c.bg, c.bb
    local r, g, b = c.r, c.g, c.b
    local dlist = c.dirty_list
    local dseen = c.dirty_seen
    for i = 1, #dlist do
        local idx = dlist[i]
        r[idx] = br[idx]
        g[idx] = bg[idx]
        b[idx] = bb[idx]
        dseen[idx] = nil
        dlist[i] = nil
    end
    local base_rows = c.base_rows
    local cur_rows = c.cur_rows
    for row_idx in pairs(c.prev_dirty_rows) do
        cur_rows[row_idx + 1] = base_rows[row_idx + 1]
    end
    c.prev_dirty_rows = {}
    c.dirty_rows = {}
end

local function blend_px_int(c, ix, iy, cr, cg, cb, alpha)
    if alpha <= 0.004 then return end
    local sz = c.sz
    if ix < 1 or ix >= sz - 1 or iy < 1 or iy >= sz - 1 then return end
    local idx = iy * sz + ix + 1
    if not c.dirty_seen[idx] then
        c.dirty_seen[idx] = true
        c.dirty_list[#c.dirty_list + 1] = idx
    end
    c.dirty_rows[iy] = true
    local a = (alpha > 1.0) and 1.0 or alpha
    local inv = 1.0 - a
    c.r[idx] = math.min(255, math.floor(c.r[idx] * inv + cr * a + 0.5))
    c.g[idx] = math.min(255, math.floor(c.g[idx] * inv + cg * a + 0.5))
    c.b[idx] = math.min(255, math.floor(c.b[idx] * inv + cb * a + 0.5))
end

-- Subpixel anti-aliased line (distance-based capsule AA, razor sharp at any angle & thickness)
local function draw_line_aa(c, x0, y0, x1, y1, cr, cg, cb, alpha, width, dashed)
    local dx = x1 - x0
    local dy = y1 - y0
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 0.25 then
        blend_px_int(c, math.floor(x0 + 0.5), math.floor(y0 + 0.5), cr, cg, cb, alpha)
        return
    end
    local ux, uy = dx / len, dy / len
    local nx, ny = -uy, ux
    local half_w = (width or 1.2) * 0.5
    local span = math.ceil(half_w + 1.0)
    local steps = math.max(1, math.ceil(len * 1.15))
    local step_len = len / steps
    for i = 0, steps do
        local along = i * step_len
        if (not dashed) or ((math.floor(along / 7.0) % 2) == 0) then
            local px = x0 + ux * along
            local py = y0 + uy * along
            local ix0 = math.floor(px + 0.5)
            local iy0 = math.floor(py + 0.5)
            for oy = -span, span do
                local iy = iy0 + oy
                local dpy = iy - py
                for ox = -span, span do
                    local ix = ix0 + ox
                    local dpx = ix - px
                    local perp = math.abs(dpx * nx + dpy * ny)
                    local para = dpx * ux + dpy * uy
                    if perp < half_w + 0.9 and math.abs(para) <= 0.78 then
                        local cov = (1.0 - smoothstep(half_w - 0.25, half_w + 0.85, perp))
                                  * (1.0 - smoothstep(0.35, 0.78, math.abs(para)))
                        if cov > 0.01 then
                            blend_px_int(c, ix, iy, cr, cg, cb, alpha * cov)
                        end
                    end
                end
            end
        end
    end
end

-- Crisp SDF anti-aliased circle (continuous or cleanly dashed)
local function draw_circle_aa(c, cx, cy, rad, cr, cg, cb, alpha, width, dashed)
    if rad < 1.5 then
        blend_px_int(c, math.floor(cx + 0.5), math.floor(cy + 0.5), cr, cg, cb, alpha)
        return
    end
    local half_w = (width or 1.15) * 0.5
    local pad = half_w + 1.1
    local sz = c.sz
    local min_x = math.max(1, math.floor(cx - rad - pad))
    local max_x = math.min(sz - 2, math.ceil(cx + rad + pad))
    local min_y = math.max(1, math.floor(cy - rad - pad))
    local max_y = math.min(sz - 2, math.ceil(cy + rad + pad))
    local r_in = math.max(0.0, rad - pad)
    local r_out = rad + pad
    local r_in2 = r_in * r_in
    local r_out2 = r_out * r_out
    for iy = min_y, max_y do
        local dy = iy - cy
        local dy2 = dy * dy
        for ix = min_x, max_x do
            local dx = ix - cx
            local d2 = dx * dx + dy2
            if d2 >= r_in2 and d2 <= r_out2 then
                local dist = math.sqrt(d2)
                local edge = math.abs(dist - rad)
                local cov = 1.0 - smoothstep(half_w - 0.25, half_w + 0.85, edge)
                if cov > 0.01 then
                    local ok = true
                    if dashed then
                        local arc = ((math.atan2(dy, dx) + math.pi) * rad)
                        ok = ((math.floor(arc / 6.0) % 2) == 0)
                    end
                    if ok then
                        blend_px_int(c, ix, iy, cr, cg, cb, alpha * cov)
                    end
                end
            end
        end
    end
end

-- Anti-aliased glowing filled dot
local function draw_dot_aa(c, cx, cy, rad, cr, cg, cb, alpha)
    local pad = rad + 1.2
    local sz = c.sz
    local min_x = math.max(1, math.floor(cx - pad))
    local max_x = math.min(sz - 2, math.ceil(cx + pad))
    local min_y = math.max(1, math.floor(cy - pad))
    local max_y = math.min(sz - 2, math.ceil(cy + pad))
    for iy = min_y, max_y do
        local dy = iy - cy
        for ix = min_x, max_x do
            local dx = ix - cx
            local dist = math.sqrt(dx * dx + dy * dy)
            if dist < rad + 0.95 then
                local cov = 1.0 - smoothstep(rad - 0.45, rad + 0.85, dist)
                if cov > 0.01 then
                    blend_px_int(c, ix, iy, cr, cg, cb, alpha * cov)
                end
            end
        end
    end
end

-- Crisp anti-aliased crosshair (+)
local function draw_cross_aa(c, cx, cy, arm, cr, cg, cb, alpha)
    draw_line_aa(c, cx - arm, cy, cx + arm, cy, cr, cg, cb, alpha, 1.2, false)
    draw_line_aa(c, cx, cy - arm, cx, cy + arm, cr, cg, cb, alpha, 1.2, false)
end

-- Anti-aliased filled forward sonar cone wedge with phased-array sub-beams & tapered outer arc
local function draw_cone_aa(c, ox, oy, heading_deg, hfov_deg, len_px, cr, cg, cb, fill_a, edge_a)
    local h_rad = math.rad(heading_deg)
    local half = math.rad(hfov_deg * 0.5)
    local l_ang = h_rad - half
    local r_ang = h_rad + half

    -- Soft interior translucent wedge fill (exact bounding box scan for smooth gradient)
    local sz = c.sz
    local min_x = math.max(1, math.floor(ox - len_px - 2))
    local max_x = math.min(sz - 2, math.ceil(ox + len_px + 2))
    local min_y = math.max(1, math.floor(oy - len_px - 2))
    local max_y = math.min(sz - 2, math.ceil(oy + len_px + 2))
    local fx, fy = math.sin(h_rad), -math.cos(h_rad)
    local rx, ry = math.cos(h_rad), math.sin(h_rad)
    local len2 = (len_px + 1.5) * (len_px + 1.5)
    for iy = min_y, max_y do
        local dy = iy - oy
        for ix = min_x, max_x do
            local dx = ix - ox
            local d2 = dx * dx + dy * dy
            if d2 > 4.0 and d2 <= len2 then
                local fwd = dx * fx + dy * fy
                if fwd > 0.0 then
                    local side = math.abs(dx * rx + dy * ry)
                    local ang = math.atan2(side, fwd)
                    if ang <= half then
                        local dist = math.sqrt(d2)
                        local edge_norm = ang / math.max(0.01, half)
                        local max_r = len_px * (1.0 - 0.48 * (edge_norm ^ 1.5))
                        if dist <= max_r then
                            local falloff = (1.0 - (dist / math.max(1.0, max_r)) * 0.60)
                            blend_px_int(c, ix, iy, cr, cg, cb, fill_a * falloff)
                        end
                    end
                end
            end
        end
    end

    -- Crisp outer wedge boundary rays
    local lx, ly = math.sin(l_ang), -math.cos(l_ang)
    local rrx, rry = math.sin(r_ang), -math.cos(r_ang)
    local edge_len = len_px * 0.52
    draw_line_aa(c, ox, oy, ox + lx * edge_len, oy + ly * edge_len, cr, cg, cb, edge_a, 1.25, false)
    draw_line_aa(c, ox, oy, ox + rrx * edge_len, oy + rry * edge_len, cr, cg, cb, edge_a, 1.25, false)

    -- Subtle phased-array sub-beam dividers
    for i = 1, 8 do
        local f = i / 9.0
        local a = l_ang + (r_ang - l_ang) * f
        local en = math.abs(f * 2.0 - 1.0)
        local rl = len_px * (1.0 - 0.48 * (en ^ 1.5))
        draw_line_aa(c, ox, oy, ox + math.sin(a) * rl, oy - math.cos(a) * rl, cr, cg, cb, fill_a * 0.9, 0.85, false)
    end

    -- Smooth tapered outer arc
    local arc_steps = 22
    local prev_x, prev_y = nil, nil
    for i = 0, arc_steps do
        local f = i / arc_steps
        local a = l_ang + (r_ang - l_ang) * f
        local en = math.abs(f * 2.0 - 1.0)
        local rl = len_px * (1.0 - 0.48 * (en ^ 1.5))
        local px = ox + math.sin(a) * rl
        local py = oy - math.cos(a) * rl
        if prev_x then
            draw_line_aa(c, prev_x, prev_y, px, py, cr, cg, cb, edge_a * 0.9, 1.2, false)
        end
        prev_x, prev_y = px, py
    end
end

local function flush_canvas(c)
    local r, g, b, a = c.r, c.g, c.b, c.a
    local cur_rows = c.cur_rows
    local sz = c.sz
    local prev = c.prev_dirty_rows
    for row_idx in pairs(c.dirty_rows) do
        cur_rows[row_idx + 1] = pack_row(r, g, b, a, row_idx, sz)
        prev[row_idx] = true
    end
    return table.concat(cur_rows)
end

-- World (wx, wz) relative to own submarine -> Geo-Plot pixel (px, py)
-- North (000) = +Z -> -py (up); East (090) = -X -> +px (right)
local function world_to_plot(c, wx, wz, sub_x, sub_z, max_range_ft)
    local scale = c.max_r / math.max(100.0, max_range_ft)
    local east_ft = -(wx - sub_x)
    local north_ft = (wz - sub_z)
    return c.half + east_ft * scale, c.half - north_ft * scale, scale
end

function M.init()
    local state = {
        geo_open = true,
        plot_scale_idx = 2, -- default 5,000 yd radius
        plot_accum = 1.0,
        selected_id = nil,
        wire_notice_text = nil,
        wire_notice_ttl = 0.0,
        blink_t = 0.0,
        dragging_geo = false,
        drag_last_x = 0.0,
        drag_last_y = 0.0,
        geo_collapsed = false,
        pip_collapsed = false,
    }

    -- Wire event notice toast
    state.wire_toast = gui.new_text_node(vmath.vector3(gui.get_width() * 0.5, 92.0, 0), "")
    gui.set_font(state.wire_toast, "default")
    gui.set_scale(state.wire_toast, vmath.vector3(0.78, 0.78, 1.0))
    gui.set_color(state.wire_toast, vmath.vector4(1.0, 0.65, 0.22, 1.0))
    gui.set_yanchor(state.wire_toast, gui.ANCHOR_BOTTOM)
    gui.set_enabled(state.wire_toast, false)

    -- 2. Torpedo Fire Control & Telemetry Panel (auto-shown when friendly torpedo is active)
    state.fc_panel = gui.new_box_node(vmath.vector3(258.0, 174.0, 0), vmath.vector3(264.0, 158.0, 0))
    gui.set_color(state.fc_panel, vmath.vector4(0.02, 0.08, 0.13, 0.90))
    gui.set_xanchor(state.fc_panel, gui.ANCHOR_LEFT)
    gui.set_yanchor(state.fc_panel, gui.ANCHOR_BOTTOM)
    gui.set_enabled(state.fc_panel, false)

    state.fc_sel_btn, state.fc_sel_lbl = make_btn(
        state.fc_panel, -60.0, 66.0, 134.0, 20.0, "T1: Mk 48 ADCAP", 0.56,
        vmath.vector4(0.06, 0.22, 0.32, 0.95), vmath.vector4(0.45, 0.96, 1.0, 1.0)
    )
    state.fc_mode_box, state.fc_mode_lbl = make_btn(
        state.fc_panel, 68.0, 66.0, 114.0, 20.0, "TRANSIT", 0.54,
        vmath.vector4(0.06, 0.28, 0.22, 0.95), vmath.vector4(0.35, 1.0, 0.65, 1.0)
    )

    state.fc_tel1 = gui.new_text_node(vmath.vector3(-124.0, 46.0, 0), "HDG 000 | SPD 42kt | DEP 400ft")
    gui.set_pivot(state.fc_tel1, gui.PIVOT_W)
    gui.set_font(state.fc_tel1, "default")
    gui.set_scale(state.fc_tel1, vmath.vector3(0.54, 0.54, 1.0))
    gui.set_color(state.fc_tel1, vmath.vector4(0.84, 0.95, 1.0, 0.96))
    gui.set_parent(state.fc_tel1, state.fc_panel)

    state.fc_tel2 = gui.new_text_node(vmath.vector3(-124.0, 31.0, 0), "FUEL 100% (5:00) | WIRE: INTACT")
    gui.set_pivot(state.fc_tel2, gui.PIVOT_W)
    gui.set_font(state.fc_tel2, "default")
    gui.set_scale(state.fc_tel2, vmath.vector3(0.54, 0.54, 1.0))
    gui.set_color(state.fc_tel2, vmath.vector4(0.45, 0.94, 0.82, 0.96))
    gui.set_parent(state.fc_tel2, state.fc_panel)

    state.fc_seeker = gui.new_text_node(vmath.vector3(-124.0, 15.0, 0), "SEEKER: TRANSIT")
    gui.set_pivot(state.fc_seeker, gui.PIVOT_W)
    gui.set_font(state.fc_seeker, "default")
    gui.set_scale(state.fc_seeker, vmath.vector3(0.52, 0.52, 1.0))
    gui.set_color(state.fc_seeker, vmath.vector4(1.0, 0.88, 0.36, 0.96))
    gui.set_parent(state.fc_seeker, state.fc_panel)

    state.fc_btns = {}
    local function add_fc_btn(id, x, y, w, h, label, bg, fg)
        local b, l = make_btn(state.fc_panel, x, y, w, h, label, 0.50, bg, fg)
        state.fc_btns[id] = { box = b, lbl = l, id = id }
    end

    add_fc_btn("spd_quiet",  -104.0, -8.0, 40.0, 20.0, "QUIET")
    add_fc_btn("spd_cruise",  -62.0, -8.0, 40.0, 20.0, "CRUISE")
    add_fc_btn("spd_sprint",  -20.0, -8.0, 40.0, 20.0, "SPRINT")
    add_fc_btn("son_passive",  26.0, -8.0, 38.0, 20.0, "PASS")
    add_fc_btn("son_auto",     66.0, -8.0, 38.0, 20.0, "AUTO")
    add_fc_btn("son_active",  106.0, -8.0, 38.0, 20.0, "ACTV")

    add_fc_btn("srch_snake", -104.0, -32.0, 40.0, 20.0, "SNAKE")
    add_fc_btn("srch_circle", -62.0, -32.0, 40.0, 20.0, "CIRC")
    add_fc_btn("dep_up",      -18.0, -32.0, 38.0, 20.0, "D-50")
    add_fc_btn("dep_dn",       22.0, -32.0, 38.0, 20.0, "D+50")
    add_fc_btn("dep_layer",    62.0, -32.0, 38.0, 20.0, "LYR")
    add_fc_btn("dep_auto",    104.0, -32.0, 42.0, 20.0, "AUTO D")

    add_fc_btn("steer_l",    -106.0, -58.0, 36.0, 22.0, "<15")
    add_fc_btn("steer_r",     -68.0, -58.0, 36.0, 22.0, "15>")
    add_fc_btn("resync",      -22.0, -58.0, 52.0, 22.0, "RESYNC")
    add_fc_btn("ignore_cm",    34.0, -58.0, 54.0, 22.0, "IGN CM", vmath.vector4(0.28, 0.16, 0.05, 0.94), vmath.vector4(1.0, 0.80, 0.35, 1.0))
    add_fc_btn("cut_wire",     96.0, -58.0, 60.0, 22.0, "CUT WIRE", vmath.vector4(0.45, 0.10, 0.10, 0.95), vmath.vector4(1.0, 0.86, 0.84, 1.0))

    -- 3. Top-Down Tactical Plot (Geo-Plot) panel — docked near top, left of timer, draggable!
    state.geo_panel = gui.new_box_node(geo_init_pos(), vmath.vector3(GEO_PANEL_W, GEO_PANEL_H, 0))
    gui.set_color(state.geo_panel, vmath.vector4(0.02, 0.07, 0.11, 0.94))
    gui.set_xanchor(state.geo_panel, gui.ANCHOR_RIGHT)
    gui.set_yanchor(state.geo_panel, gui.ANCHOR_TOP)
    gui.set_enabled(state.geo_panel, true)

    -- Draggable header bar strip
    state.geo_header_bar = gui.new_box_node(vmath.vector3(0.0, GEO_PANEL_H * 0.5 - 11.0, 0), vmath.vector3(GEO_PANEL_W, 22.0, 0))
    gui.set_color(state.geo_header_bar, vmath.vector4(0.05, 0.16, 0.24, 0.96))
    gui.set_parent(state.geo_header_bar, state.geo_panel)

    state.geo_title = gui.new_text_node(vmath.vector3(-GEO_PANEL_W * 0.5 + 6.0, 0.0, 0), "GEO-PLOT")
    gui.set_pivot(state.geo_title, gui.PIVOT_W)
    gui.set_font(state.geo_title, "default")
    gui.set_scale(state.geo_title, vmath.vector3(0.48, 0.48, 1.0))
    gui.set_color(state.geo_title, vmath.vector4(0.50, 0.96, 1.0, 0.98))
    gui.set_parent(state.geo_title, state.geo_header_bar)

    state.geo_scale_btn, state.geo_scale_lbl = make_btn(
        state.geo_header_bar, 34.0, 0.0, 56.0, 16.0, "RNG 5k", 0.44,
        vmath.vector4(0.07, 0.25, 0.36, 0.96), vmath.vector4(0.88, 0.96, 1.0, 1.0)
    )
    state.geo_collapse_btn, state.geo_collapse_lbl = make_btn(
        state.geo_header_bar, 75.0, 0.0, 20.0, 16.0, "_", 0.48,
        vmath.vector4(0.10, 0.26, 0.38, 0.96), vmath.vector4(0.88, 0.96, 1.0, 1.0)
    )

    -- High-DPI 384x384 anti-aliased RGBA map canvas
    state.canvas = new_canvas(MAP_PX)
    local ok, created = pcall(gui.new_texture, "geo_plot_tex", MAP_PX, MAP_PX, "rgba", table.concat(state.canvas.base_rows), false)
    state.plot_tex_ready = (ok and created == true)

    state.geo_map = gui.new_box_node(vmath.vector3(0.0, -2.0, 0), vmath.vector3(GEO_MAP_SZ, GEO_MAP_SZ, 0))
    gui.set_color(state.geo_map, vmath.vector4(1.0, 1.0, 1.0, 1.0))
    if state.plot_tex_ready then
        gui.set_texture(state.geo_map, "geo_plot_tex")
        gui.set_size_mode(state.geo_map, gui.SIZE_MODE_MANUAL)
    else
        gui.set_color(state.geo_map, vmath.vector4(0.03, 0.10, 0.14, 0.96))
    end
    gui.set_parent(state.geo_map, state.geo_panel)

    -- Crisp cardinal labels inside outer ring
    local n_lbl = gui.new_text_node(vmath.vector3(0.0, GEO_MAP_SZ * 0.5 - 9.0, 0), "N")
    gui.set_font(n_lbl, "default")
    gui.set_scale(n_lbl, vmath.vector3(0.42, 0.42, 1.0))
    gui.set_color(n_lbl, vmath.vector4(0.68, 0.94, 1.0, 0.92))
    gui.set_parent(n_lbl, state.geo_map)

    -- Draggable footer strip
    state.geo_footer_bar = gui.new_box_node(vmath.vector3(0.0, -GEO_PANEL_H * 0.5 + 8.5, 0), vmath.vector3(GEO_PANEL_W, 17.0, 0))
    gui.set_color(state.geo_footer_bar, vmath.vector4(0.03, 0.10, 0.16, 0.92))
    gui.set_parent(state.geo_footer_bar, state.geo_panel)

    state.geo_footer = gui.new_text_node(vmath.vector3(0.0, 0.0, 0), "DRAG BAR TO MOVE | N-UP")
    gui.set_font(state.geo_footer, "default")
    gui.set_scale(state.geo_footer, vmath.vector3(0.40, 0.40, 1.0))
    gui.set_color(state.geo_footer, vmath.vector4(0.62, 0.86, 0.94, 0.92))
    gui.set_parent(state.geo_footer, state.geo_footer_bar)

    -- Pool of compact 2-line telemetry labels over Geo-Plot contact blips
    state.geo_blip_labels = {}
    state.geo_targets = {}
    for i = 1, 16 do
        local lbl = gui.new_text_node(vmath.vector3(0, 0, 0), "")
        gui.set_font(lbl, "default")
        gui.set_scale(lbl, vmath.vector3(0.36, 0.36, 1.0))
        gui.set_color(lbl, vmath.vector4(1.0, 0.92, 0.45, 0.96))
        gui.set_parent(lbl, state.geo_map)
        gui.set_enabled(lbl, false)
        state.geo_blip_labels[i] = lbl
    end

    -- Target Picture-in-Picture (PiP) panel docked directly under the Geo-Plot
    -- Shown automatically when within 1,500 yd (4,500 ft) of a target or base waypoint
    local pip_w, pip_h = GEO_PANEL_W, 108.0
    state.pip_panel = gui.new_box_node(vmath.vector3(0.0, -GEO_PANEL_H * 0.5 - pip_h * 0.5 - 6.0, 0), vmath.vector3(pip_w, pip_h, 0))
    gui.set_color(state.pip_panel, vmath.vector4(0.02, 0.07, 0.11, 0.94))
    gui.set_parent(state.pip_panel, state.geo_panel)
    gui.set_enabled(state.pip_panel, false)

    local pip_hdr = gui.new_box_node(vmath.vector3(0.0, pip_h * 0.5 - 9.0, 0), vmath.vector3(pip_w, 18.0, 0))
    gui.set_color(pip_hdr, vmath.vector4(0.05, 0.18, 0.22, 0.96))
    gui.set_parent(pip_hdr, state.pip_panel)

    state.pip_title = gui.new_text_node(vmath.vector3(-10.0, 0.0, 0), "TARGET PIP [FULL SOL]")
    gui.set_font(state.pip_title, "default")
    gui.set_scale(state.pip_title, vmath.vector3(0.42, 0.42, 1.0))
    gui.set_color(state.pip_title, vmath.vector4(0.50, 0.96, 1.0, 0.98))
    gui.set_parent(state.pip_title, pip_hdr)

    state.pip_toggle_btn, state.pip_toggle_lbl = make_btn(
        pip_hdr, pip_w * 0.5 - 12.0, 0.0, 18.0, 14.0, "_", 0.44,
        vmath.vector4(0.08, 0.28, 0.34, 0.95), vmath.vector4(0.75, 0.96, 1.0, 1.0)
    )

    state.pip_view = gui.new_box_node(vmath.vector3(0.0, -1.0, 0), vmath.vector3(GEO_MAP_SZ, 66.0, 0))
    gui.set_color(state.pip_view, vmath.vector4(0.01, 0.05, 0.07, 0.98))
    gui.set_parent(state.pip_view, state.pip_panel)

    -- Crosshair reticle inside PiP view
    local ch_h = gui.new_box_node(vmath.vector3(0.0, 0.0, 0), vmath.vector3(GEO_MAP_SZ - 12.0, 1.0, 0))
    gui.set_color(ch_h, vmath.vector4(0.20, 0.55, 0.45, 0.35))
    gui.set_parent(ch_h, state.pip_view)
    local ch_v = gui.new_box_node(vmath.vector3(0.0, 0.0, 0), vmath.vector3(1.0, 54.0, 0))
    gui.set_color(ch_v, vmath.vector4(0.20, 0.55, 0.45, 0.35))
    gui.set_parent(ch_v, state.pip_view)

    -- Target silhouette block (hull + sail/tower) scaled by proximity
    state.pip_hull = gui.new_box_node(vmath.vector3(0.0, -2.0, 0), vmath.vector3(34.0, 8.0, 0))
    gui.set_color(state.pip_hull, vmath.vector4(0.32, 0.96, 0.56, 0.92))
    gui.set_parent(state.pip_hull, state.pip_view)
    state.pip_sail = gui.new_box_node(vmath.vector3(-2.0, 6.0, 0), vmath.vector3(8.0, 7.0, 0))
    gui.set_color(state.pip_sail, vmath.vector4(0.32, 0.96, 0.56, 0.92))
    gui.set_parent(state.pip_sail, state.pip_hull)

    local pip_ftr = gui.new_box_node(vmath.vector3(0.0, -pip_h * 0.5 + 8.5, 0), vmath.vector3(pip_w, 17.0, 0))
    gui.set_color(pip_ftr, vmath.vector4(0.03, 0.10, 0.16, 0.92))
    gui.set_parent(pip_ftr, state.pip_panel)
    state.pip_hdr = pip_hdr
    state.pip_ftr = pip_ftr

    state.pip_lbl = gui.new_text_node(vmath.vector3(0.0, 0.0, 0), "")
    gui.set_font(state.pip_lbl, "default")
    gui.set_scale(state.pip_lbl, vmath.vector3(0.38, 0.38, 1.0))
    gui.set_color(state.pip_lbl, vmath.vector4(0.62, 0.98, 0.72, 0.98))
    gui.set_parent(state.pip_lbl, pip_ftr)

    return state
end

local function format_dist_yd(dist_ft, is_est)
    if not dist_ft then return "---yd" end
    local yd = math.floor(math.max(0.0, dist_ft) / 3.0 + 0.5)
    local prefix = is_est and "~" or ""
    if yd >= 10000 then
        return string.format("%s%.1fkyd", prefix, yd / 1000.0)
    end
    return string.format("%s%dyd", prefix, yd)
end

local function render_geo_plot(state)
    if not state.plot_tex_ready then return end
    local c = state.canvas
    reset_canvas(c)

    local is_ford_focus = (_G.focus_kind == "ford")
    local focus_reg = (_G.focus_kind == "reg" and _G.focus_reg_id) and registry.get(_G.focus_reg_id) or nil
    local is_sub_focus = (not focus_reg) and (not is_ford_focus)
    local sub_x, sub_z, sub_hdg
    if focus_reg and focus_reg.x and focus_reg.z then
        sub_x = focus_reg.x
        sub_z = focus_reg.z
        sub_hdg = (focus_reg.heading_deg or 0.0) % 360.0
    elseif is_ford_focus then
        sub_x = _G.ford_x or 0.0
        sub_z = _G.ford_z or 0.0
        sub_hdg = (_G.ford_heading_deg or 0.0) % 360.0
    else
        sub_x = _G.sub_x or 0.0
        sub_z = _G.sub_z or -220.0
        sub_hdg = (_G.heading_deg or 0.0) % 360.0
    end
    local scale_yd = PLOT_SCALES_YD[state.plot_scale_idx] or 5000
    local max_ft = scale_yd * 3.0
    local half = c.half
    local blip_idx = 0
    local px_to_ui = GEO_MAP_SZ / MAP_PX
    local half_ui = GEO_MAP_SZ * 0.5

    -- Bathymetry seamount contours from level environment (terrain obstacles that can snag wire!)
    local lvl = _G.level
    if lvl and lvl.environment and lvl.environment.sea_floor_contours then
        for _, ct in ipairs(lvl.environment.sea_floor_contours) do
            if ct.kind == "seamount" or ct.kind == "peak" or ct.kind == "ridge" then
                local px, py, sc = world_to_plot(c, ct.x or 0.0, ct.z or 0.0, sub_x, sub_z, max_ft)
                local r_px = (ct.radius or 2000.0) * sc
                if r_px >= 3.0 and px + r_px >= 0 and px - r_px < MAP_PX and py + r_px >= 0 and py - r_px < MAP_PX then
                    draw_circle_aa(c, px, py, r_px, 52, 146, 136, 0.46, 1.1, true)
                    draw_circle_aa(c, px, py, r_px * 0.5, 52, 146, 136, 0.36, 1.0, true)
                end
            end
        end
    end

    -- Friendly escort ships & player sub (relative to centered object)
    for oid, obj in pairs(registry.all()) do
        local is_self
        if focus_reg then
            is_self = (oid == focus_reg.id)
        elseif is_ford_focus then
            is_self = (oid == "ford" or obj.class == "ford")
        else
            is_self = (oid == "submarine")
        end
        if not is_self and not obj.destroyed and obj.faction == "friendly" and obj.x and obj.z then
            local px, py = world_to_plot(c, obj.x, obj.z, sub_x, sub_z, max_ft)
            draw_dot_aa(c, px, py, 4.2, 65, 205, 255, 0.96)
            local hr = math.rad(obj.heading_deg or 0.0)
            draw_line_aa(c, px, py, px + math.sin(hr) * 16.0, py - math.cos(hr) * 16.0, 65, 205, 255, 0.90, 1.4, false)

            -- Above-surface ships display name (if friendly), distance, bearing, heading, and speed on the Geo-Plot
            if obj.kind == "SHIP" and state.geo_blip_labels and blip_idx < #state.geo_blip_labels then
                blip_idx = blip_idx + 1
                local lbl = state.geo_blip_labels[blip_idx]
                local dx = obj.x - sub_x
                local dz = obj.z - sub_z
                local dist_ft = math.sqrt(dx * dx + dz * dz)
                local brg_i = math.floor(((-math.deg(math.atan2(dx, dz))) % 360.0) + 0.5) % 360
                local hdg_i = math.floor(((obj.heading_deg or 0.0) % 360.0) + 0.5) % 360
                local spd_i = math.floor(math.abs(obj.speed_kts or 0.0) + 0.5)
                local name_s = tostring(obj.name or string.upper(tostring(obj.class or oid)))
                local txt = string.format("%s\n%s B%03d\nH%03d %dkt", name_s, format_dist_yd(dist_ft, false), brg_i, hdg_i, spd_i)

                local dpx, dpy = px - half, py - half
                local r_px = math.sqrt(dpx * dpx + dpy * dpy)
                local lx, ly
                if r_px > c.max_r and r_px > 0.001 then
                    lx = (dpx / r_px) * c.max_r * px_to_ui
                    ly = -(dpy / r_px) * c.max_r * px_to_ui
                else
                    lx = dpx * px_to_ui
                    ly = -dpy * px_to_ui
                end
                local pad_x = clamp(#name_s * 1.9, 32.0, half_ui - 6.0)
                local clx = clamp(lx, -half_ui + pad_x, half_ui - pad_x)
                local cly = clamp(ly + 18.0, -half_ui + 18.0, half_ui - 18.0)
                gui.set_position(lbl, vmath.vector3(clx, cly, 0))
                gui.set_text(lbl, txt)
                gui.set_color(lbl, vmath.vector4(65 / 255.0, 205 / 255.0, 1.0, 0.92))
                gui.set_enabled(lbl, true)
            end
        end
    end

    -- Active friendly decoys (cyan crosshairs)
    local dlist = _G.active_decoys or {}
    local dpos = _G.decoy_positions or {}
    for i = 1, #dlist do
        local de = dlist[i]
        local dp = dpos[de.id]
        if dp and (de.owner == "sub") then
            local px, py = world_to_plot(c, dp.x, dp.z, sub_x, sub_z, max_ft)
            draw_cross_aa(c, px, py, 4.5, 70, 238, 255, 0.95)
        end
    end

    -- Tracked TMA contacts (strictly what the submarine's sonar/fire control knows!)
    state.geo_targets = {}
    if _G.tma_contacts then
        for ck, tc in pairs(_G.tma_contacts) do
            if tc and tc.active then
                local is_focused = (_G.focused_contact_id == ck)
                local is_active = (tc.color_kind == "active")
                local cr, cg, cb = 250, 205, 60
                if is_active then cr, cg, cb = 255, 72, 62
                elseif tc.stage == "solution" then cr, cg, cb = 82, 248, 138 end

                local lx, ly = nil, nil
                local line_ux, line_uy = nil, nil
                if tc.stage == "waterfall" and not is_active then
                    local br = math.rad(tc.bearing_deg or 0.0)
                    local ux, uy = math.sin(br), -math.cos(br)
                    draw_line_aa(c, half, half, half + ux * c.max_r, half + uy * c.max_r, cr, cg, cb, is_focused and 0.72 or 0.40, 1.2, true)
                    -- Place compact label & clickable target along the Line of Bearing
                    local lpx = half + ux * (c.max_r * 0.62)
                    local lpy = half + uy * (c.max_r * 0.62)
                    lx = (lpx - half) * px_to_ui
                    ly = (half - lpy) * px_to_ui
                    line_ux = ux
                    line_uy = -uy -- GUI Y is up
                elseif tc.range_estimated and not tc.range_known then
                    -- One-way intercept ping: exact dashed Line of Bearing + solid range-estimate uncertainty bracket
                    local br = math.rad(tc.bearing_deg or 0.0)
                    local ux, uy = math.sin(br), -math.cos(br)
                    local px_perp, py_perp = -uy, ux
                    draw_line_aa(c, half, half, half + ux * c.max_r, half + uy * c.max_r, cr, cg, cb, is_focused and 0.68 or 0.44, 1.15, true)
                    local sc = c.max_r / math.max(100.0, max_ft)
                    local est_ft = tc.range_ft or tc.intercept_range_ft or 6000.0
                    local err_ft = tc.range_err_ft or tc.intercept_range_err_ft or (est_ft * 0.25)
                    local r_min_px = clamp(math.max(300.0, est_ft - err_ft) * sc, 6.0, c.max_r)
                    local r_max_px = clamp((est_ft + err_ft) * sc, r_min_px + 4.0, c.max_r)
                    local r_est_px = clamp(est_ft * sc, 6.0, c.max_r)
                    local x0, y0 = half + ux * r_min_px, half + uy * r_min_px
                    local x1, y1 = half + ux * r_max_px, half + uy * r_max_px
                    draw_line_aa(c, x0, y0, x1, y1, cr, cg, cb, 0.90, 2.2, false)
                    local tick = 5.5
                    draw_line_aa(c, x0 - px_perp * tick, y0 - py_perp * tick, x0 + px_perp * tick, y0 + py_perp * tick, cr, cg, cb, 0.92, 1.4, false)
                    draw_line_aa(c, x1 - px_perp * tick, y1 - py_perp * tick, x1 + px_perp * tick, y1 + py_perp * tick, cr, cg, cb, 0.92, 1.4, false)
                    local ex, ey = half + ux * r_est_px, half + uy * r_est_px
                    draw_circle_aa(c, ex, ey, is_focused and 5.5 or 4.5, cr, cg, cb, 0.96, 1.4, false)
                    if is_focused then
                        draw_circle_aa(c, ex, ey, 10.0, 255, 242, 128, 0.92, 1.35, false)
                    end
                    lx = (ex - half) * px_to_ui
                    ly = (half - ey) * px_to_ui
                else
                    local tx, tz = tc.datum_x or sub_x, tc.datum_z or sub_z
                    local px, py, sc = world_to_plot(c, tx, tz, sub_x, sub_z, max_ft)
                    local u_px = clamp((tc.uncertainty_ft or 600.0) * sc * 0.35, 6.0, 56.0)
                    if tc.stage == "bubble" or (tc.confidence or 0.0) < 0.85 then
                        draw_circle_aa(c, px, py, u_px, cr, cg, cb, 0.62, 1.25, false)
                    end
                    draw_dot_aa(c, px, py, is_focused and 5.2 or 3.8, cr, cg, cb, 0.98)
                    if is_focused then
                        draw_circle_aa(c, px, py, 10.0, 255, 242, 128, 0.92, 1.35, false)
                    end
                    if tc.course_known and tc.est_heading_rad then
                        local ch = math.deg(tc.est_heading_rad) % 360.0
                        local hr = math.rad(ch)
                        local vlen = clamp(((tc.est_speed_fps or 15.0) / 1.68781) * 1.6, 12.0, 34.0)
                        draw_line_aa(c, px, py, px + math.sin(hr) * vlen, py - math.cos(hr) * vlen, cr, cg, cb, 0.95, 1.6, false)
                    end
                    lx = (px - half) * px_to_ui
                    ly = (half - py) * px_to_ui
                end

                if lx and ly then
                    state.geo_targets[#state.geo_targets + 1] = {
                        id = ck,
                        lx = lx,
                        ly = ly,
                        line_ux = line_ux,
                        line_uy = line_uy,
                    }
                    if state.geo_blip_labels and blip_idx < #state.geo_blip_labels then
                        blip_idx = blip_idx + 1
                        local lbl = state.geo_blip_labels[blip_idx]
                        local reg_obj = registry.get(ck)
                        local is_surface_ship = (reg_obj and reg_obj.kind == "SHIP") or (tc.kind == "SHIP")
                        local brg_deg = tc.bearing_deg or 0.0
                        if (not is_sub_focus) and tc.range_known and tc.datum_x and tc.datum_z then
                            brg_deg = (-math.deg(math.atan2(tc.datum_x - sub_x, tc.datum_z - sub_z))) % 360.0
                        end
                        local brg_i = math.floor((brg_deg % 360.0) + 0.5) % 360
                        local hdg_s = (tc.course_known and tc.est_heading_rad)
                            and string.format("%03d", math.floor((math.deg(tc.est_heading_rad) % 360.0) + 0.5) % 360)
                            or "---"
                        local spd_s
                        if tc.speed_known then
                            local kts = tc.blade_rate_kts or ((tc.est_speed_fps or 0.0) / 1.68781)
                            spd_s = string.format("%dkt", math.floor(kts + 0.5))
                        else
                            spd_s = "--kt"
                        end
                        local txt
                        local pad_x = 32.0
                        local pad_y = 14.0
                        if is_surface_ship then
                            local dist_s
                            if tc.range_known then
                                local r_ft = tc.range_ft
                                if ((not is_sub_focus) or (not r_ft)) and tc.datum_x and tc.datum_z then
                                    local ddx, ddz = tc.datum_x - sub_x, tc.datum_z - sub_z
                                    r_ft = math.sqrt(ddx * ddx + ddz * ddz)
                                end
                                dist_s = format_dist_yd(r_ft, false)
                            elseif tc.range_estimated then
                                dist_s = format_dist_yd(tc.range_ft or tc.intercept_range_ft, true)
                            else
                                dist_s = "---yd"
                            end
                            local is_friendly = (reg_obj and reg_obj.faction == "friendly") or (tc.faction == "friendly")
                            if is_friendly then
                                local name_s = tostring((reg_obj and reg_obj.name) or tc.label or string.upper(tostring((reg_obj and reg_obj.class) or ck)))
                                txt = string.format("%s\n%s B%03d\nH%s %s", name_s, dist_s, brg_i, hdg_s, spd_s)
                                pad_x = clamp(#name_s * 1.9, 32.0, half_ui - 6.0)
                                pad_y = 18.0
                            else
                                txt = string.format("%s B%03d\nH%s %s", dist_s, brg_i, hdg_s, spd_s)
                            end
                        else
                            local dep_s = tc.depth_known
                                and string.format("%dft", math.floor(math.abs(tc.datum_y or 400.0) + 0.5))
                                or "---ft"
                            txt = string.format("B%03d H%s\n%s %s", brg_i, hdg_s, spd_s, dep_s)
                        end
                        local clx = clamp(lx, -half_ui + pad_x, half_ui - pad_x)
                        local cly = clamp(ly + pad_y, -half_ui + pad_y, half_ui - pad_y)
                        gui.set_position(lbl, vmath.vector3(clx, cly, 0))
                        gui.set_text(lbl, txt)
                        local a = is_focused and 1.0 or 0.82
                        gui.set_color(lbl, vmath.vector4(cr / 255.0, cg / 255.0, cb / 255.0, a))
                        gui.set_enabled(lbl, true)
                    end
                end
            end
        end
    end
    if state.geo_blip_labels then
        for i = blip_idx + 1, #state.geo_blip_labels do
            gui.set_enabled(state.geo_blip_labels[i], false)
        end
    end

    -- Own submarine at center + crisp heading vector
    do
        local hr = math.rad(sub_hdg)
        draw_line_aa(c, half, half, half + math.sin(hr) * 22.0, half - math.cos(hr) * 22.0, 175, 246, 255, 0.98, 1.8, false)
        draw_dot_aa(c, half, half, 4.8, 210, 252, 255, 1.0)
    end

    -- Friendly active torpedoes: wire, intercept path, forward sonar search cone & two-way sonar detections
    local tlist = get_friendly_torpedoes()
    local ttel = _G.torpedo_telemetry or {}
    local flash_on = (math.floor((state.blink_t or 0.0) * 6.0) % 2) == 0
    for i = 1, #tlist do
        local te = tlist[i]
        local rec = ttel[te.id]
        local fc = rec and rec.fc or nil
        if fc then
            local is_sel = (te.id == state.selected_id)
            local tx = fc.wire_intact and fc.x or (fc.est_x or fc.x)
            local tz = fc.wire_intact and fc.z or (fc.est_z or fc.z)
            local thdg = fc.wire_intact and fc.heading_deg or (fc.est_hdg or fc.heading_deg or 0.0)
            local px, py, sc = world_to_plot(c, tx, tz, sub_x, sub_z, max_ft)

            -- 1. Guidance wire connecting submarine to torpedo
            if fc.wire_intact then
                if fc.wire_status == "STRAIN" then
                    if flash_on then
                        draw_line_aa(c, half, half, px, py, 255, 165, 42, 0.96, 1.6, false)
                    else
                        draw_line_aa(c, half, half, px, py, 255, 92, 42, 0.72, 1.4, true)
                    end
                else
                    draw_line_aa(c, half, half, px, py, 52, 216, 245, is_sel and 0.80 or 0.48, 1.35, false)
                end
            end

            -- 2. Predicted intercept path & intercept crosshair (+)
            if fc.intercept_x and fc.intercept_z then
                local ix, iy = world_to_plot(c, fc.intercept_x, fc.intercept_z, sub_x, sub_z, max_ft)
                local lr = fc.manual_waypoint and 255 or 115
                local lg = fc.manual_waypoint and 214 or 255
                local lb = fc.manual_waypoint and 82 or 165
                draw_line_aa(c, px, py, ix, iy, lr, lg, lb, fc.wire_intact and 0.75 or 0.35, 1.3, true)
                draw_cross_aa(c, ix, iy, 6.0, lr, lg, lb, fc.wire_intact and 0.96 or 0.50)
            end

            -- 3. Torpedo forward asymmetric sonar search cone (live over wire!)
            if fc.wire_intact then
                local cone_len = clamp((fc.cone_range_ft or 3600.0) * sc, 20.0, 118.0)
                local cr, cg, cb = 68, 228, 248
                if fc.cm_alert then cr, cg, cb = 255, 134, 48
                elseif fc.locked_detection then cr, cg, cb = 110, 255, 148
                elseif fc.active_sonar_on then cr, cg, cb = 255, 218, 78 end
                draw_cone_aa(c, px, py, thdg, fc.cone_hfov_deg or 40.0, cone_len, cr, cg, cb, 0.16, 0.78)

                -- 4. Torpedo onboard sonar detection gates / symbols (two-way feedback!)
                local dets = fc.detections or {}
                for j = 1, #dets do
                    local d = dets[j]
                    local dx, dy = world_to_plot(c, d.x, d.z, sub_x, sub_z, max_ft)
                    local dr, dg, db = 255, 222, 82
                    if d.is_cm_suspect then dr, dg, db = 255, 96, 46
                    elseif d.is_locked then dr, dg, db = 88, 255, 138 end
                    draw_line_aa(c, px, py, dx, dy, dr, dg, db, 0.72, 1.25, false)
                    if d.is_cm_suspect then
                        draw_cross_aa(c, dx, dy, 6.0, 255, 96, 46, 0.98)
                    else
                        draw_circle_aa(c, dx, dy, 6.5, dr, dg, db, 0.98, 1.4, false)
                    end
                end
            end

            -- 5. Torpedo icon & crisp nose vector
            local tr = fc.wire_intact and 92 or 195
            local tg = fc.wire_intact and 248 or 160
            local tb = fc.wire_intact and 255 or 94
            draw_dot_aa(c, px, py, is_sel and 4.4 or 3.5, tr, tg, tb, 1.0)
            local thr = math.rad(thdg)
            draw_line_aa(c, px, py, px + math.sin(thr) * 14.0, py - math.cos(thr) * 14.0, tr, tg, tb, 0.98, 1.6, false)
            if is_sel then
                draw_circle_aa(c, px, py, 9.0, 125, 248, 255, 0.90, 1.3, false)
            end
        end
    end

    -- Base / RTB waypoint marker (e.g. HMNB Clyde)
    local bw = _G.base_waypoint
    if bw and bw.x ~= nil and bw.z ~= nil then
        local cx, cy = c.size * 0.5, c.size * 0.5
        local bx, by = world_to_plot(c, bw.x, bw.z, sub_x, sub_z, max_ft)
        local dx, dy = bx - cx, by - cy
        local dist_px = math.sqrt(dx * dx + dy * dy)
        local max_r = c.size * 0.5 - 12.0
        local mx, my = bx, by
        if dist_px > max_r and dist_px > 0.001 then
            mx = cx + (dx / dist_px) * max_r
            my = cy + (dy / dist_px) * max_r
        end
        draw_line_aa(c, cx, cy, mx, my, 72, 245, 118, 0.36, 1.2, true)
        draw_circle_aa(c, mx, my, 8.0, 72, 245, 118, 0.96, 1.6, false)
        draw_dot_aa(c, mx, my, 3.2, 72, 245, 118, 1.0)
    end

    pcall(gui.set_texture_data, "geo_plot_tex", MAP_PX, MAP_PX, "rgba", flush_canvas(c), false)
end

local function style_toggle_btn(btn, active, wire_ok)
    if not btn then return end
    if not wire_ok then
        gui.set_color(btn.box, vmath.vector4(0.05, 0.08, 0.10, 0.60))
        gui.set_color(btn.lbl, vmath.vector4(0.45, 0.52, 0.56, 0.65))
    elseif active then
        gui.set_color(btn.box, vmath.vector4(0.12, 0.42, 0.52, 0.98))
        gui.set_color(btn.lbl, vmath.vector4(1.0, 0.96, 0.62, 1.0))
    else
        gui.set_color(btn.box, vmath.vector4(0.06, 0.18, 0.25, 0.90))
        gui.set_color(btn.lbl, vmath.vector4(0.78, 0.90, 0.96, 0.92))
    end
end

function M.notify_wire_event(state, tube, status, reason)
    if not state then return end
    local tag = tube and ("T" .. tostring(tube) .. " ") or ""
    if status == "CUT" then
        state.wire_notice_text = tag .. "WIRE CUT — TORPEDO AUTONOMOUS"
        gui.set_color(state.wire_toast, vmath.vector4(0.45, 0.94, 1.0, 1.0))
    elseif status == "EXHAUSTED" then
        state.wire_notice_text = tag .. "WIRE SPOOL EXHAUSTED — AUTONOMOUS"
        gui.set_color(state.wire_toast, vmath.vector4(1.0, 0.78, 0.28, 1.0))
    elseif status == "SNAPPED" then
        state.wire_notice_text = tag .. "WIRE SNAPPED (" .. tostring(reason or "STRESS") .. ") — AUTONOMOUS"
        gui.set_color(state.wire_toast, vmath.vector4(1.0, 0.36, 0.24, 1.0))
    else
        return
    end
    state.wire_notice_ttl = 4.5
    gui.set_text(state.wire_toast, state.wire_notice_text)
    gui.set_enabled(state.wire_toast, true)
end

function M.update(state, dt)
    if not state then return end
    state.blink_t = (state.blink_t or 0.0) + dt

    if (state.wire_notice_ttl or 0.0) > 0.0 then
        state.wire_notice_ttl = math.max(0.0, state.wire_notice_ttl - dt)
        if state.wire_notice_ttl <= 0.0 then
            gui.set_enabled(state.wire_toast, false)
        end
    end

    local focus_kind = _G.focus_kind or "sub"
    local is_sub = (focus_kind == "sub")

    -- Update Torpedo Fire Control Panel
    local te, fc, sel_idx, total_t = get_selected_torp(state)
    local show_fc = (te ~= nil and fc ~= nil) and (is_sub or focus_kind == "torpedo")
    gui.set_enabled(state.fc_panel, show_fc)
    if show_fc then
        local tube_tag = te.tube and ("T" .. tostring(te.tube)) or ("W" .. tostring(sel_idx))
        local multi_tag = (total_t > 1) and string.format(" (%d/%d)", sel_idx, total_t) or ""
        gui.set_text(state.fc_sel_lbl, string.format("%s: %s%s", tube_tag, fc.name or "TORP", multi_tag))

        local badge = fc.mode_badge or fc.phase or "TRANSIT"
        if not fc.wire_intact then badge = "AUTONOMOUS" end
        gui.set_text(state.fc_mode_lbl, badge)
        if fc.cm_alert and fc.wire_intact then
            gui.set_color(state.fc_mode_box, vmath.vector4(0.55, 0.22, 0.05, 0.98))
            gui.set_color(state.fc_mode_lbl, vmath.vector4(1.0, 0.82, 0.32, 1.0))
        elseif badge == "HOMING" then
            gui.set_color(state.fc_mode_box, vmath.vector4(0.50, 0.12, 0.10, 0.98))
            gui.set_color(state.fc_mode_lbl, vmath.vector4(1.0, 0.90, 0.85, 1.0))
        elseif not fc.wire_intact then
            gui.set_color(state.fc_mode_box, vmath.vector4(0.28, 0.20, 0.08, 0.95))
            gui.set_color(state.fc_mode_lbl, vmath.vector4(1.0, 0.76, 0.32, 1.0))
        else
            gui.set_color(state.fc_mode_box, vmath.vector4(0.06, 0.28, 0.24, 0.95))
            gui.set_color(state.fc_mode_lbl, vmath.vector4(0.35, 1.0, 0.65, 1.0))
        end

        local hdg = math.floor((fc.heading_deg or 0.0) + 0.5) % 360
        local spd = math.floor((fc.speed_kts or 0.0) + 0.5)
        local dep = math.floor((fc.depth_ft or 0.0) + 0.5)
        local ord_d = math.floor((fc.ordered_depth_ft or dep) + 0.5)
        gui.set_text(state.fc_tel1, string.format("HDG %03d | SPD %dkt | DEP %d/%dft", hdg, spd, dep, ord_d))

        local fuel_pct = math.floor((fc.fuel_pct or 0.0) * 100.0 + 0.5)
        local rt = math.max(0, math.floor((fc.run_time_sec or 0.0) + 0.5))
        local rm, rs = math.floor(rt / 60), rt % 60
        local wire_txt
        if fc.wire_intact then
            local w_kyd = (fc.wire_remaining_ft or 0.0) / 3000.0
            if fc.wire_status == "STRAIN" then
                wire_txt = string.format("WIRE: STRAIN! %.1fk", w_kyd)
                gui.set_color(state.fc_tel2, (math.floor(state.blink_t * 6.0) % 2 == 0)
                    and vmath.vector4(1.0, 0.55, 0.18, 1.0)
                    or  vmath.vector4(1.0, 0.85, 0.28, 1.0))
            else
                wire_txt = string.format("WIRE: OK %.1fk yd", w_kyd)
                gui.set_color(state.fc_tel2, vmath.vector4(0.42, 0.94, 0.82, 0.98))
            end
        else
            wire_txt = "WIRE: " .. tostring(fc.wire_break_reason or fc.wire_status or "CUT")
            gui.set_color(state.fc_tel2, vmath.vector4(1.0, 0.42, 0.30, 0.98))
        end
        gui.set_text(state.fc_tel2, string.format("FUEL %d%% (%d:%02d) | %s", fuel_pct, rm, rs, wire_txt))

        if not fc.wire_intact then
            gui.set_text(state.fc_seeker, "LINK LOST — EXECUTING LAST PLAN AUTONOMOUSLY")
            gui.set_color(state.fc_seeker, vmath.vector4(0.95, 0.70, 0.35, 0.92))
        elseif fc.locked_detection then
            local ld = fc.locked_detection
            local yd = math.floor((ld.range_ft or 0.0) / 3.0 + 0.5)
            local brg = math.floor((ld.bearing_deg or 0.0) + 0.5) % 360
            if ld.is_cm_suspect then
                gui.set_text(state.fc_seeker, string.format("CM ALERT! LOCKED DECOY %dyd BRG %03d [B%d]", yd, brg, ld.h_beam or 5))
                gui.set_color(state.fc_seeker, vmath.vector4(1.0, 0.38, 0.22, 1.0))
            else
                gui.set_text(state.fc_seeker, string.format("SEEKER LOCK: %s %dyd BRG %03d [B%d %s]",
                    ld.label or ld.kind or "TGT", yd, brg, ld.h_beam or 5, ld.det_mode or "ACT"))
                gui.set_color(state.fc_seeker, vmath.vector4(0.35, 1.0, 0.58, 1.0))
            end
        elseif fc.cm_alert then
            gui.set_text(state.fc_seeker, "CM DETECTED IN CONE — SEARCHING PAST DECOY")
            gui.set_color(state.fc_seeker, vmath.vector4(1.0, 0.68, 0.25, 1.0))
        else
            local g_tag = (fc.guidance_mode == "manual") and "MANUAL STEER" or ("AUTO FC (" .. string.upper(fc.solution_kind or "DAT") .. ")")
            local a_tag = fc.active_sonar_on and "PINGING" or "QUIET"
            gui.set_text(state.fc_seeker, string.format("SEEKER: %s | %s", a_tag, g_tag))
            gui.set_color(state.fc_seeker, vmath.vector4(0.70, 0.90, 0.98, 0.92))
        end

        local wok = (fc.wire_intact == true)
        style_toggle_btn(state.fc_btns.spd_quiet,   fc.speed_profile == "quiet", wok)
        style_toggle_btn(state.fc_btns.spd_cruise,  fc.speed_profile == "cruise", wok)
        style_toggle_btn(state.fc_btns.spd_sprint,  fc.speed_profile == "sprint", wok)
        style_toggle_btn(state.fc_btns.son_passive, fc.sonar_mode == "passive", wok)
        style_toggle_btn(state.fc_btns.son_auto,    fc.sonar_mode == "auto", wok)
        style_toggle_btn(state.fc_btns.son_active,  fc.sonar_mode == "active", wok)
        style_toggle_btn(state.fc_btns.srch_snake,  fc.search_pattern == "snake", wok)
        style_toggle_btn(state.fc_btns.srch_circle, fc.search_pattern == "circle", wok)
        style_toggle_btn(state.fc_btns.dep_up,      false, wok)
        style_toggle_btn(state.fc_btns.dep_dn,      false, wok)
        style_toggle_btn(state.fc_btns.dep_layer,   false, wok)
        style_toggle_btn(state.fc_btns.dep_auto,    not fc.depth_override, wok)
        style_toggle_btn(state.fc_btns.steer_l,     false, wok)
        style_toggle_btn(state.fc_btns.steer_r,     false, wok)
        style_toggle_btn(state.fc_btns.resync,      fc.guidance_mode == "auto", wok)

        if wok then
            gui.set_color(state.fc_btns.ignore_cm.box, fc.cm_alert and vmath.vector4(0.62, 0.24, 0.06, 0.98) or vmath.vector4(0.24, 0.16, 0.06, 0.92))
            gui.set_color(state.fc_btns.ignore_cm.lbl, vmath.vector4(1.0, 0.86, 0.42, 1.0))
            gui.set_color(state.fc_btns.cut_wire.box, vmath.vector4(0.48, 0.10, 0.10, 0.96))
            gui.set_color(state.fc_btns.cut_wire.lbl, vmath.vector4(1.0, 0.88, 0.86, 1.0))
        else
            style_toggle_btn(state.fc_btns.ignore_cm, false, false)
            style_toggle_btn(state.fc_btns.cut_wire, false, false)
        end
    end

    -- Update Top-Down Geo-Plot at 10 Hz when open
    gui.set_enabled(state.geo_panel, (state.geo_open == true) and (focus_kind ~= "tomahawk"))
    if state.geo_open then
        local scale_yd = PLOT_SCALES_YD[state.plot_scale_idx] or 5000
        gui.set_text(state.geo_scale_lbl, string.format("RNG %dk", math.floor(scale_yd / 1000 + 0.5)))
        if state.dragging_geo then
            gui.set_text(state.geo_footer, "MOVING GEO-PLOT...")
            gui.set_color(state.geo_footer, vmath.vector4(1.0, 0.88, 0.36, 0.98))
        elseif te and fc and fc.wire_intact then
            gui.set_text(state.geo_footer, "CLICK MAP: STEER | DRAG BAR")
            gui.set_color(state.geo_footer, vmath.vector4(0.45, 0.96, 1.0, 0.94))
        elseif te then
            gui.set_text(state.geo_footer, "AUTONOMOUS | DRAG BAR")
            gui.set_color(state.geo_footer, vmath.vector4(1.0, 0.68, 0.30, 0.92))
        else
            gui.set_text(state.geo_footer, "DRAG BAR TO MOVE | N-UP")
            gui.set_color(state.geo_footer, vmath.vector4(0.62, 0.86, 0.94, 0.90))
        end
        state.plot_accum = (state.plot_accum or 0.0) + dt
        if state.plot_accum >= 0.10 then
            state.plot_accum = 0.0
            render_geo_plot(state)
        end
    end

    -- Target Picture-in-Picture (PiP) under Geo-Plot when player has a full TMA solution
    if state.pip_panel then
        local pip_show = false
        if is_sub and state.geo_open then
            local sx = _G.sub_x or 0.0
            local sz = _G.sub_z or 0.0
            local tma_c = _G.tma_contacts or {}
            local focused_id = _G.focused_contact_id

            local function is_full_solution(tc)
                return tc ~= nil and (tc.stage == "solution" or (tc.confidence or 0.0) >= 0.65)
            end

            local best_id, best_tc, best_dist = nil, nil, math.huge
            if focused_id and is_full_solution(tma_c[focused_id]) then
                local obj = registry.get(focused_id)
                if obj and not obj.destroyed and obj.x ~= nil and obj.z ~= nil then
                    local dx, dz = obj.x - sx, obj.z - sz
                    best_id, best_tc, best_dist = focused_id, tma_c[focused_id], math.sqrt(dx * dx + dz * dz)
                end
            end

            if not best_id then
                for id, tc in pairs(tma_c) do
                    if id ~= "submarine" and is_full_solution(tc) then
                        local obj = registry.get(id)
                        if obj and not obj.destroyed and obj.x ~= nil and obj.z ~= nil then
                            local dx, dz = obj.x - sx, obj.z - sz
                            local d = math.sqrt(dx * dx + dz * dz)
                            if d < best_dist then
                                best_id, best_tc, best_dist = id, tc, d
                            end
                        end
                    end
                end
            end

            if best_id and best_tc then
                local obj = registry.get(best_id)
                pip_show = true
                local best_name = string.upper(tostring(best_tc.hull_name or obj.class or obj.name or best_id))
                local yd = math.floor(best_dist / 3.0 + 0.5)
                local east_ft = sx - obj.x
                local north_ft = obj.z - sz
                local brg = math.floor((math.deg(math.atan2(east_ft, north_ft)) + 360.0) % 360.0 + 0.5) % 360
                local own_hdg = (_G.heading_deg or 0.0) % 360.0
                local rel = ((brg - own_hdg + 540.0) % 360.0) - 180.0
                local ox = clamp((rel / 90.0) * 52.0, -52.0, 52.0)
                local sc = clamp(1.0 + (1.0 - math.min(best_dist, 9000.0) / 9000.0) * 1.2, 0.75, 2.2)
                gui.set_position(state.pip_hull, vmath.vector3(ox, -2.0, 0))
                gui.set_scale(state.pip_hull, vmath.vector3(sc, sc, 1.0))
                local col = vmath.vector4(0.32, 0.96, 0.56, 0.95)
                gui.set_color(state.pip_hull, col)
                gui.set_color(state.pip_sail, col)
                gui.set_text(state.pip_title, "TARGET PIP [FULL SOL]")
                gui.set_color(state.pip_lbl, col)
                gui.set_text(state.pip_lbl, string.format("%s | %dyd | BRG %03d", best_name, yd, brg))
            end
        end
        gui.set_enabled(state.pip_panel, pip_show)
    end
end

local function send_cmd(torp_id, cmd, extra)
    if not torp_id then return end
    local payload = extra or {}
    payload.torp_id = torp_id
    payload.cmd = cmd
    msg.post("/game_controller", "torpedo_command", payload)
end

function M.on_input(state, action_id, action)
    if not state then return false end
    if action_id == hash("toggle_geo_plot") and action.pressed then
        state.geo_open = not state.geo_open
        if not state.geo_open then state.dragging_geo = false end
        if state.geo_open then state.plot_accum = 1.0 end
        return true
    end
    if action_id ~= hash("touch") then
        return false
    end

    -- Active drag repositioning of the Geo-Plot window
    if state.dragging_geo then
        if action.released then
            state.dragging_geo = false
            return true
        end
        local dx = action.x - state.drag_last_x
        local dy = action.y - state.drag_last_y
        state.drag_last_x = action.x
        state.drag_last_y = action.y
        local pos = gui.get_position(state.geo_panel)
        pos.x = clamp(pos.x + dx, GEO_PANEL_W * 0.5 + 8.0, gui.get_width() - GEO_PANEL_W * 0.5 - 8.0)
        pos.y = clamp(pos.y + dy, GEO_PANEL_H * 0.5 + 8.0, gui.get_height() - GEO_PANEL_H * 0.5 - 8.0)
        gui.set_position(state.geo_panel, pos)
        return true
    end

    if not action.pressed then
        return false
    end

    -- Geo-Plot interactions (buttons, drag-to-reposition, click-to-steer waypoint)
    if state.pip_panel and gui.is_enabled(state.pip_panel) and state.pip_toggle_btn then
        if gui.pick_node(state.pip_toggle_btn, action.x, action.y) then
            state.pip_collapsed = not state.pip_collapsed
            local pip_w, pip_h = GEO_PANEL_W, 108.0
            if state.pip_collapsed then
                gui.set_size(state.pip_panel, vmath.vector3(pip_w, 18.0, 0))
                gui.set_position(state.pip_panel, vmath.vector3(0.0, -GEO_PANEL_H * 0.5 - 9.0 - 6.0, 0))
                gui.set_position(state.pip_hdr, vmath.vector3(0.0, 0.0, 0))
                gui.set_enabled(state.pip_view, false)
                gui.set_enabled(state.pip_ftr, false)
                gui.set_text(state.pip_toggle_lbl, "+")
            else
                gui.set_size(state.pip_panel, vmath.vector3(pip_w, pip_h, 0))
                gui.set_position(state.pip_panel, vmath.vector3(0.0, -GEO_PANEL_H * 0.5 - pip_h * 0.5 - 6.0, 0))
                gui.set_position(state.pip_hdr, vmath.vector3(0.0, pip_h * 0.5 - 9.0, 0))
                gui.set_enabled(state.pip_view, true)
                gui.set_enabled(state.pip_ftr, true)
                gui.set_text(state.pip_toggle_lbl, "_")
            end
            return true
        end
    end

    if state.geo_open and gui.is_enabled(state.geo_panel) then
        if gui.pick_node(state.geo_collapse_btn, action.x, action.y) then
            state.geo_collapsed = not state.geo_collapsed
            local p = gui.get_position(state.geo_panel)
            if state.geo_collapsed then
                gui.set_size(state.geo_panel, vmath.vector3(GEO_PANEL_W, 22.0, 0))
                gui.set_position(state.geo_panel, vmath.vector3(p.x, p.y + (GEO_PANEL_H - 22.0) * 0.5, p.z))
                gui.set_position(state.geo_header_bar, vmath.vector3(0.0, 0.0, 0))
                gui.set_enabled(state.geo_map, false)
                gui.set_enabled(state.geo_footer_bar, false)
                gui.set_text(state.geo_collapse_lbl, "+")
            else
                gui.set_size(state.geo_panel, vmath.vector3(GEO_PANEL_W, GEO_PANEL_H, 0))
                gui.set_position(state.geo_panel, vmath.vector3(p.x, p.y - (GEO_PANEL_H - 22.0) * 0.5, p.z))
                gui.set_position(state.geo_header_bar, vmath.vector3(0.0, GEO_PANEL_H * 0.5 - 11.0, 0))
                gui.set_enabled(state.geo_map, true)
                gui.set_enabled(state.geo_footer_bar, true)
                gui.set_text(state.geo_collapse_lbl, "_")
                state.plot_accum = 1.0
            end
            return true
        elseif gui.pick_node(state.geo_scale_btn, action.x, action.y) then
            state.plot_scale_idx = (state.plot_scale_idx % #PLOT_SCALES_YD) + 1
            state.plot_accum = 1.0
            return true
        elseif gui.pick_node(state.geo_header_bar, action.x, action.y) or gui.pick_node(state.geo_footer_bar, action.x, action.y) then
            state.dragging_geo = true
            state.drag_last_x = action.x
            state.drag_last_y = action.y
            return true
        elseif gui.pick_node(state.geo_map, action.x, action.y) then
            local lx, ly = 0.0, 0.0
            if gui.screen_to_local then
                local lp = gui.screen_to_local(state.geo_map, vmath.vector3(action.screen_x or action.x, action.screen_y or action.y, 0))
                lx, ly = lp.x, lp.y
            else
                local p_pos = gui.get_position(state.geo_panel)
                local m_pos = gui.get_position(state.geo_map)
                lx = action.x - (p_pos.x + m_pos.x)
                ly = action.y - (p_pos.y + m_pos.y)
            end
            -- Check if user clicked on a Geo-Plot contact blip or bearing line to focus it
            local hit_id = nil
            local best_d = 18.0
            for _, gt in ipairs(state.geo_targets or {}) do
                local d = math.sqrt((lx - gt.lx) * (lx - gt.lx) + (ly - gt.ly) * (ly - gt.ly))
                if gt.line_ux and gt.line_uy then
                    -- Distance from click to bearing ray starting at ownship center (0, 0)
                    local proj = lx * gt.line_ux + ly * gt.line_uy
                    if proj >= 8.0 and proj <= (GEO_MAP_SZ * 0.5) then
                        local perp = math.abs(lx * (-gt.line_uy) + ly * gt.line_ux)
                        d = math.min(d, perp + 4.0)
                    end
                end
                if d < best_d then
                    best_d = d
                    hit_id = gt.id
                end
            end
            if hit_id then
                msg.post("/game_controller", "focus_contact", { id = hit_id })
                state.plot_accum = 1.0
                return true
            end
            local te, fc = get_selected_torp(state)
            if te and fc and fc.wire_intact then
                local scale_yd = PLOT_SCALES_YD[state.plot_scale_idx] or 5000
                local max_ft = scale_yd * 3.0
                local half_ui = GEO_MAP_SZ * 0.5
                local east_ft = (lx / half_ui) * max_ft
                local north_ft = (ly / half_ui) * max_ft
                local wx = (_G.sub_x or 0.0) - east_ft
                local wz = (_G.sub_z or -220.0) + north_ft
                send_cmd(te.id, "set_waypoint", { x = wx, z = wz })
            else
                -- When no wire torpedo is active, dragging anywhere on the map also repositions the plot smoothly
                state.dragging_geo = true
                state.drag_last_x = action.x
                state.drag_last_y = action.y
            end
            return true
        elseif gui.pick_node(state.geo_panel, action.x, action.y) then
            state.dragging_geo = true
            state.drag_last_x = action.x
            state.drag_last_y = action.y
            return true
        end
    end

    -- Torpedo Fire Control Panel interactions
    if gui.is_enabled(state.fc_panel) and gui.pick_node(state.fc_panel, action.x, action.y) then
        local te, fc = get_selected_torp(state)
        if not te then return true end

        if gui.pick_node(state.fc_sel_btn, action.x, action.y) then
            local list = get_friendly_torpedoes()
            if #list > 1 then
                for i = 1, #list do
                    if list[i].id == te.id then
                        local nxt = list[(i % #list) + 1]
                        state.selected_id = nxt.id
                        _G.selected_fc_torp_id = nxt.id
                        break
                    end
                end
            end
            return true
        end

        if not (fc and fc.wire_intact) then
            return true
        end

        local b = state.fc_btns
        if gui.pick_node(b.spd_quiet.box, action.x, action.y) then
            send_cmd(te.id, "set_speed", { value = "quiet" })
        elseif gui.pick_node(b.spd_cruise.box, action.x, action.y) then
            send_cmd(te.id, "set_speed", { value = "cruise" })
        elseif gui.pick_node(b.spd_sprint.box, action.x, action.y) then
            send_cmd(te.id, "set_speed", { value = "sprint" })
        elseif gui.pick_node(b.son_passive.box, action.x, action.y) then
            send_cmd(te.id, "set_sonar", { value = "passive" })
        elseif gui.pick_node(b.son_auto.box, action.x, action.y) then
            send_cmd(te.id, "set_sonar", { value = "auto" })
        elseif gui.pick_node(b.son_active.box, action.x, action.y) then
            send_cmd(te.id, "set_sonar", { value = "active" })
        elseif gui.pick_node(b.srch_snake.box, action.x, action.y) then
            send_cmd(te.id, "set_search", { value = "snake" })
        elseif gui.pick_node(b.srch_circle.box, action.x, action.y) then
            send_cmd(te.id, "set_search", { value = "circle" })
        elseif gui.pick_node(b.dep_up.box, action.x, action.y) then
            send_cmd(te.id, "set_depth", { delta = -50.0 })
        elseif gui.pick_node(b.dep_dn.box, action.x, action.y) then
            send_cmd(te.id, "set_depth", { delta = 50.0 })
        elseif gui.pick_node(b.dep_layer.box, action.x, action.y) then
            local lyr = _G.layer_depth_ft or 300.0
            local target_d = ((fc.depth_ft or 400.0) >= lyr) and math.max(80.0, lyr - 100.0) or (lyr + 120.0)
            send_cmd(te.id, "set_depth", { depth_ft = target_d })
        elseif gui.pick_node(b.dep_auto.box, action.x, action.y) then
            send_cmd(te.id, "set_depth", { auto = true })
        elseif gui.pick_node(b.steer_l.box, action.x, action.y) then
            send_cmd(te.id, "steer_delta", { delta_deg = -15.0 })
        elseif gui.pick_node(b.steer_r.box, action.x, action.y) then
            send_cmd(te.id, "steer_delta", { delta_deg = 15.0 })
        elseif gui.pick_node(b.resync.box, action.x, action.y) then
            send_cmd(te.id, "resync_auto", { target_key = _G.focused_contact_id })
        elseif gui.pick_node(b.ignore_cm.box, action.x, action.y) then
            send_cmd(te.id, "ignore_cm")
        elseif gui.pick_node(b.cut_wire.box, action.x, action.y) then
            send_cmd(te.id, "cut_wire")
        end
        return true
    end

    return false
end

function M.reset(state)
    if not state then return end
    state.selected_id = nil
    state.dragging_geo = false
    state.wire_notice_ttl = 0.0
    if state.wire_toast then gui.set_enabled(state.wire_toast, false) end
    if state.fc_panel then gui.set_enabled(state.fc_panel, false) end
    if state.pip_panel then gui.set_enabled(state.pip_panel, false) end
    if state.geo_panel then
        gui.set_position(state.geo_panel, geo_init_pos())
    end
end

function M.final(state)
    if state and state.plot_tex_ready then
        pcall(gui.delete_texture, "geo_plot_tex")
        state.plot_tex_ready = false
    end
end

return M
