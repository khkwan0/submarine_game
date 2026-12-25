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
  - `enemy_transient_interval`: `{ min = 18.0, max = 40.0 }` seconds between AI transients.
  - `enemy_stealth`: `[0.0..1.0]` (`0` = reckless/noisy, `1` = very stealthy; scales transient interval).
- **`environment`**:
  - `sea_floor_ft`: baseline bottom depth in feet.
  - `sea_floor_contours`: list of bathymetry features evaluated by `level_loader.get_sea_floor_ft(state, x, z)` and `sample_sea_floor_grid(...)`:
    - `{ kind = "seamount" | "peak" | "ridge", x, z, radius, height_ft }`
    - `{ kind = "canyon" | "trench", x1, z1, x2, z2, width_ft, depth_ft }`
  - `water_temp_c`, `layer_depth_ft` (thermocline depth in feet, default `300.0`), `visibility_ft`.
- **`objectives`**:
  - `main = { { id = "...", text = "...", status = "active" }, ... }`
  - `side = { { id = "...", text = "...", status = "active" }, ... }`
- **`objects`**:
  - Each entry: `{ id, class, faction, role, posture, pos, heading_deg, throttle }`.
  - `pos` can be an explicit `{ x = ..., y = ..., z = ... }` table **or** the keyword `"random"` (resolved safely above the sea floor contour by `level_loader.resolve_pos`, with optional `min_range_ft` / `max_range_ft`).
  - Player submarine defaults to Ahead 2/3 (`throttle = 0.67`).
- **`events`**:
  - List of `{ id, at_sec, condition = function(ctx) ... end, on_trigger = function(ctx) ... end }`.

## 2. Register the Level Module (Defold Bundler)
1. Add a static literal `require("main.levels.<level_id>")` entry to `LEVELS` in `main/levels/level_loader.lua`.
2. Add `[hash("<level_id>")] = "main.levels.<level_id>"` to `LEVEL_MAP` in `main/core/game_controller.script`.
