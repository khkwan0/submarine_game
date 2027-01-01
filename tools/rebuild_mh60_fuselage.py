"""Rebuild the MH-60 Seahawk fuselage & cockpit windows from mh60_seahawk_16.blend.

Saves the updated file to mh60_seahawk_20.blend so earlier versions are preserved.
Run with:
    blender --background --python tools/rebuild_mh60_fuselage.py
"""
import math
import bpy
import bmesh
from mathutils import Vector

INPUT_BLEND = "/home/ken/dev/subgame/mh60_seahawk_16.blend"
OUTPUT_BLEND = "/home/ken/dev/subgame/mh60_seahawk_20.blend"

# Half-profile has 11 vertices per station from top centerline (idx 0) to
# bottom centerline (idx 10), mirrored across X = 0.
#
# Each station tuple:
#   (y, z_bot, z_top, w_roof, w_max, w_belly,
#    shoulder_frac, lower_chine_frac, roof_crown, side_sweep_y)
#
# Local coordinates of `fuselage` (object location = (0.0, 0.662, -0.034)):
#   +Y = nose (~+6.96), -Y = tail boom (~-6.98)
#   `canopy` (doghouse/cowling) sits on top from local Y = -2.22 .. +5.11,
#   local Z = 0.40 .. 1.13.
STATIONS = [
    # --- Blunt, wide, gently rounded MH-60 radome / nose ---
    (6.95, -1.08, -0.66, 0.24, 0.48, 0.24, 0.30, 0.30, 0.02, -0.06),
    (6.82, -1.21, -0.53, 0.46, 0.74, 0.42, 0.28, 0.28, 0.03, -0.09),
    (6.54, -1.33, -0.40, 0.68, 0.94, 0.60, 0.25, 0.25, 0.04, -0.11),
    (6.18, -1.40, -0.32, 0.80, 1.06, 0.78, 0.22, 0.20, 0.03, -0.12),
    # Windshield sill support loop (creates crisp crease at base of windshield)
    (6.04, -1.41, -0.29, 0.84, 1.10, 0.84, 0.20, 0.16, 0.03, -0.14),
    # --- Flat, steeply raked 3-pane windshield plane ---
    (5.64, -1.41,  0.04, 0.88, 1.15, 0.89, 0.16, 0.14, 0.02, -0.14),
    (5.24, -1.41,  0.38, 0.92, 1.19, 0.92, 0.13, 0.14, 0.03, -0.14),
    # Cockpit brow support loop (crisp eyebrow transition into flat roof)
    (5.10, -1.41,  0.46, 0.95, 1.21, 0.94, 0.12, 0.14, 0.045, -0.05),
    # --- Boxy, flat-sided, flat-bellied main cabin ---
    (4.65, -1.41,  0.46, 0.98, 1.23, 0.96, 0.12, 0.14, 0.035, 0.00),
    (3.75, -1.41,  0.45, 1.00, 1.25, 0.98, 0.12, 0.14, 0.025, 0.00),
    (2.40, -1.41,  0.45, 1.00, 1.25, 0.98, 0.12, 0.14, 0.015, 0.00),
    (0.85, -1.41,  0.45, 0.98, 1.24, 0.96, 0.12, 0.14, 0.015, 0.00),
    (-0.55, -1.41, 0.45, 0.94, 1.21, 0.92, 0.13, 0.15, 0.015, 0.00),
    # Aft cabin transition into level-bottom / sloped-top tail boom
    (-1.05, -1.40,  0.42, 0.86, 1.14, 0.84, 0.14, 0.16, 0.015, 0.00),
    # --- Level-bottom, downward-sloped-top MH-60 tail boom ---
    (-1.80, -1.39,  0.18, 0.64, 0.90, 0.60, 0.18, 0.20, 0.02, 0.00),
    (-2.75, -1.36, -0.08, 0.44, 0.64, 0.40, 0.22, 0.24, 0.02, 0.00),
    (-3.95, -1.33, -0.33, 0.31, 0.46, 0.28, 0.24, 0.26, 0.02, 0.00),
    (-5.25, -1.29, -0.53, 0.22, 0.33, 0.20, 0.25, 0.26, 0.02, 0.00),
    (-6.35, -1.26, -0.65, 0.16, 0.23, 0.14, 0.26, 0.26, 0.015, 0.00),
    (-6.96, -1.24, -0.70, 0.12, 0.17, 0.10, 0.26, 0.26, 0.01, 0.00),
]


