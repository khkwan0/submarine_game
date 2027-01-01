"""Reshape the MH-60 tail boom in mh60_seahawk_base.blend so the bottom of the
tail stays nearly level with the fuselage belly while the top slopes downward
into the tail pylon (matching the UH-60 / MH-60S reference profile).

Also extends `tail_pylon` down into the lowered tail boom and repositions
`tail_planes` (horizontal stabilator) to sit cleanly on the lower tail cone.

Idempotent: safe to re-run without drifting coordinates.
Run with:
    blender --background --python tools/fix_mh60_tail_boom.py
"""
import math
import bpy
import bmesh
from mathutils import Vector, Matrix

TARGET_BLEND = "/home/ken/dev/subgame/mh60_seahawk_base.blend"

# Target (y_world, z_bot_world, z_top_world) for aft tail boom stations.
# Bottom stays nearly level with cabin belly (-1.444 -> -1.27);
# top slopes cleanly downward from aft cabin roof (+0.43) to tail cone (-0.72).
TAIL_PROFILE = [
    ( 0.11, -1.444,  0.431),
    (-0.39, -1.440,  0.400),
    (-1.14, -1.425,  0.150),
    (-2.09, -1.400, -0.110),
    (-3.29, -1.365, -0.360),
    (-4.59, -1.325, -0.560),
    (-5.69, -1.290, -0.680),
    (-6.34, -1.270, -0.730),
]


def interp_tail_bounds(y):
    """Piecewise linear interpolation of (z_bot, z_top) at world Y."""
    if y >= TAIL_PROFILE[0][0]:
        return TAIL_PROFILE[0][1], TAIL_PROFILE[0][2]
    if y <= TAIL_PROFILE[-1][0]:
        return TAIL_PROFILE[-1][1], TAIL_PROFILE[-1][2]
    for i in range(len(TAIL_PROFILE) - 1):
        y0, b0, t0 = TAIL_PROFILE[i]
        y1, b1, t1 = TAIL_PROFILE[i + 1]
        if y0 >= y >= y1:
            u = (y0 - y) / (y0 - y1)
            return b0 + u * (b1 - b0), t0 + u * (t1 - t0)
    return TAIL_PROFILE[-1][1], TAIL_PROFILE[-1][2]


def reshape_fuselage_tail(fuselage):
    if bpy.context.mode != "OBJECT":
        bpy.ops.object.mode_set(mode="OBJECT")

    me = fuselage.data
    bm = bmesh.new()
    bm.from_mesh(me)

    # Group aft vertices (world Y < 0.05) into longitudinal stations by rounded Y
    # (cap verts at Y <= -6.30 share the -6.31 ring's old Z range so the end cap
    # stays proportional and flat-centered).
    mat_w = fuselage.matrix_world
    mat_inv = mat_w.inverted()

    # Collect station buckets
    buckets = {}
    for v in bm.verts:
        wy = (mat_w @ v.co).y
        if wy >= 0.05:
            continue
        key = -6.31 if wy <= -6.28 else round(wy, 2)
        buckets.setdefault(key, []).append(v)

    for key, verts in buckets.items():
        wzs = [(mat_w @ v.co).z for v in verts]
        old_min = min(wzs)
        old_max = max(wzs)
        old_span = old_max - old_min
        if old_span < 1e-4:
            continue
        new_bot, new_top = interp_tail_bounds(key)
        for v in verts:
            w = mat_w @ v.co
            u = (w.z - old_min) / old_span
            w.z = new_bot + u * (new_top - new_bot)
            v.co = mat_inv @ w

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    me.update()


def extend_tail_pylon():
    """Extend the bottom 4 vertices of `tail_pylon` down into the lowered tail boom."""
    tp = bpy.data.objects.get("tail_pylon")
    if tp is None or tp.type != "MESH":
        return
    mat_w = tp.matrix_world
    mat_inv = mat_w.inverted()

    for v in tp.data.vertices:
        w = mat_w @ v.co
        # Only touch the lower 4 vertices (leave top 4 vertices near tail rotor Z ~ 1.89 intact)
        if w.z < 0.5:
            if w.y < -5.5:
                # Aft root of pylon -> embeds into bottom-rear of lowered tail cone
                w.y = -6.30
                w.z = -1.24
            else:
                # Forward leading-edge root -> blends cleanly into sloped top of tail boom
                w.y = -4.95
                w.z = -0.62
            v.co = mat_inv @ w
    tp.data.update()


def reposition_tail_planes():
    """Position `tail_planes` (horizontal stabilator) at the lower side of the tail cone."""
    obj = bpy.data.objects.get("tail_planes")
    if obj is None or obj.type != "MESH":
        return
    corners = [obj.matrix_world @ Vector(b) for b in obj.bound_box]
    cur_z_mid = 0.5 * (min(c.z for c in corners) + max(c.z for c in corners))
    target_z_mid = -1.04
    obj.location.z += (target_z_mid - cur_z_mid)


