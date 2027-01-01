"""Build the MH-60R Maritime ASW Seahawk variant (`mh60_seahawk_maritime.blend`)
directly from the clean shared base (`mh60_seahawk_base.blend`).

Reads `mh60_seahawk_base.blend` without modifying it and adds:
  - Belly APS-153 circular maritime surface-search radar radome
  - Forward nose boom + gimballed AAS-44 FLIR/EO sensor turret
  - Relocated MH-60R forward-mounted dual-wheel tail gear (replaces far-aft MH-60S tail wheel)
  - Port & starboard weapons stub pylons + stowed Mk 54 lightweight ASW torpedo on port pylon
  - Port-side 25-tube (5x5) sonobuoy launcher array + port cabin operator window
  - Starboard closed cabin sliding door panel + overhead rescue hoist pod
  - Aft fuselage ESM/chaff teardrop blisters + tail-boom underside datalink dome & blade antennas
  - Matte-black exhaust shroud material on `exhaust_nozzles`

All new objects are parented cleanly to `mh60_root`.

Run with:
    blender --background --python tools/build_mh60_maritime.py
"""
import math
import os
import sys
import bpy
import bmesh
from mathutils import Vector
from PIL import Image, ImageDraw, ImageFont

TOOLS_DIR = os.path.dirname(os.path.abspath(__file__))
if TOOLS_DIR not in sys.path:
    sys.path.insert(0, TOOLS_DIR)

import add_mh60_landing_gear as gear_mod

INPUT_BLEND = "/home/ken/dev/subgame/mh60_seahawk_base.blend"
OUTPUT_BLEND = "/home/ken/dev/subgame/mh60_seahawk_maritime.blend"
DECAL_PNG = "/home/ken/dev/subgame/assets/aircraft/mh60_seahawk/mh60r_decals.png"

FONT_CANDIDATES = [
    "/usr/share/fonts/truetype/ibm-plex/IBMPlexSansCondensed-Bold.ttf",
    "/usr/share/fonts/truetype/liberation/LiberationSansNarrow-Bold.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSansCondensed-Bold.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
]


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


def parent_to_root(obj):
    root = bpy.data.objects.get("mh60_root")
    if root is None or obj is None or obj == root:
        return
    bpy.context.view_layer.update()
    wmat = obj.matrix_world.copy()
    obj.parent = root
    obj.matrix_parent_inverse = root.matrix_world.inverted()
    obj.matrix_world = wmat


def add_box(bm, x0, x1, y0, y1, z0, z1, mat_idx=0, smooth=False):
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
        (0, 3, 2, 1),
        (4, 5, 6, 7),
        (0, 1, 5, 4),
        (2, 3, 7, 6),
        (1, 2, 6, 5),
        (3, 0, 4, 7),
    ]
    for q in quads:
        f = bm.faces.new([verts[i] for i in q])
        f.material_index = mat_idx
        f.smooth = smooth


def add_revolved_z(bm, cx, cy, profile_rz, segs=32, mat_idx=0):
    """Revolve (radius, z) profile around vertical Z axis at (cx, cy)."""
    rings = []
    for rad, z in profile_rz:
        r = max(rad, 1e-4)
        ring = []
        for i in range(segs):
            ang = 2.0 * math.pi * i / segs
            ring.append(bm.verts.new((cx + r * math.cos(ang), cy + r * math.sin(ang), z)))
        rings.append(ring)
    for k in range(len(rings) - 1):
        r0, r1 = rings[k], rings[k + 1]
        for i in range(segs):
            ni = (i + 1) % segs
            f = bm.faces.new((r0[i], r0[ni], r1[ni], r1[i]))
            f.material_index = mat_idx
            f.smooth = True


def add_revolved_y(bm, cx, cz, profile_ry, segs=24, mat_idx=0):
    """Revolve (radius, y) profile around longitudinal Y axis at (cx, cz)."""
    rings = []
    for rad, y in profile_ry:
        r = max(rad, 1e-4)
        ring = []
        for i in range(segs):
            ang = 2.0 * math.pi * i / segs
            ring.append(bm.verts.new((cx + r * math.cos(ang), y, cz + r * math.sin(ang))))
        rings.append(ring)
    for k in range(len(rings) - 1):
        r0, r1 = rings[k], rings[k + 1]
        for i in range(segs):
            ni = (i + 1) % segs
            f = bm.faces.new((r0[i], r0[ni], r1[ni], r1[i]))
            f.material_index = mat_idx
            f.smooth = True


def make_mesh_object(name, bm, materials):
    existing = bpy.data.objects.get(name)
    if existing:
        bpy.data.objects.remove(existing, do_unlink=True)
    me = bpy.data.meshes.new(f"{name}_mesh")
    obj = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(obj)
    for m in materials:
        me.materials.append(m)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=0.002)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    me.update()
    parent_to_root(obj)
    return obj


