---
name: import-model
description: >-
  Import or re-import a .glb 3D model (submarine, ship, weapon, or prop) into Subgame
  using persistent, reusable per-asset split scripts (assets/<category>/<class>/split_<class>.py)
  so Blender re-exports can always be re-processed in one command.
---

# Import & Re-Import 3D Models

Follow this workflow whenever adding a new `.glb`, re-exporting an updated `.glb` from Blender, adding/renaming articulated parts, adjusting pivots, or splitting combined meshes (such as individual VLS silo lids).

## Trigger & Default Behavior
- Whenever the user mentions **re-exporting** (or exporting) a `.glb` model, **immediately import it into the game** without waiting for a follow-up request:
  1. Locate the newly exported `.glb` (check both `assets/<category>/<class>/` and the workspace root; if it was exported to the workspace root, move it into `assets/<category>/<class>/`).
  2. **Before running any split script**, inspect the `.glb` node names, meshes, hierarchy, and pivots to check whether Blender changed labels/names or added/deleted parts that could break the script.
  3. If an existing `assets/<category>/<class>/split_<class>.py` exists, update it first if anything changed, then run it. If no script exists yet, create a persistent `split_<class>.py` and run it.
  4. Sync any affected Defold `.model`, `.collection`, `specs.lua`, or `.script` files if parts or pivots changed.

## Core Rule: Always Keep Import Scripts Persistent & Up to Date
- **Never** split, bake transforms, re-pivot, flip normals, or slice sub-meshes with a throwaway one-liner (`python3 -c "..."`).
- Every multi-part `.glb` asset must have a committed, runnable import script next to its source `.glb`:
  - `assets/submarines/<class>/split_<class>.py` (e.g., `assets/submarines/virginia/split_vasub.py`)
  - `assets/ships/<class>/split_<class>.py`
  - `assets/weapons/<class>/split_<class>.py` (e.g., `assets/weapons/tomahawk/split_tomahawk.py`)
- For simple 1:1 node-to-part splits, either wrap `tools/split_glb.py` or keep a lightweight self-contained `split_<class>.py` that documents the exact source filename, part groupings, pivot offsets, normal flips, and sub-mesh splits.
- Whenever a part is added, renamed, re-pivoted, or split further, **edit `split_<class>.py` first** and run it to regenerate the `.glb` outputs — never hand-edit or ad-hoc-generate a single `.glb` without updating the script.

## 1. Inspect the Source `.glb`
1. Place the exported `.glb` (and `.blend` if tracked) in `assets/<category>/<class>/`.
2. Inspect all nodes (`name`, `mesh`, `translation`, `rotation`, `scale`, hierarchy) using `python3 tools/split_glb.py <path.glb> --list` (or the asset's `split_<class>.py`).
3. Check for common Blender export traps:
   - **Negative scales**: invert triangle winding / backface culling; flag for `Ctrl+A -> Scale` in Blender or handle winding flip explicitly in `split_<class>.py`.
   - **Empty pivot nodes** (e.g., `port_wing pivot`, `stbd_wing_pivot`, hinge pivots): bake vertex positions relative to the pivot offset so Defold child GOs rotate cleanly around `(0, 0, 0)`.
   - **Multi-material meshes & Defold single-material `.model` files**: Blender exports each material slot as a separate glTF `primitive`. Defold `.model` files with a single `materials { name: "default" ... }` block expect **one merged primitive** per `.glb`. For palette-textured assets (like `tomahawk`), merge all primitives of each part into a single primitive in `split_<class>.py` and bake each primitive's `baseColorFactor` into palette swatch UVs (defaulting unmaterialized meshes to a safe default swatch rather than leaving raw Blender UVs).
   - **Combined meshes needing sub-splits** (e.g., `big_tube_lids.002` containing 4 silo lids): encode the deterministic connected-component or coordinate-band split directly inside `split_<class>.py`.

## 2. Update & Run `split_<class>.py`
1. Update the part table, pivot offsets, and any post-processing rules in `assets/<category>/<class>/split_<class>.py`.
2. Run the script (`python3 assets/<category>/<class>/split_<class>.py`) and verify:
   - Every expected `<prefix>_<part>.glb` is regenerated cleanly with non-zero vertices and expected bounding boxes.
   - Missing optional nodes warn clearly rather than silently overwriting good files with empty meshes.
   - Print extracted pivot / muzzle / tube coordinates if Defold `.collection` or `specs.lua` values depend on them.
   - Ford markings are authored in `ford_v2.blend` by `assets/ships/ford/apply_ford_markings.py`, which also exports `assets/ships/ford/ford.glb`. `split_ford.py` imports `ford_deck_marks` into the palette, preserves `ford_side_decals` UVs, and extracts the embedded atlas to `ford_decals.png`. Keep `specs.catapults` aligned with the catapult layout printed by the splitter.
   - `apply_ford_markings.py` also calls `ford_anchors.ensure_bow_anchors()`. That restores `ford_lower_hull` from the hidden `ford_lower_hull_basis`, subdivides the bow cheek, cuts the hawse seats, pipes, and upper openings, and rebuilds `ford_bow_anchors`. `split_ford.py` merges `ford_bow_anchors` into `ford_body.glb`. Do not export the hidden basis.

## 3. Sync Defold References & Invariants
1. If pivots, part names, or bounds changed, update the matching `.model`, `.collection`, `specs.lua`, and class `.script` files under `main/<category>/<class>/`.
2. Run the `sync-invariants` checklist so the matching skill, and `AGENTS.md` only if a cross-cutting hard rule changed, stay current.
3. Verify any modified scripts (`python3 -m py_compile ...` and `luac5.1 -p ...`).
