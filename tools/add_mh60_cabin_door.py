"""Cut open the MH-60 sliding cargo doors on mh60_seahawk_base.blend and add:
  - Crisp beveled doorway jambs on `fuselage` (both sides via Mirror)
  - Full hollow `cabin_interior` (floor, threshold, ceiling + overhead ribs,
    aft bulkhead, forward cockpit divider with pass-through, cockpit shell)
  - Separate `sliding_door_L` and `sliding_door_R` (with twin windows, slid open
    aft on external guide rails, ready to slide along Y to open/close)

Preserves mh60_seahawk_base.blend and writes mh60_seahawk_cabin.blend.
Run with:
    blender --background --python tools/add_mh60_cabin_door.py
"""
import bpy
import bmesh
from mathutils import Vector

INPUT_BLEND = "/home/ken/dev/subgame/mh60_seahawk_base.blend"
OUTPUT_BLEND = "/home/ken/dev/subgame/mh60_seahawk_cabin.blend"

# Doorway opening in `fuselage` local coordinates (aligned directly under
# the main rotor / engine nacelle so the slid-open door stops cleanly at the
# aft cabin belly break, matching the MH-60 reference photo)
DOOR_Y_AFT = 0.92
DOOR_Y_FWD = 2.82
DOOR_Z_BOT = -1.15
DOOR_Z_TOP = 0.227
DOOR_HOLD_Y = 0.08
JAMB_DEPTH = 0.11  # inward thickness of fuselage wall at door frame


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


def bisect_cabin_loop(bm, y_val):
    """Insert a clean cross-section loop cut at y=y_val across the cabin."""
    geom = list(bm.verts) + list(bm.edges) + list(bm.faces)
    bmesh.ops.bisect_plane(
        bm,
        geom=geom,
        plane_co=(0.0, y_val, 0.0),
        plane_no=(0.0, 1.0, 0.0),
        clear_inner=False,
        clear_outer=False,
    )


