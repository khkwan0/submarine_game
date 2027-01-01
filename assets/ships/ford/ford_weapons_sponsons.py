#!/usr/bin/env python3
"""Build Ford-class (CVN-78 / CVN-80) self-defense weapons sponsons into ford_v4.blend.

Adds the 4 corner stealth-faceted weapons sponsons and CVN-78's full self-defense
battery (2x Mk 29 8-cell ESSM, 2x Mk 49 21-cell RAM, 3x Mk 15 Phalanx CIWS)
idempotently inside the `Ford_Hull` collection:
  - `ford_sponson_bow_port` : Port bow sponson with Mk 49 RAM + Mk 15 Phalanx CIWS
  - `ford_sponson_bow_stbd` : Starboard bow sponson with Mk 29 ESSM launcher
  - `ford_sponson_aft_port` : Port quarter stern sponson with Mk 29 ESSM + Phalanx CIWS
  - `ford_sponson_aft_stbd` : Starboard quarter stern sponson with Mk 49 RAM + Phalanx CIWS

Blender frame: Z-up, +Y bow, +X starboard, units in meters (1:1).

Run with:
    blender --background --factory-startup ford_v4.blend --python assets/ships/ford/ford_weapons_sponsons.py
"""
import math

import bmesh
import bpy
from mathutils import Euler, Matrix, Vector


def _srgb_to_linear(u8):
    s = u8 / 255.0
    if s <= 0.04045:
        return s / 12.92
    return ((s + 0.055) / 1.055) ** 2.4


def _get_or_create_material(name, srgb, roughness=0.55, metallic=0.15):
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
    mat.diffuse_color = linear
    return mat


def _reuse_or_create(name, srgb, roughness=0.60, metallic=0.15):
    mat = bpy.data.materials.get(name)
    if mat is not None:
        return mat
    return _get_or_create_material(name, srgb, roughness, metallic)


def _materials():
    m_hull = _reuse_or_create("Ford_Hull_Gray", (138, 148, 158), roughness=0.62, metallic=0.15)
    m_deck = _reuse_or_create("Ford_Catwalk_Dark", (92, 100, 108), roughness=0.72, metallic=0.25)
    m_dark = _get_or_create_material("Ford_Weapon_Dark", (38, 42, 47), roughness=0.55, metallic=0.45)
    m_radome = _reuse_or_create("Ford_Radome_White", (234, 236, 239), roughness=0.35, metallic=0.05)
    m_gun = _get_or_create_material("Ford_Gun_Steel", (62, 68, 74), roughness=0.42, metallic=0.70)
    return [m_hull, m_deck, m_dark, m_radome, m_gun]


M_HULL, M_DECK, M_DARK, M_WHITE, M_GUN = range(5)


def _add_box(bm, center, size, mat_idx, rot_matrix=None):
    sx, sy, sz = size
    xf = Matrix.Translation(Vector(center))
    if rot_matrix is not None:
        xf = xf @ rot_matrix.to_4x4()
    xf = xf @ Matrix.Diagonal((sx, sy, sz, 1.0))
    ret = bmesh.ops.create_cube(bm, size=1.0, matrix=xf)
    verts = set(ret["verts"])
    for f in bm.faces:
        if all(v in verts for v in f.verts):
            f.material_index = mat_idx


def _add_cylinder(bm, p0, p1, radius, segments, mat_idx, radius2=None, cap_ends=True):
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
        radius2=radius if radius2 is None else radius2,
        depth=length,
        matrix=xf,
    )
    verts = set(ret["verts"])
    for f in bm.faces:
        if all(v in verts for v in f.verts):
            f.material_index = mat_idx


