---
name: gui-style
description: >-
  Style and build consistent military console HUD buttons, status LEDs, toggle
  controls, settings-menu navigation, and focus-aware HUD panels in
  main/ui/ui.gui_script and main/ui/settings_ui.lua using the standard
  torpedo-tube on/off push-button style.
---

# Military Console GUI Style

Use this skill whenever adding or restyling HUD buttons, toggles, status indicators, settings-menu screens, or focus-aware console panels so the submarine-bridge look stays consistent.

## 1. Standard On/Off Indicator Push-Button Structure (Torpedo-Tube Style)
This is the **standard style for all stateful / ON-OFF indicator buttons** (canonical references: `torp_tubes` and `mast_indiv_btns` in `main/ui/ui.gui_script`):

1. **Bezel (`box`, outer housing & `gui.pick_node` hit target)**: standard size `(68, 34)` (or `(w, h)` when custom-sized), dark steel `vmath.vector4(0.06, 0.08, 0.09, 0.96)`.
2. **Shadow Well (`well`, child of `box`)**: `size = (w - 4, h - 4)` (`64 x 30`), at `(0, 0, 0)`, deep recess `vmath.vector4(0.02, 0.03, 0.04, 0.98)`.
3. **Tactile Keycap Face (`face`, child of `well`)**: `size = (w - 8, h - 8)` (`60 x 26`), positioned at `(0, 1, 0)` when raised or `(0, -1, 0)` when recessed/disabled/latched, dark slate `vmath.vector4(0.14, 0.19, 0.21, 0.98)`.
4. **Top Bevel Highlight (`bevel`, child of `face`)**: `size = (w - 10, 2)` (`58 x 2`), positioned at `(0, face_h * 0.5 - 1, 0)` (`(0, 12, 0)`), subtle edge catchlight `vmath.vector4(0.45, 0.54, 0.58, 0.45)`.
5. **LED Status Lamp Bar (`led`, child of `face`)**: **compact fixed width `22 x 4`** (never full-width—always match the torpedo tube lamp bar width), positioned at `(0, face_h * 0.5 - 6, 0)` (`(0, 7, 0)` on `68 x 34` buttons).
6. **Etched Keycap Label (`txt` / `lbl`, child of `face`)**: positioned at `(0, -4, 0)` below the LED bar, scaled to fit cleanly inside `face` (e.g. `0.84` for 2–4 chars, `0.74` for 5–6 chars).

## 2. Standard ON / OFF / Blocked Color Palette
Keep the keycap body dark slate for normal ON and OFF states and use the **compact `22 x 4` LED bar** as the crisp primary status indicator (lit green = ON / deployed / ready; dark unlit lens = OFF / retracted / standby). Apply these RGBA values every frame in `update()`:

| State | Face Pos | Bezel (`box`) | Face (`face`) | Bevel (`bevel`) | LED (`led`) | Label (`txt`/`lbl`) |
| --- | --- | --- | --- | --- | --- | --- |
| **ON / Deployed / Ready** | `(0, 1, 0)` | `(0.06, 0.08, 0.09, 0.96)` | `(0.14, 0.19, 0.21, 0.98)` | `(0.45, 0.54, 0.58, 0.45)` | `(0.24, 0.86, 0.40, 1.00)` | `(0.92, 0.96, 0.98, 1.00)` |
| **OFF / Retracted / Standby** | `(0, 1, 0)` | `(0.06, 0.08, 0.09, 0.96)` | `(0.14, 0.19, 0.21, 0.98)` | `(0.45, 0.54, 0.58, 0.45)` | `(0.08, 0.10, 0.11, 0.92)` | `(0.84, 0.90, 0.92, 0.95)` |
| **Blocked / Disabled / Limit** | `(0, -1, 0)` | `(0.06, 0.08, 0.09, 0.92)` | `(0.09, 0.11, 0.13, 0.96)` | `(0.28, 0.32, 0.35, 0.28)` | `(0.72, 0.22, 0.20, 0.85)` | `(0.56, 0.60, 0.64, 0.70)` |