# =============================================================================
# 1) BELLY APS-153 MARITIME RADAR RADOME
# =============================================================================
def build_radar_radome(mat_haze, mat_radome):
    bm = bmesh.new()
    # Large circular pancake radome under forward cabin/cockpit belly (Y ~ 5.30)
    # Belly sits at Z = -1.444; radome drops cleanly to Z = -1.76
    profile = [
        (0.001, -1.76),
        (0.45,  -1.755),
        (0.76,  -1.73),
        (0.86,  -1.69),
        (0.90,  -1.62),
        (0.90,  -1.48),
        (0.84,  -1.36),  # embedded cleanly into flat belly
        (0.001, -1.36),
    ]
    add_revolved_z(bm, 0.0, 5.25, profile, segs=36, mat_idx=0)
    return make_mesh_object("maritime_radar_dome", bm, [mat_radome, mat_haze])


# =============================================================================
# 2) NOSE AAS-44 FLIR / EO SENSOR TURRET & FORWARD BOOM
# =============================================================================
def build_flir_turret(mat_haze, mat_dark, mat_glass):
    bm = bmesh.new()

    # Forward support tray / mount extending from the blunt nose tip (Y = 7.25 .. 8.38)
    # Lower avionics box under nose tip
    add_box(bm, -0.22, 0.22, 7.15, 7.92, -1.26, -0.96, mat_idx=0)
    # Slim horizontal forward boom tray supporting the FLIR gimbal
    add_box(bm, -0.18, 0.18, 7.45, 8.38, -1.06, -0.95, mat_idx=1)
    # Support collar / pedestal ring under the turret ball
    add_revolved_z(
        bm, 0.0, 8.12,
        [(0.001, -0.96), (0.16, -0.96), (0.17, -0.88), (0.13, -0.82), (0.001, -0.82)],
        segs=20, mat_idx=1,
    )

    # Gimballed spherical AAS-44 FLIR sensor ball centered at (0.0, 8.12, -0.66)
    cx, cy, cz, rad = 0.0, 8.12, -0.66, 0.23
    gear_mod.add_ellipsoid(bm, (cx, cy, cz), (rad, rad, rad), segs_u=24, segs_v=16, mat_idx=0)
    # Left & right gimbal yoke cheeks cradling the ball
    for s in (-1.0, 1.0):
        gear_mod.add_cylinder_between(
            bm, (s * 0.20, cy, -0.94), (s * 0.24, cy, -0.66), 0.042, 0.045, segs=12, mat_idx=0
        )
        gear_mod.add_ellipsoid(bm, (s * 0.24, cy, -0.66), (0.04, 0.07, 0.07), segs_u=10, segs_v=8, mat_idx=1)

    # Dark optical sensor window apertures on front face of FLIR ball
    # Main large IR lens (port-front)
    gear_mod.add_cylinder_between(
        bm, (-0.07, cy + 0.15, cz - 0.01), (-0.07, cy + 0.235, cz - 0.01),
        0.075, 0.072, segs=16, mat_idx=2,
    )
    # Secondary EO / laser designator lens (starboard-front)
    gear_mod.add_cylinder_between(
        bm, (0.09, cy + 0.15, cz + 0.03), (0.09, cy + 0.225, cz + 0.03),
        0.048, 0.046, segs=14, mat_idx=2,
    )
    # Small lower laser rangefinder window
    gear_mod.add_cylinder_between(
        bm, (0.08, cy + 0.14, cz - 0.08), (0.08, cy + 0.215, cz - 0.08),
        0.034, 0.032, segs=12, mat_idx=2,
    )

    obj = make_mesh_object("maritime_flir_turret", bm, [mat_haze, mat_dark, mat_glass])
    bev = obj.modifiers.new("Bevel", "BEVEL")
    bev.width = 0.014
    bev.segments = 2
    bev.limit_method = "ANGLE"
    return obj


