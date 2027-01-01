---
name: sonar-tma
description: >-
  Use when changing passive or active sonar, TMA, acoustics, baffles, towed arrays,
  decoys, waterfall/contact HUD, ping spheres, or probability bubbles in Subgame.
---

# Sonar, TMA & Acoustics

Read `main/core/tma.lua`, `main/core/sonar_frustum.lua`, and the relevant class `specs.lua` before changing this area. Keep SNR/TMA math in `tma.lua`; `ui.gui_script` only displays published snapshots.

## Specs
Vessel capabilities live in each vessel's `specs.lua`:
- `nationality` — used by `main/core/sub_names.lua` for hull signature identification.
- `acoustics` — 3-pillar radiated Source Levels in `dB re 1 µPa @ 1 m`, combined with `tma.sum_db`.
- `sonar` — passive/TMA gains, thresholds, leg timing, Doppler, blade-rate, and baffle angle.
- `towed_array` — optional thin-line array.
- `active_sonar` — per-class omni/directional bow-array capabilities.

Use an existing class `specs.lua` as the field template. Do not invent a parallel schema.

## Passive Equation
All passive underwater acoustics evaluate `SNR (dB) = SL - TL - NL + DI`:
- **`SL`**: `tma.target_acoustic_breakdown` power-sums operational noise (`FLOW`, `PUMP`, `CAV_LIGHT`/`CAV_HEAVY`, crashback `CAV`, `SNORKEL`, `BALLAST`, `KNUCKLE`, `TRIM`, `LAUNCH`, `MISSILE`, `PING`, `TORP`, open silo/shutter/hatch cavity noise), mechanical degradation (`DEGRADATION`/`BEARING`, increased by hull damage), discrete transients (`CLANK`, `HATCH`, `VENT`, `WINCH`), and narrowband tonals (`TONAL`). It returns `dominant_source` / `dominant_db`. `game_controller.script` publishes `_G.player_noise_db` and `_G.player_noise_source` for the HUD.
- **`TL`**: `tma.transmission_loss_db` uses spherical spreading out to duct transition `r_t`, cylindrical spreading beyond it, frequency-dependent absorption (`0.85 dB/km` broadband vs `0.12 dB/km` narrowband), plus thermocline crossing loss (`+9.0 dB` broadband / `+6.5 dB` narrowband, overridable via `environment.layer_loss_db`).
- **`NL`**: power-sum of sea-state ambient noise (`tma.ambient_noise_db`, `environment.sea_state` 0–6 -> `46–76 dB` Wenz baseline, or explicit `environment.ambient_noise_db`) and own-ship self-noise (`tma.self_noise_db`, ambient-limited through Ahead 2/3 `<= 14 kts`).
- **`DI`**: hull `array_gain_db`, deployed towed-array `passive_gain_db`, narrowband `focus_beam_gain_db`, and rear `baffle_loss_db`.

AI submarines obey the same `tma.lua` acoustics and maneuvering-transient (`KNUCKLE`/`BALLAST`/`TRIM`) rules.

## Open Hatches, Towed Array, Mistakes, Proximity
- Open hull openings (`open_silos`, `open_shutters`, `open_mast_lids`, evaluated via `tma.open_hatch_load`) are never quiet at speed: above `2.0 kts` they add cavity flow noise (`OPEN_SILO`/`OPEN_TUBE`/`OPEN_HATCH`), Rossiter drumming above `2.5 kts` silos / `4.0 kts` shutters, and self-noise degradation. Quiet with silos open still flags `NAT CIRC (SILO OPEN)`. Toggling lids/shutters emits `HATCH` (`TRANSIENT_PRIORITY` in `player.script` so quieter cues never overwrite `LAUNCH`/`MISSILE`/`PING`). Open lids also add `hatch_drag_mult` and lower local cavitation onset.
- Each submarine runs a 4-state towed-array machine (`"retracted" | "deploying" | "deployed" | "retracting"`). Winching emits `WINCH`. Once deployed and steady, `tma.lua` shrinks the rear baffle, reduces endfire loss, and adds passive DI. Hard turns `> turn_degrade_dps` or speed `> max_ops_speed_kts` degrade it.
- Discrete passive mistakes cost `MISTAKE_FIRST_DB = 8.0` then `MISTAKE_SUBSEQUENT_DB = 2.0`, scaled by `sonar.sonar_array_mult`.
- When `_G.level_rules.enable_proximity_bonus ~= false`, a contact inside `proximity_range_ft` and outside rear baffles receives `tma.proximity_bonus`.

## Active Sonar
Shared frustum geometry, FOV range scaling, digital receive beams, and main-lobe/sidelobe counter-detection live in `main/core/sonar_frustum.lua`. Virginia supports `omni` and `directional`; Yasen supports `directional` only. Omni pings emit a 360° `PING`. Directional pings use `sonar_frustum.counter_detection`. `main/fx/sonar_frustum.script` renders the aim cone; `main/fx/ping_sphere.script` propagates both wavefronts.

## Ownership
- `game_controller.script` runs `tma.step_all`, publishes `_G.waterfall_snapshot`, owns `_G.ping_sources` TTL/expiry, and clears stationary contacts such as `"impact"`.
- `ui.gui_script` only reads those snapshots for display/fade. Stationary `"impact"` indicators must not compute or show heading/speed.
- Active pings set `color_kind = "active"` (red), jump to Stage 2/3, and keep the bubble red until certainty fades to `0`.
- The 3D probability bubble (`prob_bubble.material` / `prob_bubble.fp`) grows as certainty drops, follows the live target, and uses the unified probability `%`.

## 3-Stage Silent Start & 3-Leg TMA
Everyone starts silent at `0%` with no unfocused passive climb.
- **Stage 1 (`waterfall`)**: bearing-only. Clicking any painted trace, including friendly ships and decoys, focuses the narrowband beam (capped at `focus_passive_cap`). Hold steady for `leg_hold_sec` to complete Leg 1; turn `>= leg_turn_deg` and straighten for Leg 2 and Leg 3. Blade Rate requires `leg_count >= 1` and `snr_bb_db >= blade_rate_min_snr_db`. Target turns `>= doppler_hdg_deg` or speed changes `>= doppler_spd_kts` trigger a Doppler 1-leg setback.
- **Unfocused coasting**: the waterfall line stays alive, live estimates freeze, confidence decays at `0.25×` down to the Stage 1 floor, and Doppler setbacks still apply.
- **Stage 2 (`bubble`, `[SNAP LOCK]`)**: Leg 2 or proximity floor `>= bubble_threshold`.
- **Stage 3 (`solution`, `[SOL LOCK]`)**: Leg 3 or `>= solution_threshold`. Class ID at `class_reveal_threshold`. `100%` or a baffles sneak inside `baffle_id_range_ft` sets `signature_identified` and reveals the hull name.

## Surface Contacts
- Surface ships (`kind == "SHIP"`) radiate through `tma.target_acoustic_breakdown` using class `specs.acoustics`, or default ship acoustics when a class omits them: loud hotel machinery, low-speed flow, and open-screw cavitation (`cav_onset_kts` / `cav_span_kts`).
- Detectable friendly ships paint known cyan waterfall traces with no TMA bubble, same idea as friendly decoys. Those traces are clickable and can be focused.
- Detectable hostile or neutral ships enter player TMA as `SURFACE` contacts and paint normal waterfall traces.
- Aircraft (`kind == "AIR"`) are not passive underwater contacts.

## Decoys
Friendly decoys render as known friendly countermeasures. Hostile decoys ramp to `90%` as false submarine contacts for non-deployers. Virginia launch animation lives in the `virginia-model` skill.
