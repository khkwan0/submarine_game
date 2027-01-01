"""Bow stockless anchors, hawse mouths, and hull openings for CVN-78.

Blender frame: +Y bow, +X starboard, Z up. Geometry is rebuilt as
`ford_bow_anchors` and conformed to `ford_lower_hull`. Run via
tools/add_ford_anchors.py or from apply_ford_markings.py before export.

Each bow cheek gets a housed 15-ton Navy stockless anchor: rectangular
shank, crown with hinge pins, two ridged flukes, shackle and chain, seated
under a hawse mouth with a bolster. The cheek plating is subdivided locally
so the hawse cut has a readable rim. A hidden uncut hull copy keeps the
cuts idempotent.
"""
import math

import bmesh
import bpy
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

# Crown aim points (meters). The shank runs up from here into the hawse.
ANCHOR_STATIONS = (
    (+1, 142.2, 7.6),  # starboard
    (-1, 142.2, 7.6),  # port
)

# Shank leans aft and up, matching the housed bow anchors.
ANCHOR_TILT_DEG = 38.0

# Hooded openings above the hawse: aft, up, radius in hull-surface meters.
UPPER_OPENINGS = (
    (1.6, 5.6, 0.46),
    (3.3, 5.9, 0.44),
    (5.0, 6.15, 0.42),
    (6.6, 6.35, 0.40),
    (8.1, 6.5, 0.38),
)

MAT_GRAY = 0
MAT_GOLD = 1
MAT_DARK = 2
MAT_CHAIN = 3

BASIS_NAME = "ford_lower_hull_basis"

# Local anchor meters. Crown sits near V = -0.4, shank head near V = 4.3.
SHANK_HEAD_V = 4.35
HAWSE_PIPE_RADIUS = 0.40
HAWSE_AHEAD = 1.05
SEAT_RADIUS = 1.72
SEAT_BITE = 0.34


def _srgb_to_linear(u8):
    s = u8 / 255.0
    if s <= 0.04045:
        return s / 12.92
    return ((s + 0.055) / 1.055) ** 2.4


def _get_or_create_material(name, srgb, roughness, metallic):
    linear = tuple(_srgb_to_linear(c) for c in srgb) + (1.0,)
    mat = bpy.data.materials.get(name)
    if mat is None:
        mat = bpy.data.materials.new(name=name)
        mat.use_nodes = True
    tree = mat.node_tree
    bsdf = tree.nodes.get("Principled BSDF")
    output = tree.nodes.get("Material Output")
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


def _hull_bvh(hull_obj):
    bm = bmesh.new()
    bm.from_mesh(hull_obj.data)
    bm.transform(hull_obj.matrix_world)
    tree = BVHTree.FromBMesh(bm)
    bm.free()
    return tree


def _ray_hull(tree, side_sign, y, z):
    origin = Vector((side_sign * 60.0, y, z))
    direction = Vector((-side_sign, 0.0, 0.0))
    hit = tree.ray_cast(origin, direction)
    if hit[0] is None:
        raise RuntimeError(f"no hull hit side={side_sign} y={y:.2f} z={z:.2f}")
    loc, normal, _idx, _dist = hit
    if normal.x * side_sign < 0.0:
        normal = -normal
    return loc, normal.normalized()


def _project_to_hull(tree, point, side_sign):
    origin = Vector((side_sign * 60.0, point.y, point.z))
    direction = Vector((-side_sign, 0.0, 0.0))
    hit = tree.ray_cast(origin, direction)
    if hit[0] is None:
        return point, Vector((float(side_sign), 0.0, 0.0))
    loc, normal, _idx, _dist = hit
    if normal.x * side_sign < 0.0:
        normal = -normal
    return loc, normal.normalized()


