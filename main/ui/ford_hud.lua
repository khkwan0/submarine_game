-- Dedicated HUD panel for USS Gerald R. Ford (CVN-78)
-- Shown only when _G.focus_kind == "ford".
-- Follows the standard military console push-button style (gui-style skill).
local M = {}

local BELL_SPECS = {
    { label = "AST",  power = -0.35 },
    { label = "STOP", power =  0.00 },
    { label = "1/3",  power =  0.25 },
    { label = "2/3",  power =  0.50 },
    { label = "STD",  power =  0.75 },
    { label = "FULL", power =  1.00 },
    { label = "FLK",  power =  1.35 },
}

local MAX_RUDDER_DEG = 35.0
local RUDDER_TRACK_W = 240.0
local RUDDER_HALF_W = RUDDER_TRACK_W * 0.5

local ELEVATOR_LABELS = {
    { name = "ELEV 1", side = "STBD FWD" },
    { name = "ELEV 2", side = "STBD AFT" },
    { name = "ELEV 3", side = "PORT AFT" },
}

local COL_BEZEL_ON   = vmath.vector4(0.06, 0.08, 0.09, 0.96)
local COL_FACE_ON    = vmath.vector4(0.14, 0.19, 0.21, 0.98)
local COL_BEVEL_ON   = vmath.vector4(0.45, 0.54, 0.58, 0.45)
local COL_LED_ON     = vmath.vector4(0.24, 0.86, 0.40, 1.00)
local COL_LED_OFF    = vmath.vector4(0.08, 0.10, 0.11, 0.92)
local COL_LED_MOVE   = vmath.vector4(1.00, 0.72, 0.18, 1.00)
local COL_LBL_ON     = vmath.vector4(0.92, 0.96, 0.98, 1.00)
local COL_LBL_OFF    = vmath.vector4(0.84, 0.90, 0.92, 0.95)
local COL_SUB_LBL    = vmath.vector4(0.62, 0.76, 0.82, 0.88)