def cut_sliding_door_opening(fuselage, mat_jamb_idx):
    """Cut the rectangular sliding-door opening on the flat cabin side wall,
    add crisp holding loops, and extrude an inward door jamb frame."""
    if bpy.context.mode != "OBJECT":
        bpy.ops.object.mode_set(mode="OBJECT")

    me = fuselage.data
    bm = bmesh.new()
    bm.from_mesh(me)

    # Insert clean vertical loop cuts for door edges + outer holding loops
    for y_cut in (
        DOOR_Y_AFT - DOOR_HOLD_Y,
        DOOR_Y_AFT,
        DOOR_Y_AFT + 0.06,
        DOOR_Y_FWD - 0.06,
        DOOR_Y_FWD,
        DOOR_Y_FWD + DOOR_HOLD_Y,
    ):
        bisect_cabin_loop(bm, y_cut)

    # Insert horizontal holding loops just above floor sill and below top sill
    # only across the cabin side-wall faces (X > 1.18, Y in [DOOR_Y_AFT - 0.3, DOOR_Y_FWD + 0.3])
    # Better: bisect whole fuselage? No—horizontal bisect would slice nose/tail!
    # Instead, our existing Z rows at +0.227 (top) and -1.150 (bottom) are ALREADY
    # the exact doorway top and bottom sills, and the shoulder/lower-chine rows
    # immediately above (+0.334) and below (-1.337) already act as holding edges!
    # We'll also add subtle edge creases on the door corners so the opening stays crisp.

    bm.faces.ensure_lookup_table()
    door_faces = []
    for f in bm.faces:
        c = f.calc_center_median()
        if (
            c.x > 1.18
            and (DOOR_Y_AFT + 0.005) < c.y < (DOOR_Y_FWD - 0.005)
            and (DOOR_Z_BOT + 0.01) < c.z < (DOOR_Z_TOP - 0.01)
        ):
            door_faces.append(f)

    if not door_faces:
        bm.free()
        raise RuntimeError("No side-wall faces found inside door opening bounds!")

    bmesh.ops.delete(bm, geom=door_faces, context="FACES_ONLY")

    # Ensure crease layer exists BEFORE holding BMEdge references (creating a layer reallocates buffers)
    crease_layer = bm.edges.layers.float.get("crease_edge")
    if crease_layer is None:
        crease_layer = bm.edges.layers.float.new("crease_edge")

    # Collect the doorway perimeter boundary edges (off X=0, within door bounds)
    bm.edges.ensure_lookup_table()
    door_edges = []
    for e in bm.edges:
        if not e.is_boundary:
            continue
        p0, p1 = e.verts[0].co, e.verts[1].co
        mid = 0.5 * (p0 + p1)
        if (
            mid.x > 1.10
            and (DOOR_Y_AFT - 0.02) <= mid.y <= (DOOR_Y_FWD + 0.02)
            and (DOOR_Z_BOT - 0.02) <= mid.z <= (DOOR_Z_TOP + 0.02)
        ):
            door_edges.append(e)

    # Set crease on outer doorway rim for crisp sheet-metal edge under Subsurf
    for e in door_edges:
        e[crease_layer] = 0.78

    # Extrude doorway rim inward in two steps (bevel lip + main jamb depth)
    # Step 1: tiny 0.022m bevel lip inward
    res1 = bmesh.ops.extrude_edge_only(bm, edges=door_edges)
    verts1 = [g for g in res1["geom"] if isinstance(g, bmesh.types.BMVert)]
    edges1 = [g for g in res1["geom"] if isinstance(g, bmesh.types.BMEdge)]
    faces1 = [g for g in res1["geom"] if isinstance(g, bmesh.types.BMFace)]
    bmesh.ops.translate(bm, verts=verts1, vec=(-0.025, 0.0, 0.0))

    # Step 2: remaining jamb depth inward to meet cabin_interior cleanly
    inner_loop_edges = [e for e in edges1 if e.verts[0] in verts1 and e.verts[1] in verts1]
    res2 = bmesh.ops.extrude_edge_only(bm, edges=inner_loop_edges)
    verts2 = [g for g in res2["geom"] if isinstance(g, bmesh.types.BMVert)]
    edges2 = [g for g in res2["geom"] if isinstance(g, bmesh.types.BMEdge)]
    faces2 = [g for g in res2["geom"] if isinstance(g, bmesh.types.BMFace)]
    bmesh.ops.translate(bm, verts=verts2, vec=(-(JAMB_DEPTH - 0.025), 0.0, 0.0))

    # Assign interior jamb material & smooth shading to extruded frame faces
    for f in faces1 + faces2:
        f.material_index = mat_jamb_idx
        f.smooth = True

    # Crease the innermost rim loop lightly too so it stays straight
    innermost_edges = [e for e in edges2 if e.verts[0] in verts2 and e.verts[1] in verts2]
    for e in innermost_edges:
        e[crease_layer] = 0.65

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()

    for poly in me.polygons:
        poly.use_smooth = True
    me.update()


def add_box(bm, x0, x1, y0, y1, z0, z1, mat_idx=0):
    """Add a closed axis-aligned box to bmesh with material index."""
    verts = [
        bm.verts.new((x0, y0, z0)),
        bm.verts.new((x1, y0, z0)),
        bm.verts.new((x1, y1, z0)),
        bm.verts.new((x0, y1, z0)),
        bm.verts.new((x0, y0, z1)),
        bm.verts.new((x1, y0, z1)),
        bm.verts.new((x1, y1, z1)),
        bm.verts.new((x0, y1, z1)),
    ]
    quads = [
        (0, 3, 2, 1),  # bottom
        (4, 5, 6, 7),  # top
        (0, 1, 5, 4),  # aft (-Y)
        (2, 3, 7, 6),  # fwd (+Y)
        (1, 2, 6, 5),  # +X
        (3, 0, 4, 7),  # -X
    ]
    for q in quads:
        f = bm.faces.new([verts[i] for i in q])
        f.material_index = mat_idx
        f.smooth = False