def _add_hemisphere(bm, center, radius, u_segs, v_rings, mat_idx):
    """Add an upper hemisphere (+Z dome) centered at `center`."""
    cx, cy, cz = center
    rings = []
    for r in range(v_rings):
        phi = (math.pi * 0.5) * (r / v_rings)
        z = cz + radius * math.sin(phi)
        rad = radius * math.cos(phi)
        ring = []
        for s in range(u_segs):
            th = (2.0 * math.pi * s) / u_segs
            ring.append(bm.verts.new((cx + rad * math.cos(th), cy + rad * math.sin(th), z)))
        rings.append(ring)
    apex = bm.verts.new((cx, cy, cz + radius))

    for r in range(v_rings - 1):
        for s in range(u_segs):
            sn = (s + 1) % u_segs
            f = bm.faces.new((rings[r][s], rings[r][sn], rings[r + 1][sn], rings[r + 1][s]))
            f.material_index = mat_idx
    top_ring = rings[-1]
    for s in range(u_segs):
        sn = (s + 1) % u_segs
        f = bm.faces.new((top_ring[s], top_ring[sn], apex))
        f.material_index = mat_idx


def _add_stealth_sponson(bm, top_poly_xy, bot_poly_xy, z_top, z_bot, mat_hull, mat_deck):
    """Create a closed stealth-faceted sponson hull between top and bottom 2D polygons.

    `top_poly_xy` and `bot_poly_xy` must have the same length in CCW order when
    viewed from +Z. Adds a slightly raised dark non-skid deck cap and outer
    coaming lip along the outboard edges.
    """
    n = len(top_poly_xy)
    top_v = [bm.verts.new((x, y, z_top)) for x, y in top_poly_xy]
    bot_v = [bm.verts.new((x, y, z_bot)) for x, y in bot_poly_xy]

    f_top = bm.faces.new(top_v)
    f_top.material_index = mat_deck
    f_bot = bm.faces.new(list(reversed(bot_v)))
    f_bot.material_index = mat_hull

    for i in range(n):
        j = (i + 1) % n
        f = bm.faces.new((bot_v[i], bot_v[j], top_v[j], top_v[i]))
        f.material_index = mat_hull

    # Add perimeter safety coaming & handrails along exposed outboard edges
    # (Skip index 0->1 which is always the inboard hull-embedded edge.)
    for i in range(1, n):
        j = (i + 1) % n
        p0 = Vector((top_poly_xy[i][0], top_poly_xy[i][1], z_top))
        p1 = Vector((top_poly_xy[j][0], top_poly_xy[j][1], z_top))
        seg = p1 - p0
        seg_len = seg.length
        if seg_len < 0.4:
            continue
        dir_v = seg.normalized()
        # Inward normal (to the left of CCW edge p0->p1)
        inward = Vector((-dir_v.y, dir_v.x, 0.0))
        # Low steel coaming lip along edge
        mid = (p0 + p1) * 0.5 + inward * 0.09 + Vector((0.0, 0.0, 0.14))
        rot = Matrix((inward, dir_v, Vector((0.0, 0.0, 1.0)))).transposed()
        _add_box(bm, mid, (0.18, seg_len, 0.28), mat_hull, rot_matrix=rot)

        # Safety handrail posts and two horizontal rails
        n_spans = max(1, int(round(seg_len / 2.2)))
        inset0 = p0 + inward * 0.14
        inset1 = p1 + inward * 0.14
        for k in range(n_spans + 1):
            pk = inset0.lerp(inset1, k / n_spans)
            _add_cylinder(bm, pk + Vector((0, 0, 0.24)), pk + Vector((0, 0, 1.08)), 0.028, 6, mat_hull)
        for rz in (0.66, 1.06):
            _add_cylinder(bm, inset0 + Vector((0, 0, rz)), inset1 + Vector((0, 0, rz)), 0.024, 6, mat_hull)


