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
   - Level behavior rules (e.g. `allow_enemy_search_ping`, `enemy_transient_interval`, `enemy_stealth`) follow a 3-layer override flow: object scripts hold safe defaults, level files optionally override them under `rules = { ... }`, and `game_controller.script` merges and publishes them via `_G.level_rules`. Never disable level-tunable behavior inside a class script.
5. **Defold bundler constraint**: Always register dynamically loaded Lua modules (such as levels in `level_loader.lua`) in a static `require("...")` table so Defold bundles them.

## Sonar, TMA & HUD Rules
- Sonar capabilities live in each vessel's `specs.lua` under `sonar = { active_base_gain, active_quality_gain, passive_base_gain, passive_quality_gain, max_confidence, cue_cooldown_sec, proximity_range_ft, proximity_min_floor }` so players can upgrade sonar equipment.
- Probability is additive on top of current (possibly decayed) confidence, eased smoothly upward (`target_confidence` -> `confidence`), and continuously ramped for ongoing passive noise.
- Close contacts respect `proximity_floor(range_ft, sonar_specs)`.
- Active pings (mutual—both player and enemy pings) set `color_kind = "active"` (red) and keep the bubble red until certainty fades smoothly to `0`.
- The 3D translucent probability bubble (`prob_bubble.material` / `prob_bubble.fp`) grows as certainty drops, follows the live target position, and uses the unified probability `%` (no separate `SOL %`).
- Destroyed hulls (`0%`) display `HULL: DESTROYED (0%)` (not `CRUSHED`) and force speed to `0.0 kts`.