def build_cabin_interior(fuselage, mat_interior, mat_floor, mat_trim):
    """Create the hollow cabin interior shell + floor, ceiling ribs, bulkheads,
    and forward cockpit pass-through, mirrored cleanly on X."""
    existing = bpy.data.objects.get("cabin_interior")
    if existing:
        bpy.data.objects.remove(existing, do_unlink=True)

    me = bpy.data.meshes.new("cabin_interior_mesh")
    obj = bpy.data.objects.new("cabin_interior", me)
    bpy.context.scene.collection.objects.link(obj)
    obj.location = fuselage.location.copy()
    obj.rotation_euler = fuselage.rotation_euler.copy()
    obj.scale = fuselage.scale.copy()

    me.materials.append(mat_interior)  # 0: dark matte cabin walls/ceiling
    me.materials.append(mat_floor)     # 1: metallic floor deck
    me.materials.append(mat_trim)      # 2: structural ribs / sill accents

    bm = bmesh.new()

    x_wall = 1.145  # aligns with inner edge of extruded fuselage door jamb (1.25 - 0.11)
    y_aft = 0.85    # aft cabin bulkhead just behind sliding door
    y_fwd_bulk = 3.45  # cockpit / gunner bulkhead
    y_cockpit = 4.95   # forward cockpit shell extent
    z_floor = -1.16
    z_ceil = 0.24

    # 1) Main cabin + cockpit floor deck slab (extends to X=0, mirrored on X)
    add_box(bm, 0.0, x_wall, y_aft - 0.04, y_cockpit, z_floor - 0.08, z_floor, mat_idx=1)

    # Subtle floor tie-down tracks / ribs running longitudinally along cabin floor
    for rx in (0.30, 0.72, 1.04):
        add_box(bm, rx - 0.025, rx + 0.025, y_aft + 0.02, y_fwd_bulk - 0.02, z_floor, z_floor + 0.012, mat_idx=2)

    # Raised metallic doorway threshold sill strip at bottom of door opening
    add_box(bm, x_wall - 0.09, x_wall + 0.015, DOOR_Y_AFT - 0.02, DOOR_Y_FWD + 0.02, z_floor, z_floor + 0.022, mat_idx=2)

    # 2) Cabin + cockpit ceiling liner
    add_box(bm, 0.0, x_wall, y_aft - 0.04, y_cockpit, z_ceil, z_ceil + 0.06, mat_idx=0)

    # Overhead structural cross-beams / ribs (just like the reference interior photo)
    for ry in (1.02, 1.56, 2.12, 2.68, 3.24):
        add_box(bm, 0.0, x_wall - 0.02, ry - 0.035, ry + 0.035, z_ceil - 0.055, z_ceil, mat_idx=2)
    # Central overhead spine console duct
    add_box(bm, 0.0, 0.22, y_aft + 0.02, y_cockpit - 0.15, z_ceil - 0.065, z_ceil, mat_idx=0)

    # 3) Solid aft cabin bulkhead (closes off the tail boom completely)
    add_box(bm, 0.0, x_wall, y_aft - 0.06, y_aft, z_floor, z_ceil, mat_idx=0)
    # Vertical structural stanchions on aft bulkhead
    for rx in (0.38, 0.86):
        add_box(bm, rx - 0.03, rx + 0.03, y_aft, y_aft + 0.04, z_floor, z_ceil, mat_idx=2)

    # 4) Interior side wall liner fore & aft of the sliding door opening
    # Aft jamb seal (y_aft .. DOOR_Y_AFT)
    add_box(bm, x_wall - 0.04, x_wall + 0.02, y_aft - 0.02, DOOR_Y_AFT + 0.01, z_floor, z_ceil, mat_idx=0)
    # Forward cabin / gunner bay side wall (DOOR_Y_FWD .. y_cockpit)
    add_box(bm, x_wall - 0.04, x_wall + 0.02, DOOR_Y_FWD - 0.01, y_fwd_bulk + 0.04, z_floor, z_ceil, mat_idx=0)
    # Doorway vertical frame pillars inside cabin (front & rear stanchions)
    add_box(bm, x_wall - 0.07, x_wall, DOOR_Y_AFT - 0.05, DOOR_Y_AFT + 0.01, z_floor, z_ceil, mat_idx=2)
    add_box(bm, x_wall - 0.07, x_wall, DOOR_Y_FWD - 0.01, DOOR_Y_FWD + 0.05, z_floor, z_ceil, mat_idx=2)

    # 5) Forward cabin-to-cockpit partial bulkhead (leaves central pass-through X < 0.34)
    add_box(bm, 0.34, x_wall, y_fwd_bulk - 0.05, y_fwd_bulk + 0.04, z_floor, z_ceil, mat_idx=0)
    # Overhead header above cockpit pass-through
    add_box(bm, 0.0, 0.34, y_fwd_bulk - 0.05, y_fwd_bulk + 0.04, z_ceil - 0.22, z_ceil, mat_idx=0)

    # 6) Dark cockpit interior bay shell (so looking forward through the pass-through looks enclosed)
    add_box(bm, 0.0, x_wall - 0.06, y_cockpit - 0.06, y_cockpit, z_floor, z_ceil, mat_idx=0)
    add_box(bm, x_wall - 0.12, x_wall - 0.06, y_fwd_bulk, y_cockpit, z_floor, z_ceil, mat_idx=0)

    # Simple center cockpit instrument pedestal / console for realistic silhouette depth
    add_box(bm, 0.0, 0.24, 4.10, 4.90, z_floor, -0.45, mat_idx=2)

    # Delete faces strictly lying on X=0 mirror plane so Mirror welds cleanly with no internal wall
    to_del = [
        f for f in bm.faces
        if all(abs(v.co.x) < 1e-4 for v in f.verts)
    ]
    if to_del:
        bmesh.ops.delete(bm, geom=to_del, context="FACES_ONLY")

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    me.update()

    mirror = obj.modifiers.new("Mirror", "MIRROR")
    mirror.use_axis[0] = True
    mirror.use_axis[1] = False
    mirror.use_axis[2] = False
    mirror.use_clip = True
    mirror.use_mirror_merge = True
    mirror.merge_threshold = 0.002

    return obj