# =============================================================================
# 3) RELOCATED MH-60R FORWARD DUAL-WHEEL TAIL GEAR
# =============================================================================
def replace_tail_gear_with_mh60r_dual(mat_haze, mat_chrome, mat_dark, mat_rubber, mat_rim):
    """Remove the far-aft MH-60S tail wheel & tail strut, and install the
    authentic MH-60R forward-mounted dual-wheel deck-landing tail gear under
    the aft cabin transition (Y = -1.35)."""
    # Remove far-aft single `wheel_tail`
    old_w = bpy.data.objects.get("wheel_tail")
    if old_w:
        bpy.data.objects.remove(old_w, do_unlink=True)

    # Remove only the aft tail-strut faces (Y < -2.0) from `landing_gear_struts`,
    # keeping both main landing gear assemblies completely intact!
    struts = bpy.data.objects.get("landing_gear_struts")
    if struts and struts.type == "MESH":
        bm = bmesh.new()
        bm.from_mesh(struts.data)
        to_del = [v for v in bm.verts if v.co.y < -2.0]
        if to_del:
            bmesh.ops.delete(bm, geom=to_del, context="VERTS")
        bm.to_mesh(struts.data)
        bm.free()
        struts.data.update()

    # Build the MH-60R forward dual-wheel tail gear assembly at Y = -1.35
    bm = bmesh.new()
    y_mount = -1.20
    y_axle  = -1.42
    z_belly = -1.38
    z_axle  = -2.04

    # Underside streamlined mounting collar embedded into aft cabin belly
    gear_mod.add_ellipsoid(bm, (0.0, y_mount, z_belly), (0.14, 0.28, 0.12), mat_idx=0)
    # Upper outer shock cylinder (angled slightly aft)
    gear_mod.add_cylinder_between(
        bm, (0.0, y_mount, z_belly + 0.04), (0.0, -1.32, -1.76), 0.068, 0.060, segs=16, mat_idx=0
    )
    # Lower chrome oleo piston
    gear_mod.add_cylinder_between(
        bm, (0.0, -1.32, -1.74), (0.0, y_axle, z_axle + 0.04), 0.042, 0.042, segs=14, mat_idx=1
    )
    # Aft scissor torque link
    gear_mod.add_cylinder_between(bm, (0.0, -1.35, -1.68), (0.0, -1.52, -1.80), 0.018, 0.018, segs=8, mat_idx=2)
    gear_mod.add_cylinder_between(bm, (0.0, -1.52, -1.80), (0.0, -1.43, -1.96), 0.018, 0.018, segs=8, mat_idx=2)
    # Dual-wheel axle yoke hub & horizontal cross-axle spanning both tail tires
    gear_mod.add_ellipsoid(bm, (0.0, y_axle, z_axle), (0.075, 0.075, 0.075), segs_u=12, segs_v=8, mat_idx=2)
    gear_mod.add_cylinder_between(
        bm, (-0.18, y_axle, z_axle), (0.18, y_axle, z_axle), 0.032, 0.032, segs=12, mat_idx=2
    )

    tail_strut = make_mesh_object("maritime_tail_gear_strut", bm, [mat_haze, mat_chrome, mat_dark])

    # Twin side-by-side tail wheels (MH-60R signature dual tailwheel!)
    w_tl = gear_mod.build_wheel_object(
        "wheel_tail_L", (-0.145, y_axle, z_axle),
        radius=0.21, width=0.11, mat_rubber=mat_rubber, mat_rim=mat_rim, mat_dark=mat_dark,
    )
    w_tr = gear_mod.build_wheel_object(
        "wheel_tail_R", (0.145, y_axle, z_axle),
        radius=0.21, width=0.11, mat_rubber=mat_rubber, mat_rim=mat_rim, mat_dark=mat_dark,
    )
    parent_to_root(w_tl)
    parent_to_root(w_tr)
    return tail_strut, w_tl, w_tr


# =============================================================================
# 4) WEAPONS STUB PYLONS + PORT STOWED MK 54 LIGHTWEIGHT ASW TORPEDO
# =============================================================================
def build_pylons_and_torpedo(mat_haze, mat_dark, mat_torp_body, mat_torp_nose):
    # --- Weapons stub pylons (port & starboard, mounted low behind main gear) ---
    bm_p = bmesh.new()
    for s in (-1.0, 1.0):
        # Tapered aerodynamic stub wing fairing projecting outboard from lower cabin
        # Root at X = ±1.18 (inside hull), tip at X = ±1.62
        y_f, y_a = 3.05, 1.95
        z_mid = -1.04
        # Build streamlined airfoil-like cross-section loft from root to tip
        stations = [
            (s * 1.16, y_f + 0.08, y_a - 0.08, z_mid - 0.11, z_mid + 0.11),
            (s * 1.44, y_f,        y_a,        z_mid - 0.085, z_mid + 0.085),
            (s * 1.62, y_f - 0.14, y_a + 0.14, z_mid - 0.055, z_mid + 0.055),
        ]
        rings = []
        for (x, yf, ya, zb, zt) in stations:
            ym = 0.5 * (yf + ya)
            zm = 0.5 * (zb + zt)
            pts = [
                (x, yf, zm),
                (x, ym + (yf - ym) * 0.45, zt),
                (x, ym - (ym - ya) * 0.45, zt - 0.01),
                (x, ya, zm),
                (x, ym - (ym - ya) * 0.45, zb + 0.01),
                (x, ym + (yf - ym) * 0.45, zb),
            ]
            if s < 0:
                pts.reverse()
            rings.append([bm_p.verts.new(p) for p in pts])
        plen = len(rings[0])
        for r in range(len(rings) - 1):
            for i in range(plen):
                ni = (i + 1) % plen
                f = bm_p.faces.new((rings[r][i], rings[r][ni], rings[r + 1][ni], rings[r + 1][i]))
                f.material_index = 0
                f.smooth = True
        bm_p.faces.new(list(reversed(rings[0]))).material_index = 0
        bm_p.faces.new(rings[-1]).material_index = 0

        # BRU-14 ejector rack under pylon tip
        add_box(bm_p, min(s * 1.46, s * 1.56), max(s * 1.46, s * 1.56), 2.10, 2.95, -1.22, -1.10, mat_idx=1)

    pylons = make_mesh_object("maritime_weapons_pylons", bm_p, [mat_haze, mat_dark])

    # --- Stowed Mk 54 lightweight ASW torpedo on PORT (-X) stub pylon ---
    # Real Mk 54: ~2.72 m long, 0.324 m dia (r = 0.162 m), mounted cleanly under port pylon
    bm_t = bmesh.new()
    tx, tz = -1.52, -1.34
    # Nose dome (front +Y = 3.15) -> cylindrical body -> tapered tail cone (aft -Y = 0.38)
    torp_profile = [
        (0.001, 3.18),
        (0.075, 3.16),
        (0.130, 3.10),
        (0.158, 3.00),
        (0.162, 2.86),
        (0.162, 1.05),
        (0.135, 0.72),
        (0.088, 0.48),
        (0.040, 0.38),
        (0.001, 0.36),
    ]
    add_revolved_y(bm_t, tx, tz, torp_profile, segs=24, mat_idx=0)
    # Assign darker nose acoustic dome material to front 4 rings (Y > 2.95)
    for f in bm_t.faces:
        if f.calc_center_median().y > 2.96:
            f.material_index = 1

    # Tail shroud ring + 4 cruciform tail fins at Y = 0.44 .. 0.62
    add_revolved_y(
        bm_t, tx, tz,
        [(0.142, 0.62), (0.150, 0.62), (0.150, 0.44), (0.142, 0.44), (0.142, 0.62)],
        segs=20, mat_idx=1,
    )
    add_box(bm_t, tx - 0.145, tx + 0.145, 0.44, 0.62, tz - 0.012, tz + 0.012, mat_idx=1)
    add_box(bm_t, tx - 0.012, tx + 0.012, 0.44, 0.62, tz - 0.145, tz + 0.145, mat_idx=1)

    torpedo = make_mesh_object("maritime_torpedo_L", bm_t, [mat_torp_body, mat_torp_nose])
    return pylons, torpedo