def _hull_frame(normal, side_sign):
    """U toward the bow along the hull, V up the hull, W outboard."""
    outward = normal.normalized()
    if outward.x * side_sign < 0.0:
        outward = -outward
    up = Vector((0.0, 0.0, 1.0))
    up = up - outward * up.dot(outward)
    if up.length < 1e-4:
        up = Vector((0.0, 1.0, 0.0))
    up.normalize()
    bow = Vector((0.0, 1.0, 0.0))
    bow = bow - outward * bow.dot(outward)
    bow = bow - up * bow.dot(up)
    if bow.length < 1e-4:
        bow = up.cross(outward)
    bow.normalize()
    if bow.cross(up).dot(outward) < 0.0:
        bow = -bow
    return bow, up, outward


def _frame_matrix(origin, u_axis, v_axis, w_axis):
    return Matrix((
        (u_axis.x, v_axis.x, w_axis.x, origin.x),
        (u_axis.y, v_axis.y, w_axis.y, origin.y),
        (u_axis.z, v_axis.z, w_axis.z, origin.z),
        (0.0, 0.0, 0.0, 1.0),
    ))


def _face(bm, verts, mat, smooth=False):
    try:
        face = bm.faces.new(verts)
    except ValueError:
        return None
    face.material_index = mat
    face.smooth = smooth
    return face


def _transform_new_verts(bm, matrix, start_index):
    bm.verts.ensure_lookup_table()
    for vert in bm.verts[start_index:]:
        vert.co = matrix @ vert.co


def _chamfer_section(half_w, half_t, chamfer):
    c = min(chamfer, half_w * 0.45, half_t * 0.45)
    return (
        (-half_w + c, -half_t),
        (half_w - c, -half_t),
        (half_w, -half_t + c),
        (half_w, half_t - c),
        (half_w - c, half_t),
        (-half_w + c, half_t),
        (-half_w, half_t - c),
        (-half_w, -half_t + c),
    )


def _loft_rings(bm, rings, mat, smooth=True, cap=True):
    for i in range(len(rings) - 1):
        a, b = rings[i], rings[i + 1]
        n = len(a)
        for k in range(n):
            k2 = (k + 1) % n
            _face(bm, (a[k], a[k2], b[k2], b[k]), mat, smooth)
    if cap:
        _face(bm, list(reversed(rings[0])), mat, False)
        _face(bm, rings[-1], mat, False)


def _add_cylinder(bm, center, axis, radius, depth, mat, segs=14):
    axis = axis.normalized()
    helper = Vector((0.0, 0.0, 1.0)) if abs(axis.z) < 0.9 else Vector((1.0, 0.0, 0.0))
    side = axis.cross(helper).normalized()
    up = side.cross(axis).normalized()
    rings = []
    for end in (-0.5, 0.5):
        ring = []
        origin = center + axis * (depth * end)
        for i in range(segs):
            ang = (i / segs) * math.tau
            ring.append(bm.verts.new(origin + side * (math.cos(ang) * radius) + up * (math.sin(ang) * radius)))
        rings.append(ring)
    _loft_rings(bm, rings, mat, smooth=True, cap=True)


def _add_shank(bm):
    """Rectangular shank with a raised center ridge, crown at low V."""
    stations = (
        (-0.15, 0.23, 0.17),
        (0.55, 0.22, 0.165),
        (2.20, 0.20, 0.155),
        (3.70, 0.185, 0.145),
        (SHANK_HEAD_V, 0.22, 0.16),
    )
    rings = []
    for v, half_w, half_t in stations:
        ring = [bm.verts.new((u, v, w)) for u, w in _chamfer_section(half_w, half_t, 0.038)]
        rings.append(ring)
    _loft_rings(bm, rings, MAT_GOLD, smooth=False, cap=True)

    # Center ridge so the outboard face catches a highlight instead of reading flat.
    ridge = []
    for v, half_w, half_t in stations[:-1]:
        ridge.append((
            bm.verts.new((-0.045, v, half_t)),
            bm.verts.new((0.045, v, half_t)),
            bm.verts.new((0.028, v, half_t + 0.035)),
            bm.verts.new((-0.028, v, half_t + 0.035)),
        ))
    for i in range(len(ridge) - 1):
        a, b = ridge[i], ridge[i + 1]
        _face(bm, (a[3], a[2], b[2], b[3]), MAT_GOLD, False)
        _face(bm, (a[0], a[3], b[3], b[0]), MAT_GOLD, False)
        _face(bm, (a[2], a[1], b[1], b[2]), MAT_GOLD, False)
    _face(bm, (ridge[0][0], ridge[0][1], ridge[0][2], ridge[0][3]), MAT_GOLD, False)
    _face(bm, (ridge[-1][3], ridge[-1][2], ridge[-1][1], ridge[-1][0]), MAT_GOLD, False)


