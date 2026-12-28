---
name: sync-invariants
description: >-
  Update AGENTS.md and relevant skills under .agents/skills/ whenever new invariants
  are introduced or existing invariants change (model structure, pivots, factory/message
  contracts, physics constants, or shared globals).
---

# Sync Invariants

Run this checklist after completing any change that introduces a **new** invariant or **modifies/removes** an existing one.

## 1. Identify Changed & New Invariants
Review the session's edits for changes to:
- Model/part hierarchy, pivots, or class capabilities (e.g., single rudder vs split rudder, decoy tubes, wake offsets).
- Centralized engine contracts (`CLASS_FACTORIES`, `WEAPON_FACTORIES`, message names, `_G.*` live globals).
- Shared animation or physics rules (e.g., centralized shutter helpers, velocity inheritance, control schemes).
- Verification steps or level rules.

## 2. Update `AGENTS.md`
- **Add** new invariants as concise, single-source-of-truth bullet points in the matching section.
- **Edit or delete** any outdated invariants that no longer match the codebase—never leave contradictory rules.
- Keep bullets brief and factual; avoid duplicating implementation code.

## 3. Update Affected Skills
- Check `.agents/skills/` (e.g., `add-vessel`, `author-level`) for any steps, part lists, or examples affected by the change.
- Update only the affected lines so skills stay aligned with `AGENTS.md` and the code.

## 4. Verify
- Confirm no stale references remain for renamed or removed parts/globals.
- Syntax-check any modified `.lua` / `.script` / `.gui_script` files with `luac5.1 -p`.