# =============================================================================
# 5) PORT SONOBUOY LAUNCHER (25-TUBE) + PORT OPERATOR WINDOW + STBD DOOR & HOIST
# =============================================================================
def build_cabin_mission_fit(mat_haze, mat_dark, mat_glass):
    bm = bmesh.new()

    # 1) Port (-X) large square-ish ASW operator cabin window (X ~ -1.255, Y = 2.05 .. 2.95)
    add_box(bm, -1.268, -1.230, 2.02, 2.98, -0.70, 0.14, mat_idx=1)  # slim dark frame
    add_box(bm, -1.274, -1.255, 2.06, 2.94, -0.66, 0.10, mat_idx=2)  # tinted glass pane

    # 2) Port (-X) 25-tube (5x5) pneumatic sonobuoy launcher plate (Y = 0.88 .. 1.82)
    add_box(bm, -1.268, -1.225, 0.84, 1.86, -0.72, 0.08, mat_idx=0)  # raised mounting plate
    # 5 columns x 5 rows of recessed dark circular sonobuoy launch ports
    for col in range(5):
        py = 0.96 + col * 0.195
        for row in range(5):
            pz = -0.60 + row * 0.145
            gear_mod.add_cylinder_between(
                bm, (-1.245, py, pz), (-1.275, py, pz), 0.048, 0.048, segs=12, mat_idx=1
            )

    # 3) Starboard (+X) closed sliding cabin door panel outline + window + flush guide tracks
    add_box(bm, 1.235, 1.272, 0.95, 2.80, -1.16, 0.18, mat_idx=0)   # closed sliding door slab
    add_box(bm, 1.265, 1.280, 1.98, 2.66, -0.52, 0.08, mat_idx=2)   # door window
    add_box(bm, 1.225, 1.280, -0.25, 2.85, 0.19, 0.23, mat_idx=1)   # upper slide track (flush on flat cabin)
    add_box(bm, 1.225, 1.280, -0.25, 2.85, -1.21, -1.17, mat_idx=1) # lower slide track

    # 4) Starboard (+X) overhead external rescue hoist pod above starboard cabin door
    gear_mod.add_cylinder_between(
        bm, (1.36, 2.05, 0.12), (1.36, 2.82, 0.12), 0.13, 0.12, segs=16, mat_idx=0
    )
    gear_mod.add_ellipsoid(bm, (1.36, 2.82, 0.12), (0.12, 0.14, 0.12), segs_u=12, segs_v=10, mat_idx=0)
    gear_mod.add_ellipsoid(bm, (1.36, 2.05, 0.12), (0.13, 0.12, 0.13), segs_u=12, segs_v=10, mat_idx=1)
    # Hoist mounting arm into upper fuselage shoulder
    add_box(bm, 1.05, 1.36, 2.24, 2.62, 0.05, 0.19, mat_idx=1)

    return make_mesh_object("maritime_mission_panels", bm, [mat_haze, mat_dark, mat_glass])