def _add_crown(bm):
    stations = (
        (-1.02, 0.34, 0.22),
        (-0.74, 0.56, 0.30),
        (-0.38, 0.58, 0.31),
        (-0.06, 0.36, 0.22),
    )
    rings = []
    for v, half_w, half_t in stations:
        rings.append([bm.verts.new((u, v, w)) for u, w in _chamfer_section(half_w, half_t, 0.06)])
    _loft_rings(bm, rings, MAT_GOLD, smooth=False, cap=True)

    # Fluke hinge pins, the crossbar that makes a stockless crown readable.
    _add_cylinder(bm, Vector((0.0, -0.52, 0.02)), Vector((1.0, 0.0, 0.0)), 0.145, 1.95, MAT_GOLD, segs=14)
    for side in (-1.0, 1.0):
        _add_cylinder(
            bm, Vector((side * 0.98, -0.52, 0.02)), Vector((1.0, 0.0, 0.0)),
            0.18, 0.10, MAT_GOLD, segs=12,
        )
    # Crown nut under the hinge.
    _add_cylinder(bm, Vector((0.0, -1.16, 0.0)), Vector((0.0, 1.0, 0.0)), 0.15, 0.20, MAT_GOLD, segs=10)


def _add_fluke(bm, side):
    """Thick paddle fluke. Parallel sides, then a short taper to the bill."""
    # Outline in the fluke plane, root at the hinge, bill at +Y.
    outline = (
        (-0.20, 0.00),
        (0.22, 0.00),
        (0.40, 0.24),
        (0.43, 1.18),
        (0.40, 1.64),
        (0.16, 2.00),
        (0.00, 2.24),
        (-0.15, 2.00),
        (-0.36, 1.62),
        (-0.41, 1.14),
        (-0.38, 0.22),
    )
    start = len(bm.verts)
    front = [bm.verts.new((u, v, 0.11)) for u, v in outline]
    back = [bm.verts.new((u * 0.96, v, -0.09)) for u, v in outline]
    bm.verts.ensure_lookup_table()
    n = len(outline)
    _face(bm, front, MAT_GOLD, False)
    _face(bm, list(reversed(back)), MAT_GOLD, False)
    for i in range(n):
        j = (i + 1) % n
        _face(bm, (front[i], back[i], back[j], front[j]), MAT_GOLD, False)

    # Raised spine so the blade reads as a casting, not a plate.
    spine = (
        bm.verts.new((-0.05, 0.28, 0.11)),
        bm.verts.new((0.05, 0.28, 0.11)),
        bm.verts.new((0.028, 1.78, 0.11)),
        bm.verts.new((-0.028, 1.78, 0.11)),
        bm.verts.new((-0.03, 0.28, 0.22)),
        bm.verts.new((0.03, 0.28, 0.22)),
        bm.verts.new((0.014, 1.78, 0.16)),
        bm.verts.new((-0.014, 1.78, 0.16)),
    )
    _face(bm, (spine[4], spine[5], spine[6], spine[7]), MAT_GOLD, False)
    _face(bm, (spine[0], spine[4], spine[7], spine[3]), MAT_GOLD, False)
    _face(bm, (spine[1], spine[2], spine[6], spine[5]), MAT_GOLD, False)
    _face(bm, (spine[0], spine[3], spine[2], spine[1]), MAT_GOLD, False)

    hinge = Vector((side * 0.46, -0.52, 0.02))
    # Mirror the port fluke, then swing both bills out from the crown.
    mirror = -1.0 if side < 0.0 else 1.0
    swing = math.radians(side * 48.0)
    rot = Matrix.Rotation(swing, 4, "Z")
    bm.verts.ensure_lookup_table()
    for vert in bm.verts[start:]:
        local = Vector((vert.co.x * mirror, vert.co.y, vert.co.z))
        vert.co = hinge + (rot @ local)