- For fire-control/weapon alert overrides (like `torp_tubes`), full keycap tints are reserved for high-priority tactical states: red firing solution lock (`led = (1.0, 0.28, 0.20, 1.0)`), amber contact focus/cooldown (`led = (1.0, 0.72, 0.18, 1.0)`), or cyan wire-guided (`led = (0.25, 0.95, 1.0, 1.0)`).
- For neutral, non-stateful preset buttons (like `P` / `L` depth presets), use warm amber-brass stencil labels `(0.95, 0.85, 0.55, 1.0)` without an LED bar.

## 3. Interaction & Layout Rules
- Keep `gui.pick_node(btn, action.x, action.y)` on the outer bezel (`box` / `btn`) node so child layers never interfere with hit testing.
- Trigger `flash_label(self, pair.lbl)` on click for tactile feedback; when updating label colors in `update()`, preserve the active flash (`if self.pressed_label == pair.lbl then self.pressed_orig_color = lbl_col else gui.set_color(pair.lbl, lbl_col) end`).
- Existing `.gui` scene nodes (like `mast_btn_*`) can be upgraded procedurally in `init()` without manually editing `main/ui/ui.gui`: create `well`, `face`, `bevel`, and `led`, then reparent `pair.lbl` into `face` (`gui.set_parent(pair.lbl, face)`) and call `gui.move_above(pair.lbl, led)` so the label shifts vertically with `face`.
- Always update button state visuals in `update()` while visible (never only inside a `focus_kind ~= self.last_focus_kind` gate), and read published flags (e.g., `_G.mast_state.masts`, `_G.mast_state.allowed`) rather than duplicating physics or limit logic in `ui.gui_script`.

## 4. Focus-Aware HUD Visibility & Telemetry
- Shared readouts (top-left telemetry box and center heading bar `compass_bg`) must always reflect the currently focused object (`_G.focus_kind` — `sub`, `torpedo`, `enemy`, `decoy`, `tomahawk`), including live heading/turn rate, altitude/depth, pressure, and speed.
- When `focus_kind == "tomahawk"`, hide irrelevant submarine/tactical HUD panels: keep only the top-left telemetry box and `compass_bg`, and disable `sonar_bg`, `follow_btn`, `reset_cam_btn`, `geo_ind_bg` (which also hides `MATCH [E]`), `leg_ind_bg`, and `state.geo_panel` (`GEO-PLOT` in `main/ui/fire_control_hud.lua`).
- While `_G.emergency_blow_active` is true, every player console slider (depth, pitch, rudder, RPM, bell) must auto-track the live hull state, and slider drags are ignored until the blow ends. Blow physics and recovery live in the `player-controls` skill.
- While `_G.pitch_controls_locked` is true, the pitch slider is dimmed, labeled `PLANES LOCK`, and ignores drags. Depth/ballast orders still work. Do not recompute the shallow-depth lock in `ui.gui_script`.
- The diesel mast button is labeled `SNORKEL`. `EMERG BLOW` sits below `DEPTH CTL` far enough that the fully open plastic safety cover clears the `DEPTH CTL` button. Two HP air tank gauges sit below `EMERG BLOW`, centered under it with padding, and read `_G.hp_air_port` / `_G.hp_air_stbd`. The charge percentage sits between the two vertical bars. When `_G.hp_air_ready` is false, the blow button shows `NO HP AIR` and pressing it does nothing. The first press opens the plastic cover; the press that initiates the blow closes the cover again. Pressing the button during a blow does not abort it. Do not recompute drain or recharge in `ui.gui_script`.

## 5. Settings Menu & `TEST` Mode (`main/ui/settings_ui.lua`)
- Main menu uses a left-side vertical menu (`GAME`, `GRAPHICS`, `AUDIO`, `RESUME`, `QUIT`) with a right-side submarine graphic fading left into the solid background under the menu.
- Navigation: `UP`/`DOWN` (`menu_up`/`menu_down`) highlight items, `ENTER` (`menu_confirm`) opens/activates the highlighted item, and mouse hover/click also works.
- Subscreens (`game`, `graphics`, `audio`) include a `< BACK [ESC]` button; pressing `ESC` (`settings`) while inside a subscreen returns to the main menu instead of closing.
- Under `GAME`, two buttons toggle `_G.test_mode` (`NORMAL` / `TEST`, persisted in save data). When `_G.test_mode == true`, gameplay depth/speed restrictions are bypassed for testing and tweaking.

## 6. Verification
- Run `luac5.1 -p main/ui/ui.gui_script` after any GUI script edits.