# =============================================================================
# 6) AFT ESM/CHAFF BLISTERS + TAIL BOOM DATALINK DOME & ANTENNAS
# =============================================================================
def build_fairings_and_antennas(mat_haze, mat_dark):
    bm = bmesh.new()

    # 1) Iconic aft-cabin side teardrop ESM / chaff-flare blisters (port & starboard)
    #    Visible directly aft of the US Navy star insignia in both MH-60R photos!
    for s in (-1.0, 1.0):
        # Upper-mid aft cabin ESM / decoy fairing pod (Y ~ -0.75)
        gear_mod.add_ellipsoid(
            bm, (s * 1.02, -0.72, -0.44), (0.24, 0.56, 0.22), segs_u=18, segs_v=12, mat_idx=0
        )
        # Forward small ESM cheek fairing on lower nose behind FLIR (Y ~ 6.45)
        gear_mod.add_ellipsoid(
            bm, (s * 0.92, 6.42, -0.96), (0.12, 0.34, 0.12), segs_u=14, segs_v=10, mat_idx=0
        )

    # 2) Underside tail-boom spherical SATCOM / Hawklink datalink radome (Y ~ -3.55)
    gear_mod.add_ellipsoid(bm, (0.0, -3.55, -1.42), (0.17, 0.20, 0.20), segs_u=16, segs_v=12, mat_idx=0)
    # Small cylindrical collar joining dome to tail boom belly
    gear_mod.add_cylinder_between(bm, (0.0, -3.55, -1.38), (0.0, -3.55, -1.28), 0.15, 0.16, segs=14, mat_idx=0)

    # 3) Tail-boom underside UHF/VHF blade antennas (Y = -2.45 and -4.25)
    for ay, h in ((-2.45, 0.26), (-4.25, 0.20)):
        add_box(bm, -0.018, 0.018, ay - 0.12, ay + 0.08, -1.36 - h, -1.28, mat_idx=0)

    # 4) Subtle upper spine antenna fairing running down the top of the tail boom
    add_box(bm, -0.04, 0.04, -5.20, -2.10, -0.58, -0.48, mat_idx=1)

    return make_mesh_object("maritime_fairings_antennas", bm, [mat_haze, mat_dark])


def load_font(size):
    for fp in FONT_CANDIDATES:
        if os.path.exists(fp):
            return ImageFont.truetype(fp, size)
    return ImageFont.load_default()


def generate_navy_decal_atlas(path):
    """Generate a crisp 2048x1024 transparent PNG atlas of US Navy low-vis
    MH-60R tactical markings (FS 36118 dark gunship gray):
      - Top-left     (u: 0.0..0.5, v: 0.5..1.0): bold 'NAVY' tail-boom stencil
      - Top-right    (u: 0.5..1.0, v: 0.5..1.0): US low-vis Star-and-Bar national insignia
      - Bottom-left  (u: 0.0..0.5, v: 0.0..0.5): tail pylon code 'HN'
      - Bottom-right (u: 0.5..1.0, v: 0.0..0.5): aft tail-boom BuNo '166552'
    """
    os.makedirs(os.path.dirname(path), exist_ok=True)
    W, H = 2048, 1024
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)

    # Low-vis US Navy tactical dark gray (FS 36118)
    ink = (42, 47, 53, 240)

    def draw_centered_text(text, cx, cy, size, tracking=0):
        font = load_font(size)
        if tracking == 0:
            bbox = draw.textbbox((0, 0), text, font=font)
            tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
            draw.text((cx - tw / 2 - bbox[0], cy - th / 2 - bbox[1]), text, fill=ink, font=font)
        else:
            widths = []
            max_h = 0
            y_off = 0
            for ch in text:
                bb = draw.textbbox((0, 0), ch, font=font)
                widths.append((bb[2] - bb[0], bb[0], bb[1], bb[3] - bb[1]))
                max_h = max(max_h, bb[3] - bb[1])
                y_off = bb[1]
            total_w = sum(w[0] for w in widths) + tracking * (len(text) - 1)
            x = cx - total_w / 2
            y = cy - max_h / 2 - y_off
            for ch, (cw, bx0, _, _) in zip(text, widths):
                draw.text((x - bx0, y), ch, fill=ink, font=font)
                x += cw + tracking

    # 1) Top-left (PIL y: 0..512 -> Blender UV v: 0.5..1.0): bold "NAVY"
    draw_centered_text("NAVY", 512, 256, size=310, tracking=28)

    # 2) Top-right (PIL y: 0..512 -> Blender UV v: 0.5..1.0): US Low-Vis Star & Bar
    scx, scy = 1536, 256
    R_outer = 148
    R_ring = 166
    bar_w = 240
    bar_h = 98
    bar_stroke = 24

    # Left & right horizontal wing bars (low-vis outline + center stripe)
    for side in (-1, 1):
        x0 = scx + side * (R_ring - 16)
        x1 = scx + side * (R_ring - 16 + bar_w)
        xa, xb = min(x0, x1), max(x0, x1)
        # Outer bar outline
        draw.rectangle([xa, scy - bar_h // 2, xb, scy + bar_h // 2], outline=ink, width=bar_stroke)
        # Inner tactical center stripe
        draw.rectangle([xa + bar_stroke, scy - 12, xb - bar_stroke, scy + 12], fill=ink)

    # Circular insignia border ring (clear interior behind ring first so bars don't overlap)
    draw.ellipse([scx - R_ring, scy - R_ring, scx + R_ring, scy + R_ring], fill=(0, 0, 0, 0))
    draw.ellipse([scx - R_ring, scy - R_ring, scx + R_ring, scy + R_ring], outline=ink, width=26)

    # 5-pointed star inside circle
    star_pts = []
    r_in = R_outer * 0.382
    for i in range(10):
        ang = -math.pi / 2 + i * (math.pi / 5)
        r = (R_outer - 14) if i % 2 == 0 else r_in
        star_pts.append((scx + r * math.cos(ang), scy + r * math.sin(ang)))
    draw.polygon(star_pts, fill=ink)

    # 3) Bottom-left (PIL y: 512..1024 -> Blender UV v: 0.0..0.5): Tail Pylon "HN"
    draw_centered_text("HN", 512, 768, size=310, tracking=16)

    # 4) Bottom-right (PIL y: 512..1024 -> Blender UV v: 0.0..0.5): Aft BuNo "166552"
    draw_centered_text("166552", 1536, 768, size=185, tracking=10)

    img.save(path)
    return path


def create_decal_material(png_path):
    """Create alpha-blended PBR material using the packed Navy decal atlas."""
    mat = bpy.data.materials.get("MAT_NavyDecals")
    if mat is None:
        mat = bpy.data.materials.new("MAT_NavyDecals")
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    tex = nt.nodes.new("ShaderNodeTexImage")

    img = bpy.data.images.load(png_path, check_existing=True)
    img.reload()
    img.pack()
    tex.image = img

    bsdf.inputs["Roughness"].default_value = 0.62
    bsdf.inputs["Metallic"].default_value = 0.05

    nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(tex.outputs["Alpha"], bsdf.inputs["Alpha"])
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])

    # Ensure clean alpha transparency in Blender 4/5 EEVEE & Material Preview
    if hasattr(mat, "blend_method"):
        mat.blend_method = "BLEND"
    mat.diffuse_color = (0.16, 0.18, 0.21, 1.0)
    return mat


