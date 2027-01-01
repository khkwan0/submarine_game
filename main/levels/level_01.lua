-- Level 01: Helm Basics, Passive Tracking & Baffle Approach (Tutorial)
local level = {
    id = "level_01",
    name = "Helm Basics & Passive Tracking",
    briefing = "Master camera, speed, rudder, and depth controls, then track a passive Yasen-class submarine using 3-leg TMA and slip into its rear baffles.",
    rules = {
        allow_enemy_search_ping = false,
        allow_enemy_towed_array = false, -- Keep rear baffles (±28°) wide open for baffle-approach training
        allow_player_ping = false,       -- Disable active ping for passive-tracking tutorial
        allow_player_torpedoes = false,  -- Disable torpedoes for passive-tracking tutorial
        allow_player_decoys = true,      -- Enabled for testing decoy tubes
        enable_proximity_bonus = false,
        enemy_first_transient_sec = { min = 9999.0, max = 9999.0 },
        enemy_transient_interval = { min = 9999.0, max = 9999.0 },
        enemy_transit_interval = { min = 9999.0, max = 9999.0 },
        enemy_stealth = 1.0,
    },

    environment = {
        sea_floor_ft = 2400.0,
        sea_floor_contours = {
            { kind = "seamount", x = -2500.0, z = -6000.0, radius = 2200.0, height_ft = 1200.0 },
            { kind = "seamount", x =  3200.0, z = -11000.0, radius = 2800.0, height_ft = 1500.0 },
            { kind = "canyon",   x1 = -1000.0, z1 = 1000.0, x2 = 1500.0, z2 = -18000.0, width_ft = 1400.0, depth_ft = 900.0 },
        },
        water_temp_c = 6.0,
        sea_state = 2, -- 0..6 (Wenz ambient noise SS2 = 56 dB; visual waves ~3.5 ft Hs)
        layer_depth_ft = 300.0,
        visibility_ft = 2500.0,
    },

    objectives = {
        main = {
            { id = "helm_basics", text = "Complete camera, speed, rudder, and depth control checks", status = "active" },
            { id = "track_yasen", text = "Focus the waterfall trace and complete 3 TMA legs for a full solution", status = "active" },
            { id = "enter_baffles", text = "Maneuver within 1,000 yd behind the Yasen's stern baffles to ID its hull", status = "active" },
        },
        side = {
            { id = "silent_running", text = "Maintain silent running during baffle approach", status = "active" },
        },
    },

    -- No enemy subs on spawn; the passive Yasen spawns after the 6 helm/camera steps complete
    objects = {
        {
            id = "submarine",
            class = "virginia",
            faction = "friendly",
            role = "player",
            posture = "patrol",
            pos = { x = 0.0, y = -400.0, z = -220.0 },
            heading_deg = 0.0,
            throttle = 0.33, -- Start at Ahead 1/3 so Step 3 speed progression is clear
        },
        {
            id = "ford",
            class = "ford",
            name = "USS Gerald R. Ford (CVN-78)",
            faction = "friendly",
            role = "friendly_ship",
            posture = "passive",
            pos = { x = 0.0, y = 0.0, z = -220.0 },
            heading_deg = 0.0,
            throttle = 0.0,
        },
        {
            -- MH-60R Seahawk Maritime parked on CVN-78 flight deck (deck Y=64.96 ft + main tire 5.84 ft = 70.80 ft)
            id = "ford_seahawk_1",
            class = "mh60_seahawk",
            name = "MH-60R Seahawk",
            faction = "friendly",
            role = "ai",
            posture = "passive",
            pos = { x = 39.37, y = 70.80, z = -377.48 },
            heading_deg = 155.0,
            rotor_power = 0.85,
        },
    },

    events = {
        -- STEP 1: Orbit camera with middle mouse drag
        {
            id = "step_1_start",
            at_sec = 6.5,
            on_trigger = function(ctx)
                ctx.state.tut_step = 1
                ctx.state.step1_orbit_base = _G.cam_user_orbit_rad or 0.0
                _G.tutorial_highlight = nil
                _G.level_notice = "STEP 1/6 (CAMERA): Hold MIDDLE MOUSE BUTTON and drag to orbit around your submarine."
            end,
        },
        {
            id = "step_1_done",
            condition = function(ctx)
                if ctx.state.tut_step ~= 1 then return false end
                local dorbit = (_G.cam_user_orbit_rad or 0.0) - (ctx.state.step1_orbit_base or 0.0)
                return dorbit >= 3.2
            end,
            on_trigger = function(ctx)
                ctx.state.tut_step = 2
                ctx.state.step2_zoom_base = _G.cam_user_zoom_ft or 0.0
                _G.level_notice = "STEP 2/6 (ZOOM): Scroll the MOUSE WHEEL to zoom the camera in or out."
            end,
        },

        -- STEP 2: Zoom camera
        {
            id = "step_2_done",
            condition = function(ctx)
                if ctx.state.tut_step ~= 2 then return false end
                local dz = (_G.cam_user_zoom_ft or 0.0) - (ctx.state.step2_zoom_base or 0.0)
                return dz >= 240.0
            end,
            on_trigger = function(ctx)
                ctx.state.tut_step = 3
                ctx.state.s3_phase = 0
                ctx.state.s3_hold = 0.0
                _G.tutorial_highlight = "speed"
                _G.level_notice = "STEP 3/6 (TELEGRAPH): Use the ENGINE ORDER TELEGRAPH to move up to AHEAD 2/3."
            end,
        },

        -- STEP 3: Speed slider (Ahead 2/3 -> Ahead Full hold 5s -> Flank hold 4s -> drop to Ahead 1/3)
        {
            id = "step_3_done",
            condition = function(ctx)
                if ctx.state.tut_step ~= 3 then return false end
                local thr = _G.throttle or 0.0
                local dt = ctx.dt or 0.016
                local ph = ctx.state.s3_phase or 0
                if ph == 0 then
                    if thr >= 0.60 then
                        ctx.state.s3_phase = 1
                        ctx.state.s3_hold = 0.0
                        _G.tutorial_highlight = nil
                        _G.level_notice = "STEP 3/6 (SPEED): Now push to AHEAD FULL and hold 5s — notice your acoustics change!"
                    end
                elseif ph == 1 then
                    if thr >= 0.90 then
                        ctx.state.s3_hold = (ctx.state.s3_hold or 0.0) + dt
                        if ctx.state.s3_hold >= 5.0 then
                            ctx.state.s3_phase = 2
                            ctx.state.s3_hold = 0.0
                            _G.level_notice = "STEP 3/6 (SPEED): Push to FLANK and hold 4s — notice the loud cavitation/flow noise!"
                        end
                    end
                elseif ph == 2 then
                    if thr >= 1.20 then
                        ctx.state.s3_hold = (ctx.state.s3_hold or 0.0) + dt
                        if ctx.state.s3_hold >= 4.0 then
                            ctx.state.s3_phase = 3
                            _G.level_notice = "STEP 3/6 (SPEED): Good! Now drop throttle back down to AHEAD 1/3 (quiet)."
                        end
                    end
                elseif ph == 3 then
                    if thr >= 0.20 and thr <= 0.42 then
                        return true
                    end
                end
                return false
            end,
            on_trigger = function(ctx)
                ctx.state.tut_step = 4
                ctx.state.s4_phase = 0
                ctx.state.s4_hold = 0.0
                _G.tutorial_highlight = "rudder"
                _G.level_notice = "STEP 4/6 (RUDDER): Set rudder to RIGHT 12 (10-14) and hold for 5s."
            end,
        },

        -- STEP 4: Rudder Right 12 hold 5s -> Amidships hold 5s
        {
            id = "step_4_done",
            condition = function(ctx)
                if ctx.state.tut_step ~= 4 then return false end
                local ro = _G.rudder_order or 0.0
                local dt = ctx.dt or 0.016
                local ph = ctx.state.s4_phase or 0
                if ph == 0 then
                    -- Right 10..15 corresponds to rudder_order -0.32..-0.52
                    if ro <= -0.32 and ro >= -0.52 then
                        ctx.state.s4_hold = (ctx.state.s4_hold or 0.0) + dt
                        if ctx.state.s4_hold >= 5.0 then
                            ctx.state.s4_phase = 1
                            ctx.state.s4_hold = 0.0
                            _G.level_notice = "STEP 4/6 (RUDDER): Now return rudder to AMIDSHIPS (0) and hold steady for 5s."
                        end
                    end
                elseif ph == 1 then
                    if math.abs(ro) <= 0.07 then
                        ctx.state.s4_hold = (ctx.state.s4_hold or 0.0) + dt
                        if ctx.state.s4_hold >= 5.0 then
                            return true
                        end
                    end
                end
                return false
            end,
            on_trigger = function(ctx)
                ctx.state.tut_step = 5
                ctx.state.s5_phase = 0
                ctx.state.s5_hold = 0.0
                ctx.state.s5_pitched = false
                _G.tutorial_highlight = "depth"
                _G.level_notice = "STEP 5/6 (DEPTH CTL): Drag ORDERED DEPTH to 500 ft (hold Left Shift for fine tuning) & release — pitch auto-dives and levels!"
            end,
        },

        -- STEP 5: Ordered depth dive to 500 ft in DEPTH CTL (auto-pitch & auto-level)
        {
            id = "step_5_done",
            condition = function(ctx)
                if ctx.state.tut_step ~= 5 then return false end
                local ord_d = _G.target_depth_ft or 400.0
                local depth = _G.depth_ft or 400.0
                local p_cur = _G.pitch_deg or 0.0
                return ord_d >= 480.0 and ord_d <= 520.0 and depth >= 488.0 and math.abs(p_cur) <= 3.0
            end,
            on_trigger = function(ctx)
                ctx.state.tut_step = 6
                ctx.state.s6_phase = 0
                _G.level_notice = "STEP 6/6 (DEPTH CTL): Now drag ORDERED DEPTH to 200 ft & release (you can also adjust pitch steepness) — watch it auto-level at 200 ft!"
            end,
        },

        -- STEP 6: Ordered depth climb to 200 ft in DEPTH CTL (auto-levels cleanly at 200 ft)
        {
            id = "step_6_done",
            condition = function(ctx)
                if ctx.state.tut_step ~= 6 then return false end
                local ord_d = _G.target_depth_ft or 400.0
                local depth = _G.depth_ft or 400.0
                local p_cur = _G.pitch_deg or 0.0
                return ord_d >= 180.0 and ord_d <= 220.0 and depth <= 215.0 and math.abs(p_cur) <= 3.0
            end,
            on_trigger = function(ctx)
                ctx.state.tut_step = 7
                _G.tutorial_highlight = nil
                if ctx and ctx.set_objective then
                    ctx.set_objective("helm_basics", "complete")
                end
                -- Spawn the passive Yasen 3,000 yd (9,000 ft) off the player's current port beam, heading opposite
                local px = _G.sub_x or 0.0
                local pz = _G.sub_z or -220.0
                local py = -(_G.depth_ft or 200.0)
                local hdg = (_G.heading_deg or 0.0) % 360.0
                local port_brg = math.rad((hdg - 90.0) % 360.0)
                local ex = px - math.sin(port_brg) * 9000.0
                local ez = pz + math.cos(port_brg) * 9000.0
                if ctx and ctx.spawn_object then
                    ctx.spawn_object({
                        id = "enemy_sub",
                        class = "yasen",
                        faction = "hostile",
                        role = "ai",
                        posture = "passive",
                        pos = { x = ex, y = py, z = ez },
                        heading_deg = (hdg + 180.0) % 360.0,
                        throttle = 0.38, -- ~7.6 kts steady coolant pump line
                    })
                end
                _G.level_notice = "SONAR 1/5: New contact on port beam! Click the waterfall trace (or Geo-Plot bearing line) to FOCUS."
            end,
        },

        -- SONAR TUTORIAL (begins after Step 6 spawns the passive Yasen)
        {
            id = "sonar_1_focus",
            condition = function(ctx)
                return ctx.state.tut_step == 7 and _G.focused_contact_id == "enemy_sub"
            end,
            on_trigger = function(ctx)
                ctx.state.tut_step = 8
                _G.level_notice = "SONAR 2/5 (LEG 1): Keep rudder AMIDSHIPS and hold steady for 4s to lock baseline bearing rate."
            end,
        },
        {
            id = "sonar_2_leg1",
            condition = function(ctx)
                if ctx.state.tut_step ~= 8 then return false end
                local tc = _G.tma_contacts and _G.tma_contacts["enemy_sub"]
                return tc ~= nil and (tc.leg_count or 0) >= 1
            end,
            on_trigger = function(ctx)
                ctx.state.tut_step = 9
                _G.level_notice = "SONAR 3/5 (LEG 2): Set RUDDER LEFT 10-12 to turn 25+ deg, then center rudder (AMIDSHIPS) & hold steady."
            end,
        },
        {
            id = "sonar_3_leg2",
            condition = function(ctx)
                if ctx.state.tut_step ~= 9 then return false end
                local tc = _G.tma_contacts and _G.tma_contacts["enemy_sub"]
                return tc ~= nil and (tc.leg_count or 0) >= 2
            end,
            on_trigger = function(ctx)
                ctx.state.tut_step = 10
                _G.level_notice = "SONAR 4/5 (LEG 3): Snap lock! Turn 25+ deg again (RUDDER LEFT 10-12), center rudder, & hold for full solution."
            end,
        },
        {
            id = "sonar_4_baffles",
            condition = function(ctx)
                if ctx.state.tut_step ~= 10 then return false end
                local tc = _G.tma_contacts and _G.tma_contacts["enemy_sub"]
                return tc ~= nil and (tc.stage == "solution" or (tc.confidence or 0.0) >= 0.65)
            end,
            on_trigger = function(ctx)
                ctx.state.tut_step = 11
                if ctx and ctx.set_objective then
                    ctx.set_objective("track_yasen", "complete")
                end
                _G.level_notice = "SONAR 5/5: Solution locked! Stay <= Ahead 2/3 (14 kts) and slip within 1,000 yd behind the Yasen's stern baffles."
            end,
        },
        {
            id = "sonar_5_complete",
            condition = function(ctx)
                if ctx.state.tut_step ~= 11 then return false end
                local tc = _G.tma_contacts and _G.tma_contacts["enemy_sub"]
                return tc ~= nil and tc.signature_identified == true
            end,
            on_trigger = function(ctx)
                ctx.state.tut_step = 12
                ctx.state.rtb_wait = 0.0
                if ctx and ctx.set_objective then
                    ctx.set_objective("enter_baffles", "complete")
                end
                _G.level_notice = "TUTORIAL COMPLETE! Hull signature identified from inside the Yasen's rear baffles."
            end,
        },
        {
            id = "rtb_hmnb_clyde",
            condition = function(ctx)
                if ctx.state.tut_step ~= 12 then return false end
                ctx.state.rtb_wait = (ctx.state.rtb_wait or 0.0) + (ctx.dt or 0.016)
                return ctx.state.rtb_wait >= 8.0
            end,
            on_trigger = function(ctx)
                ctx.state.tut_step = 13
                _G.base_waypoint = { name = "HMNB CLYDE", x = 0.0, z = 18000.0 }
                _G.level_notice_color = vmath.vector4(0.28, 0.96, 0.45, 1.0)
                _G.level_notice = "ORDERS: Head back to HMNB Clyde. Follow the green base marker on your HUD & Geo-Plot."
            end,
        },
    },
}

return level
