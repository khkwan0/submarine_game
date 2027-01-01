#!/usr/bin/env python3
"""Build Ford-class Mk 14 IFLOLS and 3 AAG arresting wires into ford_v3.blend.

Blender frame: Z-up, +Y bow, +X starboard, units in meters (1:1).
Both objects are built idempotently inside the `Ford_Hull` collection:
  - `ford_iflols`: Port-side cantilevered sponson, bracing brackets, catwalk
    railing, gyro-stabilized pedestal, hooded 12-cell vertical Fresnel lens
    housing ("The Ball" amber meatball + red low-approach cells), flanking
    horizontal green datum light bars (5 lights per wing), vertical red
    wave-off light columns, top green cut-lights bar, and rear electronics /
    stabilization cabinet. Aligned to the 9.0 deg angled landing deck, tilted
    3.5 deg up the glideslope.
  - `ford_arresting_wires`: 3 Ford-class Advanced Arresting Gear (AAG) cross-
    deck pendants spaced 12.2 m (40 ft) apart along the 9.0 deg angled deck,
    with port/starboard armored deck sheave fairlead housings and leaf-spring
    bow supports grounded on the flight deck (Z = 19.80 m) while clearing the
    Z = 20.126 m landing markings.

Run with:
    blender --background --factory-startup ford_v3.blend --python assets/ships/ford/ford_landing_aids.py
"""
import math
import os

import bmesh
import bpy
from mathutils import Euler, Matrix, Vector

# Flight deck & angled-deck geometry matching ford_v3.blend
DECK_Z = 19.80
MARKING_Z = 20.126
STERN_Y = -166.50

# Fallback angled-deck axis (matches `landing_centerline` in ford_v3.blend)
DEFAULT_CL_ORIGIN = Vector((-9.1715, -50.3972, DECK_Z))
DEFAULT_ANG_DEG = 9.0

# 3 Ford-class AAG arresting wire stations measured forward from stern ramp (m)
# Real CVN-78 drops Nimitz wire #4 and spaces 3 wires ~40 ft (12.2 m) apart.
WIRE_STATIONS_FROM_RAMP_M = (50.0, 62.2, 74.4)
WIRE_HALF_SPAN_M = 12.6       # extends ~3 m outside landing boundary lines
WIRE_HEIGHT_Z = 20.205        # clears Z=20.126 markings cleanly
WIRE_RADIUS_M = 0.042         # ~8.4 cm diam (slightly beefed up for visibility)
WIRE_SUPPORT_XS = (-9.0, -5.4, -1.8, 1.8, 5.4, 9.0)

# IFLOLS station on port cantilevered sponson:
# ~43 m forward of target wire #2 (62.2 m from ramp -> Y ~ -62 m),
# cleanly forward of elevator #3 (ends Y=-92) and aft of waist cat #4 (Y=-51.6).
IFLOLS_PEDESTAL_WORLD = Vector((-37.90, -62.00, DECK_Z))
GLIDESLOPE_DEG = 3.5


def _srgb_to_linear(u8):
    s = u8 / 255.0
    if s <= 0.04045:
        return s / 12.92
    return ((s + 0.055) / 1.055) ** 2.4