def add_phalanx_ciws(bm, base_pos, yaw_deg):
    """Add a Mk 15 Phalanx CIWS Block 1B ("R2-D2") at `base_pos` facing `yaw_deg` (0 = +Y)."""
    origin = Vector(base_pos)
    yaw_rot = Matrix.Rotation(math.radians(yaw_deg), 3, "Z")

    def xf_pt(p):
        return origin + yaw_rot @ Vector(p)

    def box(p, sz, mat, extra_rot=None):
        r = yaw_rot if extra_rot is None else (yaw_rot @ extra_rot)
        _add_box(bm, xf_pt(p), sz, mat, rot_matrix=r)

    def cyl(p0, p1, rad, segs, mat, r2=None):
        _add_cylinder(bm, xf_pt(p0), xf_pt(p1), rad, segs, mat, radius2=r2)

    # 1. Deck barbette flange + lower electronics/ammo base pedestal
    cyl((0, 0, 0.0), (0, 0, 0.55), 0.78, 12, M_HULL, r2=0.70)
    box((0, -0.05, 0.92), (1.16, 1.24, 0.74), M_HULL)
    # Side cooling louver boxes
    box((-0.62, -0.10, 0.92), (0.14, 0.78, 0.52), M_DARK)
    box((0.62, -0.10, 0.92), (0.14, 0.78, 0.52), M_DARK)

    # 2. Iconic tall white "R2-D2" Ku-band search/track radome
    dome_base_z = 1.28
    dome_h = 1.48
    dome_r = 0.45
    cyl((0, -0.12, dome_base_z), (0, -0.12, dome_base_z + dome_h), dome_r, 14, M_WHITE)
    _add_hemisphere(bm, xf_pt((0, -0.12, dome_base_z + dome_h)), dome_r, 14, 5, M_WHITE)
    # Dark collar ring at radome base
    cyl((0, -0.12, dome_base_z - 0.02), (0, -0.12, dome_base_z + 0.10), dome_r + 0.03, 14, M_DARK)

    # 3. Block 1B FLIR electro-optical sensor turret on port side of radome
    box((-0.60, 0.12, 1.56), (0.28, 0.46, 0.34), M_DARK)
    cyl((-0.60, 0.34, 1.56), (-0.60, 0.44, 1.56), 0.09, 8, M_GUN)

    # 4. 20 mm M61A1 Vulcan 6-barrel gatling gun assembly + underslung ammo drum
    pitch = Matrix.Rotation(math.radians(11.0), 3, "X")
    gun_pivot = Vector((0.0, 0.28, 1.38))

    def gun_pt(p):
        return xf_pt(gun_pivot + pitch @ Vector(p))

    def gun_box(p, sz, mat):
        _add_box(bm, gun_pt(p), sz, mat, rot_matrix=yaw_rot @ pitch)

    def gun_cyl(p0, p1, rad, segs, mat, r2=None):
        _add_cylinder(bm, gun_pt(p0), gun_pt(p1), rad, segs, mat, radius2=r2)

    # Armored gun breech housing
    gun_box((0.0, 0.20, 0.05), (0.50, 0.72, 0.44), M_HULL)
    # Underslung cylindrical ammunition drum
    gun_cyl((0.0, -0.10, -0.34), (0.0, 0.92, -0.34), 0.30, 12, M_HULL)
    # Barrel cluster (central core + 6-barrel outer ring look + muzzle clamps)
    gun_cyl((0.0, 0.55, 0.06), (0.0, 2.08, 0.06), 0.095, 10, M_GUN)
    gun_cyl((0.0, 0.55, 0.06), (0.0, 1.25, 0.06), 0.145, 10, M_DARK)
    for clamp_y in (1.52, 1.98):
        gun_cyl((0.0, clamp_y - 0.04, 0.06), (0.0, clamp_y + 0.04, 0.06), 0.125, 10, M_DARK)


