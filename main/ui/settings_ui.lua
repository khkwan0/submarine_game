-- Settings overlay UI (opened/closed with ESC, pauses the game while open).
-- Left-side menu (GAME, GRAPHICS, AUDIO, RESUME, QUIT) with right-side submarine
-- graphic fading smoothly into a solid background under the menu.
-- Supports cursor UP/DOWN + ENTER navigation and ESC / BACK from subscreens.
-- Includes a non-blocking Live Volumetric Compare bar for real-time lighting tests.
-- Built in Defold's GUI layout space (gui.get_width() x gui.get_height()) so it stays
-- properly framed and clickable at 1080p, 2K, 4K, windowed, fullscreen, and ultrawide.

local quality = require("main.core.quality")
local volumetric = require("main.core.volumetric")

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

local AA_LEVELS = {
    { label = "OFF",  val = 0, desc = "Anti-aliasing disabled" },
    { label = "LOW",  val = 1, desc = "Fast FXAA edge smoothing" },
    { label = "MED",  val = 2, desc = "Balanced FXAA smoothing" },
    { label = "HIGH", val = 3, desc = "High-quality FXAA smoothing" },
}

local MENU_ITEMS = {
    { id = "game",     label = "GAME" },
    { id = "graphics", label = "GRAPHICS" },
    { id = "audio",    label = "AUDIO" },
    { id = "resume",   label = "RESUME" },
    { id = "quit",     label = "QUIT" },
}

local COL_BG_SOLID   = vmath.vector4(0.02, 0.04, 0.07, 0.98)
local COL_PANEL      = vmath.vector4(0.04, 0.08, 0.12, 0.96)
local COL_LIVE_BAR   = vmath.vector4(0.03, 0.07, 0.11, 0.86)
local COL_BORDER     = vmath.vector4(0.22, 0.52, 0.62, 0.95)
local COL_BTN        = vmath.vector4(0.08, 0.15, 0.21, 1.00)
local COL_BTN_ACTIVE = vmath.vector4(0.16, 0.44, 0.54, 1.00)
local COL_TEST_ON    = vmath.vector4(0.56, 0.36, 0.08, 1.00)
local COL_LIVE_BTN   = vmath.vector4(0.14, 0.34, 0.46, 1.00)
local COL_MENU_IDLE  = vmath.vector4(0.05, 0.09, 0.13, 0.45)
local COL_MENU_SEL   = vmath.vector4(0.12, 0.26, 0.34, 0.92)
local COL_TEXT       = vmath.vector4(0.84, 0.95, 0.98, 1.00)
local COL_MUTED      = vmath.vector4(0.56, 0.72, 0.78, 1.00)
local COL_ACCENT     = vmath.vector4(0.95, 0.82, 0.36, 1.00)
local COL_WARN       = vmath.vector4(1.00, 0.62, 0.22, 1.00)
local COL_QUIT_TXT   = vmath.vector4(1.00, 0.55, 0.50, 1.00)

-- Submarine graphic palette (right side)
local COL_SUB_WATER  = vmath.vector4(0.04, 0.11, 0.16, 1.00)
local COL_SUB_GRID   = vmath.vector4(0.10, 0.26, 0.34, 0.28)
local COL_SUB_HULL   = vmath.vector4(0.10, 0.18, 0.23, 1.00)
local COL_SUB_DARK   = vmath.vector4(0.06, 0.11, 0.15, 1.00)
local COL_SUB_HI     = vmath.vector4(0.24, 0.48, 0.58, 0.72)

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
        aa_level = _G.aa_level,
        fullscreen_mode = _G.fullscreen_mode,
        target_resolution = _G.target_resolution,
        volumetric_mode = volumetric.current_index(),
        volumetric_intensity = volumetric.intensity(),
        test_mode = _G.test_mode == true,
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
    if type(data.aa_level) == "number" then
        _G.aa_level = clamp(math.floor(data.aa_level + 0.5), 0, 3)
    end
    if type(data.fullscreen_mode) == "boolean" then
        _G.fullscreen_mode = data.fullscreen_mode
    end
    if type(data.target_resolution) == "table" and type(data.target_resolution.w) == "number" and type(data.target_resolution.h) == "number" then
        _G.target_resolution = { w = data.target_resolution.w, h = data.target_resolution.h }
    end
    if type(data.volumetric_mode) == "number" then
        volumetric.set_index(data.volumetric_mode)
    end
    if type(data.volumetric_intensity) == "number" then
        volumetric.set_intensity(data.volumetric_intensity)
    end
    if type(data.test_mode) == "boolean" then
        _G.test_mode = data.test_mode
    end