def _add_torus(bm, center, axis_a, axis_b, axis_n, major, minor, mat, segs=16, tube=8, stretch=1.0):
    grid = []
    for i in range(segs):
        ang = (i / segs) * math.tau
        radial = axis_a * (math.cos(ang) * stretch) + axis_b * math.sin(ang)
        radial_n = radial.normalized()
        row = []
        for j in range(tube):
            bang = (j / tube) * math.tau
            offset = radial_n * (minor * math.cos(bang)) + axis_n * (minor * math.sin(bang))
            row.append(bm.verts.new(center + radial * major + offset))
        grid.append(row)
    for i in range(segs):
        ni = (i + 1) % segs
        for j in range(tube):
            nj = (j + 1) % tube
            _face(bm, (grid[i][j], grid[ni][j], grid[ni][nj], grid[i][nj]), mat, True)


def _add_shackle_and_chain(bm):
    u = Vector((1.0, 0.0, 0.0))
    v = Vector((0.0, 1.0, 0.0))
    w = Vector((0.0, 0.0, 1.0))
    # Dark swivel and shackle at the shank head, then chain into the hawse.
    # Shackle stays on the shank. The chain itself is laid onto the hull later
    # so it enters the hawse instead of floating off with the anchor.
    _add_torus(bm, Vector((0.0, SHANK_HEAD_V + 0.18, 0.0)), u, v, w, 0.14, 0.036, MAT_GOLD, segs=16, tube=8)
    _add_cylinder(
        bm, Vector((0.0, SHANK_HEAD_V + 0.02, 0.0)), Vector((1.0, 0.0, 0.0)),
        0.042, 0.34, MAT_CHAIN, segs=10,
    )


def _add_stockless_anchor(bm):
    start = len(bm.verts)
    _add_shank(bm)
    _add_crown(bm)
    _add_fluke(bm, -1.0)
    _add_fluke(bm, 1.0)
    _add_shackle_and_chain(bm)
    return start


def _link_like(obj, like):
    for col in like.users_collection:
        if obj.name not in col.objects:
            col.objects.link(obj)
            return
    bpy.context.scene.collection.objects.link(obj)


def restore_uncut_hull(hull):
    """Keep an uncut hull copy so hawse cuts can be rebuilt without stacking."""
    basis = bpy.data.objects.get(BASIS_NAME)
    if basis is None:
        basis = hull.copy()
        basis.data = hull.data.copy()
        basis.name = BASIS_NAME
        basis.data.name = BASIS_NAME
        _link_like(basis, hull)
    basis.hide_set(True)
    basis.hide_render = True
    basis.hide_viewport = True

    old = hull.data
    hull.data = basis.data.copy()
    hull.data.name = "ford_lower_hull_mesh"
    if old.users == 0:
        bpy.data.meshes.remove(old)
    return hull


def _station_frames(tree):
    frames = []
    for side_sign, y_aim, z_aim in ANCHOR_STATIONS:
        hit, normal = _ray_hull(tree, side_sign, y_aim, z_aim)
        u_axis, v_axis, outward = _hull_frame(normal, side_sign)
        tilt = math.radians(ANCHOR_TILT_DEG)
        # Local +V rotated by -tilt lands on +U * sin + V * cos.
        # Keep the hawse mouth on that same line so the chain enters the pipe.
        shank_dir = (v_axis * math.cos(tilt) + u_axis * math.sin(tilt)).normalized()
        frames.append({
            "side": side_sign,
            "hit": hit,
            "u": u_axis,
            "v": v_axis,
            "out": outward,
            "tilt": tilt,
            "shank_dir": shank_dir,
        })
    return frames


