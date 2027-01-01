"""Add the twin MH-60 Seahawk HIRSS exhaust nozzles, recessed diffuser cavities,
and aft swept black heat-shield shrouds to mh60_seahawk_base.blend.

Idempotent: replaces only `exhaust_nozzles` without touching any other meshes.
Run with:
    blender --background --python tools/add_mh60_exhausts.py
"""
import math
import bpy
import bmesh
from mathutils import Vector

TARGET_BLEND = "/home/ken/dev/subgame/mh60_seahawk_base.blend"


def get_or_create_material(name, base_color, roughness=0.55, metallic=0.10):
    mat = bpy.data.materials.get(name)
    if mat is None:
        mat = bpy.data.materials.new(name=name)
    bsdf = mat.node_tree.nodes.get("Principled BSDF") if mat.node_tree else None
    if bsdf:
        bsdf.inputs["Base Color"].default_value = base_color
        bsdf.inputs["Roughness"].default_value = roughness
        bsdf.inputs["Metallic"].default_value = metallic
    mat.diffuse_color = base_color
    return mat


def build_exhaust_nozzle_half(bm, mat_shroud=0, mat_cavity=1, mat_baffle=2):
    """Build the +X (starboard) MH-60 exhaust nozzle, hollow recessed diffuser,
    internal mixer vanes, and aft swept heat-shield shroud in world space.
    Mirrored across X=0 by a Mirror modifier."""
    segs = 24

    # -------------------------------------------------------------------------
    # 1) Outer exhaust scoop / cowl fairing sweeping aft & slightly outward
    #    from the aft nacelle (Y=1.95) to the scarfed oval nozzle mouth (Y=0.45).
    # Each station: (cx, cy, cz, rx, rz, scarf_dy_top_minus_bot, scarf_dy_in_minus_out)
    # -------------------------------------------------------------------------
    outer_stations = [
        # Root embedded cleanly inside canopy nacelle
        (0.88, 1.98, 0.68, 0.21, 0.21,  0.00,  0.00),
        # Emerges smoothly from nacelle flank
        (1.02, 1.60, 0.68, 0.25, 0.24, -0.05, -0.04),
        # Full flared black exhaust hood body (clears canopy flank so interior is pure black)
        (1.10, 1.10, 0.65, 0.27, 0.25, -0.14, -0.10),
        # Slightly beveled outer mouth lip (scarfed back on top & inboard)
        (1.13, 0.62, 0.61, 0.27, 0.24, -0.22, -0.16),
        # Outer rim edge
        (1.12, 0.56, 0.60, 0.255, 0.225, -0.22, -0.16),
        # Inner rim edge (wall thickness ~0.03m)
        (1.11, 0.58, 0.60, 0.225, 0.195, -0.20, -0.14),
        # Deep dark interior diffuser duct (stays outboard of canopy flank so zero gray clips in!)
        (1.08, 0.96, 0.63, 0.18, 0.165, -0.06, -0.04),
        (1.03, 1.35, 0.65, 0.13, 0.12,   0.00,  0.00),
    ]

    rings = []
    for st in outer_stations:
        cx, cy, cz, rx, rz, dy_tb, dy_io = st
        ring = []
        for i in range(segs):
            ang = 2.0 * math.pi * i / segs
            ca = math.cos(ang)  # +1 = outboard (+X), -1 = inboard (-X)
            sa = math.sin(ang)  # +1 = top (+Z), -1 = bottom (-Z)
            x = cx + rx * ca
            z = cz + rz * sa
            # Scarfing tilts the nozzle exit plane aft-and-outward like the real MH-60
            y = cy + dy_tb * sa - dy_io * ca
            ring.append(bm.verts.new((x, y, z)))
        rings.append(ring)

    for r in range(len(rings) - 1):
        r0 = rings[r]
        r1 = rings[r + 1]
        # Outer shroud = mat_shroud (0); inner duct cavity (r >= 5) = mat_cavity (1)
        m_idx = mat_cavity if r >= 5 else mat_shroud
        for i in range(segs):
            ni = (i + 1) % segs
            f = bm.faces.new((r0[i], r0[ni], r1[ni], r1[i]))
            f.material_index = m_idx
            f.smooth = True

    # Cap the deep interior end of the diffuser duct
    f_back = bm.faces.new(rings[-1])
    f_back.material_index = mat_cavity
    f_back.smooth = False

    # Cap the buried forward root
    f_root = bm.faces.new(list(reversed(rings[0])))
    f_root.material_index = mat_shroud
    f_root.smooth = False

    # -------------------------------------------------------------------------
    # 2) Internal turbine tailcone & HIRSS mixer baffle vanes inside nozzle mouth
    # -------------------------------------------------------------------------
    # Small central dark turbine exhaust plug/cone recessed inside the opening
    cone_rings = []
    for (cx, cy, cz, r) in [
        (1.04, 1.32, 0.65, 0.10),
        (1.08, 0.98, 0.63, 0.085),
        (1.11, 0.72, 0.61, 0.025),
    ]:
        ring = []
        for i in range(12):
            ang = 2.0 * math.pi * i / 12
            ring.append(bm.verts.new((cx + r * math.cos(ang), cy, cz + r * math.sin(ang))))
        cone_rings.append(ring)
    for r in range(len(cone_rings) - 1):
        r0, r1 = cone_rings[r], cone_rings[r + 1]
        for i in range(12):
            ni = (i + 1) % 12
            f = bm.faces.new((r0[i], r0[ni], r1[ni], r1[i]))
            f.material_index = mat_baffle
            f.smooth = True
    f_tip = bm.faces.new(list(reversed(cone_rings[-1])))
    f_tip.material_index = mat_baffle
    f_tip.smooth = True

    # -------------------------------------------------------------------------
    # 3) Sleek aft swept black heat-shield skirt / exhaust trough hugging the
    #    aft flank of `canopy` from cleanly behind the hollow nozzle mouth down
    #    to the tail boom (kept inboard of the nozzle cavity so the exhaust
    #    mouth stays completely open & unobstructed!).
    # Each station: (y, x_in, x_out_mid, z_bot, z_top)
    # -------------------------------------------------------------------------
    skirt_stations = [
        ( 0.70, 0.56, 0.82, 0.37, 0.74),
        ( 0.32, 0.52, 0.83, 0.31, 0.70),
        (-0.25, 0.44, 0.75, 0.19, 0.55),
        (-0.85, 0.35, 0.64, 0.05, 0.36),
        (-1.45, 0.24, 0.50, -0.09, 0.14),
        (-2.05, 0.14, 0.35, -0.21, -0.08),
        (-2.45, 0.09, 0.24, -0.28, -0.21),
    ]

    # 6-point closed loop per station (bulged outboard surface + buried inboard back)
    s_rings = []
    for (y, x_in, x_out, zb, zt) in skirt_stations:
        zm = 0.5 * (zb + zt)
        hz = 0.5 * (zt - zb)
        pts = [
            (x_in,                 y, zt),
            (x_in + (x_out - x_in) * 0.62, y, zt - hz * 0.14),
            (x_out,                y, zm + hz * 0.25),
            (x_out,                y, zm - hz * 0.30),
            (x_in + (x_out - x_in) * 0.65, y, zb + hz * 0.10),
            (x_in,                 y, zb),
        ]
        s_rings.append([bm.verts.new(p) for p in pts])

    plen = len(s_rings[0])
    for r in range(len(s_rings) - 1):
        r0, r1 = s_rings[r], s_rings[r + 1]
        for i in range(plen):
            ni = (i + 1) % plen
            f = bm.faces.new((r0[i], r0[ni], r1[ni], r1[i]))
            f.material_index = mat_shroud
            f.smooth = True

    # Cap front & aft ends of heat-shield skirt
    f_sf = bm.faces.new(list(reversed(s_rings[0])))
    f_sf.material_index = mat_shroud
    f_sa = bm.faces.new(s_rings[-1])
    f_sa.material_index = mat_shroud


