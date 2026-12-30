---
name: virginia-model
description: >-
  Use when changing the Virginia submarine model, VLS/VPM silos, Tomahawk stow
  or launch, decoy tubes, shared submarine/decal shaders, or Virginia-specific
  parts such as the single rudder and waterline offset.
---

# Virginia Model & Shared Hull Shaders

Virginia source model is `vasub23.glb`. Tailor scripts to parts the model actually has.

## Virginia Invariants
- Single `rudder` (`rudder_top`, no `rudder_bottom`).
- `prop_distort` offset `-136.0` (rotor hub `z = 67.58 × 2.0`). Submarine propeller-wash distortion is hidden while the camera is at or above sea level (`y >= 0`).
- Torpedo shutter animation is centralized in `open_and_fire` / `close_shutter` in `main/submarines/virginia/virginia.script` and reused by `"test_shutters"`.
- Surfaced waterline offset `-6.5 ft`: `next_pos.y = -depth_ft - 6.5 + broach_heave_ft` in `main/core/player.script`. Heave is `0` except during post-blow broach/settle.
- 6 VPM silos: silos 1–2 = 6 outer holes; silos 3–6 = 6 outer + 1 center hole at `SILO_TUBE_RADIUS = 1.5818`, `SILO_MISSILE_SCALE = 1.48`.
- Pre-spawned stowed Tomahawks are parented directly to `/submarine` (`keep_world_transform = false`, explicit 3D `vector3` scale, interior parts disabled while stowed, 1-frame deferred unparenting on `"launch"`).
- In Normal mode, VLS silo lids enforce `<= 120 ft` depth and `< 6.65 kts`. Opens outside the envelope are blocked and auto-close after `4.0 s` grace with HUD warnings. Closing is always allowed. `_G.test_mode` bypasses the limits.
- The sail induction mast is the snorkel. Its scene ids remain `diesel_mast` / `diesel_lid`, and the HUD label is `SNORKEL`. `mast.script` sets `_G.snorkel_raised` only after that mast finishes rising, and clears it as soon as retract starts.
- The sail induction mast is the snorkel. Its scene ids remain `diesel_mast` / `diesel_lid`, and the HUD label is `SNORKEL`. `mast.script` sets `_G.snorkel_raised` only after that mast finishes rising, and clears it as soon as retract starts.
- Virginia decoys launch from 14 upper-hull tubes (`decoy_lid_{p,s}{1..7}`): each lid slides inward and hides, the decoy spawns briefly parented to `/submarine`, detaches to eject outward/forward/upward (`±45°` yaw, `+45°` pitch) carrying live `_G.current_spin * 33.756` ft/s forward momentum (which fades with drag before easing into strictly vertical world bobbing), and the lid closes afterward.

## Shared Shaders
- `submarine.vp` is shared with `decal.material`, `torpedo.material`, and `tomahawk.material`. Keep `var_texcoord0` intact. It exports `var_local_pos` / `var_local_normal`.
- `submarine.material` binds `mtx_normal` as a fragment constant so `submarine.fp` can transform hull-locked procedural oil-canning, ~23 ft circumferential section seams, and organic matte weathering gradients into view space.
- Hull-number and rudder markings (`decal.fp`) use the same waterline lighting split as the hull: overcast air lighting above sea level (`var_world_pos.y >= time.y`), underwater cyan lighting only when submerged.