def add_uv_decal_quad(bm, uv_layer, pts_bl_br_tr_tl, u0, u1, v0, v1):
    """Add a quad (BL, BR, TR, TL) with exact UV rectangle (u0..u1, v0..v1)."""
    verts = [bm.verts.new(p) for p in pts_bl_br_tr_tl]
    f = bm.faces.new(verts)
    f.smooth = True
    uvs = [(u0, v0), (u1, v0), (u1, v1), (u0, v1)]
    for loop, uv in zip(f.loops, uvs):
        loop[uv_layer].uv = uv


def build_navy_decals(fuselage, tail_pylon, mat_decal):
    """Build shrinkwrapped, UV-mapped low-vis US Navy decal quads for:
      - Port & starboard tail-boom 'NAVY'
      - Port & starboard aft-cabin US Star-and-Bar national insignia
      - Port & starboard aft tail-boom BuNo '166552'
      - Port & starboard tail-pylon code 'HN'
    Left-to-right reading direction is preserved on BOTH port and starboard sides.
    """
    # --- 1) Fuselage decals (Shrinkwrapped onto `fuselage`) ---
    bm_f = bmesh.new()
    uv_f = bm_f.loops.layers.uv.new("UVMap")

    # Helper: for a decal on side `s` (-1 = port, +1 = starboard):
    # Looking at PORT (-X) from outside: left = forward (+Y), right = aft (-Y).
    # Looking at STBD (+X) from outside: left = aft (-Y),     right = forward (+Y).
    def add_side_decal(bm, uv_l, s, x_fwd, x_aft, y_fwd, y_aft, z_bot, z_top, u0, u1, v0, v1):
        if s < 0:
            # Port (-X): BL = fwd-bot, BR = aft-bot, TR = aft-top, TL = fwd-top
            pts = [
                (s * x_fwd, y_fwd, z_bot),
                (s * x_aft, y_aft, z_bot),
                (s * x_aft, y_aft, z_top),
                (s * x_fwd, y_fwd, z_top),
            ]
        else:
            # Starboard (+X): BL = aft-bot, BR = fwd-bot, TR = fwd-top, TL = aft-top
            pts = [
                (s * x_aft, y_aft, z_bot),
                (s * x_fwd, y_fwd, z_bot),
                (s * x_fwd, y_fwd, z_top),
                (s * x_aft, y_aft, z_top),
            ]
        add_uv_decal_quad(bm, uv_l, pts, u0, u1, v0, v1)

    for s in (-1.0, 1.0):
        # Bold "NAVY" along both sides of the tail boom (u: 0..0.5, v: 0.5..1.0)
        add_side_decal(
            bm_f, uv_f, s,
            x_fwd=0.69, x_aft=0.49,
            y_fwd=-1.95, y_aft=-3.45,
            z_bot=-1.18, z_top=-0.68,
            u0=0.02, u1=0.48, v0=0.52, v1=0.98,
        )
        # US Low-Vis Star-and-Bar on aft cabin ahead of ESM blister (u: 0.5..1.0, v: 0.5..1.0)
        add_side_decal(
            bm_f, uv_f, s,
            x_fwd=1.24, x_aft=1.18,
            y_fwd=0.64, y_aft=-0.16,
            z_bot=-0.52, z_top=-0.06,
            u0=0.52, u1=0.98, v0=0.52, v1=0.98,
        )
        # Aft Bureau Number "166552" (u: 0.5..1.0, v: 0.0..0.5)
        add_side_decal(
            bm_f, uv_f, s,
            x_fwd=0.43, x_aft=0.34,
            y_fwd=-3.85, y_aft=-4.65,
            z_bot=-1.14, z_top=-0.92,
            u0=0.52, u1=0.98, v0=0.02, v1=0.48,
        )

    fus_decals = make_mesh_object("maritime_decals_fuselage", bm_f, [mat_decal])
    sub_f = fus_decals.modifiers.new("Subdiv_Simple", "SUBSURF")
    sub_f.subdivision_type = "SIMPLE"
    sub_f.levels = 2
    sub_f.render_levels = 2
    sw_f = fus_decals.modifiers.new("Shrinkwrap_Fuselage", "SHRINKWRAP")
    sw_f.target = fuselage
    sw_f.wrap_method = "NEAREST_SURFACEPOINT"
    sw_f.wrap_mode = "ABOVE_SURFACE"
    sw_f.offset = 0.008

    # --- 2) Tail Pylon decals ("HN" on both sides of `tail_pylon`) ---
    bm_p = bmesh.new()
    uv_p = bm_p.loops.layers.uv.new("UVMap")
    for s in (-1.0, 1.0):
        # Pylon rakes aft as Z rises: follow rake lightly so "HN" sits centered on fin
        if s < 0:
            pts = [
                (-0.075, -5.82, 0.16),
                (-0.075, -6.38, 0.16),
                (-0.075, -6.66, 0.72),
                (-0.075, -6.10, 0.72),
            ]
        else:
            pts = [
                ( 0.075, -6.38, 0.16),
                ( 0.075, -5.82, 0.16),
                ( 0.075, -6.10, 0.72),
                ( 0.075, -6.66, 0.72),
            ]
        add_uv_decal_quad(bm_p, uv_p, pts, 0.02, 0.48, 0.02, 0.48)

    pylon_decals = make_mesh_object("maritime_decals_pylon", bm_p, [mat_decal])
    sub_p = pylon_decals.modifiers.new("Subdiv_Simple", "SUBSURF")
    sub_p.subdivision_type = "SIMPLE"
    sub_p.levels = 2
    sub_p.render_levels = 2
    if tail_pylon is not None:
        sw_p = pylon_decals.modifiers.new("Shrinkwrap_Pylon", "SHRINKWRAP")
        sw_p.target = tail_pylon
        sw_p.wrap_method = "NEAREST_SURFACEPOINT"
        sw_p.wrap_mode = "ABOVE_SURFACE"
        sw_p.offset = 0.006

    return fus_decals, pylon_decals