end

local function make_box(parent, x, y, w, h, color)
    local b = gui.new_box_node(vmath.vector3(x, y, 0), vmath.vector3(w, h, 0))
    gui.set_parent(b, parent)
    gui.set_color(b, color)
    gui.set_inherit_alpha(b, false)
    return b
end

local function make_button(parent, x, y, w, h, text, color, text_scale)
    local box = make_box(parent, x, y, w, h, color or COL_BTN)
    local lbl = gui.new_text_node(vmath.vector3(0, 0, 0), text)
    gui.set_parent(lbl, box)
    gui.set_font(lbl, "default")
    gui.set_color(lbl, COL_TEXT)
    local ts = text_scale or 0.72
    gui.set_scale(lbl, vmath.vector3(ts, ts, 1))
    gui.set_pivot(lbl, gui.PIVOT_CENTER)
    gui.set_inherit_alpha(lbl, false)
    return { box = box, lbl = lbl }
end

local function make_text(parent, x, y, text, color, scale, pivot)
    local n = gui.new_text_node(vmath.vector3(x, y, 0), text)
    gui.set_parent(n, parent)
    gui.set_font(n, "default")
    gui.set_color(n, color or COL_TEXT)
    local s = scale or 0.85
    gui.set_scale(n, vmath.vector3(s, s, 1))
    gui.set_pivot(n, pivot or gui.PIVOT_CENTER)
    gui.set_inherit_alpha(n, false)
    return n
end

local function set_status(state, text, is_warn)
    if state.status_lbl then
        gui.set_text(state.status_lbl, text)
        gui.set_color(state.status_lbl, is_warn and COL_WARN or COL_MUTED)
    end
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

-- Build the stylized submarine graphic on the right side plus the horizontal
-- left-to-right gradient fade into COL_BG_SOLID under the left-side menu.
local function build_submarine_graphic(parent)
    local art = make_box(parent, 0, 0, 1280, 720, COL_SUB_WATER)

    -- Subtle sonar depth grid lines on the right half
    for i = -3, 3 do
        make_box(art, 220, i * 86, 820, 1, COL_SUB_GRID)
    end
    for i = 0, 5 do
        make_box(art, -80 + i * 130, 0, 1, 700, COL_SUB_GRID)
    end

    -- Submarine silhouette positioned on the right side, heading right
    local sub = make_box(art, 230, -10, 1, 1, vmath.vector4(0, 0, 0, 0))

    -- Main hull cylinder & top highlight
    make_box(sub, -10, 0, 480, 58, COL_SUB_HULL)
    make_box(sub, -10, 27, 466, 3, COL_SUB_HI)
    make_box(sub, -10, -24, 460, 10, COL_SUB_DARK)

    -- Rounded bow (right side)
    make_box(sub, 238, 0, 34, 48, COL_SUB_HULL)
    make_box(sub, 260, -1, 22, 34, COL_SUB_HULL)
    make_box(sub, 274, -2, 12, 18, COL_SUB_HULL)
    make_box(sub, 240, 22, 28, 3, COL_SUB_HI)

    -- Tapered stern (left side)
    make_box(sub, -264, 0, 40, 46, COL_SUB_HULL)
    make_box(sub, -296, 0, 30, 32, COL_SUB_HULL)
    make_box(sub, -320, 0, 22, 20, COL_SUB_HULL)
    make_box(sub, -264, 21, 36, 3, COL_SUB_HI)

    -- Sail / conning tower
    make_box(sub, 80, 52, 92, 52, COL_SUB_HULL)
    make_box(sub, 122, 48, 18, 42, COL_SUB_HULL)
    make_box(sub, 80, 77, 88, 3, COL_SUB_HI)
    -- Sail diving plane
    make_box(sub, 92, 48, 32, 6, COL_SUB_DARK)

    -- Periscope / masts
    make_box(sub, 90, 96, 3, 36, COL_SUB_HI)
    make_box(sub, 76, 89, 2, 22, COL_SUB_HI)

    -- Vertical rudder & stern stabilizer
    make_box(sub, -310, 34, 26, 46, COL_SUB_HULL)
    make_box(sub, -310, 56, 22, 3, COL_SUB_HI)
    make_box(sub, -310, -28, 22, 28, COL_SUB_DARK)

    -- Pump-jet / propeller shroud
    make_box(sub, -334, 0, 10, 26, COL_SUB_DARK)
    make_box(sub, -342, 0, 5, 34, COL_SUB_HI)

    -- Hull section seams
    for i = 0, 6 do
        local sx = -210 + i * 68
        make_box(sub, sx, 0, 1, 56, COL_SUB_DARK)
    end

    -- Soft ambient highlight under hull
    make_box(sub, 0, -48, 520, 2, vmath.vector4(0.16, 0.42, 0.52, 0.30))

    -- Horizontal fade from solid background on the left (under menu) to transparent on the right
    local solid_left = make_box(art, -380, 0, 540, 720, COL_BG_SOLID)
    local fade_strips = 24
    local fade_start_x = -110
    local strip_w = 24
    for i = 0, fade_strips - 1 do
        local t = (i + 0.5) / fade_strips
        local alpha = (1.0 - t) * (1.0 - t) * 0.98
        make_box(art, fade_start_x + i * strip_w, 0, strip_w + 1, 720, vmath.vector4(COL_BG_SOLID.x, COL_BG_SOLID.y, COL_BG_SOLID.z, alpha))
    end

    return art, solid_left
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
    if state.live_root then
        gui.set_position(state.live_root, vmath.vector3(gw * 0.5, gh - 112, 0))
    end