def _get_or_create_material(name, srgb, roughness=0.5, metallic=0.1, emission_srgb=None, emission_strength=0.0):
    linear = tuple(_srgb_to_linear(c) for c in srgb) + (1.0,)
    mat = bpy.data.materials.get(name)
    if mat is None:
        mat = bpy.data.materials.new(name=name)
    if mat.node_tree is None:
        mat.use_nodes = True
    tree = mat.node_tree
    bsdf = next((n for n in tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
    output = next((n for n in tree.nodes if n.type == "OUTPUT_MATERIAL"), None)
    if bsdf is None or output is None:
        tree.nodes.clear()
        bsdf = tree.nodes.new("ShaderNodeBsdfPrincipled")
        output = tree.nodes.new("ShaderNodeOutputMaterial")
        tree.links.new(bsdf.outputs["BSDF"], output.inputs["Surface"])
    bsdf.inputs["Base Color"].default_value = linear
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    if emission_srgb is not None and emission_strength > 0.0:
        em_lin = tuple(_srgb_to_linear(c) for c in emission_srgb) + (1.0,)
        if "Emission Color" in bsdf.inputs:
            bsdf.inputs["Emission Color"].default_value = em_lin
        if "Emission Strength" in bsdf.inputs:
            bsdf.inputs["Emission Strength"].default_value = emission_strength
    mat.diffuse_color = linear
    return mat


def _reuse_or_create(name, srgb, roughness=0.55, metallic=0.1):
    mat = bpy.data.materials.get(name)
    if mat is not None:
        return mat
    return _get_or_create_material(name, srgb, roughness, metallic)


def _add_box(bm, center, size, mat_idx, rot_matrix=None):
    """Add an axis-aligned (or rotated) box to bmesh with material index."""
    sx, sy, sz = size
    scale_m = Matrix.Diagonal((sx, sy, sz, 1.0))
    xf = Matrix.Translation(Vector(center))
    if rot_matrix is not None:
        xf = xf @ rot_matrix.to_4x4()
    xf = xf @ scale_m
    ret = bmesh.ops.create_cube(bm, size=1.0, matrix=xf)
    verts = set(ret["verts"])
    for f in bm.faces:
        if all(v in verts for v in f.verts):
            f.material_index = mat_idx


def _add_prism_from_quad_ends(bm, p0, p1, half_w, half_t, mat_idx):
    """Add a beam/strut connecting 3D points p0 and p1 with cross-section (2*half_w x 2*half_t)."""
    a = Vector(p0)
    b = Vector(p1)
    d = b - a
    length = d.length
    if length < 1e-6:
        return
    z_axis = d.normalized()
    up = Vector((0.0, 0.0, 1.0))
    if abs(z_axis.dot(up)) > 0.95:
        up = Vector((0.0, 1.0, 0.0))
    x_axis = up.cross(z_axis).normalized()
    y_axis = z_axis.cross(x_axis).normalized()
    rot = Matrix((x_axis, y_axis, z_axis)).transposed()
    mid = (a + b) * 0.5
    _add_box(bm, mid, (2.0 * half_w, 2.0 * half_t, length), mat_idx, rot_matrix=rot)


def _add_cylinder(bm, p0, p1, radius, segments, mat_idx, cap_ends=True):
    """Add a cylinder spanning from p0 to p1."""
    a = Vector(p0)
    b = Vector(p1)
    d = b - a
    length = d.length
    if length < 1e-6:
        return
    z_axis = d.normalized()
    ref = Vector((0.0, 0.0, 1.0))
    if abs(z_axis.dot(ref)) > 0.95:
        ref = Vector((1.0, 0.0, 0.0))
    x_axis = ref.cross(z_axis).normalized()
    y_axis = z_axis.cross(x_axis).normalized()
    rot = Matrix((x_axis, y_axis, z_axis)).transposed().to_4x4()
    xf = Matrix.Translation((a + b) * 0.5) @ rot
    ret = bmesh.ops.create_cone(
        bm,
        cap_ends=cap_ends,
        cap_tris=False,
        segments=segments,
        radius1=radius,
        radius2=radius,
        depth=length,
        matrix=xf,
    )
    verts = set(ret["verts"])
    for f in bm.faces:
        if all(v in verts for v in f.verts):
            f.material_index = mat_idx


def _add_tapered_frustum(bm, center, bottom_size, top_size, height, mat_idx):
    """Add a low-profile beveled/ramped box (bottom at center.z, top at center.z + height)."""
    cx, cy, cz = center
    bx, by = bottom_size[0] * 0.5, bottom_size[1] * 0.5
    tx, ty = top_size[0] * 0.5, top_size[1] * 0.5
    z0, z1 = cz, cz + height
    v0 = bm.verts.new((cx - bx, cy - by, z0))
    v1 = bm.verts.new((cx + bx, cy - by, z0))
    v2 = bm.verts.new((cx + bx, cy + by, z0))
    v3 = bm.verts.new((cx - bx, cy + by, z0))
    v4 = bm.verts.new((cx - tx, cy - ty, z1))
    v5 = bm.verts.new((cx + tx, cy - ty, z1))
    v6 = bm.verts.new((cx + tx, cy + ty, z1))
    v7 = bm.verts.new((cx - tx, cy + ty, z1))
    faces = [
        (v0, v3, v2, v1),
        (v4, v5, v6, v7),
        (v0, v1, v5, v4),
        (v1, v2, v6, v5),
        (v2, v3, v7, v6),
        (v3, v0, v4, v7),
    ]
    for verts in faces:
        f = bm.faces.new(verts)
        f.material_index = mat_idx


def _read_landing_axis():
    """Read angled-deck origin and angle from `landing_centerline` if present."""
    cl = bpy.data.objects.get("landing_centerline")
    if cl is None:
        return DEFAULT_CL_ORIGIN.copy(), math.radians(DEFAULT_ANG_DEG)
    origin = cl.matrix_world @ Vector((0.0, 0.0, 0.0))
    fwd = (cl.matrix_world.to_3x3() @ Vector((0.0, 1.0, 0.0))).normalized()
    ang = math.atan2(-fwd.x, fwd.y)
    return Vector((origin.x, origin.y, DECK_Z)), ang


def _link_object(name, bm, materials, location, rot_z):
    old = bpy.data.objects.get(name)
    if old is not None:
        old_mesh = old.data
        bpy.data.objects.remove(old, do_unlink=True)
        if old_mesh is not None and old_mesh.users == 0:
            bpy.data.meshes.remove(old_mesh)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(name + "_mesh")
    bm.to_mesh(mesh)
    bm.free()
    mesh.update()

    obj = bpy.data.objects.new(name, mesh)
    obj.location = location
    obj.rotation_euler = Euler((0.0, 0.0, rot_z), "XYZ")
    col = bpy.data.collections.get("Ford_Hull") or bpy.context.scene.collection
    col.objects.link(obj)
    for mat in materials:
        obj.data.materials.append(mat)
    return obj


def build_iflols(ang_rad):
    """Build Mk 14 IFLOLS on a cantilevered port sponson facing aft along the glideslope."""
    # Materials (order = material_index)
    mat_hull_gray = _reuse_or_create("Ford_Hull_Gray", (138, 148, 158), roughness=0.62, metallic=0.15)
    mat_catwalk = _reuse_or_create("Ford_Catwalk_Dark", (92, 100, 108), roughness=0.72, metallic=0.25)
    mat_housing = _get_or_create_material("Ford_IFLOLS_Housing", (26, 29, 33), roughness=0.58, metallic=0.22)
    mat_amber_ball = _get_or_create_material(
        "IFLOLS_Ball_Amber", (255, 192, 24), roughness=0.18, metallic=0.0,
        emission_srgb=(255, 192, 24), emission_strength=6.0,
    )
    mat_amber_dim = _get_or_create_material(
        "IFLOLS_Cell_DarkAmber", (88, 62, 18), roughness=0.28, metallic=0.05,
        emission_srgb=(110, 74, 18), emission_strength=0.4,
    )
    mat_datum_green = _get_or_create_material(
        "IFLOLS_Datum_Green", (24, 242, 74), roughness=0.18, metallic=0.0,
        emission_srgb=(24, 242, 74), emission_strength=5.5,
    )
    mat_waveoff_red = _get_or_create_material(
        "IFLOLS_WaveOff_Red", (215, 28, 22), roughness=0.22, metallic=0.0,
        emission_srgb=(215, 28, 22), emission_strength=1.4,
    )
    mat_cut_green = _get_or_create_material(
        "IFLOLS_Cut_Green", (26, 128, 52), roughness=0.25, metallic=0.05,
        emission_srgb=(26, 145, 58), emission_strength=0.6,
    )
    materials = [
        mat_hull_gray,    # 0
        mat_catwalk,      # 1
        mat_housing,      # 2
        mat_amber_ball,   # 3
        mat_amber_dim,    # 4
        mat_datum_green,  # 5
        mat_waveoff_red,  # 6
        mat_cut_green,    # 7
    ]
    M_GRAY, M_DARK, M_BOX, M_BALL, M_CELL, M_GREEN, M_RED, M_CUT = range(8)

    bm = bmesh.new()

    # Local frame of `ford_iflols`:
    #   origin = IFLOLS_PEDESTAL_WORLD = (-37.90, -62.00, 19.80)
    #   +Y = forward along the 9.0 deg angled deck (away from approaching pilot)
    #   -Y = aft down the approach path (the lenses face -Y!)
    #   +X = inboard toward flight deck (flight deck edge is at local x ~ +2.7 m)
    #   -X = outboard over the water
    #   Z = 0.0 is flight deck top (world Z = 19.80 m)

    # 1. Cantilevered port sponson platform + coaming + diagonal hull brackets
    # Platform sits slightly below the 19.80 m flight deck lip (catwalk level)
    # and connects cleanly into the port edge (local x ~ +2.65) with zero
    # poke-through above the black flight deck non-skid.
    sponson_top_z = -0.22
    sponson_thick = 0.42
    _add_box(bm, (0.95, 0.0, sponson_top_z - sponson_thick * 0.5), (6.9, 6.8, sponson_thick), M_GRAY)
    # Dark non-skid catwalk deck plating on top of sponson (stops at deck edge)
    _add_box(bm, (0.10, 0.0, sponson_top_z + 0.03), (5.0, 6.5, 0.06), M_DARK)
    # Low perimeter safety coaming around outboard, forward, and aft edges
    # (forward/aft lips stop at local x=+2.35 so they never protrude onto the flight deck)
    _add_box(bm, (-2.44, 0.0, sponson_top_z + 0.12), (0.12, 6.8, 0.20), M_GRAY)
    _add_box(bm, (-0.05, 3.34, sponson_top_z + 0.12), (4.8, 0.12, 0.20), M_GRAY)
    _add_box(bm, (-0.05, -3.34, sponson_top_z + 0.12), (4.8, 0.12, 0.20), M_GRAY)

    # 3 heavy diagonal hull-gray support gussets bracing down into ford_sponsons
    for by in (-2.4, 0.0, 2.4):
        _add_prism_from_quad_ends(
            bm,
            (-2.10, by, sponson_top_z - sponson_thick + 0.08),
            (4.20, by, -2.90),
            half_w=0.18, half_t=0.22, mat_idx=M_GRAY,
        )
        # Tapered keel web cleanly tucked under the sponson slab
        _add_box(bm, (1.15, by, sponson_top_z - sponson_thick - 0.14), (5.8, 0.20, 0.28), M_GRAY)

    # Safety stanchions along outboard & forward edges (kept clear of aft lens sightline)
    rail_posts = [
        (-2.35, -2.9), (-2.35, -1.0), (-2.35, 1.0), (-2.35, 2.9),
        (-0.8, 3.25), (0.8, 3.25), (2.2, 3.25),
    ]
    for px, py in rail_posts:
        _add_cylinder(bm, (px, py, sponson_top_z + 0.05), (px, py, sponson_top_z + 1.05), 0.032, 6, M_GRAY)
    # Top and mid handrails on outboard and forward sides
    for hz in (sponson_top_z + 0.58, sponson_top_z + 1.03):
        _add_cylinder(bm, (-2.35, -2.9, hz), (-2.35, 2.9, hz), 0.026, 6, M_GRAY)
        _add_cylinder(bm, (-2.35, 2.9, hz), (-2.35, 3.25, hz), 0.026, 6, M_GRAY)
        _add_cylinder(bm, (-2.35, 3.25, hz), (2.2, 3.25, hz), 0.026, 6, M_GRAY)

    # 2. Gyro-stabilized pedestal & base mount (centered at local x=0, y=0)
    ped_base_z = sponson_top_z + 0.06
    _add_tapered_frustum(bm, (0.0, 0.15, ped_base_z), (1.70, 1.70), (1.35, 1.35), 0.34, M_GRAY)
    _add_cylinder(bm, (0.0, 0.15, ped_base_z + 0.32), (0.0, 0.15, ped_base_z + 1.08), 0.42, 12, M_DARK)
    # Gimbal yoke arms supporting the stabilized optical head
    _add_box(bm, (0.0, 0.15, ped_base_z + 1.08), (1.28, 0.56, 0.22), M_GRAY)
    _add_box(bm, (-0.58, 0.15, ped_base_z + 1.48), (0.16, 0.44, 0.80), M_GRAY)
    _add_box(bm, (0.58, 0.15, ped_base_z + 1.48), (0.16, 0.44, 0.80), M_GRAY)

    # 3. Stabilized optical head — pitched up 3.5 deg around local +X so the -Y
    # lens face aims slightly upward along the 3.5 deg approach glideslope!
    # Pivot center at (0.0, 0.0, 2.25) -> ~2.25 m above flight deck.
    head_pivot = Vector((0.0, 0.0, 2.25))
    pitch_rot = Matrix.Rotation(math.radians(-GLIDESLOPE_DEG), 3, "X")

    def head_box(local_pos, size, mat_idx):
        world_p = head_pivot + pitch_rot @ Vector(local_pos)
        _add_box(bm, world_p, size, mat_idx, rot_matrix=pitch_rot)

    def head_cyl(p0, p1, radius, segs, mat_idx):
        wp0 = head_pivot + pitch_rot @ Vector(p0)
        wp1 = head_pivot + pitch_rot @ Vector(p1)
        _add_cylinder(bm, wp0, wp1, radius, segs, mat_idx)

    # Main vertical Fresnel lens enclosure ("The Meatball" box)
    # Width 0.88 m, height 2.30 m (z in [-1.15, +1.15]), depth 0.72 m (y in [-0.22, +0.50])
    head_box((0.0, 0.18, 0.0), (0.88, 0.64, 2.30), M_BOX)
    # Haze-gray rear stabilization / fiber-optic electronics cabinet
    head_box((0.0, 0.72, -0.08), (0.98, 0.56, 1.55), M_GRAY)
    # Twin rear hydraulic stabilizer struts down to pedestal base
    for sx in (-0.34, 0.34):
        top_pt = head_pivot + pitch_rot @ Vector((sx, 0.85, -0.65))
        bot_pt = Vector((sx, 0.75, ped_base_z + 0.30))
        _add_cylinder(bm, bot_pt, top_pt, 0.055, 8, M_DARK)

    # Deep front sun-hood / light-baffle shroud around the vertical Fresnel lens bay
    hood_y = -0.34
    hood_depth = 0.42
    head_box((-0.42, hood_y, 0.0), (0.06, hood_depth, 2.34), M_BOX)  # left baffle
    head_box((0.42, hood_y, 0.0), (0.06, hood_depth, 2.34), M_BOX)   # right baffle
    head_box((0.0, hood_y, 1.14), (0.90, hood_depth, 0.06), M_BOX)   # top visor
    head_box((0.0, hood_y, -1.14), (0.90, hood_depth, 0.06), M_BOX)  # bottom lip

    # 12 vertical stacked Fresnel optical lens cells (top to bottom):
    #   Cells 0..4: upper amber cells (dimmed/tinted when pilot is on glidepath)
    #   Cells 5..6: CENTER GLOWING AMBER BALL ("The Meatball" aligned with datum!)
    #   Cells 7..9: lower amber cells (dimmed)
    #   Cells 10..11: bottom 2 cells = RED dangerously-low warning cells
    n_cells = 12
    bay_h = 2.12
    cell_pitch = bay_h / n_cells
    for i in range(n_cells):
        cz = (bay_h * 0.5) - (i + 0.5) * cell_pitch
        if i in (5, 6):
            # Center glowing meatball protrudes slightly as a bright lens band
            head_box((0.0, -0.17, cz), (0.72, 0.08, cell_pitch * 0.84), M_BALL)
        elif i >= 10:
            head_box((0.0, -0.16, cz), (0.70, 0.06, cell_pitch * 0.80), M_RED)
        else:
            head_box((0.0, -0.16, cz), (0.70, 0.06, cell_pitch * 0.80), M_CELL)
        # Thin black horizontal louver divider between cells
        if i < n_cells - 1:
            div_z = cz - cell_pitch * 0.5
            head_box((0.0, -0.22, div_z), (0.76, 0.16, 0.022), M_BOX)

    # 4. Horizontal Green Datum Light Wings (port & starboard, 5 green lamps each)
    # Each wing extends from |x| = 0.48 m out to |x| = 2.28 m (total span 4.56 m!)
    for side in (-1.0, 1.0):
        # Structural support beam behind datum bar
        head_box((side * 1.36, 0.10, 0.0), (1.84, 0.22, 0.26), M_GRAY)
        # Dark hooded datum light bezel
        head_box((side * 1.38, -0.10, 0.0), (1.80, 0.24, 0.34), M_BOX)
        # Top/bottom visor fins on datum bar
        head_box((side * 1.38, -0.28, 0.16), (1.82, 0.24, 0.035), M_BOX)
        head_box((side * 1.38, -0.28, -0.16), (1.82, 0.24, 0.035), M_BOX)
        # 5 distinct glowing emerald-green datum lenses per wing
        for k in range(5):
            lx = side * (0.68 + k * 0.35)
            head_cyl((lx, -0.14, 0.0), (lx, -0.23, 0.0), 0.105, 10, M_GREEN)

    # 5. Vertical Flanking Red Wave-Off Light Columns (4 lights per side: 2 above, 2 below datum)
    for side in (-1.0, 1.0):
        col_x = side * 0.64
        for wz in (0.48, 0.88, -0.48, -0.88):
            # Individual hooded canister
            head_box((col_x, -0.08, wz), (0.30, 0.34, 0.30), M_BOX)
            head_cyl((col_x, -0.16, wz), (col_x, -0.26, wz), 0.10, 10, M_RED)

    # 6. Top Green "Cut" Lights Bar (4 hooded green lights across the crown)
    head_box((0.0, -0.02, 1.34), (1.46, 0.32, 0.28), M_BOX)
    head_box((0.0, -0.22, 1.47), (1.48, 0.22, 0.035), M_BOX)
    for kx in (-0.51, -0.17, 0.17, 0.51):
        head_cyl((kx, -0.12, 1.34), (kx, -0.20, 1.34), 0.085, 8, M_CUT)

    # Small side warning strobe / LSO reference mast on outboard edge of sponson
    _add_cylinder(bm, (-2.20, -2.55, sponson_top_z + 0.05), (-2.20, -2.55, sponson_top_z + 1.65), 0.035, 6, M_GRAY)
    _add_box(bm, (-2.20, -2.55, sponson_top_z + 1.72), (0.14, 0.14, 0.16), M_RED)

    obj = _link_object("ford_iflols", bm, materials, IFLOLS_PEDESTAL_WORLD, ang_rad)
    return obj


def build_arresting_wires(cl_origin, ang_rad):
    """Build 3 Ford-class AAG arresting wires + deck sheave housings + leaf springs."""
    mat_housing = _reuse_or_create("Ford_Catwalk_Dark", (92, 100, 108), roughness=0.68, metallic=0.35)
    mat_recess = _reuse_or_create("Ford_Hawse_Dark", (24, 27, 31), roughness=0.75, metallic=0.30)
    mat_wire = _get_or_create_material("Ford_Wire_Steel", (112, 118, 126), roughness=0.42, metallic=0.78)
    materials = [mat_housing, mat_recess, mat_wire]
    M_HOUSING, M_RECESS, M_WIRE = range(3)

    fwd = Vector((-math.sin(ang_rad), math.cos(ang_rad), 0.0))
    # Distance along landing centerline from cl_origin to stern ramp (Y = STERN_Y)
    s_stern = (STERN_Y - cl_origin.y) / fwd.y
    # Place object origin at Wire #2 (middle / target wire) on the flight deck
    wire2_s = s_stern + WIRE_STATIONS_FROM_RAMP_M[1]
    obj_origin = Vector((
        cl_origin.x + fwd.x * wire2_s,
        cl_origin.y + fwd.y * wire2_s,
        DECK_Z,
    ))

    bm = bmesh.new()
    wire_z_local = WIRE_HEIGHT_Z - DECK_Z  # +0.405 m above DECK_Z -> clears Z=20.126 markings

    for d_ramp in WIRE_STATIONS_FROM_RAMP_M:
        ly = d_ramp - WIRE_STATIONS_FROM_RAMP_M[1]  # -12.2, 0.0, +12.2 in local Y

        # 1. Port and Starboard armored AAG deck sheave fairlead housings
        for side in (-1.0, 1.0):
            hx = side * (WIRE_HALF_SPAN_M + 0.55)
            # Sloped armored cover grounded solidly at local z = 0.0 (DECK_Z = 19.80)
            _add_tapered_frustum(
                bm,
                center=(hx, ly, 0.0),
                bottom_size=(1.55, 1.05),
                top_size=(1.10, 0.72),
                height=0.44,
                mat_idx=M_HOUSING,
            )
            # Dark recessed cable-exit mouth facing inboard toward the landing lane
            mouth_x = side * (WIRE_HALF_SPAN_M - 0.08)
            _add_box(bm, (mouth_x, ly, 0.24), (0.28, 0.34, 0.26), M_RECESS)

        # 2. Cross-deck pendant wire (slightly tapered down at ends into sheave mouths)
        end_x = WIRE_HALF_SPAN_M - 0.05
        taper_x = WIRE_HALF_SPAN_M - 1.35
        end_z = 0.28
        # Main level span across the landing area
        _add_cylinder(
            bm,
            (-taper_x, ly, wire_z_local),
            (taper_x, ly, wire_z_local),
            WIRE_RADIUS_M, 8, M_WIRE,
        )
        # Port & starboard end ramps into the deck sheave mouths
        _add_cylinder(
            bm,
            (-end_x, ly, end_z),
            (-taper_x, ly, wire_z_local),
            WIRE_RADIUS_M, 8, M_WIRE,
        )
        _add_cylinder(
            bm,
            (taper_x, ly, wire_z_local),
            (end_x, ly, end_z),
            WIRE_RADIUS_M, 8, M_WIRE,
        )

        # 3. Retractable leaf-spring bow supports under the wire (grounded on DECK_Z)
        for sx in WIRE_SUPPORT_XS:
            # Grounded base pad + arched leaf-spring cradle up to underside of wire
            _add_box(bm, (sx, ly, 0.04), (0.26, 0.56, 0.08), M_RECESS)
            _add_tapered_frustum(
                bm,
                center=(sx, ly, 0.06),
                bottom_size=(0.16, 0.44),
                top_size=(0.12, 0.14),
                height=wire_z_local - WIRE_RADIUS_M - 0.05,
                mat_idx=M_HOUSING,
            )

    obj = _link_object("ford_arresting_wires", bm, materials, obj_origin, ang_rad)
    return obj


def main():
    cl_origin, ang_rad = _read_landing_axis()
    iflols = build_iflols(ang_rad)
    wires = build_arresting_wires(cl_origin, ang_rad)

    print(
        f"Built {iflols.name}: loc={tuple(round(c, 2) for c in iflols.location)}, "
        f"rot_z={math.degrees(ang_rad):.2f} deg, "
        f"verts={len(iflols.data.vertices)}, polys={len(iflols.data.polygons)}"
    )
    print(
        f"Built {wires.name}: loc={tuple(round(c, 2) for c in wires.location)}, "
        f"rot_z={math.degrees(ang_rad):.2f} deg, "
        f"verts={len(wires.data.vertices)}, polys={len(wires.data.polygons)}"
    )

    if bpy.data.filepath:
        bpy.ops.wm.save_mainfile()
        print(f"Saved {bpy.data.filepath}")


if __name__ == "__main__":
    main()