# Exact `canopy` (upper engine cowling/doghouse) tail-blend & brow-seat overrides
# (matches the manual canopy blend in mh60_seahawk_base.blend, idempotent).
CANOPY_LOC_Z = -0.09361
CANOPY_VERT_OVERRIDES = {
    # Aft tail-blend ring -> smoothly meets the downward-sloped tail boom
    0:  (0.20889, -0.49119, -0.23762),
    8:  (0.00516, -0.49119, -0.14603),
    15: (0.00000, -0.49119, -0.14603),
    24: (0.04801, -0.49119, -0.20812),
    31: (0.19211, -0.49119, -0.21330),
    # Forward brow-seat lip
    6:  (0.21986,  0.73275,  0.45421),
    14: (0.00000,  0.73275,  0.45421),
    27: (0.32244,  0.68708,  0.64570),
    29: (0.00000,  0.68708,  0.64570),
}


def blend_canopy_into_tail():
    """Ensure `canopy` aft tail blends smoothly into the lowered tail boom."""
    canopy = bpy.data.objects.get("canopy")
    if canopy is None or canopy.type != "MESH":
        return
    canopy.location.z = CANOPY_LOC_Z
    me = canopy.data
    if len(me.vertices) == 53:
        for idx, co in CANOPY_VERT_OVERRIDES.items():
            me.vertices[idx].co = co
        me.update()


def mirror_intakes():
    """Mirror `intake` and `intake_cutout` across X=0 (using `canopy` as mirror
    object) so the port (-X) side of the engine cowling matches starboard (+X)."""
    canopy = bpy.data.objects.get("canopy")
    if canopy is None:
        return
    for name in ("intake", "intake_cutout"):
        obj = bpy.data.objects.get(name)
        if obj is None or obj.type != "MESH":
            continue
        mod = next((m for m in obj.modifiers if m.type == "MIRROR"), None)
        if mod is None:
            mod = obj.modifiers.new("Mirror_Port", "MIRROR")
        mod.use_axis[0] = True
        mod.use_axis[1] = False
        mod.use_axis[2] = False
        mod.mirror_object = canopy
        mod.use_mirror_merge = False


TAIL_ROTOR_BASE_Z = 1.4231
TAIL_ROTOR_BASE_SCALE = 0.9511


def fix_tail_rotor_side():
    """Ensure the tail rotor assembly is on the starboard (+X) side with the
    real MH-60 20° upward-to-starboard cant, parented under `tail_rotor_base`,
    and seated at the lowered tail-pylon height/scale. Fully idempotent."""
    pivot = bpy.data.objects.get("tail_rotor_pivot")
    blade = bpy.data.objects.get("tail_roto_blade")
    arr_empty = bpy.data.objects.get("rotor_array_empty")
    aft_rotor = bpy.data.objects.get("aft_rotor")
    base = bpy.data.objects.get("tail_rotor_base")

    # 1) Mirror from port (-X) to starboard (+X) if not already flipped
    if pivot and pivot.matrix_world.translation.x < 0.0:
        pivot.location.x = abs(pivot.location.x)
        pivot.rotation_euler.y = -abs(pivot.rotation_euler.y)

        # Keep children cleanly zeroed at the pivot so the 4-blade Array stays centered
        for child in (blade, arr_empty):
            if child and child.parent == pivot:
                child.matrix_parent_inverse = Matrix.Identity(4)
                child.location = (0.0, 0.0, 0.0)

    if aft_rotor and aft_rotor.matrix_world.translation.x < 0.0:
        aft_rotor.location.x = abs(aft_rotor.location.x)
        bm = bmesh.new()
        bm.from_mesh(aft_rotor.data)
        for v in bm.verts:
            v.co.x = -v.co.x
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        bm.to_mesh(aft_rotor.data)
        bm.free()
        aft_rotor.data.update()

    if base and base.location.x < 0.0:
        base.location.x = abs(base.location.x)
        base.rotation_euler.y = -base.rotation_euler.y
        bm = bmesh.new()
        bm.from_mesh(base.data)
        for v in bm.verts:
            v.co.x = -v.co.x
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        bm.to_mesh(base.data)
        bm.free()
        base.data.update()

    # 2) Ensure `aft_rotor` and `tail_rotor_pivot` are parented to `tail_rotor_base`
    #    (keeping current world transform if newly parented)
    if base:
        bpy.context.view_layer.update()
        base_inv = base.matrix_world.inverted()
        for child in (aft_rotor, pivot):
            if child and child.parent is None:
                child.parent = base
                child.matrix_parent_inverse = base_inv.copy()

        # 3) Only lower `tail_rotor_base` if it's still at the old high position (> 1.65);
        #    never overwrite manual scale/height adjustments once seated.
        if base.location.z > 1.65:
            base.location.z = TAIL_ROTOR_BASE_Z
            base.scale = (TAIL_ROTOR_BASE_SCALE, TAIL_ROTOR_BASE_SCALE, TAIL_ROTOR_BASE_SCALE)


def main():
    bpy.ops.wm.open_mainfile(filepath=TARGET_BLEND)

    fuselage = bpy.data.objects.get("fuselage")
    if fuselage is None:
        raise RuntimeError("Object 'fuselage' not found in blend file.")

    reshape_fuselage_tail(fuselage)
    blend_canopy_into_tail()
    mirror_intakes()
    extend_tail_pylon()
    reposition_tail_planes()
    fix_tail_rotor_side()

    bpy.ops.wm.save_as_mainfile(filepath=TARGET_BLEND)
    print(f"Reshaped tail boom, canopy blend, mirrored intakes, and tail rotor side in {TARGET_BLEND}")


if __name__ == "__main__":
    main()
