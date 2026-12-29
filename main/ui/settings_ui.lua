-- Settings overlay UI (opened/closed with ESC, pauses the game while open).
-- Built in Defold's GUI layout space (gui.get_width() x gui.get_height()) so it stays
-- dead-center and accurately clickable at 1080p, 2K, 4K, windowed, fullscreen, and ultrawide.

local quality = require("main.core.quality")

local M = {}

local RESOLUTIONS = {
    { label = "NATIVE", detail = "MONITOR",   w = 0,    h = 0    },
    { label = "720p",   detail = "1280x720",  w = 1280, h = 720  },
    { label = "1080p",  detail = "1920x1080", w = 1920, h = 1080 },
    { label = "2K",     detail = "2560x1440", w = 2560, h = 1440 },
    { label = "4K",     detail = "3840x2160", w = 3840, h = 2160 },
}

local RENDER_SCALES = {
    { label = "100%", val = 1.00 },
    { label = "85%",  val = 0.85 },
    { label = "75%",  val = 0.75 },
    { label = "67%",  val = 0.67 },
    { label = "50%",  val = 0.50 },
}

local COL_BACKDROP   = vmath.vector4(0.01, 0.03, 0.05, 0.72)
local COL_PANEL      = vmath.vector4(0.04, 0.08, 0.12, 0.95)
local COL_BORDER     = vmath.vector4(0.22, 0.52, 0.62, 0.95)
local COL_BTN        = vmath.vector4(0.08, 0.15, 0.21, 1.00)
local COL_BTN_ACTIVE = vmath.vector4(0.16, 0.44, 0.54, 1.00)
local COL_RESUME     = vmath.vector4(0.14, 0.36, 0.24, 1.00)
local COL_QUIT       = vmath.vector4(0.42, 0.14, 0.14, 1.00)
local COL_TEXT       = vmath.vector4(0.84, 0.95, 0.98, 1.00)
local COL_MUTED      = vmath.vector4(0.56, 0.72, 0.78, 1.00)
local COL_ACCENT     = vmath.vector4(0.95, 0.82, 0.36, 1.00)
local COL_WARN       = vmath.vector4(1.00, 0.62, 0.22, 1.00)

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local SAVE_FILE = sys.get_save_file("subgame", "settings")

local function save_settings()
    local data = {
        music_volume = _G.music_volume,
        sfx_volume = _G.sfx_volume,
        quality_index = _G.quality_index,
        render_scale = _G.render_scale,
        fullscreen_mode = _G.fullscreen_mode,
        target_resolution = _G.target_resolution,
    }
    pcall(sys.save, SAVE_FILE, data)
end