local function make_styled_btn(parent, x, y, w, h, text)
    local box = gui.new_box_node(vmath.vector3(x, y, 0), vmath.vector3(w, h, 0))
    gui.set_color(box, COL_BEZEL_ON)
    gui.set_parent(box, parent)

    local well = gui.new_box_node(vmath.vector3(0, 0, 0), vmath.vector3(w - 4, h - 4, 0))
    gui.set_color(well, vmath.vector4(0.02, 0.03, 0.04, 0.98))
    gui.set_parent(well, box)

    local face_h = h - 8
    local face = gui.new_box_node(vmath.vector3(0, 1, 0), vmath.vector3(w - 8, face_h, 0))
    gui.set_color(face, COL_FACE_ON)
    gui.set_parent(face, well)

    local bevel = gui.new_box_node(vmath.vector3(0, face_h * 0.5 - 1, 0), vmath.vector3(w - 10, 2, 0))
    gui.set_color(bevel, COL_BEVEL_ON)
    gui.set_parent(bevel, face)

    local led = gui.new_box_node(vmath.vector3(0, face_h * 0.5 - 6, 0), vmath.vector3(22, 4, 0))
    gui.set_color(led, COL_LED_OFF)
    gui.set_parent(led, face)

    local lbl = gui.new_text_node(vmath.vector3(0, -4, 0), text)
    gui.set_font(lbl, "default")
    local sc = (#text <= 4) and 0.72 or 0.64
    gui.set_scale(lbl, vmath.vector3(sc, sc, 1.0))
    gui.set_color(lbl, COL_LBL_OFF)
    gui.set_parent(lbl, face)

    return { box = box, well = well, face = face, bevel = bevel, led = led, lbl = lbl }
end

function M.init()
    local gui_w = gui.get_width()
    local root = gui.new_box_node(vmath.vector3(gui_w * 0.5, 58.0, 0), vmath.vector3(470.0, 96.0, 0))
    gui.set_color(root, vmath.vector4(0.03, 0.06, 0.08, 0.88))
    gui.set_yanchor(root, gui.ANCHOR_BOTTOM)
    gui.set_enabled(root, false)

    -- Header bar
    local hdr = gui.new_text_node(vmath.vector3(0.0, 36.0, 0), "CVN-78 HELM  |  ENGINE ORDER & RUDDER")
    gui.set_font(hdr, "default")
    gui.set_scale(hdr, vmath.vector3(0.54, 0.54, 1.0))
    gui.set_color(hdr, vmath.vector4(0.62, 0.88, 0.96, 0.95))
    gui.set_parent(hdr, root)

    -- Engine Order Telegraph (Bell) buttons
    local bell_btns = {}
    local btn_w, btn_h, gap = 58.0, 32.0, 4.0
    local total_w = #BELL_SPECS * btn_w + (#BELL_SPECS - 1) * gap
    local start_x = -total_w * 0.5 + btn_w * 0.5
    for i, spec in ipairs(BELL_SPECS) do
        local bx = start_x + (i - 1) * (btn_w + gap)
        local b = make_styled_btn(root, bx, 8.0, btn_w, btn_h, spec.label)
        b.power = spec.power
        b.label = spec.label
        bell_btns[i] = b
    end

    -- Rudder slider track
    local rud_track = gui.new_box_node(vmath.vector3(0.0, -24.0, 0), vmath.vector3(RUDDER_TRACK_W, 12.0, 0))
    gui.set_color(rud_track, vmath.vector4(0.02, 0.04, 0.06, 0.96))
    gui.set_parent(rud_track, root)

    local rud_center = gui.new_box_node(vmath.vector3(0.0, 0.0, 0), vmath.vector3(2.0, 18.0, 0))
    gui.set_color(rud_center, vmath.vector4(0.45, 0.62, 0.68, 0.85))
    gui.set_parent(rud_center, rud_track)

    -- Live actual rudder angle marker (red)
    local rud_actual = gui.new_box_node(vmath.vector3(0.0, 0.0, 0), vmath.vector3(4.0, 18.0, 0))
    gui.set_color(rud_actual, vmath.vector4(1.0, 0.28, 0.22, 0.96))
    gui.set_parent(rud_actual, rud_track)

    -- Ordered rudder handle
    local rud_knob = gui.new_box_node(vmath.vector3(0.0, 0.0, 0), vmath.vector3(10.0, 22.0, 0))
    gui.set_color(rud_knob, vmath.vector4(0.75, 0.92, 0.96, 0.98))
    gui.set_parent(rud_knob, rud_track)

    local rud_lbl_l = gui.new_text_node(vmath.vector3(-RUDDER_HALF_W - 22.0, 0.0, 0), "L35")
    gui.set_font(rud_lbl_l, "default")
    gui.set_scale(rud_lbl_l, vmath.vector3(0.50, 0.50, 1.0))
    gui.set_color(rud_lbl_l, vmath.vector4(0.70, 0.84, 0.88, 0.90))
    gui.set_parent(rud_lbl_l, rud_track)

    local rud_lbl_r = gui.new_text_node(vmath.vector3(RUDDER_HALF_W + 22.0, 0.0, 0), "R35")
    gui.set_font(rud_lbl_r, "default")
    gui.set_scale(rud_lbl_r, vmath.vector3(0.50, 0.50, 1.0))
    gui.set_color(rud_lbl_r, vmath.vector4(0.70, 0.84, 0.88, 0.90))
    gui.set_parent(rud_lbl_r, rud_track)

    local rot_lbl = gui.new_text_node(vmath.vector3(-175.0, -24.0, 0), "ROT: +0.0°/s")
    gui.set_font(rot_lbl, "default")
    gui.set_scale(rot_lbl, vmath.vector3(0.52, 0.52, 1.0))
    gui.set_color(rot_lbl, vmath.vector4(0.45, 0.94, 0.62, 0.96))
    gui.set_parent(rot_lbl, root)

    local rud_val_lbl = gui.new_text_node(vmath.vector3(175.0, -24.0, 0), "RUD: 0°")
    gui.set_font(rud_val_lbl, "default")
    gui.set_scale(rud_val_lbl, vmath.vector3(0.52, 0.52, 1.0))
    gui.set_color(rud_val_lbl, vmath.vector4(0.78, 0.92, 0.96, 0.96))
    gui.set_parent(rud_val_lbl, root)

    -- Left-side CVN-78 aircraft elevator controls (3 elevators, UP/DN)
    local gui_h = gui.get_height()
    local panel_w, panel_h = 228.0, 178.0
    local elev_panel = gui.new_box_node(vmath.vector3(panel_w * 0.5 + 16.0, gui_h * 0.50, 0.0), vmath.vector3(panel_w, panel_h, 0.0))
    gui.set_color(elev_panel, vmath.vector4(0.03, 0.06, 0.08, 0.88))
    gui.set_xanchor(elev_panel, gui.ANCHOR_LEFT)
    gui.set_enabled(elev_panel, false)

    local elev_hdr = gui.new_text_node(vmath.vector3(0.0, panel_h * 0.5 - 16.0, 0.0), "AIRCRAFT ELEVATORS")
    gui.set_font(elev_hdr, "default")
    gui.set_scale(elev_hdr, vmath.vector3(0.56, 0.56, 1.0))
    gui.set_color(elev_hdr, vmath.vector4(0.62, 0.88, 0.96, 0.95))
    gui.set_parent(elev_hdr, elev_panel)

    local elev_rows = {}
    local row_top_y = panel_h * 0.5 - 48.0
    local row_step_y = 48.0
    for i, info in ipairs(ELEVATOR_LABELS) do
        local ry = row_top_y - (i - 1) * row_step_y

        local name_lbl = gui.new_text_node(vmath.vector3(-panel_w * 0.5 + 38.0, ry + 7.0, 0.0), info.name)
        gui.set_font(name_lbl, "default")
        gui.set_scale(name_lbl, vmath.vector3(0.64, 0.64, 1.0))
        gui.set_color(name_lbl, COL_LBL_ON)
        gui.set_parent(name_lbl, elev_panel)

        local side_lbl = gui.new_text_node(vmath.vector3(-panel_w * 0.5 + 38.0, ry - 8.0, 0.0), info.side)
        gui.set_font(side_lbl, "default")
        gui.set_scale(side_lbl, vmath.vector3(0.46, 0.46, 1.0))
        gui.set_color(side_lbl, COL_SUB_LBL)
        gui.set_parent(side_lbl, elev_panel)

        local up_btn = make_styled_btn(elev_panel, 20.0, ry, 58.0, 34.0, "UP")
        local dn_btn = make_styled_btn(elev_panel, 82.0, ry, 58.0, 34.0, "DN")

        elev_rows[i] = {
            index = i,
            name_lbl = name_lbl,
            side_lbl = side_lbl,
            side_default = info.side,
            up_btn = up_btn,
            dn_btn = dn_btn,
        }
    end

    return {
        root = root,
        bell_btns = bell_btns,
        rud_track = rud_track,
        rud_actual = rud_actual,
        rud_knob = rud_knob,
        rot_lbl = rot_lbl,
        rud_val_lbl = rud_val_lbl,
        dragging_rudder = false,
        elev_panel = elev_panel,
        elev_rows = elev_rows,
    }
end

function M.update(state, is_ford)
    if not state then return end
    -- Ford reuses the sub's shared Engine Order Telegraph & Rudder sliders.
    -- Keep the legacy helm panel hidden, and show only the left-side elevator panel.
    gui.set_enabled(state.root, false)
    state.dragging_rudder = false

    if state.elev_panel then
        gui.set_enabled(state.elev_panel, is_ford)
        if is_ford then
            local elev_states = _G.ford_elevators
            for i, row in ipairs(state.elev_rows) do
                local st = elev_states and elev_states[i]
                local cur = st and st.state or "up"
                local tgt = st and st.target or "up"
                local is_moving = (cur == "moving")

                -- UP button LED: green when up, amber when moving up, dark otherwise
                if cur == "up" then
                    gui.set_color(row.up_btn.led, COL_LED_ON)
                    gui.set_color(row.up_btn.lbl, COL_LBL_ON)
                elseif is_moving and tgt == "up" then
                    gui.set_color(row.up_btn.led, COL_LED_MOVE)
                    gui.set_color(row.up_btn.lbl, COL_LBL_ON)
                else
                    gui.set_color(row.up_btn.led, COL_LED_OFF)
                    gui.set_color(row.up_btn.lbl, COL_LBL_OFF)
                end

                -- DN button LED: green when down, amber when moving down, dark otherwise
                if cur == "down" then
                    gui.set_color(row.dn_btn.led, COL_LED_ON)
                    gui.set_color(row.dn_btn.lbl, COL_LBL_ON)
                elseif is_moving and tgt == "down" then
                    gui.set_color(row.dn_btn.led, COL_LED_MOVE)
                    gui.set_color(row.dn_btn.lbl, COL_LBL_ON)
                else
                    gui.set_color(row.dn_btn.led, COL_LED_OFF)
                    gui.set_color(row.dn_btn.lbl, COL_LBL_OFF)
                end

                if is_moving then
                    local pct = math.floor((st and st.progress or 0.0) * 100.0 + 0.5)
                    gui.set_text(row.side_lbl, string.format("%s %d%%", tgt == "up" and "RISING" or "LOWER", pct))
                    gui.set_color(row.side_lbl, COL_LED_MOVE)
                else
                    gui.set_text(row.side_lbl, row.side_default)
                    gui.set_color(row.side_lbl, COL_SUB_LBL)
                end
            end
        end
    end
end

function M.on_input(state, action_id, action, is_ford)
    if not state or not is_ford then return false end
    if action_id ~= hash("touch") then return false end

    if action.pressed and state.elev_panel and gui.is_enabled(state.elev_panel) then
        for _, row in ipairs(state.elev_rows) do
            if gui.pick_node(row.up_btn.box, action.x, action.y) then
                msg.post("/ford#script", "set_elevator", { index = row.index, state = "up" })
                return true
            elseif gui.pick_node(row.dn_btn.box, action.x, action.y) then
                msg.post("/ford#script", "set_elevator", { index = row.index, state = "down" })
                return true
            end
        end
    end

    if not gui.is_enabled(state.root) then return false end

    if action.pressed then
        for _, b in ipairs(state.bell_btns) do
            if gui.pick_node(b.box, action.x, action.y) then
                _G.ford_bell = b.power
                return true
            end
        end
        if gui.pick_node(state.rud_track, action.x, action.y) then
            state.dragging_rudder = true
            local sp = gui.get_screen_position(state.rud_track)
            local norm = -math.max(-1.0, math.min(1.0, (action.x - sp.x) / RUDDER_HALF_W))
            _G.ford_rudder_order = norm
            return true
        end
    elseif state.dragging_rudder then
        if action.released then
            state.dragging_rudder = false
            return true
        else
            local sp = gui.get_screen_position(state.rud_track)
            local norm = -math.max(-1.0, math.min(1.0, (action.x - sp.x) / RUDDER_HALF_W))
            _G.ford_rudder_order = norm
            return true
        end
    end
    return false
end

return M
