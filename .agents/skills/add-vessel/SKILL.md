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
3. Split the `.glb` into per-part `.glb` files using a **persistent, reusable import script** (`assets/<category>/<class>/split_<class>.py`, following the `import-model` skill — never a throwaway inline script):
   - Combine static hull + tower into `<class>_body.glb`.
   - Extract each articulated part (`rotor`, `bow_planes`, `aft_planes`, `rudder`, lids, masts, etc.) into its own `.glb`, baking vertex positions relative to each part's pivot so the Defold child GameObject holds the exact pivot position.
   - Run `python3 assets/<category>/<class>/split_<class>.py` to generate all parts, and keep it updated whenever the `.glb` is re-exported from Blender.

## 2. Create Defold Assets (`main/submarines/<class>/`)
1. Create `.model` files for only the parts present on the model (reusing `/main/submarines/virginia/submarine.material` unless custom shading is requested).
2. Create `specs.lua` with `name`, `nationality` (must match a list in `main/core/sub_names.lua`), kinematics, depth limits, and ballast parameters (`ballast_rate_fps`, `ballast_noise`, `all_stop_threshold`, `planes_min_depth_ft`). Copy `acoustics`, `sonar`, optional `towed_array`, and `active_sonar` from an existing class `specs.lua`, following the `sonar-tma` skill.
3. Create class-named scripts (never role-named):
   - `rotor.script`: spools rotor spin speed as a function of the ordered bell (`_G.throttle`).
   - `<class>.script` / `<class>_sub.script`:
     - Uses `main/core/world_object.lua` for `init`, `sync`, `apply_underwater_uniforms`, `damage`, `is_destroyed`, `speed_multiplier`, and `final`.
     - Gates movement/AI on `world_object.is_destroyed(self)` and scales speed by `world_object.speed_multiplier(self)`.
     - Articulates only the control surfaces present on this model; handles `"spawn_init"` to bind child instance IDs/initial `posture` dynamically, `"set_posture"` for runtime posture changes (`"patrol" | "search" | "transit" | "attack" | "evade"`), and `"reset_state"` for level restarts.
     - For AI classes: honors level-authored spawn `heading_deg` and `throttle`, applies a realistic sonar-operator focus reaction delay, and only uses `ptma.range_known`/`ptma.depth_known` fields (never omniscient target position/depth).
     - Runs the 4-state towed array machine (`"retracted" | "deploying" | "deployed" | "retracting"`) if `specs.towed_array.enabled`.
     - Uses `main/core/sonar_frustum.lua` with `specs.active_sonar` for directional bow sonar aiming, publishing `_G.player_active_sonar` and handling `"set_active_sonar"` / `"fire_active_ping"` (for player-controllable classes) or directional counter-detection / AI pings (for AI classes).
4. Create `<class>.collection` (parenting rotor and articulated parts at their extracted pivot positions) and `<class>.collectionfactory`.

## 3. Register with `game_controller` & Shared Systems
1. Attach `#<class>_factory` to the `game_controller` GameObject in `main/main.collection`.
2. Add one entry to `CLASS_FACTORIES` and one static `require` entry to `CLASS_SPECS` in `main/core/game_controller.script`:
   ```lua
   -- CLASS_SPECS:
   <class> = require("main.submarines.<class>.specs"),
   -- CLASS_FACTORIES:
   <class> = { factory = "#<class>_factory", root = hash("/<class>") },
   ```
   Never add class-specific `if` branches or part names to `game_controller.script`.
3. For submarines, add `<class> = <prop_offset_z>` to `CLASS_PROP_OFFSETS` in `main/fx/prop_distort.script` so the propeller wake distortion cylinder aligns with the rotor hub. `prop_distort.script` hides every submarine wake cylinder while the camera is at or above sea level (`y >= 0`).
4. If introducing a new `nationality`, add a corresponding hull name list to `main/core/sub_names.lua`.