def subdivide_hawse_region(hull, frames):
    """The bow cheek is a few huge plates. Split them so a hawse cut has a rim."""
    centers = []
    for frame in frames:
        centers.append(frame["hit"])
        centers.append(frame["hit"] + frame["shank_dir"] * (SHANK_HEAD_V + HAWSE_AHEAD))
        for aft_m, up_m, _radius in UPPER_OPENINGS:
            centers.append(frame["hit"] - frame["u"] * aft_m + frame["v"] * up_m)

    bm = bmesh.new()
    bm.from_mesh(hull.data)
    bm.faces.ensure_lookup_table()
    world = hull.matrix_world
    # Two broad passes even out the cheek, then one tight pass around each cut.
    for pass_index, radius in enumerate((5.6, 5.6)):
        bm.faces.ensure_lookup_table()
        edges = set()
        for face in bm.faces:
            center = world @ face.calc_center_median()
            if abs(center.x) < 1.6 or center.y < 130.0 or center.z < 3.0 or center.z > 17.2:
                continue
            if any((center - point).length < radius for point in centers):
                edges.update(face.edges)
        if not edges:
            break
        bmesh.ops.subdivide_edges(
            bm, edges=list(edges), cuts=1, use_grid_fill=True,
        )
    bm.to_mesh(hull.data)
    hull.data.update()
    bm.free()
    print(f"Subdivided hawse plating: verts={len(hull.data.vertices)} faces={len(hull.data.polygons)}")


def _cylinder_cutter(name, location, axis, radius, depth, oval, tilt_rad):
    bpy.ops.mesh.primitive_cylinder_add(
        vertices=40, radius=radius, depth=depth, location=location
    )
    cutter = bpy.context.active_object
    cutter.name = name
    cutter.scale = (1.0, oval, 1.0)
    align = axis.to_track_quat("Z", "Y")
    twist = Matrix.Rotation(tilt_rad, 3, axis).to_quaternion()
    cutter.rotation_mode = "QUATERNION"
    cutter.rotation_quaternion = twist @ align
    bpy.context.view_layer.update()
    return cutter


def _boolean_cut(hull, cutter):
    bpy.ops.object.select_all(action="DESELECT")
    hull.select_set(True)
    bpy.context.view_layer.objects.active = hull
    mod = hull.modifiers.new("hawse_cut", "BOOLEAN")
    mod.operation = "DIFFERENCE"
    mod.solver = "EXACT"
    mod.object = cutter
    bpy.ops.object.modifier_apply(modifier=mod.name)
    mesh = cutter.data
    bpy.data.objects.remove(cutter, do_unlink=True)
    if mesh.users == 0:
        bpy.data.meshes.remove(mesh)


