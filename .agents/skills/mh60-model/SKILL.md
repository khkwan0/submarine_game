---
name: mh60-model
description: >-
  Use when editing the MH-60 Seahawk Blender files, fuselage, cockpit windows,
  hollow cabin interior, sliding cargo doors, or MH-60 Blender build scripts.
---

# MH-60 Seahawk Model & Blender Pipeline

## Active Pipeline (Shared Base → Variants)
`mh60_seahawk_base.blend` is the clean, complete **shared base airframe** sitting immediately before all helicopter variants. Every variant script reads `mh60_seahawk_base.blend` without modifying it and writes its own `.blend`.

```
mh60_seahawk_base.blend   ◄── CLEAN SHARED BASE AIRFRAME (working master; keep safe!)
  │   (manual edits + idempotent refresh via `tools/build_mh60_base.py`)
  │
  ├──(tools/add_mh60_cabin_door.py)───► mh60_seahawk_cabin.blend
  ├──(tools/build_mh60_maritime.py)───► mh60_seahawk_maritime.blend
  └──(future variant scripts)─────────► mh60_seahawk_<variant>.blend
```

### Shared Base (`mh60_seahawk_base.blend`)
Contains the full, clean airframe with **no reference images or reference cube**:
- Hand-modeled / manually refined parts: `fuselage`, `windshield_panes`, `canopy` (blended into tail), `canopy_cutout`, `intake`, `intake_cutout` (both mirrored port/starboard), `blade`, `main_rotor_shaft`, `rotor_cap`, `Cylinder.001`, `tail_pylon`, `tail_planes`, `tail_rotor_base`, `aft_rotor`, `tail_roto_blade`, `rotor_array_empty`, `tail_rotor_pivot`.
- Script-maintained shared parts (all idempotent via `tools/build_mh60_base.py`):
  - `tools/fix_mh60_tail_boom.py` — level-bottom / sloped-top tail boom, `canopy` tail blend, mirrored `intake`/`intake_cutout`, `tail_pylon` & `tail_planes` fit.
  - `tools/add_mh60_landing_gear.py` — `landing_gear_struts`, `wheel_main_L`, `wheel_main_R`, `wheel_tail`.
  - `tools/add_mh60_exhausts.py` — `exhaust_nozzles` (uncolored geometry).
  - Reference cleanup — strips `Empty`, `Empty.001`, `Empty.002`, `refererence`, and unused blueprint images.

### Variants (branching off `mh60_seahawk_base.blend`)
- **`mh60_seahawk_cabin.blend`** (`tools/add_mh60_cabin_door.py`) — Cuts both sliding cargo door openings (`local Y = 0.92..2.82`) with 11 cm beveled door jambs, adds the mirrored hollow `cabin_interior` (floor, ceiling ribs, aft/forward bulkheads), adds standalone `sliding_door_L` / `sliding_door_R` (slid open aft; shift `+1.92` along `Y` to close) + `door_rails`, and adds the crew/gunner side windows.
- **`mh60_seahawk_maritime.blend`** (`tools/build_mh60_maritime.py`) — MH-60R Maritime ASW variant: replaces the far-aft tail wheel with the forward-mounted dual-wheel deck-landing tail gear (`maritime_tail_gear_strut`, `wheel_tail_L`, `wheel_tail_R`), adds the belly APS-153 radar dome (`maritime_radar_dome`), nose AAS-44 FLIR turret (`maritime_flir_turret`), weapons stub pylons + port Mk 54 ASW torpedo (`maritime_weapons_pylons`, `maritime_torpedo_L`), port 25-tube sonobuoy launcher + operator window + starboard closed sliding door & rescue hoist (`maritime_mission_panels`), aft ESM/chaff blisters + tail-boom datalink dome & antennas (`maritime_fairings_antennas`), full US Navy PBR materials across all rotors/hubs/intakes/exhausts, and shrinkwrapped low-vis US Navy decals (`maritime_decals_fuselage`, `maritime_decals_pylon`) using the packed atlas `assets/aircraft/mh60_seahawk/mh60r_decals.png`. All parts parent under `mh60_root`.

### Archived Predecessors (not part of the active build chain)
- `mh60_seahawk_16.blend` → (`tools/rebuild_mh60_fuselage.py`) → `mh60_seahawk_20.blend`: historical snapshots from before manual edits created `mh60_seahawk_base.blend`.

