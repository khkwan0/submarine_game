"""Add MH-60S / UH-60 landing gear (main wheels, trailing drag beams, oleo shock
struts, fuselage mount fairings, and aft tail wheel assembly) to
mh60_seahawk_base.blend.

Idempotent: only replaces the landing-gear objects (`landing_gear_struts`,
`wheel_main_L`, `wheel_main_R`, `wheel_tail`) without modifying any existing
meshes in mh60_seahawk_base.blend.

Run with:
    blender --background --python tools/add_mh60_landing_gear.py
"""
import math
import bpy
import bmesh
from mathutils import Vector, Matrix

TARGET_BLEND = "/home/ken/dev/subgame/mh60_seahawk_base.blend"


def get_or_create_material(name, base_color, roughness=0.55, metallic=0.08):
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


def add_cylinder_between(bm, p0, p1, r0, r1=None, segs=16, mat_idx=0, cap=True):
    """Add a smooth tapered cylinder/tube connecting 3D points p0 -> p1."""
    if r1 is None:
        r1 = r0
    v0 = Vector(p0)
    v1 = Vector(p1)
    axis = v1 - v0
    length = axis.length
    if length < 1e-6:
        return
    z_dir = axis.normalized()
    up = Vector((0.0, 0.0, 1.0)) if abs(z_dir.z) < 0.95 else Vector((1.0, 0.0, 0.0))
    x_dir = up.cross(z_dir).normalized()
    y_dir = z_dir.cross(x_dir).normalized()

    ring0 = []
    ring1 = []
    for i in range(segs):
        ang = 2.0 * math.pi * i / segs
        ca, sa = math.cos(ang), math.sin(ang)
        radial = x_dir * ca + y_dir * sa
        ring0.append(bm.verts.new(v0 + radial * r0))
        ring1.append(bm.verts.new(v1 + radial * r1))

    for i in range(segs):
        ni = (i + 1) % segs
        f = bm.faces.new((ring0[i], ring0[ni], ring1[ni], ring1[i]))
        f.material_index = mat_idx
        f.smooth = True

    if cap:
        f0 = bm.faces.new(list(reversed(ring0)))
        f0.material_index = mat_idx
        f0.smooth = False
        f1 = bm.faces.new(ring1)
        f1.material_index = mat_idx
        f1.smooth = False


def add_ellipsoid(bm, center, radii, segs_u=14, segs_v=10, mat_idx=0):
    """Add a smooth streamlined ellipsoid fairing at center with (rx, ry, rz)."""
    cx, cy, cz = center
    rx, ry, rz = radii
    ret = bmesh.ops.create_uvsphere(bm, u_segments=segs_u, v_segments=segs_v, radius=1.0)
    verts = ret["verts"]
    for v in verts:
        v.co.x = cx + v.co.x * rx
        v.co.y = cy + v.co.y * ry
        v.co.z = cz + v.co.z * rz
    vert_set = set(verts)
    for f in bm.faces:
        if all(v in vert_set for v in f.verts):
            f.material_index = mat_idx
            f.smooth = True