def add_essm_launcher(bm, base_pos, yaw_deg, elev_deg=24.0):
    """Add a Mk 29 Octuple ESSM 8-cell box launcher at `base_pos` facing `yaw_deg`."""
    origin = Vector(base_pos)
    yaw_rot = Matrix.Rotation(math.radians(yaw_deg), 3, "Z")
    elev_rot = Matrix.Rotation(math.radians(elev_deg), 3, "X")
    box_rot = yaw_rot @ elev_rot

    def xf_pt(p):
        return origin + yaw_rot @ Vector(p)

    # 1. Heavy deck barbette & training pedestal
    _add_cylinder(bm, xf_pt((0, 0, 0.0)), xf_pt((0, 0, 0.65)), 1.05, 12, M_HULL, radius2=0.92)
    _add_box(bm, xf_pt((0, 0, 0.88)), (1.75, 1.45, 0.46), M_HULL, rot_matrix=yaw_rot)
    # Twin armored elevation trunnion cheeks
    for sx in (-1.28, 1.28):
        _add_box(bm, xf_pt((sx, 0, 1.28)), (0.28, 0.92, 0.95), M_HULL, rot_matrix=yaw_rot)

    # 2. 8-cell armored launcher box (4 wide x 2 high = 2.40 m W x 1.46 m H x 4.05 m L)
    pivot = Vector((0.0, 0.0, 1.65))

    def lpt(p):
        return xf_pt(pivot + elev_rot @ Vector(p))

    _add_box(bm, lpt((0.0, 0.15, 0.0)), (2.40, 4.05, 1.46), M_HULL, rot_matrix=box_rot)
    # Rear blast-exhaust overhang shroud
    _add_box(bm, lpt((0.0, -1.94, 0.0)), (2.28, 0.22, 1.36), M_DARK, rot_matrix=box_rot)
    # Top lifting/maintenance rail & alignment box
    _add_box(bm, lpt((0.0, 0.10, 0.80)), (0.72, 2.20, 0.16), M_DECK, rot_matrix=box_rot)

    # 3. Front 4x2 grid of 8 frangible missile cell doors
    for col in range(4):
        cx = -0.84 + col * 0.56
        for row in range(2):
            cz = -0.34 + row * 0.68
            # Dark recessed launch cell frame
            _add_box(bm, lpt((cx, 2.18, cz)), (0.46, 0.08, 0.56), M_DARK, rot_matrix=box_rot)
            # Slightly proud cell door panel
            _add_box(bm, lpt((cx, 2.22, cz)), (0.38, 0.04, 0.48), M_DECK, rot_matrix=box_rot)


def add_ram_launcher(bm, base_pos, yaw_deg, elev_deg=26.0):
    """Add a Mk 49 21-cell Rolling Airframe Missile (RAM) launcher at `base_pos`."""
    origin = Vector(base_pos)
    yaw_rot = Matrix.Rotation(math.radians(yaw_deg), 3, "Z")
    elev_rot = Matrix.Rotation(math.radians(elev_deg), 3, "X")
    pod_rot = yaw_rot @ elev_rot

    def xf_pt(p):
        return origin + yaw_rot @ Vector(p)

    # 1. Pedestal & yoke
    _add_cylinder(bm, xf_pt((0, 0, 0.0)), xf_pt((0, 0, 0.72)), 0.82, 12, M_HULL, radius2=0.72)
    _add_box(bm, xf_pt((0, 0, 0.96)), (1.42, 1.05, 0.42), M_HULL, rot_matrix=yaw_rot)
    for sx in (-1.12, 1.12):
        _add_box(bm, xf_pt((sx, 0, 1.28)), (0.22, 0.74, 0.78), M_HULL, rot_matrix=yaw_rot)

    # 2. 21-cell rectangular launcher pod (2.06 m W x 1.08 m H x 3.05 m L)
    pivot = Vector((0.0, 0.0, 1.56))

    def lpt(p):
        return xf_pt(pivot + elev_rot @ Vector(p))

    _add_box(bm, lpt((0.0, 0.08, 0.0)), (2.06, 3.05, 1.08), M_HULL, rot_matrix=pod_rot)
    # Distinctive top structural spine & electronics housing
    _add_box(bm, lpt((0.0, -0.05, 0.64)), (0.58, 2.35, 0.24), M_HULL, rot_matrix=pod_rot)
    # Rear exhaust face
    _add_box(bm, lpt((0.0, -1.46, 0.0)), (1.92, 0.14, 0.94), M_DARK, rot_matrix=pod_rot)
    # Front dark launch faceplate
    _add_box(bm, lpt((0.0, 1.61, 0.0)), (1.92, 0.08, 0.94), M_DARK, rot_matrix=pod_rot)

    # 3. 3x7 matrix of 21 circular RAM tube muzzles on the front face
    for col in range(7):
        cx = -0.78 + col * 0.26
        for row in range(3):
            cz = -0.28 + row * 0.28
            p0 = lpt((cx, 1.60, cz))
            p1 = lpt((cx, 1.69, cz))
            _add_cylinder(bm, p0, p1, 0.095, 8, M_GUN)