def station_profile_points(st):
    """Return 11 (x, y, z) points from top centerline (x=0) to bottom centerline (x=0)."""
    (
        y, z_bot, z_top, w_roof, w_max, w_belly,
        sh_f, lo_f, crown, sweep_y
    ) = st
    h = z_top - z_bot
    z_sh = z_top - h * sh_f
    z_lo = z_bot + h * lo_f
    z_mid_hi = z_sh - (z_sh - z_lo) * 0.30
    z_mid_lo = z_lo + (z_sh - z_lo) * 0.30

    # 11 points forming:
    #   0-2: flat/gently crowned roof (0=centerline, 1=mid-roof, 2=roof edge)
    #   3:   upper shoulder chine bevel
    #   4-6: flat vertical cabin side wall (upper, mid, lower)
    #   7:   lower chine bevel
    #   8-10: flat horizontal belly (8=belly edge, 9=mid-belly, 10=centerline)
    # Notice `sweep_y` sweeps outer windshield vertices slightly back in Y so
    # the 3 front windshield panes angle gently around the cockpit.
    raw = [
        (0.0,                        0.00, z_top + crown),
        (w_roof * 0.55,              0.08, z_top + crown * 0.65),
        (w_roof,                     0.45, z_top),
        (w_roof + (w_max - w_roof) * 0.68, 0.80, z_top - (z_top - z_sh) * 0.52),
        (w_max,                      1.00, z_sh),
        (w_max,                      1.00, z_mid_hi),
        (w_max,                      1.00, z_mid_lo),
        (w_max,                      0.95, z_lo),
        (w_belly + (w_max - w_belly) * 0.55, 0.60, z_bot + (z_lo - z_bot) * 0.28),
        (w_belly * 0.58,             0.18, z_bot),
        (0.0,                        0.00, z_bot),
    ]
    return [(x, y + sweep_y * sw, z) for (x, sw, z) in raw]


def cap_end_quads(bm, ring, y_bulge, flip=False):
    """Close an 11-vertex half-ring with all quads (no triangle fan pole!).

    Half-ring indices: 0 (top center) .. 5 (side mid) .. 10 (bottom center).
    Pairs top (0..4) with bottom (10..6) across an inner inset loop to X=0.
    """
    n = len(ring)  # 11
    mid_idx = n // 2  # 5
    # Create 4 inner vertices along X=0 (or slightly inset) to form clean quads
    # between top arc (0..5) and bottom arc (10..5).
    # Actually: connect ring[0..5] and ring[10..5] via an inset 5-vert center spine
    # at x=0 (for i=0) stepping smoothly to ring[mid_idx]:
    # Simpler & cleaner: add 4 intermediate vertices interpolating between
    # top/bottom pairs at x = 0.0 (for i=1..4, wait x must stay >=0; only centerline
    # stays at x=0 so Mirror welds cleanly!).
    # Let's place 5 center-line/inner-cap verts:
    #   c[0] at x=0 between ring[0] and ring[10] (actually ring[0] and ring[10] are already at x=0!)
    # Better: pair (ring[i], ring[n-1-i]) for i=1..4 by creating a single spine of
    # 4 vertices at mid-Z, X = 0.45 * ring[i].x, shifted slightly in Y by y_bulge!
    # Wait: the gap between ring[0], c[0], ring[10] also lies on X=0!
    # So c[0] at (0.0, avg_y + y_bulge, mid_z) lies strictly on X=0!
    c0 = bm.verts.new((
        0.0,
        0.5 * (ring[0].co.y + ring[10].co.y) + y_bulge,
        0.5 * (ring[0].co.z + ring[10].co.z),
    ))
    spine = [c0]
    for i in range(1, mid_idx):
        vt = ring[i].co
        vb = ring[n - 1 - i].co
        t = i / mid_idx
        x = 0.5 * (vt.x + vb.x) * (0.45 + 0.40 * t)
        # Smooth cosine falloff from X=0 so there is zero vertical ridge across mirror plane
        y = 0.5 * (vt.y + vb.y) + y_bulge * math.cos(t * math.pi * 0.5)
        z = 0.5 * (vt.z + vb.z)
        spine.append(bm.verts.new((x, y, z)))
    spine.append(ring[mid_idx])  # index 5 meets side mid-vertex

    # Build top quads (ring[i], ring[i+1], spine[i+1], spine[i])
    # and bottom quads (spine[i], spine[i+1], ring[n-2-i], ring[n-1-i])
    for i in range(mid_idx):
        top_q = [ring[i], ring[i + 1], spine[i + 1], spine[i]]
        bot_q = [spine[i], spine[i + 1], ring[n - 2 - i], ring[n - 1 - i]]
        # At i = mid_idx - 1, spine[mid_idx] == ring[mid_idx] == ring[n-1-mid_idx],
        # so collapse degenerate 4-vert to a clean 3-vert corner (1 tiny tri at outer corner,
        # zero pole on front center!)
        for poly in (top_q, bot_q):
            uniq = []
            for v in poly:
                if v not in uniq:
                    uniq.append(v)
            if len(uniq) >= 3:
                if flip:
                    uniq.reverse()
                bm.faces.new(uniq)