def build_wheel_object(name, world_center, radius, width, mat_rubber, mat_rim, mat_dark, segs=32):
    """Create a revolved tire + recessed metallic alloy rim with hub cap,
    oriented with axle along local X and object origin at the wheel axle."""
    existing = bpy.data.objects.get(name)
    if existing:
        bpy.data.objects.remove(existing, do_unlink=True)

    me = bpy.data.meshes.new(f"{name}_mesh")
    obj = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(obj)
    obj.location = Vector(world_center)
    obj.rotation_euler = (0.0, 0.0, 0.0)
    obj.scale = (1.0, 1.0, 1.0)

    me.materials.append(mat_rubber)  # 0: rubber tire
    me.materials.append(mat_rim)     # 1: metallic wheel rim / hub
    me.materials.append(mat_dark)    # 2: dark center axle cap

    bm = bmesh.new()

    hw = 0.5 * width
    r_rim = radius * 0.52
    r_hub = radius * 0.19

    # Profile points (x_offset_along_axle, radial_distance, mat_idx_for_segment_starting_here)
    # Closed revolution around the X axis (tire tread + rounded shoulders + recessed rim)
    profile = [
        # Center axle cap (inboard side, -X)
        (-hw * 0.58, 0.001, 2),
        (-hw * 0.58, r_hub, 2),
        (-hw * 0.42, r_hub * 1.15, 1),
        (-hw * 0.42, r_rim * 0.88, 1),
        (-hw * 0.68, r_rim, 1),
        # Tire inboard sidewall -> rounded shoulder -> tread -> outboard shoulder -> sidewall
        (-hw * 0.88, r_rim * 1.06, 0),
        (-hw * 1.00, radius * 0.78, 0),
        (-hw * 0.96, radius * 0.92, 0),
        (-hw * 0.74, radius * 0.99, 0),
        (-hw * 0.35, radius,        0),
        ( hw * 0.35, radius,        0),
        ( hw * 0.74, radius * 0.99, 0),
        ( hw * 0.96, radius * 0.92, 0),
        ( hw * 1.00, radius * 0.78, 0),
        ( hw * 0.88, r_rim * 1.06,  0),
        # Outboard recessed alloy rim & axle cap (+X)
        ( hw * 0.68, r_rim,         1),
        ( hw * 0.42, r_rim * 0.88,  1),
        ( hw * 0.42, r_hub * 1.15,  1),
        ( hw * 0.58, r_hub,         2),
        ( hw * 0.58, 0.001,         2),
    ]

    rings = []
    for x_off, rad, _ in profile:
        ring = []
        for i in range(segs):
            ang = 2.0 * math.pi * i / segs
            ring.append(bm.verts.new((x_off, rad * math.cos(ang), rad * math.sin(ang))))
        rings.append(ring)

    for p in range(len(profile) - 1):
        r0 = rings[p]
        r1 = rings[p + 1]
        mat_idx = profile[p][2]
        for i in range(segs):
            ni = (i + 1) % segs
            f = bm.faces.new((r0[i], r0[ni], r1[ni], r1[i]))
            f.material_index = mat_idx
            f.smooth = True

    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=0.003)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    me.update()
    return obj