## Commands
- Refresh shared base (`mh60_seahawk_base.blend`, idempotent — preserves manual edits):
  `blender --background --python tools/build_mh60_base.py`
- Rebuild cabin variant (`mh60_seahawk_base.blend` → `mh60_seahawk_cabin.blend`):
  `blender --background --python tools/add_mh60_cabin_door.py`
- Rebuild maritime MH-60R variant (`mh60_seahawk_base.blend` → `mh60_seahawk_maritime.blend`):
  `blender --background --python tools/build_mh60_maritime.py`
- Import / re-split exported maritime `.glb` into Defold parts and sync rotor pivots:
  `python3 assets/aircraft/mh60_seahawk/split_mh60_seahawk.py`
- Individual shared-base modules can also still be run standalone on `base` (`tools/fix_mh60_tail_boom.py`, `tools/add_mh60_landing_gear.py`, `tools/add_mh60_exhausts.py`).

## Defold Import Pipeline (`assets/aircraft/mh60_seahawk/` → `main/aircraft/mh60_seahawk/`)
- `assets/aircraft/mh60_seahawk/split_mh60_seahawk.py` reads `mh60_seahawk_maritime.glb` (or an optional CLI `.glb` path), anchors everything to `mh60_root` (`(0, 0, 0)` CG, `-Z` nose, `+Y` up, `+X` starboard, meter units; `mh60_seahawk.collection` applies `scale3 = 3.28084` for 1 Defold unit = 1 ft), bakes non-decal PBR `baseColorFactor` values into `mh60_seahawk_palette.png`, and writes 4 single-primitive GLBs:
  - `mh60_body.glb` — static airframe, gear, pylons, radar, FLIR, stowed torpedo, tail gearbox (`tail_rotor_base`).
  - `mh60_decals.glb` — low-vis US Navy markings (`MAT_NavyDecals` / `mh60r_decals.png`, original UVs preserved).
  - `mh60_main_rotor.glb` — `main_rotor_shaft` + all mesh descendants (`blade`, `Cylinder.001`, `rotor_cap`), baked in `main_rotor_shaft`'s frame; `main_rotor.script` spins around local `+Y`.
  - `mh60_tail_rotor.glb` — `tail_rotor_pivot` mesh descendants (`tail_roto_blade`) + `aft_rotor` hub, baked in `tail_rotor_pivot`'s unscaled orthonormal frame (`rot = quat_rotation_z(+20°)` in `mh60_seahawk.collection`); `tail_rotor.script` preserves `base_rot` and spins around local `+X` (the 20°-tilted long shaft axis).
- The script automatically fixes negative-determinant transforms (`Cylinder.001`), non-uniform scale normals via inverse-transpose (`canopy`, `tail_pylon`), inside-out solid meshes (negative signed volume), and inward-facing side decal patches, and syncs extracted `main_rotor`/`tail_rotor` pivots into `main/aircraft/mh60_seahawk/mh60_seahawk.collection`.

## Modeling Invariants
- Coordinate orientation in the `.blend`: `+Y` = nose, `-Y` = tail boom, `X` = width (mirrored across `X = 0`), `+Z` = up.
- Root CG/pitch pivot is `mh60_root` (`EMPTY`, `PLAIN_AXES`) at `(0.0, 3.0802, -0.50)` — directly under `main_rotor_shaft` in the vertical center of `fuselage`. All parts parent under `mh60_root` (with sub-assemblies `main_rotor_shaft` → `blade`/`rotor_cap`/`Cylinder.001`, `canopy` → `canopy_cutout`/`intake`/`intake_cutout`, `tail_rotor_base` → `aft_rotor`/`tail_rotor_pivot` → `tail_roto_blade`/`rotor_array_empty`).
- Keep `fuselage` roof at `local Z ≈ 0.45` so `canopy` sits flush on top without burying the intakes.
- Do not apply `Solidify` to the entire `fuselage` — the narrow tail boom (`X ≈ ±0.12..0.17`) self-intersects and `Solidify` above `Mirror` creates a centerline wall. Keep the outer shell single-sided with extruded doorway jambs and a separate `cabin_interior` liner.