def build_sliding_door(name, side, fuselage, mat_haze, mat_interior, mat_glass):
    """Build a standalone external MH-60 sliding cargo door with twin windows,
    positioned slid OPEN (aft of the opening).

    Origin is at the door's center so sliding it closed is simply +1.98m along Y.
    """
    existing = bpy.data.objects.get(name)
    if existing:
        bpy.data.objects.remove(existing, do_unlink=True)

    me = bpy.data.meshes.new(f"{name}_mesh")
    obj = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(obj)

    # Door size matches the doorway opening with slight overlap around edges
    door_len = (DOOR_Y_FWD - DOOR_Y_AFT) + 0.08   # ~2.04m
    door_h = (DOOR_Z_TOP - DOOR_Z_BOT) + 0.06     # ~1.44m
    half_l = 0.5 * door_len
    half_h = 0.5 * door_h
    thick = 0.055

    # Position slid OPEN (aft of doorway, proud of the side wall at X = ±1.295)
    door_y_center = DOOR_Y_AFT - half_l + 0.04  # right behind aft jamb
    door_z_center = 0.5 * (DOOR_Z_TOP + DOOR_Z_BOT)
    door_x_center = side * 1.295

    obj.location = fuselage.location + Vector((door_x_center, door_y_center, door_z_center))
    obj.rotation_euler = fuselage.rotation_euler.copy()
    obj.scale = (1.0, 1.0, 1.0)

    me.materials.append(mat_haze)      # 0: exterior haze gray
    me.materials.append(mat_interior)  # 1: interior dark gray
    me.materials.append(mat_glass)     # 2: dark tinted twin door windows

    bm = bmesh.new()

    # Build the door panel as a SINGLE continuous welded mesh around twin window cutouts
    # (no internal box seams so Bevel only bevels outer edges & window openings!).
    # Y grid: -half_l, w1_a, w1_b, w2_a, w2_b, +half_l
    # Z grid: -half_h, wz_bot, wz_top, +half_h
    ys = [-half_l, -0.78, -0.09, 0.09, 0.78, half_l]
    zs = [-half_h, -0.10, 0.52, half_h]
    x_in = -side * (0.5 * thick)
    x_out = side * (0.5 * thick)

    # Build a 2D grid on the outer face, skipping the two window cells: (col=1,row=1) and (col=3,row=1)
    grid = [[bm.verts.new((x_out, y, z)) for y in ys] for z in zs]
    outer_faces = []
    for r in range(len(zs) - 1):
        for c in range(len(ys) - 1):
            if r == 1 and c in (1, 3):
                continue  # twin window openings
            f = bm.faces.new((grid[r][c], grid[r][c + 1], grid[r + 1][c + 1], grid[r + 1][c]))
            f.material_index = 0
            f.smooth = False
            outer_faces.append(f)

    # Extrude the whole welded outer face inward by `thick` to form a seamless solid door
    ext = bmesh.ops.extrude_face_region(bm, geom=outer_faces)
    ext_verts = [g for g in ext["geom"] if isinstance(g, bmesh.types.BMVert)]
    ext_faces = [g for g in ext["geom"] if isinstance(g, bmesh.types.BMFace)]
    bmesh.ops.translate(bm, verts=ext_verts, vec=(x_in - x_out, 0.0, 0.0))

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

    # Assign interior dark gray to inward-facing faces of the door
    for f in bm.faces:
        if (f.normal.x * side) < -0.5:
            f.material_index = 1

    # Add twin recessed glass panes inside the two window openings
    add_box(bm, -0.010, 0.010, -0.785, -0.085, -0.105, 0.525, mat_idx=2)
    add_box(bm, -0.010, 0.010,  0.085,  0.785, -0.105, 0.525, mat_idx=2)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

    bm.to_mesh(me)
    bm.free()

    # Subtle bevel on door perimeter & window cutouts (no internal face seams!)
    bev = obj.modifiers.new("Bevel", "BEVEL")
    bev.width = 0.014
    bev.segments = 2
    bev.limit_method = "ANGLE"

    me.update()
    return obj