def cut_hawse_recesses(hull, frames):
    """Cut a shallow anchor seat, a hawse pipe, and the upper openings."""
    tree = _hull_bvh(hull)
    cuts = []
    for frame in frames:
        side = frame["side"]
        seat = frame["hit"]
        seat_n = frame["out"]
        cuts.append((seat, seat_n, SEAT_RADIUS, 1.15, 1.08, frame["tilt"], SEAT_BITE))

        head = frame["hit"] + frame["shank_dir"] * (SHANK_HEAD_V + HAWSE_AHEAD)
        head, head_n = _project_to_hull(tree, head, side)
        cuts.append((head, head_n, HAWSE_PIPE_RADIUS, 1.35, 1.0, 0.0, 0.95))

        for aft_m, up_m, radius in UPPER_OPENINGS:
            opening = frame["hit"] - frame["u"] * aft_m + frame["v"] * up_m
            opening, opening_n = _project_to_hull(tree, opening, side)
            cuts.append((opening, opening_n, radius, 0.85, 1.0, 0.0, 0.55))

    for i, (hit, outward, radius, depth, oval, tilt, bite) in enumerate(cuts):
        center = hit + outward * (depth * 0.5 - bite)
        cutter = _cylinder_cutter(
            f"ford_hawse_cut_{i}", center, outward, radius, depth, oval, tilt
        )
        _boolean_cut(hull, cutter)

    pocket = _get_or_create_material("Ford_Hawse_Pocket", (108, 116, 124), 0.74, 0.05)
    dark = _get_or_create_material("Ford_Hawse_Dark", (24, 26, 28), 0.92, 0.04)
    names = [m.name if m else "" for m in hull.data.materials]
    if pocket.name not in names:
        hull.data.materials.append(pocket)
    if dark.name not in names:
        hull.data.materials.append(dark)
    pocket_idx = [m.name for m in hull.data.materials].index(pocket.name)
    dark_idx = [m.name for m in hull.data.materials].index(dark.name)

    original = _hull_bvh(bpy.data.objects[BASIS_NAME])
    for poly in hull.data.polygons:
        center = hull.matrix_world @ poly.center
        nearest = original.find_nearest(center)
        if nearest[0] is None:
            continue
        loc, normal, _idx, _dist = nearest
        inward = (loc - center).dot(normal.normalized())
        if inward > 0.42:
            poly.material_index = dark_idx
        elif inward > 0.035:
            poly.material_index = pocket_idx
    # Soften the subdivided cheek so the cut rims do not read as a checker of plates.
    for poly in hull.data.polygons:
        center = hull.matrix_world @ poly.center
        if abs(center.x) > 2.0 and 130.0 < center.y < 156.0 and 3.0 < center.z < 17.0:
            poly.use_smooth = True
    print(f"Cut {len(cuts)} hawse recesses into ford_lower_hull")


def _add_ring_on_hull(bm, tree, side_sign, center, radius, inner, proud, mat, segments=28):
    def ring(scale, along):
        verts = []
        for i in range(segments):
            ang = (i / segments) * math.tau
            sample = center + Vector((0.0, math.cos(ang) * radius * scale, math.sin(ang) * radius * scale))
            # Offset in the local hull tangent using a fresh frame.
            loc, normal = _project_to_hull(tree, center, side_sign)
            u_axis, v_axis, outward = _hull_frame(normal, side_sign)
            world = center + u_axis * (math.cos(ang) * radius * scale) + v_axis * (math.sin(ang) * radius * scale)
            loc, nrm = _project_to_hull(tree, world, side_sign)
            verts.append(bm.verts.new(loc + nrm * along))
        return verts

    outer = ring(1.0, proud * 0.35)
    lip = ring(0.86, proud)
    throat = ring(inner / radius, proud * 0.15)
    for i in range(segments):
        j = (i + 1) % segments
        _face(bm, (outer[i], outer[j], lip[j], lip[i]), mat, True)
        _face(bm, (lip[i], lip[j], throat[j], throat[i]), mat, True)


def _add_world_chain(bm, tree, side_sign, start, mouth):
    """Lay chain from the shank head into the hawse mouth, following the cheek."""
    start_loc, start_n = _project_to_hull(tree, start, side_sign)
    mouth_loc, mouth_n = _project_to_hull(tree, mouth, side_sign)
    span = mouth_loc - start_loc
    if span.length < 0.2:
        span = mouth_n * 0.2
    direction = span.normalized()
    count = 4
    for i in range(count):
        t = (i + 0.45) / (count + 0.15)
        point = start_loc.lerp(mouth_loc, t)
        loc, normal = _project_to_hull(tree, point, side_sign)
        # Last link drops into the pipe. Earlier links lie on the cheek.
        sink = 0.0 if i < count - 1 else -0.16
        center = loc + normal * (0.12 + sink)
        _u_axis, v_axis, outward = _hull_frame(normal, side_sign)
        along = direction - outward * direction.dot(outward)
        if along.length < 1e-4:
            along = v_axis
        along.normalize()
        across = outward.cross(along).normalized()
        if i % 2 == 0:
            _add_torus(bm, center, along, across, outward, 0.15, 0.042, MAT_CHAIN, segs=14, tube=7, stretch=1.65)
        else:
            _add_torus(bm, center, along, outward, across, 0.15, 0.042, MAT_CHAIN, segs=14, tube=7, stretch=1.65)


