"""Build/refresh the shared MH-60 Seahawk base airframe (`mh60_seahawk_base.blend`).

`mh60_seahawk_base.blend` sits immediately upstream of all variants
(`mh60_seahawk_cabin.blend` and future variants). This script is idempotent
and preserves all manual Blender edits in `mh60_seahawk_base.blend` while:
  1. Removing reference empties (`Empty`, `Empty.001`, `Empty.002`), the
     `refererence` cube, and the unlinked reference blueprint image.
  2. Ensuring the level-bottom / sloped-top tail boom, `canopy` tail blend,
     mirrored `intake`/`intake_cutout`, `tail_pylon`, and `tail_planes` fit.
  3. Rebuilding `landing_gear_struts`, `wheel_main_L`, `wheel_main_R`, `wheel_tail`.
  4. Rebuilding `exhaust_nozzles` (uncolored).

Run with:
    blender --background --python tools/build_mh60_base.py
"""
import os
import sys
import bpy
from mathutils import Vector

TOOLS_DIR = os.path.dirname(os.path.abspath(__file__))
if TOOLS_DIR not in sys.path:
    sys.path.insert(0, TOOLS_DIR)

import fix_mh60_tail_boom as tail_mod
import add_mh60_landing_gear as gear_mod
import add_mh60_exhausts as exh_mod

BASE_BLEND = "/home/ken/dev/subgame/mh60_seahawk_base.blend"
REF_OBJECT_NAMES = ("Empty", "Empty.001", "Empty.002", "refererence")

# Helicopter CG / pitch-roll pivot: directly under main_rotor_shaft (X=0, Y=3.08)
# in the vertical center of the fuselage (Z=-0.50).
ROOT_PIVOT_LOC = Vector((0.0, 3.0802, -0.50))

# Clean sub-assembly parenting map (child -> parent) so pitching/rolling `mh60_root`
# moves every part, boolean cutter, mirror object, and rotor hub cleanly together.
SUB_PARENTS = {
    # Main rotor sub-assembly (spin around main_rotor_shaft local Z)
    "blade": "main_rotor_shaft",
    "rotor_cap": "main_rotor_shaft",
    "Cylinder.001": "main_rotor_shaft",
    # Canopy boolean cutters & intakes must move rigidly with `canopy`
    "canopy_cutout": "canopy",
    "intake": "canopy",
    "intake_cutout": "canopy",
    # Tail rotor sub-assembly (spin around tail_rotor_pivot local X)
    "aft_rotor": "tail_rotor_base",
    "tail_rotor_pivot": "tail_rotor_base",
    "tail_roto_blade": "tail_rotor_pivot",
    "rotor_array_empty": "tail_rotor_pivot",
}


def set_parent_keep_world(child, parent):
    """Reparent `child` to `parent` while preserving its exact world transform."""
    if child is None or parent is None or child == parent:
        return
    if child.parent == parent:
        return
    bpy.context.view_layer.update()
    world_mat = child.matrix_world.copy()
    child.parent = parent
    child.matrix_parent_inverse = parent.matrix_world.inverted()
    child.matrix_world = world_mat


def setup_root_hierarchy():
    """Create/reuse `mh60_root` at the main-rotor CG pivot and parent the entire
    helicopter hierarchy under it while preserving all exact world transforms."""
    root = bpy.data.objects.get("mh60_root")
    if root is None:
        root = bpy.data.objects.new("mh60_root", None)
        root.empty_display_type = "PLAIN_AXES"
        root.empty_display_size = 1.2
        bpy.context.scene.collection.objects.link(root)
        root.location = ROOT_PIVOT_LOC.copy()
        root.rotation_euler = (0.0, 0.0, 0.0)
        root.scale = (1.0, 1.0, 1.0)

    # First ensure sub-assembly parent links (rotors, canopy cutters)
    for child_name, parent_name in SUB_PARENTS.items():
        child = bpy.data.objects.get(child_name)
        parent = bpy.data.objects.get(parent_name)
        set_parent_keep_world(child, parent)

    # Then parent every remaining top-level object (other than mh60_root itself) to mh60_root
    for obj in bpy.data.objects:
        if obj == root:
            continue
        if obj.parent is None:
            set_parent_keep_world(obj, root)

    return root


def remove_reference_objects():
    """Remove blueprint image empties, reference cube, and orphan blueprint image."""
    removed = []
    for name in REF_OBJECT_NAMES:
        obj = bpy.data.objects.get(name)
        if obj is not None:
            bpy.data.objects.remove(obj, do_unlink=True)
            removed.append(name)

    # Also remove any remaining IMAGE empties just in case
    for obj in list(bpy.data.objects):
        if obj.type == "EMPTY" and obj.empty_display_type == "IMAGE":
            removed.append(obj.name)
            bpy.data.objects.remove(obj, do_unlink=True)

    # Clean up the unlinked reference blueprint image datablock
    for img in list(bpy.data.images):
        if img.users == 0 and img.name != "Render Result":
            bpy.data.images.remove(img)

    return removed


def main():
    bpy.ops.wm.open_mainfile(filepath=BASE_BLEND)

    fuselage = bpy.data.objects.get("fuselage")
    if fuselage is None:
        raise RuntimeError("Object 'fuselage' not found in base blend.")

    removed = remove_reference_objects()
    tail_mod.reshape_fuselage_tail(fuselage)
    tail_mod.blend_canopy_into_tail()
    tail_mod.mirror_intakes()
    tail_mod.extend_tail_pylon()
    tail_mod.reposition_tail_planes()
    tail_mod.fix_tail_rotor_side()

    gear_mod.add_landing_gear_to_scene(fuselage)
    exh_mod.add_exhausts_to_scene()
    setup_root_hierarchy()

    bpy.ops.wm.save_as_mainfile(filepath=BASE_BLEND)
    print(f"Updated clean shared base: {BASE_BLEND}")
    if removed:
        print(f"  removed reference objects: {removed}")
    print(f"  remaining objects ({len(bpy.data.objects)}): {sorted(o.name for o in bpy.data.objects)}")


if __name__ == "__main__":
    main()