def build_door_rails(fuselage, mat_trim):
    """Add external upper and lower sliding-door guide rails on the fuselage sides."""
    existing = bpy.data.objects.get("door_rails")
    if existing:
        bpy.data.objects.remove(existing, do_unlink=True)

    me = bpy.data.meshes.new("door_rails_mesh")
    obj = bpy.data.objects.new("door_rails", me)
    bpy.context.scene.collection.objects.link(obj)
    obj.location = fuselage.location.copy()
    obj.rotation_euler = fuselage.rotation_euler.copy()
    obj.scale = fuselage.scale.copy()
    me.materials.append(mat_trim)

    bm = bmesh.new()
    # Upper & lower guide tracks running from aft door stop to front of doorway
    y0 = DOOR_Y_AFT - 1.92
    y1 = DOOR_Y_FWD + 0.06
    # Upper rail (just above doorway)
    add_box(bm, 1.24, 1.30, y0, y1, DOOR_Z_TOP + 0.01, DOOR_Z_TOP + 0.055, mat_idx=0)
    # Lower rail (just below doorway)
    add_box(bm, 1.24, 1.30, y0, y1, DOOR_Z_BOT - 0.055, DOOR_Z_BOT - 0.01, mat_idx=0)
    # Mid aft roller rail bracket (signature H-60 external mid-track behind the doorway)
    add_box(bm, 1.22, 1.29, y0 + 0.15, DOOR_Y_AFT - 0.04, -0.49, -0.43, mat_idx=0)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    me.update()

    mirror = obj.modifiers.new("Mirror", "MIRROR")
    mirror.use_axis[0] = True
    mirror.use_axis[1] = False
    mirror.use_axis[2] = False
    return obj