def _add_opening_hood(bm, tree, side_sign, center, radius):
    """Small brow over a round opening so the hole reads as a hull fitting."""
    loc, normal = _project_to_hull(tree, center, side_sign)
    u_axis, v_axis, outward = _hull_frame(normal, side_sign)
    segments = 10
    outer = []
    inner = []
    for i in range(segments):
        ang = math.pi * (i / (segments - 1))
        # Upper half, in hull U/V.
        offset = u_axis * (math.cos(ang) * radius * 1.35) + v_axis * (math.sin(ang) * radius * 1.15)
        rim, nrm = _project_to_hull(tree, loc + offset, side_sign)
        outer.append(bm.verts.new(rim + nrm * 0.28))
        lip, lip_n = _project_to_hull(tree, loc + offset * 0.72, side_sign)
        inner.append(bm.verts.new(lip + lip_n * 0.06))
    for i in range(segments - 1):
        _face(bm, (outer[i], outer[i + 1], inner[i + 1], inner[i]), MAT_GRAY, False)


def _ray_clearance(tree, point, side_sign):
    """Outboard gap from the hull along X. Negative means the point is inside the shell."""
    origin = Vector((side_sign * 60.0, point.y, point.z))
    hit = tree.ray_cast(origin, Vector((-side_sign, 0.0, 0.0)))
    if hit[0] is None:
        return None
    return (point.x - hit[0].x) * side_sign


def _clear_anchor_of_hull(bm, start, tree, side_sign, outward, mouth, mouth_radius):
    """Seat the anchor just off the plating. Chain inside the hawse mouth may enter the cut."""
    bm.verts.ensure_lookup_table()
    shift = 0.0
    for _ in range(8):
        worst = None
        for vert in bm.verts[start:]:
            if (vert.co - mouth).length < mouth_radius:
                continue
            gap = _ray_clearance(tree, vert.co, side_sign)
            if gap is None:
                continue
            if worst is None or gap < worst:
                worst = gap
        if worst is None or worst >= 0.03:
            break
        step = min((0.03 - worst) / max(abs(outward.x), 0.35), 0.16)
        for vert in bm.verts[start:]:
            vert.co += outward * step
        shift += step
    # Pull back in if the whole anchor is floating off the cheek.
    for _ in range(8):
        worst = None
        for vert in bm.verts[start:]:
            if (vert.co - mouth).length < mouth_radius:
                continue
            gap = _ray_clearance(tree, vert.co, side_sign)
            if gap is None:
                continue
            if worst is None or gap < worst:
                worst = gap
        if worst is None or worst <= 0.06:
            break
        step = min((worst - 0.045) / max(abs(outward.x), 0.35), 0.16)
        for vert in bm.verts[start:]:
            vert.co -= outward * step
        shift -= step
    return shift