end

local function refresh_live_bar(state)
    if not state or not state.live_mode_btns then return end
    local cur_idx = volumetric.current_index()
    local cur_mode = volumetric.current()
    local v_int = volumetric.intensity()
    for i, btn in ipairs(state.live_mode_btns) do
        gui.set_color(btn.box, (i == cur_idx) and COL_BTN_ACTIVE or COL_BTN)
    end
    gui.set_text(state.live_int_lbl, string.format("%d%%", math.floor(v_int * 100.0 + 0.5)))
    gui.set_text(state.live_desc_lbl, string.format("%s  —  %s  (orbit camera freely)", cur_mode.label, cur_mode.desc))
end

local function refresh_menu_highlight(state)
    for i, entry in ipairs(state.menu_btns) do
        local sel = (i == state.menu_index)
        gui.set_color(entry.box, sel and COL_MENU_SEL or COL_MENU_IDLE)
        gui.set_enabled(entry.bar, sel)
        local item = MENU_ITEMS[i]
        if sel then
            gui.set_color(entry.lbl, COL_ACCENT)
        elseif item.id == "quit" then
            gui.set_color(entry.lbl, COL_QUIT_TXT)
        else
            gui.set_color(entry.lbl, COL_TEXT)
        end
    end
end

local function set_screen(state, screen_name)
    state.screen = screen_name
    local is_main = (screen_name == "main")
    gui.set_enabled(state.main_panel, is_main)
    gui.set_enabled(state.sub_panel, not is_main)
    if not is_main then
        gui.set_enabled(state.sub_game, screen_name == "game")
        gui.set_enabled(state.sub_graphics, screen_name == "graphics")
        gui.set_enabled(state.sub_audio, screen_name == "audio")
        if screen_name == "game" then
            gui.set_text(state.sub_title, "SETTINGS  //  GAME")
        elseif screen_name == "graphics" then
            gui.set_text(state.sub_title, "SETTINGS  //  GRAPHICS")
        elseif screen_name == "audio" then
            gui.set_text(state.sub_title, "SETTINGS  //  AUDIO")
        end
    else
        refresh_menu_highlight(state)
    end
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

    if state.info_lbl then
        gui.set_text(state.info_lbl, string.format(
            "WINDOW: %dx%d (%s)  |  3D RT: %dx%d (%.0f%%)",
            cur_w, cur_h, is_fs and "FS" or "WIN", rt_w, rt_h, cur_scale * 100.0
        ))
    end

    -- Game mode buttons
    local is_test = (_G.test_mode == true)
    if state.normal_btn and state.test_btn then
        gui.set_color(state.normal_btn.box, is_test and COL_BTN or COL_BTN_ACTIVE)
        gui.set_color(state.test_btn.box, is_test and COL_TEST_ON or COL_BTN)
        gui.set_text(state.game_mode_lbl, is_test
            and "MODE: TEST  —  ALL LIMITATIONS REMOVED (missile launch & mast depth/speed)"
            or  "MODE: NORMAL  —  Standard realism depth and speed limits active")
        gui.set_color(state.game_mode_lbl, is_test and COL_WARN or COL_MUTED)
    end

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

    local cur_aa = math.floor((tonumber(_G.aa_level) or 0) + 0.5)
    for i, btn in ipairs(state.aa_btns) do
        local aa = AA_LEVELS[i]
        gui.set_color(btn.box, (cur_aa == aa.val) and COL_BTN_ACTIVE or COL_BTN)
    end

    local q = quality.current()
    gui.set_text(state.gfx_btn.lbl, "GFX: " .. q.name)

    local v_idx = volumetric.current_index()
    for i, btn in ipairs(state.vol_btns) do
        gui.set_color(btn.box, (i == v_idx) and COL_BTN_ACTIVE or COL_BTN)
    end

    gui.set_color(state.win_btn.box, is_fs and COL_BTN or COL_BTN_ACTIVE)
    gui.set_color(state.fs_btn.box, is_fs and COL_BTN_ACTIVE or COL_BTN)

    local function update_slider(sl, norm_val, max_val)
        if not sl then return end
        local n = clamp(tonumber(norm_val) or 0, 0, 1)
        local display = n * (max_val or 1.0)
        gui.set_size(sl.fill, vmath.vector3(sl.width * n, 10, 0))
        gui.set_position(sl.thumb, vmath.vector3(-sl.width * 0.5 + sl.width * n, 0, 0))
        gui.set_text(sl.pct, string.format("%d%%", math.floor(display * 100 + 0.5)))
    end
    update_slider(state.vol_slider, volumetric.intensity() * 0.5, 2.0)
    update_slider(state.music_slider, _G.music_volume == nil and 0.15 or _G.music_volume, 1.0)
    update_slider(state.sfx_slider, _G.sfx_volume == nil and 1.0 or _G.sfx_volume, 1.0)

    refresh_menu_highlight(state)
    refresh_live_bar(state)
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

