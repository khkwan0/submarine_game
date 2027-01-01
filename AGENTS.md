# Subgame Architecture & Conventions

Defold 3D submarine simulation (1 Defold unit = 1 ft, sea level = `y: 0`).

`environment.sea_state` (`0..6`, default `2`) drives Gerstner swell on `main/ocean/water_surface` and Wenz ambient noise. Mean sea level stays `y: 0`. Rebuild the camera-centered disc with `python3 main/ocean/build_water_surface.py`. Domain details live in skills under `.agents/skills/`; read the matching skill before changing that area.

## Directory Hierarchy
- `assets/submarines/<class>/`, `assets/ships/<class>/`, `assets/weapons/<class>/` — raw `.blend` / `.glb` files, split per-part `.glb` meshes, and persistent `split_<class>.py` import scripts.
- `tools/` — shared offline asset/build utilities (e.g., `tools/split_glb.py`).
- `main/submarines/<class>/`, `main/ships/<class>/`, `main/weapons/<class>/` — class `.model` files, `specs.lua`, collection/factory, and class scripts.
- `main/core/` — class-agnostic engine scripts (`game_controller.script`, `registry.lua`, `world_object.lua`, `tma.lua`, `sonar_frustum.lua`, `sub_names.lua`, `surface_wake.lua`, `player.script`, `underwater.script`, `underwater.render_script`, `camera_track.script`).
- `main/fx/` — shared 3D visual/acoustic effects.
- `main/levels/` — data-driven level definitions and `level_loader.lua`.
- `main/ui/` — HUD, fire control, briefing, and settings.

## Hard Architectural Rules
1. **Name scripts by object/class, never by role**: e.g., `virginia.script`, `yasen_sub.script` — never `enemy_sub.script` or `player_virginia.script`.
2. **Tailor class scripts strictly to what the model has**: do not reference parts a class lacks.
3. **Keep `main/core/` completely class-agnostic**: `player.script` and `underwater.script` must work with any vessel class. `underwater.script` publishes `_G.underwater_uniforms`; each class pushes uniforms to its own child `#model` components via `world_object.apply_underwater_uniforms(...)`.
4. **Centralized engine coordination**:
   - `game_controller.script` owns `level_loader`, `registry`, `CLASS_FACTORIES`, `WEAPON_FACTORIES`, and `tma.step_all`.
   - Every active world object is tracked in `main/core/registry.lua`.
   - Vessel scripts inherit `init`, `sync`, `damage`, `is_destroyed`, `speed_multiplier`, `apply_underwater_uniforms`, and `final` from `main/core/world_object.lua`.
   - Hull damage, destruction (`0%` -> `destroyed = true`, `0.0 kts`), and cripple (`< 50%` hull -> `50%` max speed) flow through the `"damage"` message and `world_object.lua` + `registry.lua`. Gate movement on `world_object.is_destroyed(self)` and scale speed with `world_object.speed_multiplier(self)`. Destroyed hulls display `HULL: DESTROYED (0%)`.
   - Factory spawning stays data-driven via `CLASS_FACTORIES[obj.class]` and generic `"spawn_init"` messages.
   - Weapon launching flows through `WEAPON_FACTORIES[weapon_class]` and class-specific `"open_tube_and_fire"` → `"spawn_player_weapon"` messages. Do not hardcode weapon classes in `main/core/` or `main/ui/`.
   - Level rules use a 3-layer override: object-script defaults, optional level `rules = { ... }`, then `game_controller.script` publishes `_G.level_rules`. Do not disable level-tunable behavior inside a class script.
   - AI postures (`"passive"`, `"patrol"`, `"search"`/`"weave"`, `"transit"`, `"attack"`, `"evade"`) are coordinated via `"spawn_init"`, `"set_posture"`, and `ctx.set_posture`. AI boats honor spawn `heading_deg`/`throttle` and never read true target depth/position before `ptma.depth_known`/`ptma.range_known`.
5. **Defold bundler constraint**: register dynamically loaded Lua modules in a static `require("...")` table.
6. **Persistent model import scripts**: never split, re-pivot, flip normals, or post-process a `.glb` with a throwaway inline command. Update `assets/<category>/<class>/split_<class>.py` first, then re-run it.
7. **Keep docs & skills in sync**: follow `.agents/skills/sync-invariants/SKILL.md`. Put cross-cutting hard rules in `AGENTS.md`; put domain detail in the matching skill.
8. **Do not be sycophantic**: give honest technical feedback and disagree when a proposed approach has flaws or better alternatives.

## Cross-Cutting Runtime Rules
- **Camera-target frame sync (prevents jitter/flicker on every new focusable object)**: Moving vessels, aircraft, and fast projectiles must not be followed via world-space camera lerping. In `camera_track.script`, smooth only the relative orbit offset (`*_cam_offset`, never fall through to the world-space `else` lerp branch) and handle the target's sync message (`"sync_sub_pos"`, `"sync_ford_pos"`, `"sync_reg_pos"`, `"sync_tomahawk_pos"`). The target's script must post that sync message at the end of `update()` with its final position.
- `go.set_parent(child_id, nil, true)` is deferred until end of frame. Skip 1 frame (`just_detached = true`) before integrating world `pos`/`rot`/`scale` on a detached child.
- `_G.test_mode` bypasses gameplay depth/speed limits for testing.
- Passive sonar, TMA, baffles, decoys, and waterfall math live in `main/core/tma.lua` and run in `game_controller.script`. Do not duplicate SNR/TMA math in `ui.gui_script`.
- Shadow receiver rows `_G.shadow_r0..r2` must match the projection Defold feeds shaders. On Vulkan, Metal, DirectX, and WebGPU, Defold remaps clip Z with `z' = 0.5*z + 0.5*w`; `underwater.render_script` packs that adjusted depth row. OpenGL keeps the raw projection. `render.set_projection` still takes the unadjusted light matrix. Bind the shadow map with `render.enable_texture("shadow_map", ...)`, not a texture unit: Ford, Seahawk, and weapon materials keep `tex0` for their palette and sample the deck/water shadow from the `shadow_map` sampler.

## Domain Skills
Read the matching skill before editing that area:
- Sonar, TMA, acoustics, pings, decoys, waterfall/HUD contact display: `.agents/skills/sonar-tma/SKILL.md`
- Depth/pitch, rudder, emergency blow: `.agents/skills/player-controls/SKILL.md`
- Virginia model, silos, shaders, decoy launch: `.agents/skills/virginia-model/SKILL.md`
- MH-60 Seahawk Blender lineage, fuselage/cabin scripts: `.agents/skills/mh60-model/SKILL.md`
- HUD buttons, settings menu, focus-aware panels: `.agents/skills/gui-style/SKILL.md`
- New vessel class: `.agents/skills/add-vessel/SKILL.md`
- GLB import/re-import: `.agents/skills/import-model/SKILL.md`
- Level authoring: `.agents/skills/author-level/SKILL.md`
- Audio assets: `.agents/skills/audio/SKILL.md`
- Surface wakes: `main/core/surface_wake.lua` collects `specs.wake` from registry objects near the surface and drives `water_surface` hull slots plus world-locked foam stamps. New vessels that travel on the surface need a `wake` block in `specs.lua`.
- Shaders and materials: `.agents/skills/shader/SKILL.md`

## Verification
- Syntax-check modified Lua, `.script`, and `.gui_script` files with `luac5.1 -p <file...>`.
- Do not build, hot-reload, launch, or restart the Defold project after code changes. The user builds and runs the game.