local function load_settings()
    if _G.settings_loaded then return end
    _G.settings_loaded = true
    local ok, data = pcall(sys.load, SAVE_FILE)
    if not ok or type(data) ~= "table" then return end
    if type(data.music_volume) == "number" then
        _G.music_volume = clamp(data.music_volume, 0.0, 1.0)
    end
    if type(data.sfx_volume) == "number" then
        _G.sfx_volume = clamp(data.sfx_volume, 0.0, 1.0)
    end
    if type(data.quality_index) == "number" then
        _G.quality_index = clamp(math.floor(data.quality_index), 1, #quality.PRESETS)
    end
    if type(data.render_scale) == "number" then
        _G.render_scale = clamp(data.render_scale, 0.25, 1.0)
    end
    if type(data.fullscreen_mode) == "boolean" then
        _G.fullscreen_mode = data.fullscreen_mode
    end
    if type(data.target_resolution) == "table" and type(data.target_resolution.w) == "number" and type(data.target_resolution.h) == "number" then
        _G.target_resolution = { w = data.target_resolution.w, h = data.target_resolution.h }
    end
end

local function make_button(parent, x, y, w, h, text, color)
    local box = gui.new_box_node(vmath.vector3(x, y, 0), vmath.vector3(w, h, 0))
    gui.set_parent(box, parent)
    gui.set_color(box, color or COL_BTN)
    gui.set_inherit_alpha(box, false)

    local lbl = gui.new_text_node(vmath.vector3(0, 0, 0), text)
    gui.set_parent(lbl, box)
    gui.set_font(lbl, "default")
    gui.set_color(lbl, COL_TEXT)
    gui.set_scale(lbl, vmath.vector3(0.76, 0.76, 1))
    gui.set_pivot(lbl, gui.PIVOT_CENTER)
    gui.set_inherit_alpha(lbl, false)
    return { box = box, lbl = lbl }
end

local function make_text(parent, x, y, text, color, scale)
    local n = gui.new_text_node(vmath.vector3(x, y, 0), text)
    gui.set_parent(n, parent)
    gui.set_font(n, "default")
    gui.set_color(n, color or COL_TEXT)
    local s = scale or 0.85
    gui.set_scale(n, vmath.vector3(s, s, 1))
    gui.set_pivot(n, gui.PIVOT_CENTER)
    gui.set_inherit_alpha(n, false)
    return n
end

local function set_status(state, text, is_warn)
    gui.set_text(state.status_lbl, text)
    gui.set_color(state.status_lbl, is_warn and COL_WARN or COL_MUTED)
end

local IS_HTML5 = sys.get_sys_info().system_name == "HTML5"

local function has_defos()
    return (not IS_HTML5) and type(defos) == "table" and (defos.set_fullscreen ~= nil or defos.set_view_size ~= nil)
end

local function is_currently_fullscreen()
    if has_defos() and defos.is_fullscreen then
        return defos.is_fullscreen()
    end
    if _G.fullscreen_mode == nil then
        return true
    end
    return _G.fullscreen_mode == true
end

local function resize_os_view(w, h)
    if not has_defos() then return false end
    if defos.set_view_size then
        defos.set_view_size(nil, nil, w, h)
        return true
    elseif defos.set_window_size then
        defos.set_window_size(nil, nil, w, h)
        return true
    end
    return false
end

local function fit_backdrop(state)
    local gw = gui.get_width()
    local gh = gui.get_height()
    local ww = _G.window_w or gw
    local wh = _G.window_h or gh
    if ww <= 0 or wh <= 0 or gw <= 0 or gh <= 0 then return end
    local fit_s = math.min(ww / gw, wh / gh)
    local vis_w = ww / fit_s
    local vis_h = wh / fit_s
    gui.set_position(state.root, vmath.vector3(gw * 0.5, gh * 0.5, 0))
    gui.set_size(state.root, vmath.vector3(vis_w + 16, vis_h + 16, 0))
end

local function refresh(state)
    local cur_w = _G.window_w or gui.get_width()
    local cur_h = _G.window_h or gui.get_height()
    local rt_w = _G.render_rt_w or cur_w
    local rt_h = _G.render_rt_h or cur_h
    local cur_scale = tonumber(_G.render_scale) or 1.0
    local target = _G.target_resolution
    local is_fs = is_currently_fullscreen()
    _G.fullscreen_mode = is_fs

    gui.set_text(state.info_lbl, string.format(
        "WINDOW: %dx%d (%s)  |  3D RT: %dx%d (%.0f%%)",
        cur_w, cur_h, is_fs and "FS" or "WIN", rt_w, rt_h, cur_scale * 100.0
    ))

    for i, btn in ipairs(state.res_btns) do
        local r = RESOLUTIONS[i]
        local active = false
        if r.w == 0 then
            active = (target == nil) or (target.w == 0)
        else
            active = (target and target.w == r.w and target.h == r.h)
                or (not target and cur_w == r.w and cur_h == r.h)
        end
        gui.set_color(btn.box, active and COL_BTN_ACTIVE or COL_BTN)
    end

    for i, btn in ipairs(state.scale_btns) do
        local s = RENDER_SCALES[i]
        local active = math.abs(cur_scale - s.val) < 0.02
        gui.set_color(btn.box, active and COL_BTN_ACTIVE or COL_BTN)
    end

    local q = quality.current()
    gui.set_text(state.gfx_btn.lbl, "GFX: " .. q.name)

    gui.set_color(state.win_btn.box, is_fs and COL_BTN or COL_BTN_ACTIVE)
    gui.set_color(state.fs_btn.box, is_fs and COL_BTN_ACTIVE or COL_BTN)

    local function update_slider(sl, val)
        if not sl then return end
        local v = clamp(tonumber(val) or 0, 0, 1)
        gui.set_size(sl.fill, vmath.vector3(sl.width * v, 10, 0))
        gui.set_position(sl.thumb, vmath.vector3(-sl.width * 0.5 + sl.width * v, 0, 0))
        gui.set_text(sl.pct, string.format("%d%%", math.floor(v * 100 + 0.5)))
    end
    update_slider(state.music_slider, _G.music_volume == nil and 0.15 or _G.music_volume)
    update_slider(state.sfx_slider, _G.sfx_volume == nil and 1.0 or _G.sfx_volume)
end

local function get_native_display_size()
    if has_defos() and defos.get_displays and defos.get_current_display_id then
        local ok, displays = pcall(defos.get_displays)
        local ok2, cid = pcall(defos.get_current_display_id)
        if ok and ok2 and displays and cid and displays[cid] and displays[cid].bounds then
            local b = displays[cid].bounds
            if b.width and b.height and b.width > 0 and b.height > 0 then
                return b.width, b.height
            end
        end
    end
    return _G.window_w or 1920, _G.window_h or 1080
end

local function apply_display_mode(state, fullscreen)
    local want_fs = fullscreen and true or false
    _G.fullscreen_mode = want_fs
    if has_defos() and defos.set_fullscreen then
        local was_fs = defos.is_fullscreen and defos.is_fullscreen()
        defos.set_fullscreen(want_fs)
        if not want_fs then
            local target = _G.target_resolution
            local nw, nh = get_native_display_size()
            local ww = (target and target.w and target.w > 0) and target.w or math.min(1280, nw - 80)
            local wh = (target and target.h and target.h > 0) and target.h or math.min(720, nh - 80)
            if defos.set_borderless then
                defos.set_borderless(false)
            end
            -- Delay view resize slightly after exiting fullscreen so Linux/Windows/macOS WMs apply it cleanly
            if was_fs then
                timer.delay(0.06, false, function()
                    if defos.set_borderless then
                        defos.set_borderless(false)
                    end
                    resize_os_view(ww, wh)
                end)
            else
                resize_os_view(ww, wh)
            end
            set_status(state, string.format("WINDOWED MODE (%dx%d)", ww, wh), false)
        else
            set_status(state, "FULLSCREEN MODE (NATIVE MONITOR)", false)
        end
    elseif html5 and html5.run then
        if want_fs then
            html5.run("if(document.documentElement.requestFullscreen){document.documentElement.requestFullscreen();}")
            set_status(state, "REQUESTED FULLSCREEN (BROWSER)", false)
        else
            html5.run("if(document.exitFullscreen){document.exitFullscreen();}")
            set_status(state, "EXITED FULLSCREEN (BROWSER)", false)
        end
    else
        set_status(state, "defos NOT LOADED: Run Project > Fetch Libraries & Rebuild in Defold", true)
    end
    save_settings()
    refresh(state)
end

local function apply_resolution(state, res)
    local is_fs = is_currently_fullscreen()
    local cur_w = _G.window_w or 1920
    local cur_h = _G.window_h or 1080

    if res.w == 0 then
        _G.target_resolution = { w = 0, h = 0 }
        _G.render_scale = 1.0
        if not is_fs and has_defos() then
            local nw, nh = get_native_display_size()
            resize_os_view(nw, nh)
        end
        set_status(state, "NATIVE MONITOR RESOLUTION (100% 3D RT)", false)
        refresh(state)
        return
    end

    _G.target_resolution = { w = res.w, h = res.h }

    if not has_defos() then
        local ratio = clamp(res.h / math.max(1, cur_h), 0.25, 1.0)
        _G.render_scale = ratio
        set_status(state, "defos NOT LOADED: Run Project > Fetch Libraries & Rebuild in Defold", true)
        refresh(state)
        return
    end

    if is_fs then
        -- Borderless fullscreen stays at monitor resolution; scale 3D render target down if preset < monitor
        if res.h < cur_h then
            local ratio = clamp(res.h / math.max(1, cur_h), 0.25, 1.0)
            _G.render_scale = ratio
            set_status(state, string.format("FULLSCREEN 3D RT: %s (%.0f%% scale, native HUD)", res.label, ratio * 100.0), false)
        else
            _G.render_scale = 1.0
            set_status(state, string.format("MONITOR MAX %dx%d (switch to WINDOWED for custom window size)", cur_w, cur_h), false)
        end
    else
        _G.render_scale = 1.0
        resize_os_view(res.w, res.h)
        set_status(state, string.format("RESIZED WINDOW TO %s (%s)", res.label, res.detail), false)
    end
    save_settings()
    refresh(state)
end

local function apply_scale(state, s)
    _G.render_scale = s.val
    save_settings()
    set_status(state, string.format("3D RENDER SCALE SET TO %s (GUI stays native)", s.label), false)
    refresh(state)
end

function M.init()
    load_settings()
    if _G.render_scale == nil then
        _G.render_scale = 1.0
    end
    if _G.fullscreen_mode == nil then
        _G.fullscreen_mode = is_currently_fullscreen()
    end

    local gw = gui.get_width()
    local gh = gui.get_height()

    local root = gui.new_box_node(vmath.vector3(gw * 0.5, gh * 0.5, 0), vmath.vector3(gw + 16, gh + 16, 0))
    gui.set_color(root, COL_BACKDROP)
    gui.set_xanchor(root, gui.ANCHOR_NONE)
    gui.set_yanchor(root, gui.ANCHOR_NONE)
    gui.set_adjust_mode(root, gui.ADJUST_FIT)
    gui.set_enabled(root, false)

    local border = gui.new_box_node(vmath.vector3(0, 0, 0), vmath.vector3(544, 544, 0))
    gui.set_parent(border, root)
    gui.set_color(border, COL_BORDER)
    gui.set_inherit_alpha(border, false)

    local panel = gui.new_box_node(vmath.vector3(0, 0, 0), vmath.vector3(540, 540, 0))
    gui.set_parent(panel, border)
    gui.set_color(panel, COL_PANEL)
    gui.set_inherit_alpha(panel, false)

    make_text(panel, 0, 238, "SETTINGS  //  PAUSED", COL_ACCENT, 1.05)
    local info_lbl = make_text(panel, 0, 204, "", COL_MUTED, 0.72)

    make_text(panel, 0, 170, "DISPLAY MODE", COL_TEXT, 0.8)
    local win_btn = make_button(panel, -82, 136, 150, 32, "WINDOWED", COL_BTN)
    local fs_btn  = make_button(panel,  82, 136, 150, 32, "FULLSCREEN", COL_BTN_ACTIVE)

    make_text(panel, 0, 92, "RESOLUTION PRESET", COL_TEXT, 0.8)
    local res_btns = {}
    for i, r in ipairs(RESOLUTIONS) do
        local x = (i - 3) * 102
        res_btns[i] = make_button(panel, x, 58, 96, 36, r.label .. "\n" .. r.detail, COL_BTN)
    end

    make_text(panel, 0, 12, "3D RENDER SCALE (PERFORMANCE)", COL_TEXT, 0.8)
    local scale_btns = {}
    for i, s in ipairs(RENDER_SCALES) do
        local x = (i - 3) * 92
        scale_btns[i] = make_button(panel, x, -22, 82, 32, s.label, COL_BTN)
    end

    make_text(panel, 0, -66, "GRAPHICS QUALITY", COL_TEXT, 0.8)
    local gfx_btn = make_button(panel, 0, -98, 180, 32, "GFX: " .. quality.current().name, COL_BTN_ACTIVE)

    if _G.music_volume == nil then _G.music_volume = 0.15 end
    if _G.sfx_volume == nil then _G.sfx_volume = 1.0 end

    make_text(panel, 0, -134, "AUDIO VOLUME", COL_TEXT, 0.8)

    local function make_slider(y, label_text, val)
        local track_w = 240
        local lbl = make_text(panel, -172, y, label_text, COL_TEXT, 0.72)
        local track = gui.new_box_node(vmath.vector3(10, y, 0), vmath.vector3(track_w, 10, 0))
        gui.set_parent(track, panel)
        gui.set_color(track, COL_BTN)
        gui.set_inherit_alpha(track, false)

        local fill = gui.new_box_node(vmath.vector3(-track_w * 0.5, 0, 0), vmath.vector3(track_w * val, 10, 0))
        gui.set_parent(fill, track)
        gui.set_pivot(fill, gui.PIVOT_W)
        gui.set_color(fill, COL_BTN_ACTIVE)
        gui.set_inherit_alpha(fill, false)

        local thumb = gui.new_box_node(vmath.vector3(-track_w * 0.5 + track_w * val, 0, 0), vmath.vector3(14, 22, 0))
        gui.set_parent(thumb, track)
        gui.set_color(thumb, COL_ACCENT)
        gui.set_inherit_alpha(thumb, false)

        local pct = make_text(panel, 174, y, string.format("%d%%", math.floor(val * 100 + 0.5)), COL_TEXT, 0.72)
        return { lbl = lbl, track = track, fill = fill, thumb = thumb, pct = pct, width = track_w }
    end

    local music_slider = make_slider(-162, "MUSIC", _G.music_volume)
    local sfx_slider   = make_slider(-190, "SOUND", _G.sfx_volume)

    local init_msg = has_defos() and "Press ESC to resume" or "defos NOT LOADED: Run Project > Fetch Libraries & Rebuild"
    local status_lbl = make_text(panel, 0, -216, init_msg, has_defos() and COL_MUTED or COL_WARN, 0.66)
    local resume_btn = make_button(panel, -96, -244, 176, 34, "RESUME [ESC]", COL_RESUME)
    local quit_btn   = make_button(panel,  96, -244, 140, 34, "QUIT", COL_QUIT)

    local state = {
        root = root,
        open = false,
        info_lbl = info_lbl,
        status_lbl = status_lbl,
        win_btn = win_btn,
        fs_btn = fs_btn,
        res_btns = res_btns,
        scale_btns = scale_btns,
        gfx_btn = gfx_btn,
        music_slider = music_slider,
        sfx_slider = sfx_slider,
        dragging_slider = nil,
        resume_btn = resume_btn,
        quit_btn = quit_btn,
        last_w = 0,
        last_h = 0,
    }
    fit_backdrop(state)
    return state
end

function M.set_open(state, open)
    if not state then return end
    state.open = open and true or false
    _G.paused = state.open
    gui.set_enabled(state.root, state.open)
    if state.open then
        fit_backdrop(state)
        refresh(state)
    end
end

function M.toggle(state)
    if not state then return end
    M.set_open(state, not state.open)
end

function M.update(state)
    if not state then return end
    local w = _G.window_w or gui.get_width()
    local h = _G.window_h or gui.get_height()
    if w ~= state.last_w or h ~= state.last_h then
        state.last_w = w
        state.last_h = h
        fit_backdrop(state)
    end
    if state.open then
        refresh(state)
    end
end

function M.on_input(state, action_id, action)
    if not state then return false end

    if action_id == hash("settings") and action.pressed then
        M.toggle(state)
        return true
    end

    if not state.open then
        return false
    end

    if action_id == hash("touch") then
        local function set_slider_from_action(which, sl)
            local p = gui.get_screen_position(sl.track)
            local sz = gui.get_size(sl.track)
            local half_w = sz.x * 0.5
            local s_pos_left = gui.screen_to_local(sl.track, vmath.vector3(action.x, action.y, 0))
            local t = clamp((s_pos_left.x + half_w) / math.max(1, sz.x), 0.0, 1.0)
            if which == "music" then
                _G.music_volume = t
            else
                _G.sfx_volume = t
            end
            refresh(state)
        end

        if action.released then
            if state.dragging_slider then
                save_settings()
            end
            state.dragging_slider = nil
        elseif state.dragging_slider == "music" then
            set_slider_from_action("music", state.music_slider)
            return true
        elseif state.dragging_slider == "sfx" then
            set_slider_from_action("sfx", state.sfx_slider)
            return true
        end

        if action.pressed then
            if gui.pick_node(state.music_slider.track, action.x, action.y) or gui.pick_node(state.music_slider.thumb, action.x, action.y) then
                state.dragging_slider = "music"
                set_slider_from_action("music", state.music_slider)
                return true
            end
            if gui.pick_node(state.sfx_slider.track, action.x, action.y) or gui.pick_node(state.sfx_slider.thumb, action.x, action.y) then
                state.dragging_slider = "sfx"
                set_slider_from_action("sfx", state.sfx_slider)
                return true
            end
        end
    end

    if action_id == hash("touch") and action.pressed then
        if gui.pick_node(state.resume_btn.box, action.x, action.y) then
            M.set_open(state, false)
            return true
        end
        if gui.pick_node(state.quit_btn.box, action.x, action.y) then
            msg.post("@system:", "exit", { code = 0 })
            return true
        end
        if gui.pick_node(state.win_btn.box, action.x, action.y) then
            apply_display_mode(state, false)
            return true
        end
        if gui.pick_node(state.fs_btn.box, action.x, action.y) then
            apply_display_mode(state, true)
            return true
        end
        if gui.pick_node(state.gfx_btn.box, action.x, action.y) then
            local q = quality.cycle()
            save_settings()
            set_status(state, "GRAPHICS QUALITY SET TO " .. q.name, false)
            refresh(state)
            return true
        end
        for i, btn in ipairs(state.res_btns) do
            if gui.pick_node(btn.box, action.x, action.y) then
                apply_resolution(state, RESOLUTIONS[i])
                return true
            end
        end
        for i, btn in ipairs(state.scale_btns) do
            if gui.pick_node(btn.box, action.x, action.y) then
                apply_scale(state, RENDER_SCALES[i])
                return true
            end
        end
    end

    -- Swallow clicks/inputs while settings overlay is open
    return true
end

return M