local function apply_volumetric_mode(state, idx)
    local mode = volumetric.set_index(idx)
    save_settings()
    set_status(state, mode.label .. ": " .. mode.desc, false)
    refresh(state)
end

local function activate_menu_item(state, idx)
    local item = MENU_ITEMS[idx]
    if not item then return end
    if item.id == "game" then
        set_screen(state, "game")
        refresh(state)
    elseif item.id == "graphics" then
        set_screen(state, "graphics")
        refresh(state)
    elseif item.id == "audio" then
        set_screen(state, "audio")
        refresh(state)
    elseif item.id == "resume" then
        M.set_open(state, false)
    elseif item.id == "quit" then
        msg.post("@system:", "exit", { code = 0 })
    end
end

function M.set_live_compare(state, enabled)
    if not state then return end
    state.live_compare = enabled and true or false
    if state.live_compare then
        state.open = false
        _G.paused = false
        gui.set_enabled(state.root, false)
        gui.set_enabled(state.live_root, true)
        fit_backdrop(state)
        refresh_live_bar(state)
    else
        gui.set_enabled(state.live_root, false)
    end
end

function M.init()
    load_settings()
    if _G.render_scale == nil then
        _G.render_scale = 1.0
    end
    if _G.aa_level == nil then
        local q = quality.current()
        _G.aa_level = (q and q.default_aa) or 3
    end
    if _G.fullscreen_mode == nil then
        _G.fullscreen_mode = is_currently_fullscreen()
    end
    if _G.test_mode == nil then
        _G.test_mode = false
    end
    if _G.music_volume == nil then _G.music_volume = 0.15 end
    if _G.sfx_volume == nil then _G.sfx_volume = 1.0 end

    local gw = gui.get_width()
    local gh = gui.get_height()

    local root = gui.new_box_node(vmath.vector3(gw * 0.5, gh * 0.5, 0), vmath.vector3(gw + 16, gh + 16, 0))
    gui.set_color(root, COL_BG_SOLID)
    gui.set_xanchor(root, gui.ANCHOR_NONE)
    gui.set_yanchor(root, gui.ANCHOR_NONE)
    gui.set_adjust_mode(root, gui.ADJUST_FIT)
    gui.set_enabled(root, false)

    -- Right-side submarine graphic fading into the solid background on the left
    build_submarine_graphic(root)

    -- =========================================================================
    -- MAIN MENU PANEL (left side)
    -- =========================================================================
    local main_panel = make_box(root, 0, 0, 1, 1, vmath.vector4(0, 0, 0, 0))

    make_text(main_panel, -500, 198, "SETTINGS", COL_ACCENT, 1.35, gui.PIVOT_W)
    make_box(main_panel, -370, 174, 260, 2, COL_BORDER)

    local menu_btns = {}
    for i, item in ipairs(MENU_ITEMS) do
        local y = 118 - (i - 1) * 56
        local box = make_box(main_panel, -370, y, 260, 44, COL_MENU_IDLE)
        local bar = make_box(box, -126, 0, 6, 44, COL_ACCENT)
        local lbl = make_text(box, -104, 0, item.label, item.id == "quit" and COL_QUIT_TXT or COL_TEXT, 0.96, gui.PIVOT_W)
        menu_btns[i] = { box = box, bar = bar, lbl = lbl }
    end

    make_text(main_panel, -500, -198, "UP / DOWN: SELECT   ENTER: OPEN   ESC: RESUME", COL_MUTED, 0.58, gui.PIVOT_W)

    -- =========================================================================
    -- SUBSCREEN PANEL (replaces main menu when entering GAME / GRAPHICS / AUDIO)
    -- =========================================================================
    local sub_panel = make_box(root, 0, 0, 1, 1, vmath.vector4(0, 0, 0, 0))
    gui.set_enabled(sub_panel, false)

    local sub_border = make_box(sub_panel, -120, 0, 624, 524, COL_BORDER)
    local sub_card = make_box(sub_border, 0, 0, 620, 520, COL_PANEL)

    local sub_title = make_text(sub_card, -280, 224, "SETTINGS", COL_ACCENT, 1.05, gui.PIVOT_W)
    make_box(sub_card, 0, 200, 560, 2, COL_BORDER)

    local back_btn = make_button(sub_card, -210, -226, 150, 34, "< BACK [ESC]", COL_BTN, 0.72)

    local function make_slider(parent, y, label_text, norm_val, max_val)
        local track_w = 240
        local lbl = make_text(parent, -176, y, label_text, COL_TEXT, 0.68)
        local hit = make_box(parent, 10, y, track_w + 16, 24, vmath.vector4(0, 0, 0, 0))
        local track = make_box(parent, 10, y, track_w, 10, COL_BTN)

        local fill = gui.new_box_node(vmath.vector3(-track_w * 0.5, 0, 0), vmath.vector3(track_w * norm_val, 10, 0))
        gui.set_parent(fill, track)
        gui.set_pivot(fill, gui.PIVOT_W)
        gui.set_color(fill, COL_BTN_ACTIVE)
        gui.set_inherit_alpha(fill, false)

        local thumb = gui.new_box_node(vmath.vector3(-track_w * 0.5 + track_w * norm_val, 0, 0), vmath.vector3(14, 20, 0))
        gui.set_parent(thumb, track)
        gui.set_color(thumb, COL_ACCENT)
        gui.set_inherit_alpha(thumb, false)

        local pct = make_text(parent, 176, y, string.format("%d%%", math.floor(norm_val * (max_val or 1.0) * 100 + 0.5)), COL_TEXT, 0.68)
        return { lbl = lbl, hit = hit, track = track, fill = fill, thumb = thumb, pct = pct, width = track_w }
    end

    -- -------------------------------------------------------------------------
    -- GAME SUBSCREEN
    -- -------------------------------------------------------------------------
    local sub_game = make_box(sub_card, 0, 0, 1, 1, vmath.vector4(0, 0, 0, 0))
    make_text(sub_game, 0, 128, "PLAY MODE", COL_TEXT, 0.84)
    local normal_btn = make_button(sub_game, -110, 66, 184, 48, "NORMAL", COL_BTN_ACTIVE, 0.90)
    local test_btn   = make_button(sub_game,  110, 66, 184, 48, "TEST", COL_BTN, 0.90)
    local game_mode_lbl = make_text(sub_game, 0, -4, "", COL_MUTED, 0.66)
    make_text(sub_game, 0, -44, "TEST mode removes depth and speed restrictions\nfor launching missiles and deploying masts.", COL_MUTED, 0.62)

    -- -------------------------------------------------------------------------
    -- GRAPHICS SUBSCREEN
    -- -------------------------------------------------------------------------
    local sub_graphics = make_box(sub_card, 0, 0, 1, 1, vmath.vector4(0, 0, 0, 0))
    local info_lbl = make_text(sub_graphics, 0, 178, "", COL_MUTED, 0.64)

    make_text(sub_graphics, 0, 152, "DISPLAY MODE", COL_TEXT, 0.72)
    local win_btn = make_button(sub_graphics, -84, 124, 152, 26, "WINDOWED", COL_BTN, 0.70)
    local fs_btn  = make_button(sub_graphics,  84, 124, 152, 26, "FULLSCREEN", COL_BTN_ACTIVE, 0.70)

    make_text(sub_graphics, 0, 92, "RESOLUTION PRESET", COL_TEXT, 0.72)
    local res_btns = {}
    for i, r in ipairs(RESOLUTIONS) do
        local x = (i - 3) * 108
        res_btns[i] = make_button(sub_graphics, x, 62, 100, 32, r.label .. "\n" .. r.detail, COL_BTN, 0.66)
    end

    make_text(sub_graphics, -104, 24, "3D RENDER SCALE", COL_TEXT, 0.70)
    local scale_btns = {}
    for i, s in ipairs(RENDER_SCALES) do
        local x = -240 + (i - 1) * 68
        scale_btns[i] = make_button(sub_graphics, x, -4, 62, 26, s.label, COL_BTN, 0.68)
    end

    make_text(sub_graphics, 180, 24, "GRAPHICS QUALITY", COL_TEXT, 0.70)
    local gfx_btn = make_button(sub_graphics, 180, -4, 176, 26, "GFX: " .. quality.current().name, COL_BTN_ACTIVE, 0.70)

    make_text(sub_graphics, -84, -40, "VOLUMETRIC LIGHT", COL_TEXT, 0.74)
    local live_compare_btn = make_button(sub_graphics, 180, -40, 176, 24, "LIVE COMPARE >", COL_LIVE_BTN, 0.66)

    local vol_btns = {}
    for i, m in ipairs(volumetric.MODES) do
        local col_idx = ((i - 1) % 3)
        local row_idx = math.floor((i - 1) / 3)
        local x = (col_idx - 1) * 184
        local y = -74 - row_idx * 32
        vol_btns[i] = make_button(sub_graphics, x, y, 174, 26, m.label, COL_BTN, 0.66)
    end

    local vol_slider = make_slider(sub_graphics, -142, "VOL INTENSITY", volumetric.intensity() * 0.5, 2.0)

    make_text(sub_graphics, -196, -172, "ANTI-ALIASING", COL_TEXT, 0.68)
    local aa_btns = {}
    for i, aa in ipairs(AA_LEVELS) do
        local x = -48 + (i - 1) * 80
        aa_btns[i] = make_button(sub_graphics, x, -172, 74, 22, aa.label, COL_BTN, 0.66)
    end

    local init_msg = has_defos() and "LIVE COMPARE tests shaders unpaused" or "defos NOT LOADED: Run Project > Fetch Libraries & Rebuild"
    local status_lbl = make_text(sub_graphics, 0, -198, init_msg, has_defos() and COL_MUTED or COL_WARN, 0.58)

    -- -------------------------------------------------------------------------
    -- AUDIO SUBSCREEN
    -- -------------------------------------------------------------------------
    local sub_audio = make_box(sub_card, 0, 0, 1, 1, vmath.vector4(0, 0, 0, 0))
    make_text(sub_audio, 0, 96, "AUDIO VOLUME", COL_TEXT, 0.84)
    local music_slider = make_slider(sub_audio, 34, "MUSIC", _G.music_volume, 1.0)
    local sfx_slider   = make_slider(sub_audio, -18, "SOUND", _G.sfx_volume, 1.0)

    -- Compact non-blocking top floating bar for live real-time volumetric comparison
    local live_root = gui.new_box_node(vmath.vector3(gw * 0.5, gh - 112, 0), vmath.vector3(694, 54, 0))
    gui.set_color(live_root, COL_BORDER)
    gui.set_xanchor(live_root, gui.ANCHOR_NONE)
    gui.set_yanchor(live_root, gui.ANCHOR_TOP)
    gui.set_adjust_mode(live_root, gui.ADJUST_FIT)
    gui.set_enabled(live_root, false)

    local live_panel = make_box(live_root, 0, 0, 690, 50, COL_LIVE_BAR)

    local live_mode_btns = {}
    for i, m in ipairs(volumetric.MODES) do
        local x = -302 + (i - 1) * 70
        live_mode_btns[i] = make_button(live_panel, x, 9, 66, 22, m.short, COL_BTN, 0.60)
    end
    local live_minus_btn = make_button(live_panel, 106, 9, 24, 22, "-", COL_BTN, 0.72)
    local live_int_lbl   = make_text(live_panel, 140, 9, "100%", COL_ACCENT, 0.64)
    local live_plus_btn  = make_button(live_panel, 174, 9, 24, 22, "+", COL_BTN, 0.72)
    local live_menu_btn  = make_button(live_panel, 232, 9, 68, 22, "SETTINGS", COL_LIVE_BTN, 0.58)
    local live_done_btn  = make_button(live_panel, 302, 9, 58, 22, "DONE", vmath.vector4(0.14, 0.36, 0.24, 1.00), 0.60)
    local live_desc_lbl  = make_text(live_panel, 0, -14, "", COL_MUTED, 0.60)

    local state = {
        root = root,
        open = false,
        screen = "main",
        menu_index = 1,
        main_panel = main_panel,
        menu_btns = menu_btns,
        sub_panel = sub_panel,
        sub_title = sub_title,
        back_btn = back_btn,
        sub_game = sub_game,
        normal_btn = normal_btn,
        test_btn = test_btn,
        game_mode_lbl = game_mode_lbl,
        sub_graphics = sub_graphics,
        sub_audio = sub_audio,
        live_compare = false,
        live_root = live_root,
        live_panel = live_panel,
        live_mode_btns = live_mode_btns,
        live_minus_btn = live_minus_btn,
        live_plus_btn = live_plus_btn,
        live_int_lbl = live_int_lbl,
        live_menu_btn = live_menu_btn,
        live_done_btn = live_done_btn,
        live_desc_lbl = live_desc_lbl,
        info_lbl = info_lbl,
        status_lbl = status_lbl,
        win_btn = win_btn,
        fs_btn = fs_btn,
        res_btns = res_btns,
        scale_btns = scale_btns,
        aa_btns = aa_btns,
        gfx_btn = gfx_btn,
        live_compare_btn = live_compare_btn,
        vol_btns = vol_btns,
        vol_slider = vol_slider,
        music_slider = music_slider,
        sfx_slider = sfx_slider,
        dragging_slider = nil,
        last_w = 0,
        last_h = 0,
    }
    set_screen(state, "main")
    fit_backdrop(state)
    refresh_live_bar(state)
    return state