def _link_object(name, bm, materials, location):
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
    obj.location = Vector(location)
    obj.rotation_euler = Euler((0.0, 0.0, 0.0), "XYZ")
    col = bpy.data.collections.get("Ford_Hull") or bpy.context.scene.collection
    col.objects.link(obj)
    for mat in materials:
        obj.data.materials.append(mat)
    return obj


def build_bow_port_sponson(materials):
    """Port Bow Weapons Sponson: Mk 49 RAM + Mk 15 Phalanx CIWS (foreground in CVN-78 diagram)."""
    origin = Vector((-23.2, 109.0, 15.60))
    bm = bmesh.new()

    # Local coordinates relative to `origin`:
    # Hull at Y=100..118 has port edge X=-20.7..-18.4 (local x=+2.5..+4.8).
    # Inboard edge (index 0->1) tucked deep into ford_lower_hull (local x=+7.5).
    top_xy = [
        (7.2, 9.2),    # 0: fwd-inboard (inside hull)
        (7.2, -9.2),   # 1: aft-inboard (inside hull)
        (-1.4, -9.2),  # 2: aft chamfer start
        (-3.5, -5.8),  # 3: aft-outboard corner
        (-3.0, 6.2),   # 4: fwd-outboard corner (follows bow taper)
        (0.2, 9.2),    # 5: fwd chamfer end
    ]
    bot_xy = [
        (7.2, 7.6),
        (7.2, -7.6),
        (4.5, -7.6),
        (2.4, -4.6),
        (3.4, 4.8),
        (5.2, 7.6),
    ]
    _add_stealth_sponson(bm, top_xy, bot_xy, z_top=0.0, z_bot=-4.8, mat_hull=M_HULL, mat_deck=M_DECK)

    # Raised aft-outboard barbette pad for Phalanx CIWS clear firing arc
    _add_box(bm, (-1.1, -3.6, 0.22), (2.4, 2.6, 0.44), M_HULL)
    add_phalanx_ciws(bm, (-1.1, -3.6, 0.44), yaw_deg=68.0)

    # Forward-port Mk 49 21-cell RAM launcher
    add_ram_launcher(bm, (-0.3, 3.4, 0.0), yaw_deg=40.0, elev_deg=26.0)

    return _link_object("ford_sponson_bow_port", bm, materials, origin)


def build_bow_stbd_sponson(materials):
    """Starboard Bow Weapons Sponson: Mk 29 8-cell ESSM launcher."""
    origin = Vector((23.6, 105.0, 15.60))
    bm = bmesh.new()

    # Hull at Y=96..114 has stbd edge X=+21.3..+18.7 (local x=-2.3..-4.9).
    # Inboard edge (0->1) tucked deep inside hull (local x=-7.5).
    top_xy = [
        (-7.5, -8.2),  # 0: aft-inboard (inside hull)
        (-7.5, 8.2),   # 1: fwd-inboard (inside hull)
        (-0.8, 8.2),   # 2: fwd chamfer start
        (3.6, 4.6),    # 3: fwd-outboard corner
        (4.1, -5.0),   # 4: aft-outboard corner
        (0.6, -8.2),   # 5: aft chamfer end
    ]
    bot_xy = [
        (-7.5, -6.6),
        (-7.5, 6.6),
        (-4.8, 6.6),
        (-2.6, 3.6),
        (-2.0, -4.0),
        (-4.2, -6.6),
    ]
    _add_stealth_sponson(bm, top_xy, bot_xy, z_top=0.0, z_bot=-4.8, mat_hull=M_HULL, mat_deck=M_DECK)

    # Starboard bow Mk 29 ESSM 8-cell launcher
    add_essm_launcher(bm, (0.7, 0.2, 0.0), yaw_deg=-42.0, elev_deg=24.0)

    return _link_object("ford_sponson_bow_stbd", bm, materials, origin)


