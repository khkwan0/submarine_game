# Subgame Architecture & Conventions

Defold 3D submarine simulation (1 Defold unit = 1 ft, sea level = `y: 0`).

## Directory Hierarchy
- `assets/submarines/<class>/` — raw `.blend` / `.glb` files and split per-part `.glb` meshes (e.g., `virginia/`, `yasen/`).
- `main/submarines/<class>/` — everything specific to that class: `.model` files, `specs.lua`, `<class>.collection`, `<class>.collectionfactory`, and class-specific scripts.
- `main/ships/<class>/` & `main/weapons/<class>/` — same per-class structure for surface ships and weapons/countermeasures.
- `main/core/` — universal, class-agnostic engine scripts (`game_controller.script`, `registry.lua`, `world_object.lua`, `tma.lua`, `player.script`, `underwater.script`, `camera_track.script`).
- `main/levels/` — data-driven level definitions (`level_01.lua`, ...) and `level_loader.lua`.

## Hard Architectural Rules
1. **Name scripts by object/class, never by role**: e.g., `virginia.script`, `yasen_sub.script` — never `enemy_sub.script` or `player_virginia.script`.
2. **Tailor class scripts strictly to what the model has**: Do not reference parts that a class does not have (e.g., no `rudder_bottom`, decals, or torpedo tubes/shutters in `yasen` scripts if the model lacks them).
3. **Keep `main/core/` completely class-agnostic**:
   - `player.script` and `underwater.script` must work with any vessel class without hardcoded class/part URLs.
   - `underwater.script` publishes `_G.underwater_uniforms`; each class pushes uniforms to its own child `#model` components via `world_object.apply_underwater_uniforms(...)`.
4. **Centralized engine coordination**:
   - `game_controller.script` (on root `game_controller` GO in `main/main.collection`) owns `level_loader`, `registry`, `CLASS_FACTORIES`, and `tma.step_all`.
   - Every active world object (submarines, ships, torpedoes, decoys) is tracked in `main/core/registry.lua`, never in ad-hoc per-script globals.
   - Vessel scripts inherit common engine plumbing (`init`, `sync`, `damage`, `is_destroyed`, `speed_multiplier`, `apply_underwater_uniforms`, `final`) from `main/core/world_object.lua`.
   - All hull damage, destruction (`0%` hull -> `destroyed = true`, `0.0 kts`, no movement), and damage-cripple rules (`< 50%` hull -> `50%` max speed) flow through `game_controller.script` (`"damage"` message) and `world_object.lua` + `registry.lua` — never ad-hoc per-script `_G` flags. Every vessel script must gate movement on `world_object.is_destroyed(self)` and scale speed with `world_object.speed_multiplier(self)`.
   - Factory spawning in `game_controller.script` must remain data-driven via `CLASS_FACTORIES[obj.class]` and generic `"spawn_init"` messages—no `if obj.class == "..."` branches.
   - Weapon launching flows through `WEAPON_FACTORIES[weapon_class]` in `game_controller.script` paired with class-specific `"open_tube_and_fire"` → `"spawn_player_weapon"` messages—never hardcode weapon classes (like `"mk48"`) in `main/core/` or `main/ui/`.
   - Level behavior rules (e.g. `allow_enemy_search_ping`, `enemy_transient_interval`, `enemy_stealth`) follow a 3-layer override flow: object scripts hold safe defaults, level files optionally override them under `rules = { ... }`, and `game_controller.script` merges and publishes them via `_G.level_rules`. Never disable level-tunable behavior inside a class script.
5. **Defold bundler constraint**: Always register dynamically loaded Lua modules (such as levels in `level_loader.lua`) in a static `require("...")` table so Defold bundles them.