def add_gunner_windows():
    """Add the left & right crew-chief / gunner side windows forward of the sliding doors."""
    panes = bpy.data.objects.get("windshield_panes")
    if panes is None or panes.type != "MESH":
        return
    me = panes.data
    bm = bmesh.new()
    bm.from_mesh(me)
    for s in (-1.0, 1.0):
        pts = [
            (s * 1.25, 4.14, -0.52),
            (s * 1.25, 3.22, -0.52),
            (s * 1.25, 3.22,  0.19),
            (s * 1.25, 4.14,  0.19),
        ]
        if s < 0:
            pts.reverse()
        verts = [bm.verts.new(p) for p in pts]
        f = bm.faces.new(verts)
        f.smooth = True
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    me.update()


def main():
    bpy.ops.wm.open_mainfile(filepath=INPUT_BLEND)

    fuselage = bpy.data.objects.get("fuselage")
    if fuselage is None:
        raise RuntimeError("Object 'fuselage' not found in blend file.")

    mat_haze = get_or_create_material(
        "MAT_HazeGray", (0.45, 0.48, 0.50, 1.0), roughness=0.58, metallic=0.08
    )
    mat_glass = get_or_create_material(
        "MAT_Windshield", (0.03, 0.04, 0.06, 1.0), roughness=0.06, metallic=0.18
    )
    mat_interior = get_or_create_material(
        "MAT_CabinInterior", (0.14, 0.15, 0.16, 1.0), roughness=0.72, metallic=0.10
    )
    mat_floor = get_or_create_material(
        "MAT_CabinFloor", (0.18, 0.19, 0.21, 1.0), roughness=0.46, metallic=0.35
    )
    mat_trim = get_or_create_material(
        "MAT_CabinTrim", (0.24, 0.25, 0.27, 1.0), roughness=0.50, metallic=0.30
    )

    # Ensure fuselage has MAT_HazeGray (slot 0) and MAT_CabinInterior (slot 1, for door jambs)
    if not fuselage.data.materials:
        fuselage.data.materials.append(mat_haze)
    if mat_interior.name not in [m.name for m in fuselage.data.materials if m]:
        fuselage.data.materials.append(mat_interior)
    jamb_mat_idx = [m.name for m in fuselage.data.materials].index(mat_interior.name)

    cut_sliding_door_opening(fuselage, jamb_mat_idx)
    add_gunner_windows()
    interior = build_cabin_interior(fuselage, mat_interior, mat_floor, mat_trim)
    door_r = build_sliding_door("sliding_door_R", +1.0, fuselage, mat_haze, mat_interior, mat_glass)
    door_l = build_sliding_door("sliding_door_L", -1.0, fuselage, mat_haze, mat_interior, mat_glass)
    rails = build_door_rails(fuselage, mat_trim)

    # Parent newly added cabin/door objects to `mh60_root` if present, preserving world transforms
    root = bpy.data.objects.get("mh60_root")
    if root is not None:
        bpy.context.view_layer.update()
        root_inv = root.matrix_world.inverted()
        for child in (interior, door_r, door_l, rails):
            wmat = child.matrix_world.copy()
            child.parent = root
            child.matrix_parent_inverse = root_inv.copy()
            child.matrix_world = wmat

    bpy.ops.wm.save_as_mainfile(filepath=OUTPUT_BLEND)
    print(f"Saved hollow cabin + sliding doors to {OUTPUT_BLEND}")
    print(f"  fuselage: verts={len(fuselage.data.vertices)} faces={len(fuselage.data.polygons)}")
    print(f"  cabin_interior: verts={len(interior.data.vertices)} faces={len(interior.data.polygons)}")
    print(f"  sliding_door_L/R: verts={len(door_l.data.vertices)} faces={len(door_l.data.polygons)}")
    print(f"  door_rails: verts={len(rails.data.vertices)} faces={len(rails.data.polygons)}")


if __name__ == "__main__":
    main()