end

function M.set_open(state, open)
    if not state then return end
    state.open = open and true or false
    if state.open then
        state.live_compare = false
        gui.set_enabled(state.live_root, false)
        set_screen(state, "main")
    end
    _G.paused = state.open
    gui.set_enabled(state.root, state.open)
    if state.open then
        fit_backdrop(state)
        refresh(state)
    end
end

function M.toggle(state)
    if not state then return end
    if state.live_compare then
        M.set_live_compare(state, false)
        return
    end
    if state.open and state.screen ~= "main" then
        set_screen(state, "main")
        refresh(state)
        return
    end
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
    elseif state.live_compare then
        refresh_live_bar(state)
    end
end

function M.on_input(state, action_id, action)
    if not state then return false end

    if action_id == hash("settings") and action.pressed then
        M.toggle(state)
        return true
    end

    -- Non-blocking live comparison strip: only consume clicks directly on the top bar
    if state.live_compare and not state.open then
        if action_id == hash("touch") then
            if gui.pick_node(state.live_root, action.x, action.y) then
                if action.pressed then
                    for i, btn in ipairs(state.live_mode_btns) do
                        if gui.pick_node(btn.box, action.x, action.y) then
                            apply_volumetric_mode(state, i)
                            return true
                        end
                    end
                    if gui.pick_node(state.live_minus_btn.box, action.x, action.y) then
                        volumetric.set_intensity(volumetric.intensity() - 0.15)
                        save_settings()
                        refresh_live_bar(state)
                        return true
                    end
                    if gui.pick_node(state.live_plus_btn.box, action.x, action.y) then
                        volumetric.set_intensity(volumetric.intensity() + 0.15)
                        save_settings()
                        refresh_live_bar(state)
                        return true
                    end
                    if gui.pick_node(state.live_menu_btn.box, action.x, action.y) then
                        M.set_open(state, true)
                        set_screen(state, "graphics")
                        refresh(state)
                        return true
                    end
                    if gui.pick_node(state.live_done_btn.box, action.x, action.y) then
                        M.set_live_compare(state, false)
                        return true
                    end
                end
                return true
            end
        end
        return false
    end

    if not state.open then
        return false
    end

    -- Main menu navigation
    if state.screen == "main" then
        if action_id == hash("menu_up") and action.pressed then
            state.menu_index = ((state.menu_index - 2) % #MENU_ITEMS) + 1
            refresh_menu_highlight(state)
            return true
        end
        if action_id == hash("menu_down") and action.pressed then
            state.menu_index = (state.menu_index % #MENU_ITEMS) + 1
            refresh_menu_highlight(state)
            return true
        end
        if action_id == hash("menu_confirm") and action.pressed then
            activate_menu_item(state, state.menu_index)
            return true
        end
        if action_id == hash("touch") then
            for i, entry in ipairs(state.menu_btns) do
                if gui.pick_node(entry.box, action.x, action.y) then
                    if state.menu_index ~= i then
                        state.menu_index = i
                        refresh_menu_highlight(state)
                    end
                    if action.pressed then
                        activate_menu_item(state, i)
                    end
                    return true
                end
            end
        end
        return true
    end

    -- Subscreens: Back button
    if action_id == hash("touch") and action.pressed then
        if gui.pick_node(state.back_btn.box, action.x, action.y) then
            set_screen(state, "main")
            refresh(state)
            return true
        end
    end

    -- GAME subscreen
    if state.screen == "game" then
        if action_id == hash("touch") and action.pressed then
            if gui.pick_node(state.normal_btn.box, action.x, action.y) then
                _G.test_mode = false
                save_settings()
                refresh(state)
                return true
            end
            if gui.pick_node(state.test_btn.box, action.x, action.y) then
                _G.test_mode = true
                save_settings()
                refresh(state)
                return true
            end
        end
        return true
    end

    -- GRAPHICS subscreen
    if state.screen == "graphics" then
        if action_id == hash("touch") then
            local function set_vol_slider()
                local sl = state.vol_slider
                local sz = gui.get_size(sl.track)
                local half_w = sz.x * 0.5
                local sx = action.screen_x or action.x
                local sy = action.screen_y or action.y
                local lp = gui.screen_to_local(sl.track, vmath.vector3(sx, sy, 0))
                local t = clamp((lp.x + half_w) / math.max(1, sz.x), 0.0, 1.0)
                volumetric.set_intensity(t * 2.0)
                refresh(state)
            end
            if action.released then
                if state.dragging_slider == "vol" then save_settings() end
                state.dragging_slider = nil
            elseif state.dragging_slider == "vol" then
                set_vol_slider()
                return true
            end
            if action.pressed then
                if gui.pick_node(state.vol_slider.hit, action.x, action.y) or gui.pick_node(state.vol_slider.track, action.x, action.y) or gui.pick_node(state.vol_slider.thumb, action.x, action.y) then
                    state.dragging_slider = "vol"
                    set_vol_slider()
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
                    if q.default_aa ~= nil then
                        _G.aa_level = q.default_aa
                    end
                    save_settings()
                    set_status(state, "GRAPHICS QUALITY SET TO " .. q.name, false)
                    refresh(state)
                    return true
                end
                if gui.pick_node(state.live_compare_btn.box, action.x, action.y) then
                    M.set_live_compare(state, true)
                    return true
                end
                for i, btn in ipairs(state.vol_btns) do
                    if gui.pick_node(btn.box, action.x, action.y) then
                        apply_volumetric_mode(state, i)
                        return true
                    end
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
                for i, btn in ipairs(state.aa_btns) do
                    if gui.pick_node(btn.box, action.x, action.y) then
                        local aa = AA_LEVELS[i]
                        _G.aa_level = aa.val
                        save_settings()
                        set_status(state, "ANTI-ALIASING: " .. aa.label .. " — " .. aa.desc, false)
                        refresh(state)
                        return true
                    end
                end
            end
        end
        return true
    end

    -- AUDIO subscreen
    if state.screen == "audio" then
        if action_id == hash("touch") then
            local function set_slider_from_action(which, sl)
                local sz = gui.get_size(sl.track)
                local half_w = sz.x * 0.5
                local sx = action.screen_x or action.x
                local sy = action.screen_y or action.y
                local lp = gui.screen_to_local(sl.track, vmath.vector3(sx, sy, 0))
                local t = clamp((lp.x + half_w) / math.max(1, sz.x), 0.0, 1.0)
                if which == "music" then
                    _G.music_volume = t
                elseif which == "sfx" then
                    _G.sfx_volume = t
                end
                refresh(state)
            end
            if action.released then
                if state.dragging_slider then save_settings() end
                state.dragging_slider = nil
            elseif state.dragging_slider == "music" then
                set_slider_from_action("music", state.music_slider)
                return true
            elseif state.dragging_slider == "sfx" then
                set_slider_from_action("sfx", state.sfx_slider)
                return true
            end
            if action.pressed then
                if gui.pick_node(state.music_slider.hit, action.x, action.y) or gui.pick_node(state.music_slider.track, action.x, action.y) or gui.pick_node(state.music_slider.thumb, action.x, action.y) then
                    state.dragging_slider = "music"
                    set_slider_from_action("music", state.music_slider)
                    return true
                end
                if gui.pick_node(state.sfx_slider.hit, action.x, action.y) or gui.pick_node(state.sfx_slider.track, action.x, action.y) or gui.pick_node(state.sfx_slider.thumb, action.x, action.y) then
                    state.dragging_slider = "sfx"
                    set_slider_from_action("sfx", state.sfx_slider)
                    return true
                end
            end
        end
        return true
    end

    -- Swallow clicks/inputs while settings overlay is open
    return true
end

return M
