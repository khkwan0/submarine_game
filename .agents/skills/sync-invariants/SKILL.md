---
name: sync-invariants
description: >-
  Update AGENTS.md and the matching skills under .agents/skills/ whenever
  architectural invariants change. Keep AGENTS.md limited to cross-cutting
  hard rules; put domain detail in the skill that owns that area.
---

# Sync Invariants

Run this checklist after any change that introduces, modifies, or removes an invariant.

## 1. Identify Changed & New Invariants
Review the session's edits for changes to:
- Model/part hierarchy, pivots, persistent `split_<class>.py` scripts, or class capabilities.
- Centralized engine contracts (`CLASS_FACTORIES`, `WEAPON_FACTORIES`, message names, `_G.*` live globals).
- Shared animation or physics rules, verification steps, or level rules.
- HUD/GUI conventions, sonar/TMA rules, player controls, or Virginia model constraints.

## 2. Choose The Home
- **`AGENTS.md`**: only cross-cutting hard rules that apply to almost every code change (naming, class-agnostic core, registry/factories/messages, bundler, import scripts, camera sync, deferred unparenting, verification).
- **Domain skills**: put detailed invariants in the matching skill:
  - `sonar-tma` — acoustics, TMA, baffles, pings, decoy contact behavior
  - `player-controls` — depth/pitch, rudder, emergency blow
  - `virginia-model` — Virginia parts, silos, shaders, decoy launch
  - `mh60-model` — MH-60 Seahawk `.blend` lineage, fuselage/cabin scripts, modeling invariants
  - `gui-style` — HUD widgets, settings menu, focus-aware panels
  - `add-vessel`, `import-model`, `author-level`, `audio`, `shader` — their existing procedures
  - Surface-wake collection and `specs.wake` fields live with `add-vessel`; `main/core/surface_wake.lua` is the runtime owner.
- If `AGENTS.md` needs awareness of a domain rule, add a one-line pointer to the skill. Do not paste the full domain write-up back into `AGENTS.md`.

## 3. Update The Home File
- Add, edit, or delete the invariant in its single home.
- Keep bullets brief and factual.
- Remove stale or contradictory text in the same task.

## 4. Verify
- Confirm no stale references remain for renamed or removed parts/globals.
- Syntax-check any modified `.lua` / `.script` / `.gui_script` files with `luac5.1 -p`.
