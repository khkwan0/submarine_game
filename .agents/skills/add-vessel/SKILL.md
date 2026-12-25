---
name: add-vessel
description: >-
  Add a new submarine or ship class from a .glb file into the Subgame Defold hierarchy,
  including splitting articulated parts, creating Defold models/collection/factory,
  inheriting world_object.lua, and registering it in CLASS_FACTORIES.
---

# Add a New Vessel Class

Use this procedure whenever the user adds a new `.glb` model for a submarine or ship.

## 1. Inspect & Split the GLB
1. Move the source `.glb` (and `.blend` if present) into `assets/submarines/<class>/` (or `assets/ships/<class>/`).
2. Inspect all nodes in the `.glb` (`name`, `mesh`, `translation`, `rotation`, `scale`).
   - Flag any **negative scales** (which invert triangle winding / backface culling) or flat shading so the user can apply scale (`Ctrl+A` -> Scale) and Shade Smooth in Blender if needed.
3. Split the `.glb` into per-part `.glb` files:
   - Combine static hull + tower into `<class>_body.glb`.
   - Extract each articulated part (`rotor`, `bow_planes`, `aft_planes`, `rudder`, etc.) into its own `.glb`, stripping the node's `translation` so the Defold child GameObject holds the exact pivot position.

## 2. Create Defold Assets (`main/submarines/<class>/`)
1. Create `.model` files for only the parts present on the model (reusing `/main/submarines/virginia/submarine.material` unless custom shading is requested).
2. Create `specs.lua` with kinematics, depth limits, and an upgradeable `sonar` parameter table (`active_base_gain`, `active_quality_gain`, `passive_base_gain`, `passive_quality_gain`, `max_confidence`, `cue_cooldown_sec`, `proximity_range_ft`, `proximity_min_floor`, `waterfall_min_snr`, `focus_min_snr`, `focus_beam_gain`, `focus_passive_cap`, `focus_rate_per_sec`, `bubble_threshold`, `solution_threshold`, `leg_turn_deg`, `leg_hold_sec`, `leg_gain`, `baffle_half_angle_deg`).
3. Create class-named scripts (never role-named):
   - `rotor.script`: spools rotor spin speed as a function of the ordered bell (`_G.throttle`).
   - `<class>.script` / `<class>_sub.script`: uses `main/core/world_object.lua` for `init`, `sync`, `apply_underwater_uniforms`, `damage`, `is_destroyed`, `speed_multiplier`, and `final`; gates movement/AI on `world_object.is_destroyed(self)` and scales speed by `world_object.speed_multiplier(self)`; articulates only the control surfaces present on this model; handles `"spawn_init"` to bind child instance IDs dynamically.
4. Create `<class>.collection` (parenting rotor and articulated parts at their extracted pivot positions) and `<class>.collectionfactory`.

## 3. Register with `game_controller`
1. Attach `#<class>_factory` to the `game_controller` GameObject in `main/main.collection`.
2. Add one entry to `CLASS_FACTORIES` and one static `require` entry to `CLASS_SPECS` in `main/core/game_controller.script`:
   ```lua
   -- CLASS_SPECS:
   <class> = require("main.submarines.<class>.specs"),
   -- CLASS_FACTORIES:
   <class> = { factory = "#<class>_factory", root = hash("/<class>") },
   ```
   Never add class-specific `if` branches or part names to `game_controller.script`.
