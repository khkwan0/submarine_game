---
name: player-controls
description: >-
  Use when changing player depth, pitch, rudder, throttle, emergency blow,
  helm sliders, or submarine maneuvering physics in main/core/player.script
  or the matching HUD controls.
---

# Player Depth, Helm & Emergency Blow

Control schemes live in `main/core/player.script` and `main/ui/ui.gui_script`. `_G.depth_control_scheme` is selected live via the `DEPTH CTL` / `PITCH CTL` switch.

## Depth & Pitch
Both Ordered Depth (Left Shift `fine_tune` = `0.12×`; Left Ctrl = `show_outline`) and manual Pitch preview while dragging and commit on mouse release (`_G.depth_manual_seq`, `_G.pitch_manual_seq`). Show red live current-depth/current-pitch markers. Hull pitch uses critically damped 2nd-order inertia (`self.pitch_vel`).

- `ordered_preference` (default): Ordered Depth drives pitch via `22° * tanh(|err| / 95 ft)` with smooth slew and auto-level. Manual pitch is clamped to the ordered-depth direction (`[-25°, 0°]` deeper / `[0°, +25°]` shallower) and is free across `[-25°, +25°]` only when `abs(depth_err) <= 1 ft`.
- `pitch_precedence`: Manual pitch overrides Ordered Depth and never auto-pitches. Pitching toward a locked Ordered Depth auto-levels within `capture_ft` (extending Ordered Depth mid-ease restores `pre_level_pitch_deg`; moving to the opposite side cancels auto-level without flipping pitch). Pitching away from a matched depth syncs Ordered Depth to current depth.
- Surface / shallow band: while `_G.depth_ft < specs.planes_min_depth_ft` (`60 ft` periscope depth), dive planes have no authority because the screw sits too close to the surface. `player.script` holds even keel, ignores pitch orders, publishes `_G.pitch_controls_locked`, and changes depth with ballast tanks (`ballast_rate_fps`) even when underway. Once at or below that depth, normal pitch/planes resume. Emergency blow and post-blow recovery keep their own pitch. The pitch slider reads `_G.pitch_controls_locked` and shows `PLANES LOCK`.

## Rudder
The horizontal rudder slider mirrors the depth/pitch sliders: preview while dragging, commit `_G.rudder_order` on mouse release, show a live red actual-rudder marker (`_G.rudder_angle_norm`), and ease with critically damped hydraulics (`self.rudder_vel`, `omega_r = 2.6`). Turn rate uses a speed-dependent efficiency curve (`1.05×` moderate speed, tapering to `0.85×` creep / `0.78×` flank). Live `ROT` (`_G.turn_rate_dps`) sits to the left of the rudder slider.

## Emergency Blow
Initiating `_G.emergency_blow_active` orders Ahead Flank (`_G.throttle = 1.35`) and a `22°` rise. A blow needs both HP air banks at least `0.95` (`_G.hp_air_ready`); if air is short, the button does nothing. The `EMERG BLOW` button cannot abort a blow in progress. When the blow ends, depth/rudder orders commit to the live values and pitch order returns to `0°`. If the hull is surfaced, residual blow climb coasts through a peak (`broach_heave_ft` added to the `-6.5 ft` waterline); after that peak the bow falls under gravity acceleration. As lower-hull stations from bow to stern cross the waterline downward, `player.script` posts `"hull_slap"` contacts to `/splash_fx`. Spray uses `32.2 ft/s²` gravity, and each hull hit plus returning droplets publish `_G.splash_ripples` so `water_surface` displaces and foams the sea. The bow slap still slows pitch/heave, and the hull settles with a damped bob to the normal surfaced waterline and even keel. Gameplay `_G.depth_ft` stays clamped at `0`. Flank remains ordered until the player changes the bell. A blow drains the two HP air banks (`_G.hp_air_port`, `_G.hp_air_stbd`) over `10 s`. The boat can still dive afterward, but another blow is blocked until both banks are at least `0.95`. Banks recharge only while `_G.snorkel_raised` is true, at a playable `48 s` empty-to-full rate. `player.script` owns drain, recharge, and `_G.hp_air_ready`.