def build_landing_gear_struts(fuselage, mat_haze, mat_chrome, mat_dark):
    """Build the main landing gear drag beams, oleo shock struts, mount fairings,
    and aft tail wheel shock strut + trailing fork in fuselage local space."""
    name = "landing_gear_struts"
    existing = bpy.data.objects.get(name)
    if existing:
        bpy.data.objects.remove(existing, do_unlink=True)

    me = bpy.data.meshes.new(f"{name}_mesh")
    obj = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(obj)
    obj.location = fuselage.location.copy()
    obj.rotation_euler = fuselage.rotation_euler.copy()
    obj.scale = fuselage.scale.copy()

    me.materials.append(mat_haze)    # 0: haze gray struts & fairings
    me.materials.append(mat_chrome)  # 1: polished chrome oleo hydraulic piston
    me.materials.append(mat_dark)    # 2: dark steel brackets / torque links / axles

    bm = bmesh.new()

    # =========================================================================
    # 1) MAIN LANDING GEAR SUPPORTS (Left & Right, symmetric across X = 0)
    # =========================================================================
    for s in (-1.0, 1.0):
        # Key anchor points in fuselage local space:
        #   - Forward drag beam root embedded into lower cockpit-door chine
        p_drag_root = (s * 1.08, 4.35, -1.28)
        #   - Drag beam knuckle / axle pivot (below gunner window, forward of cargo door)
        p_knuckle   = (s * 1.38, 3.25, -1.94)
        #   - Wheel axle center (outboard of knuckle)
        p_axle_out  = (s * 1.56, 3.25, -1.94)
        #   - Upper oleo shock strut root on fuselage side wall (flush with outer wall X=1.25)
        p_oleo_top  = (s * 1.24, 3.25, -0.92)
        #   - Mid oleo collar (where outer housing meets chrome inner piston)
        p_oleo_mid  = (s * 1.33, 3.25, -1.52)
        #   - Oleo piston bottom clevis joining drag beam knuckle
        p_oleo_bot  = (s * 1.38, 3.25, -1.90)

        # Forward fuselage streamlined pivot fairing tucked cleanly into lower chine
        add_ellipsoid(bm, (s * 1.09, 4.38, -1.28), (0.12, 0.36, 0.10), mat_idx=0)
        # Upper shock strut streamlined vertical fairing blister wrapping the oleo top
        add_ellipsoid(bm, (s * 1.21, 3.25, -0.94), (0.10, 0.13, 0.22), mat_idx=0)

        # Heavy trailing drag beam (tapered main arm sweeping aft-down-outward)
        add_cylinder_between(bm, p_drag_root, p_knuckle, 0.082, 0.068, segs=14, mat_idx=0)
        # Clean inboard A-frame brace from flat belly directly to the axle knuckle
        add_cylinder_between(
            bm,
            (s * 0.82, 3.25, -1.39),
            (s * 1.36, 3.25, -1.92),
            0.036, 0.032, segs=10, mat_idx=2,
        )

        # Upper oleo outer shock-absorber cylinder (emerges cleanly from fairing blister)
        add_cylinder_between(bm, p_oleo_top, p_oleo_mid, 0.062, 0.056, segs=14, mat_idx=0)
        # Collar ring at bottom of outer oleo cylinder
        add_cylinder_between(
            bm,
            (s * 1.32, 3.25, -1.49),
            (s * 1.34, 3.25, -1.55),
            0.066, 0.066, segs=14, mat_idx=2,
        )
        # Chrome inner hydraulic oleo piston rod
        add_cylinder_between(bm, p_oleo_mid, p_oleo_bot, 0.040, 0.040, segs=14, mat_idx=1)

        # Wheel knuckle hub & horizontal axle spindle
        add_ellipsoid(bm, p_knuckle, (0.08, 0.09, 0.09), segs_u=12, segs_v=8, mat_idx=2)
        add_cylinder_between(bm, p_knuckle, p_axle_out, 0.048, 0.042, segs=12, mat_idx=2)

    # =========================================================================
    # 2) AFT TAIL WHEEL SUPPORT (Centerline X = 0, under lowered tail boom)
    # =========================================================================
    # Lowered tail boom underside sits around Z = -1.31 at Y = -4.85.
    # Compact, stocky angled shock strut + fork matching the UH-60 / MH-60S photo.
    p_tail_top     = (0.0, -4.88, -1.26)  # embedded into underside of tail boom
    p_tail_mid     = (0.0, -5.12, -1.62)  # end of outer shock cylinder
    p_tail_knuckle = (0.0, -5.26, -1.84)  # bottom of chrome piston / fork swivel
    p_tail_axle    = (0.0, -5.38, -2.02)  # tail wheel axle center (bottom of tire ~ -2.19)

    # Streamlined underside tail-boom fairing housing
    add_ellipsoid(bm, (0.0, -4.86, -1.28), (0.11, 0.28, 0.11), mat_idx=0)

    # Upper tail shock-absorber outer cylinder
    add_cylinder_between(bm, p_tail_top, p_tail_mid, 0.058, 0.048, segs=14, mat_idx=0)
    # Chrome inner tail oleo piston
    add_cylinder_between(bm, p_tail_mid, p_tail_knuckle, 0.034, 0.034, segs=12, mat_idx=1)

    # Aft scissor torque link (distinctive small V-link on back of tail strut)
    p_scis_top = (0.0, -5.10, -1.56)
    p_scis_mid = (0.0, -5.26, -1.66)
    p_scis_bot = (0.0, -5.24, -1.82)
    add_cylinder_between(bm, p_scis_top, p_scis_mid, 0.015, 0.015, segs=8, mat_idx=2)
    add_cylinder_between(bm, p_scis_mid, p_scis_bot, 0.015, 0.015, segs=8, mat_idx=2)

    # Swivel fork yoke straddling the tail tire (left & right fork arms + axle)
    add_ellipsoid(bm, p_tail_knuckle, (0.052, 0.056, 0.052), segs_u=10, segs_v=8, mat_idx=2)
    for s in (-1.0, 1.0):
        add_cylinder_between(
            bm,
            (s * 0.032, -5.26, -1.84),
            (s * 0.072, -5.38, -2.02),
            0.022, 0.019, segs=10, mat_idx=0,
        )
    # Tail wheel axle pin spanning the fork
    add_cylinder_between(
        bm,
        (-0.082, -5.38, -2.02),
        ( 0.082, -5.38, -2.02),
        0.022, 0.022, segs=10, mat_idx=2,
    )

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    me.update()
    return obj


