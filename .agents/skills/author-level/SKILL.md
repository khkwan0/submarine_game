---
name: author-level
description: >-
  Create or modify a data-driven level Lua file under main/levels/ with sea floor depth,
  bathymetry contours (seamounts, ridges, canyons), main/side objectives, initial objects
  (explicit or "random" positions, postures), and timed/conditional events.
---

# Author a Data-Driven Level

## 1. Create `main/levels/<level_id>.lua`
Return a Lua table with these sections:

- **Metadata**: `id`, `name`, `briefing`.
- **`rules`** (optional overrides enforced by `game_controller.script` via `_G.level_rules`):
  - `allow_enemy_search_ping`: boolean (default `true`).
  - `allow_enemy_towed_array`: boolean (default `true`; set `false` to keep enemy rear baffles wide open).
  - `allow_player_ping`: boolean (default `true`; set `false` to disable active ping & show a blinking red alert if clicked).
  - `allow_player_torpedoes`: boolean (default `true`; set `false` to disable torpedo launches & show a blinking red alert if clicked).
  - `allow_player_decoys`: boolean (default `true`; set `false` to disable decoy launches & show a blinking red alert if clicked).
  - `enable_proximity_bonus`: boolean (default `true`; toggles linear proximity probability bonus per level).
  - `baffle_id_range_ft`: number (default `3000.0` / `1,000 yd`; behind-baffles hull signature ID distance).
  - `enemy_first_transient_sec`: `{ min = 20.0, max = 60.0 }` (or number) — quiet opening window before each AI submarine's first traceable acoustic mistake.
  - `enemy_transient_interval`: `{ min = 18.0, max = 40.0 }` seconds between AI crew/machinery transients.
  - `enemy_transit_interval`: `{ min = 75.0, max = 135.0 }` seconds between AI operational reposition transit bursts.
  - `enemy_stealth`: `[0.0..1.0]` (`0` = reckless/noisy, `1` = very stealthy; scales transient & transit intervals).
- **`environment`**:
  - `sea_floor_ft`: baseline bottom depth in feet.
  - `sea_floor_contours`: list of bathymetry features evaluated by `level_loader.get_sea_floor_ft(state, x, z)` and `sample_sea_floor_grid(...)`:
    - `{ kind = "seamount" | "peak" | "ridge", x, z, radius, height_ft }`
    - `{ kind = "canyon" | "trench", x1, z1, x2, z2, width_ft, depth_ft }`
  - `water_temp_c`, `sea_state` (`0..6`, Wenz ambient noise `46..76 dB` and visual wave height/wavelength, default `2`), optional `ambient_noise_db` override, `layer_depth_ft` (thermocline depth in feet, default `300.0`), optional `layer_loss_db` override (default `9.0 dB` broadband / `6.5 dB` narrowband), `visibility_ft`.
- **`objectives`**:
  - `main = { { id = "...", text = "...", status = "active" }, ... }`
  - `side = { { id = "...", text = "...", status = "active" }, ... }`
- **`objects`**:
  - Each entry: `{ id, class, faction, role, posture, pos, heading_deg, throttle }` plus optional `name` (explicit hull name revealed on 100% / behind-baffle signature ID; if omitted, auto-picked from `main/core/sub_names.lua` using the class's `specs.nationality`).
  - `posture`:
    - `"passive"`: tutorial/target mode (straight steady heading/speed/depth, no towed array, no attacks).
    - `"patrol"`: disciplined steady patrol legs (`45–75s` steady course/speed/depth, gentle rudder to avoid `KNUCKLE`).
    - `"search"` (alias `"weave"`): active sweeping `±45°` S-turns with speed & thermocline depth sweeps.
    - `"transit"`: straight steady heading/depth at brisk transit speed.
    - `"attack"`: aggressive hunter-killer sweep, faster sonar focus reaction, shorter TMA legs, full rudder.
    - `"evade"`: defensive break-contact evasion (turns away from threat/torpedo, crosses thermocline, holds fire).
  - `pos` can be an explicit `{ x = ..., y = ..., z = ... }` table **or** the keyword `"random"` (resolved safely above the sea floor contour by `level_loader.resolve_pos`, with optional `min_range_ft` / `max_range_ft`).
  - Player submarine defaults to Ahead 2/3 (`throttle = 0.67`).
- **`events`**:
  - List of `{ id, at_sec, condition = function(ctx) ... end, on_trigger = function(ctx) ... end }`.
  - `ctx` provides `ctx.state`, `ctx.dt`, `ctx.elapsed`, `ctx.registry`, `ctx.spawn_object(obj)` (dynamic mid-mission spawning via `CLASS_FACTORIES`), `ctx.set_posture(target_id_or_faction, posture)`, and `ctx.set_objective(obj_id, status)`.
  - Camera tutorial inputs are tracked via `_G.cam_user_orbit_rad` and `_G.cam_user_zoom_ft` (reset on level load).

## 2. Register the Level Module (Defold Bundler)
1. Add a static literal `require("main.levels.<level_id>")` entry to `LEVELS` in `main/levels/level_loader.lua`.
2. Add `[hash("<level_id>")] = "main.levels.<level_id>"` to `LEVEL_MAP` in `main/core/game_controller.script`.

## 3. Scenario Design Guidelines
- **Tutorial / stealth training levels**: Use `"passive"` posture + `allow_enemy_towed_array = false`, disable unneeded player tools via `allow_player_ping`/`allow_player_torpedoes`/`allow_player_decoys = false`, and spawn the target outside the enemy's quiet-tonal detection range (`> ~2,500 yd`) so the player acquires contact first.
- **Multi-enemy (1v2 / 1v3) combat levels**: Mix AI postures (e.g. one `"attack"`, one `"patrol"`, one `"search"` or `"transit"`) rather than putting all hostiles in nonstop `"search"` weaves — that way strict 3-leg TMA creates real tactical pressure (target prioritization, thermocline usage, and directional active-ping risk/reward) instead of repetitive Doppler-reset grind.