def add_exhausts_to_scene():
    name = "exhaust_nozzles"
    existing = bpy.data.objects.get(name)
    if existing:
        bpy.data.objects.remove(existing, do_unlink=True)

    # Remove previously created exhaust materials so the mesh stays uncolored for now
    for mat_name in ("MAT_ExhaustShroud", "MAT_ExhaustCavity", "MAT_ExhaustBaffle"):
        mat = bpy.data.materials.get(mat_name)
        if mat and mat.users == 0:
            bpy.data.materials.remove(mat)

    me = bpy.data.meshes.new(f"{name}_mesh")
    obj = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(obj)
    obj.location = (0.0, 0.0, 0.0)
    obj.rotation_euler = (0.0, 0.0, 0.0)
    obj.scale = (1.0, 1.0, 1.0)

    bm = bmesh.new()
    build_exhaust_nozzle_half(bm, mat_shroud=0, mat_cavity=0, mat_baffle=0)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    me.update()

    # Mirror symmetrically across world X = 0 (port & starboard exhaust nozzles)
    mirror = obj.modifiers.new("Mirror_Port", "MIRROR")
    mirror.use_axis[0] = True
    mirror.use_axis[1] = False
    mirror.use_axis[2] = False
    mirror.use_mirror_merge = False

    # Light Catmull-Clark subsurf for smooth aerodynamic cowl curvature
    sub = obj.modifiers.new("Subdivision", "SUBSURF")
    sub.levels = 1
    sub.render_levels = 2

    return obj


def main():
    bpy.ops.wm.open_mainfile(filepath=TARGET_BLEND)
    obj = add_exhausts_to_scene()
    bpy.ops.wm.save_as_mainfile(filepath=TARGET_BLEND)
    print(f"Added MH-60 exhaust nozzles to {TARGET_BLEND}")
    print(f"  exhaust_nozzles: verts={len(obj.data.vertices)} faces={len(obj.data.polygons)}")


if __name__ == "__main__":
    main()