def add_landing_gear_to_scene(fuselage):
    """Reusable entry point: adds/replaces landing gear in the currently open scene."""
    mat_haze = get_or_create_material(
        "MAT_HazeGray", (0.45, 0.48, 0.50, 1.0), roughness=0.58, metallic=0.08
    )
    mat_rubber = get_or_create_material(
        "MAT_TireRubber", (0.04, 0.042, 0.045, 1.0), roughness=0.84, metallic=0.02
    )
    mat_rim = get_or_create_material(
        "MAT_WheelRim", (0.36, 0.38, 0.40, 1.0), roughness=0.34, metallic=0.65
    )
    mat_chrome = get_or_create_material(
        "MAT_ChromeStrut", (0.82, 0.84, 0.86, 1.0), roughness=0.10, metallic=0.95
    )
    mat_dark = get_or_create_material(
        "MAT_GearHardware", (0.14, 0.15, 0.16, 1.0), roughness=0.45, metallic=0.55
    )

    struts = build_landing_gear_struts(fuselage, mat_haze, mat_chrome, mat_dark)

    loc = fuselage.location
    w_r = build_wheel_object(
        "wheel_main_R", loc + Vector(( 1.54,  3.25, -1.94)),
        radius=0.34, width=0.22, mat_rubber=mat_rubber, mat_rim=mat_rim, mat_dark=mat_dark,
    )
    w_l = build_wheel_object(
        "wheel_main_L", loc + Vector((-1.54,  3.25, -1.94)),
        radius=0.34, width=0.22, mat_rubber=mat_rubber, mat_rim=mat_rim, mat_dark=mat_dark,
    )
    w_tail = build_wheel_object(
        "wheel_tail", loc + Vector((0.0, -5.38, -2.02)),
        radius=0.17, width=0.11, mat_rubber=mat_rubber, mat_rim=mat_rim, mat_dark=mat_dark,
    )
    return struts, w_l, w_r, w_tail


def main():
    bpy.ops.wm.open_mainfile(filepath=TARGET_BLEND)

    fuselage = bpy.data.objects.get("fuselage")
    if fuselage is None:
        raise RuntimeError("Object 'fuselage' not found in blend file.")

    struts, w_l, w_r, w_tail = add_landing_gear_to_scene(fuselage)

    bpy.ops.wm.save_as_mainfile(filepath=TARGET_BLEND)
    print(f"Added landing gear to {TARGET_BLEND}")
    print(f"  landing_gear_struts: verts={len(struts.data.vertices)} faces={len(struts.data.polygons)}")
    print(f"  wheel_main_L/R: verts={len(w_l.data.vertices)} faces={len(w_l.data.polygons)}")
    print(f"  wheel_tail: verts={len(w_tail.data.vertices)} faces={len(w_tail.data.polygons)}")


if __name__ == "__main__":
    main()