def color_all_maritime_parts(
    mat_haze, mat_tps_upper, mat_blade, mat_hub, mat_exh_shroud, mat_exh_cavity
):
    """Ensure every single airframe, rotor, intake, and exhaust mesh has its
    appropriate US Navy MH-60R TPS material (no uncolored default-white meshes)."""
    def set_single_mat(name, mat):
        obj = bpy.data.objects.get(name)
        if obj and obj.type == "MESH":
            obj.data.materials.clear()
            obj.data.materials.append(mat)
            for p in obj.data.polygons:
                p.material_index = 0

    # Authentic US Navy two-tone TPS countershading:
    # FS 36320 Dark Compass Ghost Gray on upper cowling (`canopy`) & `tail_pylon`
    for n in ("canopy", "tail_pylon"):
        set_single_mat(n, mat_tps_upper)

    # FS 36375 Light Compass Ghost Gray on main fuselage, tail stabilator, tail gearbox
    for n in ("fuselage", "tail_planes", "tail_rotor_base"):
        set_single_mat(n, mat_haze)

    # Main & tail rotor blades -> dark matte composite charcoal
    for n in ("blade", "tail_roto_blade"):
        set_single_mat(n, mat_blade)

    # Rotor hubs, mast, swashplate, rotor cap -> dark metallic gunmetal
    for n in ("main_rotor_shaft", "rotor_cap", "Cylinder.001", "aft_rotor"):
        set_single_mat(n, mat_hub)

    # Turbine intakes -> upper TPS gray outer lip + pitch-dark turbine throat/cone
    intake = bpy.data.objects.get("intake")
    if intake and intake.type == "MESH":
        intake.data.materials.clear()
        intake.data.materials.append(mat_tps_upper)   # slot 0 (outer housing)
        intake.data.materials.append(mat_exh_cavity)  # slot 1 (dark intake interior)
        for p in intake.data.polygons:
            p.material_index = min(p.material_index, 1)

    # HIRSS exhaust nozzles -> matte-black shroud + pitch-dark diffuser cavity
    exh = bpy.data.objects.get("exhaust_nozzles")
    if exh and exh.type == "MESH":
        exh.data.materials.clear()
        exh.data.materials.append(mat_exh_shroud)
        exh.data.materials.append(mat_exh_cavity)
        for p in exh.data.polygons:
            p.material_index = 0