def build_aft_port_sponson(materials):
    """Port Quarter Stern Weapons Sponson: Mk 29 ESSM + Mk 15 Phalanx CIWS (aft of elevator #3)."""
    origin = Vector((-28.5, -142.0, 15.80))
    bm = bmesh.new()

    # At Y=-153..-131: ford_sponsons port edge is X=-24.0..-26.8 (local x=+4.5..+1.7).
    # Tucked cleanly inside ford_sponsons & ford_lower_hull at local x=+9.0.
    top_xy = [
        (9.0, 10.5),   # 0: fwd-inboard
        (9.0, -10.5),  # 1: aft-inboard
        (1.2, -10.5),  # 2: aft chamfer
        (-3.6, -7.2),  # 3: aft-outboard
        (-4.4, 6.8),   # 4: fwd-outboard
        (0.2, 10.5),   # 5: fwd chamfer
    ]
    bot_xy = [
        (9.0, 8.6),
        (9.0, -8.6),
        (5.5, -8.6),
        (2.5, -5.6),
        (2.2, 5.2),
        (5.2, 8.6),
    ]
    _add_stealth_sponson(bm, top_xy, bot_xy, z_top=0.0, z_bot=-4.6, mat_hull=M_HULL, mat_deck=M_DECK)

    # Mk 29 ESSM launcher (forward bay, firing port-aft)
    add_essm_launcher(bm, (-0.8, 3.0, 0.0), yaw_deg=128.0, elev_deg=24.0)

    # Mk 15 Phalanx CIWS (aft-outboard raised barbette, firing aft-port)
    _add_box(bm, (-1.2, -5.2, 0.22), (2.4, 2.5, 0.44), M_HULL)
    add_phalanx_ciws(bm, (-1.2, -5.2, 0.44), yaw_deg=148.0)

    return _link_object("ford_sponson_aft_port", bm, materials, origin)


def build_aft_stbd_sponson(materials):
    """Starboard Quarter Stern Weapons Sponson: Mk 49 RAM + Mk 15 Phalanx CIWS (aft of island)."""
    origin = Vector((34.8, -143.0, 16.00))
    bm = bmesh.new()

    # At Y=-154..-132: ford_sponsons stbd edge is X=+29.6..+34.0 (local x=-5.2..-0.8).
    # Tucked cleanly inside ford_sponsons at local x=-9.5.
    top_xy = [
        (-9.5, -10.5),  # 0: aft-inboard
        (-9.5, 10.5),   # 1: fwd-inboard
        (-0.5, 10.5),   # 2: fwd chamfer
        (4.6, 6.8),     # 3: fwd-outboard
        (3.8, -7.0),    # 4: aft-outboard
        (-1.2, -10.5),  # 5: aft chamfer
    ]
    bot_xy = [
        (-9.5, -8.5),
        (-9.5, 8.5),
        (-5.2, 8.5),
        (-2.2, 5.2),
        (-3.2, -5.6),
        (-6.0, -8.5),
    ]
    _add_stealth_sponson(bm, top_xy, bot_xy, z_top=0.0, z_bot=-4.6, mat_hull=M_HULL, mat_deck=M_DECK)

    # Mk 49 21-cell RAM launcher (forward bay, firing stbd-aft)
    add_ram_launcher(bm, (1.2, 3.4, 0.0), yaw_deg=-124.0, elev_deg=26.0)

    # Mk 15 Phalanx CIWS (aft-outboard raised barbette, firing aft-stbd)
    _add_box(bm, (1.0, -4.8, 0.22), (2.4, 2.5, 0.44), M_HULL)
    add_phalanx_ciws(bm, (1.0, -4.8, 0.44), yaw_deg=-148.0)

    return _link_object("ford_sponson_aft_stbd", bm, materials, origin)


def main():
    materials = _materials()
    objs = [
        build_bow_port_sponson(materials),
        build_bow_stbd_sponson(materials),
        build_aft_port_sponson(materials),
        build_aft_stbd_sponson(materials),
    ]
    for obj in objs:
        print(
            f"Built {obj.name:24s}: loc={tuple(round(c, 2) for c in obj.location)}, "
            f"verts={len(obj.data.vertices):4d}, polys={len(obj.data.polygons):4d}"
        )
    if bpy.data.filepath:
        bpy.ops.wm.save_mainfile()
        print(f"Saved {bpy.data.filepath}")


if __name__ == "__main__":
    main()