def build_bow_anchors_mesh(hull_obj, frames):
    source = bpy.data.objects.get(BASIS_NAME) or hull_obj
    tree = _hull_bvh(source)
    cut_tree = _hull_bvh(hull_obj)
    hull_gray = bpy.data.materials.get("Ford_Hull_Gray")
    if hull_gray is None:
        hull_gray = _get_or_create_material("Ford_Hull_Gray", (138, 148, 158), 0.68, 0.15)
    materials = [
        hull_gray,
        _get_or_create_material("Ford_Anchor_Gold", (196, 156, 58), 0.46, 0.18),
        _get_or_create_material("Ford_Hawse_Dark", (24, 26, 28), 0.92, 0.04),
        _get_or_create_material("Ford_Chain_Dark", (92, 86, 74), 0.55, 0.28),
    ]

    bm = bmesh.new()
    for frame in frames:
        side = frame["side"]
        # Crown origin. Local +V is up the shank after the tilt.
        origin = frame["hit"] + frame["out"] * 0.05
        anchor_matrix = _frame_matrix(origin, frame["u"], frame["v"], frame["out"])
        anchor_matrix = anchor_matrix @ Matrix.Rotation(-frame["tilt"], 4, "Z")
        start = _add_stockless_anchor(bm)
        _transform_new_verts(bm, anchor_matrix, start)
        head = frame["hit"] + frame["shank_dir"] * (SHANK_HEAD_V + HAWSE_AHEAD)
        head, _head_n = _project_to_hull(tree, head, side)
        shift = _clear_anchor_of_hull(
            bm, start, cut_tree, side, frame["out"], head, HAWSE_PIPE_RADIUS * 1.7,
        )
        print(f"Anchor side={side} clearance shift={shift:.3f}")

        _add_ring_on_hull(
            bm, tree, side, head, HAWSE_PIPE_RADIUS * 1.22, HAWSE_PIPE_RADIUS * 1.04, 0.03, MAT_GRAY,
        )
        shank_head = frame["hit"] + frame["shank_dir"] * (SHANK_HEAD_V + 0.22)
        _add_world_chain(bm, tree, side, shank_head, head)
        for aft_m, up_m, radius in UPPER_OPENINGS:
            opening = frame["hit"] - frame["u"] * aft_m + frame["v"] * up_m
            opening, _n = _project_to_hull(tree, opening, side)
            _add_opening_hood(bm, tree, side, opening, radius)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new("ford_bow_anchors_mesh")
    bm.to_mesh(mesh)
    bm.free()
    for material in materials:
        mesh.materials.append(material)
    mesh.update()
    for poly in mesh.polygons:
        poly.use_smooth = poly.material_index in (MAT_CHAIN, MAT_GRAY)
    return mesh, materials


def ensure_bow_anchors(collection_name="Ford_Hull"):
    hull = bpy.data.objects.get("ford_lower_hull")
    if hull is None:
        raise RuntimeError("ford_lower_hull missing; cannot place bow anchors")

    restore_uncut_hull(hull)
    basis_tree = _hull_bvh(bpy.data.objects[BASIS_NAME])
    frames = _station_frames(basis_tree)
    subdivide_hawse_region(hull, frames)
    cut_hawse_recesses(hull, frames)

    old = bpy.data.objects.get("ford_bow_anchors")
    if old is not None:
        bpy.data.objects.remove(old, do_unlink=True)
    old_mesh = bpy.data.meshes.get("ford_bow_anchors_mesh")
    if old_mesh is not None and old_mesh.users == 0:
        bpy.data.meshes.remove(old_mesh)

    mesh, _materials = build_bow_anchors_mesh(hull, frames)
    obj = bpy.data.objects.new("ford_bow_anchors", mesh)
    collection = bpy.data.collections.get(collection_name)
    if collection is None:
        collection = bpy.context.scene.collection
    collection.objects.link(obj)

    xs = [v.co.x for v in mesh.vertices]
    ys = [v.co.y for v in mesh.vertices]
    zs = [v.co.z for v in mesh.vertices]
    print(
        f"Built ford_bow_anchors: verts={len(mesh.vertices)} faces={len(mesh.polygons)} "
        f"X[{min(xs):.2f},{max(xs):.2f}] Y[{min(ys):.2f},{max(ys):.2f}] "
        f"Z[{min(zs):.2f},{max(zs):.2f}]"
    )
    return obj