def main():
    bpy.ops.wm.open_mainfile(filepath=INPUT_BLEND)

    fuselage = bpy.data.objects.get("fuselage")
    if fuselage is None:
        raise RuntimeError("Object 'fuselage' not found in base blend.")
    tail_pylon = bpy.data.objects.get("tail_pylon")

    # Authentic US Navy MH-60R TPS materials in true LINEAR RGB:
    # FS 36375 Light Compass Ghost Gray (sRGB ~#96A0A7 -> linear ~0.29, 0.325, 0.355)
    mat_haze = get_or_create_material(
        "MAT_HazeGray", (0.29, 0.325, 0.355, 1.0), roughness=0.60, metallic=0.06
    )
    # FS 36320 Dark Compass Ghost Gray (upper cowling/pylon TPS countershading)
    mat_tps_upper = get_or_create_material(
        "MAT_TPSUpper", (0.22, 0.25, 0.28, 1.0), roughness=0.60, metallic=0.06
    )
    mat_radome = get_or_create_material(
        "MAT_MaritimeRadome", (0.19, 0.215, 0.24, 1.0), roughness=0.54, metallic=0.05
    )
    mat_blade = get_or_create_material(
        "MAT_RotorBlade", (0.055, 0.060, 0.065, 1.0), roughness=0.50, metallic=0.16
    )
    mat_hub = get_or_create_material(
        "MAT_RotorHub", (0.09, 0.095, 0.105, 1.0), roughness=0.38, metallic=0.65
    )
    mat_dark = get_or_create_material(
        "MAT_GearHardware", (0.08, 0.085, 0.095, 1.0), roughness=0.46, metallic=0.55
    )
    mat_glass = get_or_create_material(
        "MAT_Windshield", (0.015, 0.022, 0.035, 1.0), roughness=0.06, metallic=0.18
    )
    mat_rubber = get_or_create_material(
        "MAT_TireRubber", (0.025, 0.027, 0.030, 1.0), roughness=0.86, metallic=0.02
    )
    mat_rim = get_or_create_material(
        "MAT_WheelRim", (0.22, 0.24, 0.26, 1.0), roughness=0.35, metallic=0.65
    )
    mat_chrome = get_or_create_material(
        "MAT_ChromeStrut", (0.80, 0.82, 0.85, 1.0), roughness=0.10, metallic=0.95
    )
    mat_torp_body = get_or_create_material(
        "MAT_TorpedoBody", (0.16, 0.19, 0.18, 1.0), roughness=0.44, metallic=0.28
    )
    mat_torp_nose = get_or_create_material(
        "MAT_TorpedoNose", (0.045, 0.050, 0.055, 1.0), roughness=0.36, metallic=0.40
    )
    mat_exh_shroud = get_or_create_material(
        "MAT_ExhaustShroud", (0.025, 0.027, 0.030, 1.0), roughness=0.54, metallic=0.32
    )
    mat_exh_cavity = get_or_create_material(
        "MAT_ExhaustCavity", (0.008, 0.008, 0.010, 1.0), roughness=0.92, metallic=0.05
    )

    build_radar_radome(mat_haze, mat_radome)
    build_flir_turret(mat_haze, mat_dark, mat_glass)
    replace_tail_gear_with_mh60r_dual(mat_haze, mat_chrome, mat_dark, mat_rubber, mat_rim)
    build_pylons_and_torpedo(mat_haze, mat_dark, mat_torp_body, mat_torp_nose)
    build_cabin_mission_fit(mat_haze, mat_dark, mat_glass)
    build_fairings_and_antennas(mat_haze, mat_dark)
    color_all_maritime_parts(
        mat_haze, mat_tps_upper, mat_blade, mat_hub, mat_exh_shroud, mat_exh_cavity
    )

    # Generate & pack US Navy low-vis decals
    decal_path = generate_navy_decal_atlas(DECAL_PNG)
    mat_decal = create_decal_material(decal_path)
    build_navy_decals(fuselage, tail_pylon, mat_decal)

    bpy.ops.wm.save_as_mainfile(filepath=OUTPUT_BLEND)
    print(f"Built MH-60R Maritime variant with Navy decals & full PBR colors: {OUTPUT_BLEND}")
    print(f"  decal atlas: {decal_path} (packed into blend)")
    print(f"  total objects ({len(bpy.data.objects)}): {sorted(o.name for o in bpy.data.objects)}")


if __name__ == "__main__":
    main()