## Sonar, TMA & HUD Rules
- Sonar capabilities live in each vessel's `specs.lua` under `sonar = { active_base_gain, active_quality_gain, passive_base_gain, passive_quality_gain, first_mistake_min, first_mistake_max, subsequent_mistake_gain, max_confidence, cue_cooldown_sec, proximity_range_ft, proximity_start_bonus, proximity_bonus_per_ft, proximity_min_floor, waterfall_min_snr, focus_min_snr, focus_beam_gain, focus_passive_cap, focus_rate_per_sec, bubble_threshold, solution_threshold, leg_turn_deg, leg_hold_sec, leg_gain, baffle_half_angle_deg }` and optional `towed_array = { enabled, deploy_time_sec, retract_time_sec, max_ops_speed_kts, baffle_half_angle_deg, baffle_attenuation, passive_snr_gain, turn_degrade_dps, winch_transient }` so players can upgrade sonar equipment.
- **Towed sonar array invariant**: Each submarine script runs its own 4-state towed array machine (`"retracted" | "deploying" | "deployed" | "retracting"`). Deploying/retracting emits a `WINCH` transient; once `"deployed"` and streaming steady (degraded by hard turns `> turn_degrade_dps` or high flow-noise speeds `> max_ops_speed_kts`), `tma.lua` shrinks the rear baffle blind cone from the hull angle (`25°`/`28°`) down to the array's endfire cone (`6°`/`8°`), raises baffle sensitivity, and boosts passive SNR (`1.25×` Virginia / `1.18×` Yasen).
- **Per-vessel mistake gain invariant**: `first_mistake_min` / `first_mistake_max` control the initial passive cue gain (Virginia: `0.12–0.18`; Yasen: `0.10–0.10`), and `subsequent_mistake_gain` controls each distinct follow-up mistake (Virginia: `0.04`; Yasen: `0.03`). All mistake values live in each vessel's `specs.lua` under `sonar`.
- **Linear proximity probability bonus invariant**: When a contact is within `proximity_range_ft` (Virginia default: `3,000 ft` / `1,000 yd`) and outside rear baffles, `tma.proximity_bonus(range_ft, sonar_specs)` (also returned by `tma.proximity_floor`) adds a linear bonus starting at `proximity_start_bonus` (Virginia default: `0.15` / `+15%`; Yasen default: `0.10` / `+10%` at `2,400 ft` / `800 yd`) at the threshold and increasing by `proximity_bonus_per_ft` (default: `0.01 / 30.0`, i.e., `+1%` per `30 ft` / `10 yd` closer). All bonus values and slopes live in each vessel's `specs.lua` under `sonar`.
- All passive sonar physics (self-noise, transient spikes, thermocline `layer_depth_ft` attenuation, rear baffles, narrowband focus beam, TMA course-change leg triangulation) live in `main/core/tma.lua` and run centrally in `game_controller.script` (publishing `_G.waterfall_snapshot`) — never duplicate SNR/TMA math inside `ui.gui_script`. AI submarines obey the exact same symmetric `tma.lua` acoustics and maneuvering-transient (`KNUCKLE`/`BALLAST`) rules.
- `_G.ping_sources` TTL countdown/expiry and stationary contact cleanup (e.g., `"impact"` clearing `_G.tma_contacts["impact"]`) are owned by `game_controller.script`; `ui.gui_script` only reads them for display/fade, and stationary `"impact"` indicators must not compute or show heading/speed.
- **3-stage silent-start progression**: Everyone starts silent at `0%` with no unfocused passive climb. Stage 1 (`1%–19%`) appears only on the scrolling sonar waterfall via transients/cavitation; clicking a trace focuses the narrowband beam (capped single-leg) and turning `≥ 25°` + holding steady completes TMA legs (`+leg_gain`); Stage 2 (`20%–64%`) displays the translucent yellow 3D probability bubble (`[SNAP LOCK]`); Stage 3 (`65%+`) provides full TMA readout and accurate lock (`[SOL LOCK]`).
- Close contacts respect `proximity_floor(range_ft, sonar_specs)` while audible and outside rear baffles.
- Active pings (mutual—both player and enemy pings) set `color_kind = "active"` (red), jump straight to Stage 3, and keep the bubble red until certainty fades smoothly to `0`.
- The 3D translucent probability bubble (`prob_bubble.material` / `prob_bubble.fp`) grows as certainty drops, follows the live target position, and uses the unified probability `%` (no separate `SOL %`).
- Destroyed hulls (`0%`) display `HULL: DESTROYED (0%)` (not `CRUSHED`) and force speed to `0.0 kts`.

## Verification
- `luac5.1` (and `luac`) is installed at `/usr/bin/luac5.1`. Syntax-check modified Lua, `.script`, and `.gui_script` files with `luac5.1 -p <file...>`.