def build_half_fuselage(obj):
    if bpy.context.mode != "OBJECT":
        bpy.ops.object.mode_set(mode="OBJECT")

    bm = bmesh.new()
    rings = []

    for st in STATIONS:
        pts = station_profile_points(st)
        rings.append([bm.verts.new(p) for p in pts])

    prof_len = len(rings[0])
    for r in range(len(rings) - 1):
        r0 = rings[r]
        r1 = rings[r + 1]
        for i in range(prof_len - 1):
            bm.faces.new((r0[i], r0[i + 1], r1[i + 1], r1[i]))

    # Clean quad-grid nose cap (slightly domed forward) & tail cap
    cap_end_quads(bm, rings[0], y_bulge=0.07, flip=True)
    cap_end_quads(bm, rings[-1], y_bulge=-0.04, flip=False)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

    me = obj.data
    bm.to_mesh(me)
    bm.free()

    for poly in me.polygons:
        poly.use_smooth = True
    me.update()

    # Ensure clean Mirror + Subsurf modifiers
    mirror = next((m for m in obj.modifiers if m.type == "MIRROR"), None)
    if mirror is None:
        mirror = obj.modifiers.new("Mirror", "MIRROR")
    mirror.use_axis[0] = True
    mirror.use_axis[1] = False
    mirror.use_axis[2] = False
    mirror.use_clip = True
    mirror.use_mirror_merge = True
    mirror.merge_threshold = 0.002

    subsurf = next((m for m in obj.modifiers if m.type == "SUBSURF"), None)
    if subsurf is None:
        subsurf = obj.modifiers.new("Subdivision", "SUBSURF")
    subsurf.levels = 2
    subsurf.render_levels = 2


def get_or_create_material(name, base_color, roughness=0.55, metallic=0.05):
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


def add_quad(bm, pts):
    verts = [bm.verts.new(p) for p in pts]
    bm.faces.new(verts)


def build_windshield_panes(fuselage, mat_glass):
    """Create the 9 MH-60 Seahawk cockpit windows in the fuselage's local space:
      - 3 tall front windshield panes (left, center, right) on the raked front face
      - 2 top eyebrow panes flanking the doghouse nose
      - 2 tall side cockpit door windows on the flat vertical side walls
      - 2 lower chin/cheek windows wrapping the lower front-side nose corners
    """
    existing = bpy.data.objects.get("windshield_panes")
    if existing:
        bpy.data.objects.remove(existing, do_unlink=True)

    me = bpy.data.meshes.new("windshield_panes_mesh")
    obj = bpy.data.objects.new("windshield_panes", me)
    bpy.context.scene.collection.objects.link(obj)
    obj.location = fuselage.location.copy()
    obj.rotation_euler = fuselage.rotation_euler.copy()
    obj.scale = fuselage.scale.copy()

    bm = bmesh.new()

    # 1) Center front windshield pane (1 of 3 front panes)
    add_quad(bm, [
        (-0.27, 6.02, -0.24),
        ( 0.27, 6.02, -0.24),
        ( 0.25, 5.26,  0.37),
        (-0.25, 5.26,  0.37),
    ])

    for s in (-1.0, 1.0):
        # 2) Left & Right front windshield panes (2 & 3 of 3 front panes)
        add_quad(bm, [
            (s * 0.32, 6.01, -0.24),
            (s * 0.89, 5.88, -0.24),
            (s * 0.88, 5.14,  0.35),
            (s * 0.30, 5.25,  0.37),
        ])

        # 3) Top eyebrow windows (2 total — flanking the forward nose of `canopy`)
        add_quad(bm, [
            (s * 0.46, 5.14, 0.44),
            (s * 0.96, 5.04, 0.40),
            (s * 0.98, 4.54, 0.44),
            (s * 0.58, 4.60, 0.48),
        ])

        # 4) Side cockpit door windows (2 total — tall upright on flat side wall)
        add_quad(bm, [
            (s * 1.18, 5.60, -0.44),
            (s * 1.24, 4.68, -0.44),
            (s * 1.22, 4.68,  0.24),
            (s * 1.15, 5.16,  0.26),
        ])

        # 5) Lower chin/cheek windows (2 total — wrapping lower front-side nose corner)
        add_quad(bm, [
            (s * 0.68, 6.50, -0.96),
            (s * 1.04, 6.04, -0.98),
            (s * 1.08, 5.96, -0.54),
            (s * 0.74, 6.40, -0.52),
        ])

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()

    # Smooth shading per disconnected pane island gives clean specular highlights
    # across curved panes while keeping the perimeter edges razor-sharp.
    for poly in me.polygons:
        poly.use_smooth = True
    me.materials.append(mat_glass)
    me.update()

    # 1) SIMPLE subsurf adds interior grid vertices without rounding sharp corners.
    subsurf = obj.modifiers.new("Subdiv_Simple", "SUBSURF")
    subsurf.subdivision_type = "SIMPLE"
    subsurf.levels = 3
    subsurf.render_levels = 3

    # 2) SHRINKWRAP hugs the fuselage surface with a tiny offset to prevent z-fighting.
    sw = obj.modifiers.new("Shrinkwrap_Fuselage", "SHRINKWRAP")
    sw.target = fuselage
    sw.wrap_method = "NEAREST_SURFACEPOINT"
    sw.wrap_mode = "ABOVE_SURFACE"
    sw.offset = 0.010

    return obj


# Exact `canopy` (upper engine cowling/doghouse) adjustments so its front nose
# seats flush on the cockpit brow and its aft tail blends smoothly into the
# downward-sloped tail boom (world Y ~ -2.77, Z ~ -0.37..-0.26).
CANOPY_LOC_Z = -0.09361
CANOPY_VERT_OVERRIDES = {
    # Aft tail-blend ring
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
    """Apply the seated brow & aft tail-blend geometry to `canopy` (idempotent)."""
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
    """Mirror `intake` and `intake_cutout` across X=0 using `canopy` as mirror object."""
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


def main():
    bpy.ops.wm.open_mainfile(filepath=INPUT_BLEND)

    fuselage = bpy.data.objects.get("fuselage")
    if fuselage is None:
        raise RuntimeError("Object 'fuselage' not found in blend file.")

    build_half_fuselage(fuselage)
    blend_canopy_into_tail()
    mirror_intakes()

    # US Navy Haze Gray (low-vis matte/satin) & dark tinted cockpit glass
    mat_haze = get_or_create_material(
        "MAT_HazeGray", (0.45, 0.48, 0.50, 1.0), roughness=0.58, metallic=0.08
    )
    mat_glass = get_or_create_material(
        "MAT_Windshield", (0.03, 0.04, 0.06, 1.0), roughness=0.06, metallic=0.18
    )

    fuselage.data.materials.clear()
    fuselage.data.materials.append(mat_haze)

    # Match haze gray & smooth shading on upper doghouse (`canopy`) and `tail_pylon`
    for part_name in ("canopy", "tail_pylon"):
        part = bpy.data.objects.get(part_name)
        if part and part.type == "MESH":
            part.data.materials.clear()
            part.data.materials.append(mat_haze)
            for poly in part.data.polygons:
                poly.use_smooth = True

    panes = build_windshield_panes(fuselage, mat_glass)

    bpy.ops.wm.save_as_mainfile(filepath=OUTPUT_BLEND)
    print(f"Saved rebuilt fuselage to {OUTPUT_BLEND}")
    print(
        f"  fuselage: verts={len(fuselage.data.vertices)} "
        f"faces={len(fuselage.data.polygons)} "
        f"mods={[(m.type, getattr(m, 'levels', None)) for m in fuselage.modifiers]}"
    )
    print(
        f"  windshield_panes: verts={len(panes.data.vertices)} "
        f"faces={len(panes.data.polygons)}"
    )


if __name__ == "__main__":
    main()
