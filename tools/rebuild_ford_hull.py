"""Rebuild the USS Gerald R. Ford (CVN-78) hull in Blender from ford.blend.

Preserves ford.blend untouched and writes the rebuilt model to ford_v2.blend,
keeping the existing island (Cube.001), reference empties, and bounding Cube.

Coordinate system (meters, matching ford.blend):
    +Y = bow, -Y = stern
    +X = starboard, -X = port
    Z = 0.0 waterline, Z = -12.0 baseline keel, Z = +19.8 flight deck

Run with:
    blender --background --python tools/rebuild_ford_hull.py
"""

import math
import bpy
import bmesh
from mathutils import Vector

INPUT_BLEND = "/home/ken/dev/subgame/ford.blend"
OUTPUT_BLEND = "/home/ken/dev/subgame/ford_v2.blend"

# =============================================================================
# CVN-78 KEY DIMENSIONS (meters)
# =============================================================================
Y_STERN_DECK = -166.5
Y_BOW_DECK = 166.5
Z_KEEL = -12.0
Z_WATERLINE = 0.0
Z_HANGAR = 10.2
Z_DECK_BOT = 18.5
Z_DECK_TOP = 19.8

# Aircraft elevator bays: (y0, y1, side_sign, x_inner_notch)
# CVN-78 Gerald R. Ford: 2 on starboard (both forward of island), 1 on port aft.
ELEVATOR_BAYS = [
    (28.0,   54.0,  +1,  22.0),  # Elevator #1 (starboard forward)
    (-18.0,   8.0,  +1,  22.0),  # Elevator #2 (starboard mid, ahead of island)
    (-118.0, -92.0, -1, -21.5),  # Elevator #3 (port aft, opposite island)
]


# =============================================================================
# MATERIALS & MESH HELPERS
# =============================================================================
def get_or_create_material(name, base_color, roughness=0.65, metallic=0.1):
    mat = bpy.data.materials.get(name)
    if mat is None:
        mat = bpy.data.materials.new(name=name)
    if mat.node_tree:
        bsdf = mat.node_tree.nodes.get("Principled BSDF")
        if bsdf:
            bsdf.inputs["Base Color"].default_value = base_color
            bsdf.inputs["Roughness"].default_value = roughness
            bsdf.inputs["Metallic"].default_value = metallic
    mat.diffuse_color = base_color
    return mat


def create_materials():
    return {
        "hull_gray": get_or_create_material(
            "Ford_Hull_Gray", (0.36, 0.40, 0.44, 1.0), roughness=0.68, metallic=0.15
        ),
        "hull_red": get_or_create_material(
            "Ford_Hull_Antifouling", (0.38, 0.09, 0.08, 1.0), roughness=0.55, metallic=0.05
        ),
        "boot_top": get_or_create_material(
            "Ford_Boot_Top", (0.07, 0.08, 0.09, 1.0), roughness=0.50, metallic=0.05
        ),
        "deck": get_or_create_material(
            # Linear color that split_ford.py bakes to sRGB (14, 14, 13).
            # ford.fp treats upward fragments below luminance 0.09 as non-skid.
            "Ford_Flight_Deck", (0.004391442, 0.004391442, 0.004024717, 1.0), roughness=0.96, metallic=0.02
        ),
        "catwalk": get_or_create_material(
            "Ford_Catwalk_Dark", (0.22, 0.24, 0.27, 1.0), roughness=0.72, metallic=0.20
        ),
        "hangar_dark": get_or_create_material(
            "Ford_Hangar_Dark", (0.06, 0.07, 0.08, 1.0), roughness=0.90, metallic=0.10
        ),
        "bronze": get_or_create_material(
            "Ford_Propeller_Bronze", (0.68, 0.48, 0.20, 1.0), roughness=0.30, metallic=0.85
        ),
        "glass": get_or_create_material(
            "Ford_Bridge_Glass", (0.04, 0.08, 0.12, 1.0), roughness=0.12, metallic=0.35
        ),
        "radar_panel": get_or_create_material(
            "Ford_Radar_Array", (0.20, 0.22, 0.25, 1.0), roughness=0.75, metallic=0.25
        ),
        "radome_white": get_or_create_material(
            "Ford_Radome_White", (0.82, 0.84, 0.86, 1.0), roughness=0.40, metallic=0.05
        ),
    }


def apply_auto_smooth_edges(mesh, angle_deg=38.0):
    """Shade smooth surfaces cleanly while keeping hard knuckles/transoms crisp."""
    for poly in mesh.polygons:
        poly.use_smooth = True
    bm = bmesh.new()
    bm.from_mesh(mesh)
    bm.normal_update()
    thresh = math.radians(angle_deg)
    for edge in bm.edges:
        if len(edge.link_faces) == 2:
            f0, f1 = edge.link_faces
            ang = f0.normal.angle(f1.normal, 0.0)
            edge.smooth = ang < thresh
        else:
            edge.smooth = False
    bm.to_mesh(mesh)
    bm.free()


def link_mesh_object(name, mesh, collection, materials=None, smooth=False, auto_smooth_deg=None):
    obj = bpy.data.objects.new(name, mesh)
    collection.objects.link(obj)
    if materials:
        for m in materials:
            obj.data.materials.append(m)
    if auto_smooth_deg is not None:
        apply_auto_smooth_edges(obj.data, angle_deg=auto_smooth_deg)
    elif smooth:
        for poly in obj.data.polygons:
            poly.use_smooth = True
    return obj


# =============================================================================
# PIECEWISE LINEAR INTERPOLATION
# =============================================================================
def interp_table(y, table):
    if y <= table[0][0]:
        return table[0][1]
    if y >= table[-1][0]:
        return table[-1][1]
    for i in range(len(table) - 1):
        y0, v0 = table[i]
        y1, v1 = table[i + 1]
        if y0 <= y <= y1:
            t = (y - y0) / (y1 - y0) if y1 != y0 else 0.0
            return v0 + t * (v1 - v0)
    return table[-1][1]


# =============================================================================
# CVN-78 FLIGHT DECK PLANFORM (port -X, starboard +X vs Y)
# =============================================================================
STARBOARD_DECK_PTS = [
    (-166.5, 27.5),
    (-146.0, 32.5),
    (-133.0, 35.0),
    (-100.0, 35.0),
    (-74.0,  35.0),
    (66.0,   35.0),
    (78.0,   31.5),
    (96.0,   21.5),
    (112.0,  19.0),
    (140.0,  16.8),
    (166.5,  14.8),
]

PORT_DECK_PTS = [
    (-166.5, -21.5),
    (-134.0, -26.5),
    (-118.0, -33.0),
    (-92.0,  -33.0),
    (-40.0,  -36.8),
    (44.0,   -43.0),
    (52.0,   -43.0),
    (74.0,   -32.5),
    (96.0,   -21.5),
    (112.0,  -19.0),
    (140.0,  -16.8),
    (166.5,  -14.8),
]


def deck_x_stbd(y):
    return interp_table(y, STARBOARD_DECK_PTS)


def deck_x_port(y):
    return interp_table(y, PORT_DECK_PTS)


# =============================================================================
# 1. SYMMETRIC LOWER HULL + INTEGRATED BULBOUS BOW & HURRICANE BOW
# =============================================================================
# Aft & midbody planar stations (Y = -164.0 .. +120.0):
#   (y, z_keel, half_flat_bot, half_beam_wl, half_beam_hangar, half_beam_top, flare_power)
#
# Forward of Y = 120.0, a curved longitudinal surface loft seamlessly fairs the
# hollow warship bow entry into:
#   - a fully integrated, smoothly rounded (non-pointy) bulbous bow below Z=-4.4
#   - a concave saddle curving into the fine raked waterline stem at Y=154.4
#   - an enclosed sweeping hurricane bow flaring up to the 29.4m bow ramp (Y=166.5)
AFT_MID_STATIONS = [
    # --- Stern transom & aft cut-up (tucked under wide fantail) ---
    (-164.0,   1.8,   7.5,  11.2,  14.5,  16.2, 1.00),
    (-158.0,  -0.4,   8.2,  12.6,  16.0,  17.4, 1.00),
    (-148.0,  -3.4,   8.5,  14.5,  18.0,  19.0, 1.00),
    (-134.0,  -7.2,   9.2,  16.8,  19.8,  20.6, 1.00),
    (-116.0, -10.3,  11.0,  18.8,  21.0,  21.4, 1.00),
    (-94.0,  -11.9,  13.5,  20.1,  21.6,  21.8, 1.00),
    # --- Parallel midbody (40.8m waterline beam, 30.8m flat bottom) ---
    (-72.0,  -12.0,  15.2,  20.4,  21.8,  21.8, 1.00),
    (-40.0,  -12.0,  15.4,  20.4,  21.8,  21.8, 1.00),
    (0.0,    -12.0,  15.4,  20.4,  21.8,  21.8, 1.00),
    (40.0,   -12.0,  15.0,  20.4,  21.8,  21.8, 1.00),
    (66.0,   -12.0,  13.4,  19.6,  21.6,  21.8, 1.00),
    # --- Forward shoulder approaching bow transition at Y = 120.0 ---
    (82.0,   -12.0,  10.8,  17.8,  20.6,  21.6, 1.12),
    (96.0,   -12.0,   7.8,  15.0,  18.8,  21.3, 1.28),
    (110.0,  -12.0,   4.8,  11.8,  16.2,  19.1, 1.45),
    (120.0,  -12.0,   3.0,   9.4,  14.2,  18.2, 1.56),
]

# Full table used by sponsons to query hangar half-beam at any Y
HULL_HANGAR_BEAM_TABLE = [(st[0], st[4]) for st in AFT_MID_STATIONS] + [
    (134.0, 11.2),
    (148.0,  7.2),
    (160.0,  2.4),
    (166.5,  0.0),
]


def eval_planar_width(z, station):
    """Smooth continuous half-beam x(z) on a planar aft/midbody station."""
    _, z_keel, hb_flat, hb_wl, hb_hang, hb_top, flare_pow = station
    if z <= z_keel + 1e-4:
        return 0.0

    depth = max(0.5, -z_keel)
    bilge_h = min(5.4, depth * 0.58)
    z_bt = min(z_keel + bilge_h, -1.6) if z_keel < -2.5 else (z_keel + depth * 0.5)
    hb_bilge = hb_flat + (hb_wl - hb_flat) * 0.96

    if z < z_bt:
        u = max(0.0, min(1.0, (z - z_keel) / max(0.05, z_bt - z_keel)))
        sin_a = math.sqrt(max(0.0, 1.0 - (1.0 - u) ** 2))
        return hb_flat + (hb_bilge - hb_flat) * sin_a
    elif z <= 0.0:
        u = (z - z_bt) / max(0.05, 0.0 - z_bt)
        return hb_bilge + (hb_wl - hb_bilge) * u
    elif z <= Z_HANGAR:
        u = z / Z_HANGAR
        return hb_wl + (hb_hang - hb_wl) * (u ** min(1.40, flare_pow))
    else:
        u = (z - Z_HANGAR) / (Z_DECK_BOT - Z_HANGAR)
        return hb_hang + (hb_top - hb_hang) * (u ** flare_pow)


def sample_planar_half_profile(station):
    """Return 18 (x, y, z) starboard points for an aft/midbody station (Y <= 120)."""
    y, z_keel, hb_flat, hb_wl, hb_hang, hb_top, flare_pow = station

    # Special clean profile for the raised flat stern transom (y = -164, z_keel = +1.8)
    if z_keel >= 0.0:
        pts = [
            (0.0, y, z_keel),
            (hb_flat * 0.55, y, z_keel),
            (hb_flat, y, z_keel),
        ]
        z_steps = [
            2.1, 2.6, 3.3, 4.2, 5.2, 6.4, 7.6, 8.9,
            Z_HANGAR, 11.8, 13.4, 15.0, 16.4, 17.6, Z_DECK_BOT,
        ]
        for zv in z_steps:
            if zv <= 3.6:
                u = (zv - z_keel) / (3.6 - z_keel)
                sin_a = math.sqrt(max(0.0, 1.0 - (1.0 - u) ** 2))
                xv = hb_flat + (hb_wl - hb_flat) * sin_a
            elif zv <= Z_HANGAR:
                u = (zv - 3.6) / (Z_HANGAR - 3.6)
                xv = hb_wl + (hb_hang - hb_wl) * u
            else:
                u = (zv - Z_HANGAR) / (Z_DECK_BOT - Z_HANGAR)
                xv = hb_hang + (hb_top - hb_hang) * u
            pts.append((xv, y, zv))
        return pts

    # Standard submerged-to-deck station (18 points, indices 0..17):
    #   0..2: flat bottom at z_keel
    #   3..5: rounded bilge turn (30°, 60°, 90°)
    #   6: mid submerged side (-3.8)
    #   7..9: waterline band (-1.0, 0.0, +1.0)
    #  10..11: freeboard (+4.2, +7.4)
    #  12: hangar knuckle (+10.2)
    #  13..17: upper wall / bow flare (+12.4, +14.6, +16.4, +17.6, +18.5)
    depth = -z_keel
    bilge_h = min(5.4, depth * 0.58)
    z_bt = min(z_keel + bilge_h, -1.6) if z_keel < -2.5 else (z_keel + depth * 0.5)
    hb_bilge = hb_flat + (hb_wl - hb_flat) * 0.96
    rx = max(0.0, hb_bilge - hb_flat)
    rz = max(0.05, z_bt - z_keel)

    pts = [
        (0.0, y, z_keel),
        (hb_flat * 0.55, y, z_keel),
        (hb_flat, y, z_keel),
    ]
    for ang_deg in (28.0, 58.0, 90.0):
        ang = math.radians(ang_deg)
        pts.append((hb_flat + rx * math.sin(ang), y, z_keel + rz * (1.0 - math.cos(ang))))

    z6 = -3.8 if z_bt < -4.2 else (z_bt * 0.65 - 0.35)
    z7 = -1.0 if z_bt < -1.1 else (z_bt * 0.45)
    for zv in (z6, z7, 0.0, 1.0, 4.2, 7.4, Z_HANGAR, 12.4, 14.6, 16.4, 17.6, Z_DECK_BOT):
        pts.append((eval_planar_width(zv, station), y, zv))
    return pts


def build_integrated_bow_profiles(p0_station):
    """Generate curved longitudinal half-profiles from Y = 120.0 to the bow stem/bulb.

    Each of the 18 vertical rows k = 0..17 flows smoothly from p0 (at Y = 120.0)
    to its exact terminal position on the C-shaped CVN-78 bow profile:
      - k = 0..5: rounded bulbous bow dome (full, blunt ellipsoidal nose at Y=161.4,
                  bottom flush at Z=-12.0, top crown at Z=-4.4, max half-width ~3.35m)
      - k = 6..8: concave saddle & fine hollow waterline entry (Y=154.0..154.4)
      - k = 9..14: raked knife-edge upper stem curving up to Y=165.4
      - k = 15..17: concave hurricane-bow flare fanning smoothly out to the
                    29.4m wide bow flight deck ramp (X=14.7, Y=166.5, Z=18.5)
    """
    # Exact terminal (x_end, y_end, z_end, bulb_roundness, cheek_w) for k = 0..17:
    #   bulb_roundness > 0 uses a full ellipsoidal dome profile near the nose
    #   (cos/sin parameterization) so the bulb nose is generously rounded, NOT pointy!
    #   cheek_w is the half-width at the mid-bulb neck (~t=0.62) for smooth organic fairing.
    bow_rows = [
        # k,  x_end,  y_end,   z_end,  roundness, cheek_w
        (0,    0.0,  158.2,  -11.85,   1.00,      0.00),  # keel rising smoothly into bulb chin
        (1,    0.0,  160.0,  -11.25,   1.00,      2.35),  # lower bulb nose curve (full rounded bottom)
        (2,    0.0,  161.3,   -9.65,   1.00,      3.25),  # lower bulb equator
        (3,    0.0,  161.5,   -7.95,   1.00,      3.40),  # bulb nose apex (full rounded dome!)
        (4,    0.0,  160.6,   -6.30,   1.00,      3.00),  # upper bulb nose curve
        (5,    0.0,  158.4,   -4.95,   0.95,      2.25),  # bulb upper crown entering saddle
        (6,    0.0,  155.6,   -3.45,   0.55,      1.45),  # smooth concave saddle hollow
        (7,    0.0,  154.1,   -1.20,   0.00,      1.45),  # fine cutwater below WL
        (8,    0.0,  154.4,    0.00,   0.00,      1.85),  # sharp waterline stem
        (9,    0.0,  155.1,    1.20,   0.00,      2.35),  # cutwater above WL
        (10,   0.0,  157.1,    4.40,   0.00,      3.90),  # lower hurricane-bow stem
        (11,   0.0,  159.3,    7.60,   0.00,      5.90),  # mid hurricane-bow stem
        (12,   0.0,  161.4,   10.60,   0.00,      8.20),  # upper bow flare
        (13,   0.0,  163.2,   13.10,   0.00,     10.60),  # upper bow flare
        (14,   0.0,  164.8,   15.30,   0.00,     12.80),  # approaching bow ramp
        (15,   2.6,  165.9,   17.00,   0.00,     14.60),  # concave ramp flare
        (16,   8.2,  166.4,   17.95,   0.00,     15.60),  # ramp underside fillet
        (17,  14.7,  166.5,   18.50,   0.00,     16.30),  # flight deck bow ramp edge
    ]

    # Dense station spacing near t = 1.0 gives a silky-smooth rounded bulb dome
    t_steps = [0.14, 0.28, 0.42, 0.56, 0.68, 0.78, 0.86, 0.92, 0.96, 0.985, 1.00]
    profiles = []

    for t in t_steps:
        prof = []
        for k, x_end, y_end, z_end, rnd, cheek_w in bow_rows:
            x0, y0, z0 = p0_station[k]

            if rnd > 0.0:
                # Two-stage organic bulb fairing:
                #   Stage A (t in [0, 0.62]): hull pinches/fairs smoothly from p0
                #                             into the sleek bulb cheek (cheek_w)
                #   Stage B (t in [0.62, 1.0]): full ellipsoidal dome (cos/sin)
                #                             for a blunt, smoothly rounded CVN-78 nose!
                t_neck = 0.62
                # Neck longitudinal position (~65% of the way to nose, leaving a ~7.5m dome nose)
                y_neck = y0 + (y_end - y0) * 0.74
                z_neck = z0 + (z_end - z0) * 0.78
                if t <= t_neck:
                    u = t / t_neck
                    # Smooth cubic Hermite blend into neck (slight hollow transition)
                    s = u * u * (3.0 - 2.0 * u)
                    xv = x0 + (cheek_w - x0) * (u ** 0.82)
                    yv = y0 + (y_neck - y0) * u
                    zv = z0 + (z_neck - z0) * s
                else:
                    u = (t - t_neck) / (1.0 - t_neck)
                    ang = u * 0.5 * math.pi  # 0 .. pi/2
                    # Rounded dome: Y advances with sin(ang), X closes with cos(ang)^0.85
                    # (slightly fuller than a pure circle -> authentic rounded US Navy bulb!)
                    y_dome = y_neck + (y_end - y_neck) * math.sin(ang)
                    x_dome = cheek_w * (max(0.0, math.cos(ang)) ** 0.85)
                    z_dome = z_neck + (z_end - z_neck) * (1.0 - math.cos(ang))

                    # Blend with linear stem for transitional saddle row (rnd < 1.0)
                    y_lin = y_neck + (y_end - y_neck) * u
                    x_lin = cheek_w * (1.0 - u)
                    z_lin = z_neck + (z_end - z_neck) * u
                    xv = rnd * x_dome + (1.0 - rnd) * x_lin
                    yv = rnd * y_dome + (1.0 - rnd) * y_lin
                    zv = rnd * z_dome + (1.0 - rnd) * z_lin
            else:
                # Sharp cutwater & sweeping concave hurricane bow (k = 7..17)
                # Quadratic Bezier in X through (x0 -> cheek_w -> x_end) for smooth hollow entry
                t_mid = 0.58
                if t <= t_mid:
                    u = t / t_mid
                    xv = x0 + (cheek_w - x0) * (u ** 1.08)
                else:
                    u = (t - t_mid) / (1.0 - t_mid)
                    xv = cheek_w + (x_end - cheek_w) * (u ** 1.05)
                yv = y0 + (y_end - y0) * t
                zv = z0 + (z_end - z0) * (t * t * (3.0 - 2.0 * t))

            # Keep keel row strictly on centerline X = 0 and never below Z_KEEL
            if k == 0:
                xv = 0.0
            zv = max(Z_KEEL, zv)
            prof.append((xv, yv, zv))
        profiles.append(prof)

    return profiles


def build_lower_hull(collection, mats):
    """Build a single continuous watertight lower hull with integrated rounded
    bulbous bow, concave saddle, raked hurricane bow, and aft stern cut-up."""
    bm = bmesh.new()

    all_half_profiles = [sample_planar_half_profile(st) for st in AFT_MID_STATIONS]
    all_half_profiles.extend(build_integrated_bow_profiles(all_half_profiles[-1]))

    n_half = len(all_half_profiles[0])  # 18 (0=keel .. 17=deck edge)
    # Full closed ring: 0 (keel) + 1..17 (stbd) + 17..1 (port) = 35 verts
    rings = []
    for half in all_half_profiles:
        ring = [bm.verts.new((0.0, half[0][1], half[0][2]))]
        for x, y, z in half[1:]:
            ring.append(bm.verts.new((x, y, z)))
        for x, y, z in reversed(half[1:]):
            ring.append(bm.verts.new((-x, y, z)))
        rings.append(ring)

    bm.verts.ensure_lookup_table()
    n_ring = len(rings[0])  # 35

    for i in range(len(rings) - 1):
        r0, r1 = rings[i], rings[i + 1]
        for j in range(n_ring):
            jn = (j + 1) % n_ring
            try:
                bm.faces.new((r0[j], r0[jn], r1[jn], r1[j]))
            except ValueError:
                pass

    # Cap stern transom (rings[0]) cleanly as quads
    r_stern = rings[0]
    bm.faces.new((r_stern[0], r_stern[n_ring - 1], r_stern[1]))
    for k in range(1, n_half - 1):
        bm.faces.new((
            r_stern[k],
            r_stern[n_ring - k],
            r_stern[n_ring - (k + 1)],
            r_stern[k + 1],
        ))

    # Cap bow front (rings[-1]): rows 0..14 already meet at X=0 (welded by remove_doubles),
    # and rows 14..17 fan smoothly across the bow ramp underside.
    r_bow = rings[-1]
    for k in range(1, n_half - 1):
        # Skip collapsed centerline quads where both stbd and port are on X=0
        if abs(r_bow[k].co.x) < 1e-4 and abs(r_bow[k + 1].co.x) < 1e-4:
            continue
        try:
            bm.faces.new((
                r_bow[k],
                r_bow[k + 1],
                r_bow[n_ring - (k + 1)],
                r_bow[n_ring - k],
            ))
        except ValueError:
            pass

    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=0.008)

    # Slice clean horizontal paint lines at Z = -1.0 and Z = +1.0 so the
    # black waterline boot-top stripe is laser-straight right to the raked stem.
    for z_cut in (-1.0, 1.0):
        geom = list(bm.verts) + list(bm.edges) + list(bm.faces)
        bmesh.ops.bisect_plane(
            bm,
            geom=geom,
            dist=0.002,
            plane_co=(0.0, 0.0, z_cut),
            plane_no=(0.0, 0.0, 1.0),
        )
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=0.003)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

    # Assign materials by face Z centroid: 0=gray, 1=antifouling red, 2=black boot-top
    for f in bm.faces:
        cz = sum(v.co.z for v in f.verts) / len(f.verts)
        if cz < -1.0:
            f.material_index = 1
        elif cz <= 1.0:
            f.material_index = 2
        else:
            f.material_index = 0

    mesh = bpy.data.meshes.new("ford_lower_hull_mesh")
    bm.to_mesh(mesh)
    bm.free()

    return link_mesh_object(
        "ford_lower_hull",
        mesh,
        collection,
        materials=[mats["hull_gray"], mats["hull_red"], mats["boot_top"]],
        auto_smooth_deg=38.0,
    )


# =============================================================================
# 3. CENTERLINE AFT SKEG (ford_aft_skeg)
# =============================================================================
def build_aft_skeg(collection, mats):
    """Streamlined vertical centerline skeg under the stern cut-up."""
    bm = bmesh.new()
    skeg_stations = [
        (-138.0, -10.8, -5.5, 0.35, 0.70),
        (-134.0, -11.9, -6.2, 0.55, 1.00),
        (-116.0, -12.0, -8.5, 0.90, 1.50),
        (-92.0,  -12.0, -10.2, 1.20, 2.00),
    ]
    rings = []
    for y, zb, zt, wb, wt in skeg_stations:
        rings.append([
            bm.verts.new((-wb, y, zb)),
            bm.verts.new(( wb, y, zb)),
            bm.verts.new(( wt, y, zt)),
            bm.verts.new((-wt, y, zt)),
        ])
    for i in range(len(rings) - 1):
        r0, r1 = rings[i], rings[i + 1]
        for j in range(4):
            jn = (j + 1) % 4
            bm.faces.new((r0[j], r0[jn], r1[jn], r1[j]))
    bm.faces.new((rings[0][0], rings[0][3], rings[0][2], rings[0][1]))
    bm.faces.new((rings[-1][0], rings[-1][1], rings[-1][2], rings[-1][3]))

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new("ford_aft_skeg_mesh")
    bm.to_mesh(mesh)
    bm.free()

    return link_mesh_object(
        "ford_aft_skeg", mesh, collection, materials=[mats["hull_red"]], smooth=False
    )


# =============================================================================
# 4. ANGLED FLIGHT DECK WITH 3 ELEVATOR NOTCHES (ford_flight_deck)
# =============================================================================
def build_flight_deck(collection, mats):
    """Crisp CVN-78 78m x 333m angled flight deck slab with 2 starboard and
    1 port-aft elevator cutouts, catwalk fascia, and port LSO platform."""
    bm = bmesh.new()

    # Build a single clean CCW 2D perimeter polygon (x, y) looking from +Z:
    # 1) Port edge from stern (-166.5) -> bow (+166.5), detouring inward around port bays
    port_bays_asc = sorted([b for b in ELEVATOR_BAYS if b[2] < 0], key=lambda b: b[0])
    perim_xy = []
    pb_idx = 0
    for y, xp in PORT_DECK_PTS:
        while pb_idx < len(port_bays_asc) and port_bays_asc[pb_idx][0] < y:
            by0, by1, _side, x_in = port_bays_asc[pb_idx]
            perim_xy.append((deck_x_port(by0), by0))
            perim_xy.append((x_in, by0))
            perim_xy.append((x_in, by1))
            perim_xy.append((deck_x_port(by1), by1))
            pb_idx += 1
        if any(by0 <= y <= by1 for by0, by1, _s, _xi in port_bays_asc):
            continue
        perim_xy.append((xp, y))

    # 2) Starboard edge bow (+166.5) -> stern (-166.5), detouring inward around starboard bays
    stbd_desc = list(reversed(STARBOARD_DECK_PTS))
    stbd_bays_desc = sorted([b for b in ELEVATOR_BAYS if b[2] > 0], key=lambda b: b[1], reverse=True)
    sb_idx = 0
    for y, xs in stbd_desc:
        while sb_idx < len(stbd_bays_desc) and stbd_bays_desc[sb_idx][1] > y:
            by0, by1, _side, x_in = stbd_bays_desc[sb_idx]
            perim_xy.append((deck_x_stbd(by1), by1))
            perim_xy.append((x_in, by1))
            perim_xy.append((x_in, by0))
            perim_xy.append((deck_x_stbd(by0), by0))
            sb_idx += 1
        if any(by0 <= y <= by1 for by0, by1, _s, _xi in stbd_bays_desc):
            continue
        perim_xy.append((xs, y))

    # Deduplicate consecutive identical points
    clean_xy = []
    for pt in perim_xy:
        if not clean_xy or (abs(pt[0] - clean_xy[-1][0]) > 1e-4 or abs(pt[1] - clean_xy[-1][1]) > 1e-4):
            clean_xy.append(pt)
    if len(clean_xy) > 1 and abs(clean_xy[0][0] - clean_xy[-1][0]) < 1e-4 and abs(clean_xy[0][1] - clean_xy[-1][1]) < 1e-4:
        clean_xy.pop()

    n = len(clean_xy)
    top_ring = [bm.verts.new((x, y, Z_DECK_TOP)) for x, y in clean_xy]
    lip_ring = [bm.verts.new((x, y, 19.25)) for x, y in clean_xy]
    bot_ring = [bm.verts.new((x, y, Z_DECK_BOT)) for x, y in clean_xy]

    # Side fascia walls (2 tiers for crisp catwalk/coaming shading)
    for i in range(n):
        inext = (i + 1) % n
        bm.faces.new((top_ring[i], top_ring[inext], lip_ring[inext], lip_ring[i])).material_index = 1
        bm.faces.new((lip_ring[i], lip_ring[inext], bot_ring[inext], bot_ring[i])).material_index = 1

    # Top flight deck surface (ngon triangulated cleanly so cutouts are 100% crisp)
    f_top = bm.faces.new(top_ring)
    f_top.material_index = 0
    f_bot = bm.faces.new(list(reversed(bot_ring)))
    f_bot.material_index = 1
    bmesh.ops.triangulate(bm, faces=[f_top, f_bot])

    # Port LSO platform near stern (Y = -146..-134, aft of Port Elevator #3)
    lso_y0, lso_y1 = -146.0, -135.0
    lso_x0, lso_x1 = deck_x_port(lso_y0), deck_x_port(lso_y1)
    lso_out = 2.4
    lso_box = [
        bm.verts.new((lso_x0 + 0.5, lso_y0, 18.6)),
        bm.verts.new((lso_x0 - lso_out, lso_y0, 18.6)),
        bm.verts.new((lso_x1 - lso_out, lso_y1, 18.6)),
        bm.verts.new((lso_x1 + 0.5, lso_y1, 18.6)),
        bm.verts.new((lso_x0 + 0.5, lso_y0, 19.65)),
        bm.verts.new((lso_x0 - lso_out, lso_y0, 19.65)),
        bm.verts.new((lso_x1 - lso_out, lso_y1, 19.65)),
        bm.verts.new((lso_x1 + 0.5, lso_y1, 19.65)),
    ]
    for quad in [
        (0, 3, 2, 1), (4, 5, 6, 7),
        (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7),
    ]:
        bm.faces.new([lso_box[idx] for idx in quad]).material_index = 1

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new("ford_flight_deck_mesh")
    bm.to_mesh(mesh)
    bm.free()

    return link_mesh_object(
        "ford_flight_deck",
        mesh,
        collection,
        materials=[mats["deck"], mats["catwalk"]],
        smooth=False,
    )


# =============================================================================
# 4B. MOVABLE AIRCRAFT ELEVATORS (ford_elevator_1 .. 3: 2 stbd, 1 port aft)
# =============================================================================
def build_elevators(collection, mats):
    """Build 3 separate watertight cantilevered aircraft elevator platforms.

    Each elevator sits flush with the flight deck (Z_top = 19.8) in its raised
    position and travels vertically down 9.6m to hangar deck level (Z_top = 10.2).
    """
    objs = []
    for idx, (y0, y1, side, x_in_notch) in enumerate(ELEVATOR_BAYS, start=1):
        bm = bmesh.new()
        gap = 0.14
        ey0 = y0 + gap
        ey1 = y1 - gap
        ymid = 0.5 * (y0 + y1)
        ex_in = x_in_notch + side * gap
        ex_out = deck_x_stbd(ymid) if side > 0 else deck_x_port(ymid)
        x_lo, x_hi = min(ex_in, ex_out), max(ex_in, ex_out)

        # 1. Main upper platform slab (Z = 19.15 .. 19.80, top = Flight Deck non-skid)
        bv = [
            bm.verts.new((x_lo, ey0, 19.15)), bm.verts.new((x_hi, ey0, 19.15)),
            bm.verts.new((x_hi, ey1, 19.15)), bm.verts.new((x_lo, ey1, 19.15)),
            bm.verts.new((x_lo, ey0, Z_DECK_TOP)), bm.verts.new((x_hi, ey0, Z_DECK_TOP)),
            bm.verts.new((x_hi, ey1, Z_DECK_TOP)), bm.verts.new((x_lo, ey1, Z_DECK_TOP)),
        ]
        for qi, q in enumerate([
            (0, 3, 2, 1), (4, 5, 6, 7),
            (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7),
        ]):
            f = bm.faces.new([bv[k] for k in q])
            f.material_index = 0 if qi == 1 else 1

        # 2. Tapered cantilevered underside structural truss box (deeper at inner bulkhead)
        truss_rings = []
        tx_in = ex_in + side * 0.1
        tx_out = ex_out - side * 0.6
        for ty in (ey0 + 0.6, ey1 - 0.6):
            truss_rings.append([
                bm.verts.new((tx_in,  ty, 17.45)),
                bm.verts.new((tx_out, ty, 18.55)),
                bm.verts.new((tx_out, ty, 19.18)),
                bm.verts.new((tx_in,  ty, 19.18)),
            ])
        r0, r1 = truss_rings
        for j in range(4):
            jn = (j + 1) % 4
            if side > 0:
                bm.faces.new((r0[j], r1[j], r1[jn], r0[jn])).material_index = 1
            else:
                bm.faces.new((r0[j], r0[jn], r1[jn], r1[j])).material_index = 1
        if side > 0:
            bm.faces.new(r0).material_index = 1
            bm.faces.new(list(reversed(r1))).material_index = 1
        else:
            bm.faces.new(list(reversed(r0))).material_index = 1
            bm.faces.new(r1).material_index = 1

        # 3. Inner vertical guide carriage shoes riding on bulkhead rails
        for gy in (ey0 + 2.0, ey1 - 2.0):
            gx0 = min(ex_in - 0.35, ex_in + 0.35)
            gx1 = max(ex_in - 0.35, ex_in + 0.35)
            add_box_solid(bm, gx0, gx1, gy - 0.7, gy + 0.7, 16.4, 19.5, mat_idx=1)

        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        name = f"ford_elevator_{idx}"
        mesh = bpy.data.meshes.new(f"{name}_mesh")
        bm.to_mesh(mesh)
        bm.free()

        objs.append(
            link_mesh_object(
                name,
                mesh,
                collection,
                materials=[mats["deck"], mats["catwalk"]],
                smooth=False,
            )
        )
    return objs


# =============================================================================
# 5. SPONSONS, OVERHANGS & STARBOARD ELEVATOR BAYS (ford_sponsons)
# =============================================================================
def hull_half_beam_at_hangar(y):
    return interp_table(y, HULL_HANGAR_BEAM_TABLE)


def add_lofted_sponson_strip(bm, y_samples, x_inner_fn, x_outer_fn, side_sign,
                             z_root=10.2, z_knee=16.0, z_top=18.6,
                             knee_inset=1.4, taper_fwd=False, mat_idx=0):
    """Watertight structural sponson connecting the hull side to the flight deck."""
    rings = []
    n_y = len(y_samples)
    for idx, y in enumerate(y_samples):
        xi = x_inner_fn(y)
        xo = x_outer_fn(y)
        # Smoothly taper the very forward tip into the bow hull wall (no abrupt step)
        if taper_fwd and idx == n_y - 1:
            xo = xi + side_sign * 0.6
            xk = xi + side_sign * 0.35
            zr = z_knee
        else:
            zr = z_root
            if side_sign > 0:
                xo = max(xo, xi + 0.6)
                xk = max(xi + 0.35, xo - knee_inset)
            else:
                xo = min(xo, xi - 0.6)
                xk = min(xi - 0.35, xo + knee_inset)

        pts = [
            (xi, y, zr),
            (xk, y, z_knee),
            (xo, y, z_knee + 1.0),
            (xo, y, z_top),
            (xi, y, z_top),
        ]
        rings.append([bm.verts.new(p) for p in pts])

    n = 5
    for i in range(len(rings) - 1):
        r0, r1 = rings[i], rings[i + 1]
        for j in range(n):
            jn = (j + 1) % n
            if side_sign > 0:
                f = bm.faces.new((r0[j], r1[j], r1[jn], r0[jn]))
            else:
                f = bm.faces.new((r0[j], r0[jn], r1[jn], r1[j]))
            f.material_index = mat_idx

    if side_sign > 0:
        bm.faces.new(rings[0]).material_index = mat_idx
        bm.faces.new(list(reversed(rings[-1]))).material_index = mat_idx
    else:
        bm.faces.new(list(reversed(rings[0]))).material_index = mat_idx
        bm.faces.new(rings[-1]).material_index = mat_idx


def add_beveled_sponson_pod(bm, x_in, x_out, y0, y1, z_bot, z_mid, z_top, side_sign, mat_idx=0):
    """Sloped-underside weapon sponson tucked cleanly beneath the flight deck."""
    x_k = x_out - side_sign * 2.2
    rings = []
    for y in (y0, y1):
        pts = [
            (x_in,  y, z_bot),
            (x_k,   y, z_mid),
            (x_out, y, z_mid + 1.2),
            (x_out, y, z_top),
            (x_in,  y, z_top),
        ]
        rings.append([bm.verts.new(p) for p in pts])
    r0, r1 = rings
    for j in range(5):
        jn = (j + 1) % 5
        if side_sign > 0:
            f = bm.faces.new((r0[j], r1[j], r1[jn], r0[jn]))
        else:
            f = bm.faces.new((r0[j], r0[jn], r1[jn], r1[j]))
        f.material_index = mat_idx
    if side_sign > 0:
        bm.faces.new(r0).material_index = mat_idx
        bm.faces.new(list(reversed(r1))).material_index = mat_idx
    else:
        bm.faces.new(list(reversed(r0))).material_index = mat_idx
        bm.faces.new(r1).material_index = mat_idx


def build_sponsons(collection, mats):
    """Build port angled-deck sponsons, starboard sponsons with 3 open elevator bays,
    recessed dark hangar doors, stern fantail gallery, and weapon sponsons."""
    bm = bmesh.new()

    # --- A. PORT ANGLED-DECK CANTILEVER SPONSONS (2 solid segments around Port Elevator #3) ---
    port_segments = [
        ([-165.0, -150.0, -134.0, -118.5], False),  # Aft of Port Elevator #3
        ([-91.5, -68.0, -40.0, -10.0, 20.0, 44.0, 52.0, 64.0, 74.0, 84.0, 95.0], True),  # Forward of Port Elevator #3
    ]
    for seg_ys, taper_fwd in port_segments:
        add_lofted_sponson_strip(
            bm,
            seg_ys,
            x_inner_fn=lambda y: -(hull_half_beam_at_hangar(y) - 1.2),
            x_outer_fn=lambda y: deck_x_port(y) + 0.9,
            side_sign=-1,
            z_root=10.0,
            z_knee=15.8,
            z_top=Z_DECK_BOT + 0.05,
            knee_inset=1.8,
            taper_fwd=taper_fwd,
            mat_idx=0,
        )

    # --- B. STARBOARD SPONSONS (3 solid segments around the 2 starboard elevator bays) ---
    stbd_segments = [
        ([-165.0, -152.0, -133.0, -100.0, -75.0, -45.0, -18.5], False),  # Aft & island sponson (solid behind island)
        ([8.5, 18.0, 27.5], False),                                      # Pier between Elev #2 and #1
        ([54.5, 66.0, 78.0, 88.0, 95.0], True),                          # Forward of Elev #1 (faired into bow)
    ]
    for seg_ys, taper_fwd in stbd_segments:
        add_lofted_sponson_strip(
            bm,
            seg_ys,
            x_inner_fn=lambda y: hull_half_beam_at_hangar(y) - 1.2,
            x_outer_fn=lambda y: deck_x_stbd(y) - 0.9,
            side_sign=+1,
            z_root=10.0,
            z_knee=15.8,
            z_top=Z_DECK_BOT + 0.05,
            knee_inset=1.5,
            taper_fwd=taper_fwd,
            mat_idx=0,
        )

    # --- C. RECESSED HANGAR BAY DOORS, THRESHOLD SILL & VERTICAL GUIDE TRACKS ---
    for y0, y1, side, x_in_notch in ELEVATOR_BAYS:
        xh = side * hull_half_beam_at_hangar(0.5 * (y0 + y1))
        # Dark recessed hangar opening panel flush along bulkhead
        bx0, bx1 = sorted([xh - side * 0.6, x_in_notch - side * 0.05])
        add_box_solid(bm, bx0, bx1, y0 + 1.2, y1 - 1.2, 10.2, 17.8, mat_idx=1)
        # Hangar-deck threshold sill at Z = 9.6 .. 10.2 (flush with lowered elevator top!)
        sx0, sx1 = sorted([xh - side * 0.8, x_in_notch + side * 0.15])
        add_box_solid(bm, sx0, sx1, y0 + 0.1, y1 - 0.1, 9.6, Z_HANGAR, mat_idx=2)
        # Two vertical steel lift guide tracks along bulkhead (clear of vertical elevator travel!)
        rx0, rx1 = sorted([xh - side * 0.5, x_in_notch + side * 0.05])
        for y_rail in (y0 + 2.15, y1 - 2.15):
            add_box_solid(bm, rx0, rx1, y_rail - 0.45, y_rail + 0.45, 9.6, Z_DECK_BOT, mat_idx=2)

    # --- D. STERN FANTAIL GALLERY OVERHANG ---
    stern_rings = [
        (-152.0, -17.0, 17.0, 10.2, 18.55),
        (-160.0, -19.2, 22.8, 12.4, 18.55),
        (-165.6, -20.2, 26.6, 15.2, 18.55),
    ]
    s_rings = []
    for y, xp, xs, zb, zt in stern_rings:
        s_rings.append([
            bm.verts.new((xp, y, zb)),
            bm.verts.new((xs, y, zb)),
            bm.verts.new((xs, y, zt)),
            bm.verts.new((xp, y, zt)),
        ])
    for i in range(len(s_rings) - 1):
        r0, r1 = s_rings[i], s_rings[i + 1]
        for j in range(4):
            jn = (j + 1) % 4
            bm.faces.new((r0[j], r0[jn], r1[jn], r1[j])).material_index = 0
    bm.faces.new((s_rings[0][0], s_rings[0][3], s_rings[0][2], s_rings[0][1])).material_index = 0
    bm.faces.new((s_rings[-1][0], s_rings[-1][1], s_rings[-1][2], s_rings[-1][3])).material_index = 0

    # --- E. BEVELED LOWER WEAPON SPONSONS (cleanly tucked under flight deck) ---
    # Port aft weapon sponson (RIM-116 / ESSM)
    add_beveled_sponson_pod(bm, -16.5, -24.0, -158.0, -144.0, 10.5, 13.0, 16.5, -1, mat_idx=0)
    # Starboard aft weapon sponson
    add_beveled_sponson_pod(bm,  17.0,  29.5, -158.0, -144.0, 10.5, 13.0, 16.5, +1, mat_idx=0)
    # Port forward weapon sponson tucked inside waist flare
    add_beveled_sponson_pod(bm, -19.0, -25.5,   68.0,   80.0, 10.6, 13.2, 16.8, -1, mat_idx=0)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new("ford_sponsons_mesh")
    bm.to_mesh(mesh)
    bm.free()

    return link_mesh_object(
        "ford_sponsons",
        mesh,
        collection,
        materials=[mats["hull_gray"], mats["hangar_dark"], mats["catwalk"]],
        smooth=False,
    )


# =============================================================================
# 6. BILGE KEELS (ford_bilge_keels)
# =============================================================================
def build_bilge_keels(collection, mats):
    """Port and starboard anti-roll bilge keels along the midbody bilge turn."""
    bm = bmesh.new()
    for side in (-1.0, 1.0):
        bk_pts = [
            (-72.0, 0.05),
            (-64.0, 1.15),
            (36.0,  1.15),
            (46.0,  0.05),
        ]
        rings = []
        for y, flen in bk_pts:
            bx = side * 18.4
            bz = -10.1
            nx = side * 0.72
            nz = -0.69
            tx = side * 0.69
            tz = 0.72
            th = 0.22
            rings.append([
                bm.verts.new((bx - tx * th, y, bz - tz * th)),
                bm.verts.new((bx + nx * flen, y, bz + nz * flen)),
                bm.verts.new((bx + tx * th, y, bz + tz * th)),
            ])
        for i in range(len(rings) - 1):
            r0, r1 = rings[i], rings[i + 1]
            for j in range(3):
                jn = (j + 1) % 3
                if side > 0:
                    bm.faces.new((r0[j], r1[j], r1[jn], r0[jn]))
                else:
                    bm.faces.new((r0[j], r0[jn], r1[jn], r1[j]))
        bm.faces.new(rings[0])
        bm.faces.new(list(reversed(rings[-1])))

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new("ford_bilge_keels_mesh")
    bm.to_mesh(mesh)
    bm.free()

    return link_mesh_object(
        "ford_bilge_keels", mesh, collection, materials=[mats["hull_red"]], smooth=False
    )


# =============================================================================
# 7. UNDERWATER PROPULSION: 4 SHAFTS, STRUTS, 5-BLADE PROPS & TWIN RUDDERS
# =============================================================================
def add_cylinder_between(bm, p0, p1, r0, r1, segs=16, mat_idx=0):
    v0 = Vector(p0)
    v1 = Vector(p1)
    axis = v1 - v0
    if axis.length < 1e-4:
        return
    z_dir = axis.normalized()
    up = Vector((0, 0, 1)) if abs(z_dir.z) < 0.9 else Vector((1, 0, 0))
    x_dir = up.cross(z_dir).normalized()
    y_dir = z_dir.cross(x_dir).normalized()

    ring0, ring1 = [], []
    for s in range(segs):
        ang = 2.0 * math.pi * s / segs
        d = x_dir * math.cos(ang) + y_dir * math.sin(ang)
        ring0.append(bm.verts.new(v0 + d * r0))
        ring1.append(bm.verts.new(v1 + d * r1))

    for s in range(segs):
        sn = (s + 1) % segs
        bm.faces.new((ring0[s], ring0[sn], ring1[sn], ring1[s])).material_index = mat_idx

    bm.faces.new(list(reversed(ring0))).material_index = mat_idx
    bm.faces.new(ring1).material_index = mat_idx


def add_five_blade_propeller(bm, hub_center, radius=3.2, pitch_deg=32.0, mat_idx=0):
    """Watertight 5-bladed bronze carrier propeller facing -Y."""
    hc = Vector(hub_center)
    add_cylinder_between(bm, hc + Vector((0, 1.1, 0)), hc + Vector((0, -1.0, 0)), 0.80, 0.72, segs=14, mat_idx=mat_idx)
    add_cylinder_between(bm, hc + Vector((0, -1.0, 0)), hc + Vector((0, -2.0, 0)), 0.72, 0.12, segs=14, mat_idx=mat_idx)

    n_blades = 5
    pitch_rad = math.radians(pitch_deg)
    for b in range(n_blades):
        ang = 2.0 * math.pi * b / n_blades
        rad_dir = Vector((math.cos(ang), 0.0, math.sin(ang)))
        tan_dir = Vector((-math.sin(ang), 0.0, math.cos(ang)))
        fwd_dir = Vector((0.0, 1.0, 0.0))

        chord_dir = tan_dir * math.cos(pitch_rad) + fwd_dir * math.sin(pitch_rad)
        thick_dir = -tan_dir * math.sin(pitch_rad) + fwd_dir * math.cos(pitch_rad)

        blade_stations = [
            (0.55, 0.50, 0.16),
            (1.45, 0.98, 0.13),
            (2.35, 1.05, 0.09),
            (3.05, 0.62, 0.06),
            (radius, 0.18, 0.03),
        ]
        rings = []
        for r_dist, half_c, half_t in blade_stations:
            c_pt = hc + rad_dir * r_dist
            rings.append([
                bm.verts.new(c_pt - chord_dir * half_c),
                bm.verts.new(c_pt + thick_dir * half_t),
                bm.verts.new(c_pt + chord_dir * half_c),
                bm.verts.new(c_pt - thick_dir * half_t),
            ])
        for i in range(len(rings) - 1):
            r0, r1 = rings[i], rings[i + 1]
            for j in range(4):
                jn = (j + 1) % 4
                bm.faces.new((r0[j], r0[jn], r1[jn], r1[j])).material_index = mat_idx
        bm.faces.new(list(reversed(rings[0]))).material_index = mat_idx
        bm.faces.new(rings[-1]).material_index = mat_idx


def build_pivoting_rudder(name, x_pos, y_pos, collection, mats,
                          z_pivot=-1.5, z_bot=-9.5, z_blade_top=-1.20,
                          chord=5.2, half_t=0.52):
    """Build a standalone pivoting hydrofoil rudder centered on its rudder stock axis."""
    bm = bmesh.new()
    # Local coordinates relative to pivot (x_pos, y_pos, z_pivot)
    zb = z_bot - z_pivot
    zt = z_blade_top - z_pivot

    # Balanced hydrofoil blade: pivot stock sits ~32% aft of leading edge
    levels = [
        (zb,       chord * 0.78, half_t * 0.75, -0.35),
        (zb + 1.5, chord * 0.94, half_t * 0.95, -0.10),
        (zt,       chord * 1.00, half_t * 1.00,  0.00),
    ]
    rings = []
    for z, c, ht, y_shift in levels:
        le =  c * 0.32 + y_shift
        te = -c * 0.68 + y_shift
        y_max_t = c * 0.05 + y_shift
        rings.append([
            bm.verts.new((0.0,  le,      z)),
            bm.verts.new(( ht,  y_max_t, z)),
            bm.verts.new((0.0,  te,      z)),
            bm.verts.new((-ht,  y_max_t, z)),
        ])
    for i in range(len(rings) - 1):
        r0, r1 = rings[i], rings[i + 1]
        for j in range(4):
            jn = (j + 1) % 4
            bm.faces.new((r0[j], r0[jn], r1[jn], r1[j])).material_index = 0
    bm.faces.new(list(reversed(rings[0]))).material_index = 0
    bm.faces.new(rings[-1]).material_index = 0

    # Cylindrical rudder stock post centered at (0, 0) entering hull underside
    add_cylinder_between(bm, (0.0, 0.0, zt - 0.15), (0.0, 0.0, 1.25), 0.42, 0.42, segs=12, mat_idx=0)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(f"{name}_mesh")
    bm.to_mesh(mesh)
    bm.free()

    obj = link_mesh_object(name, mesh, collection, materials=[mats["hull_red"]], smooth=False)
    obj.location = (x_pos, y_pos, z_pivot)
    return obj


def build_propulsion(collection, mats):
    """Build static 4 shafts & V-struts (`ford_propulsion`), 4 hub-centered
    spinning bronze propellers (`ford_prop_*`) with clean hull clearance, and
    2 stock-pivoted hydrofoil rudders (`ford_rudder_port`, `ford_rudder_stbd`)."""
    bm = bmesh.new()

    # Exact cleared shaft geometry (verified via BVH raycast against ford_lower_hull):
    #   Outboard hub at Y=-142.0, X=±11.6, Z=-9.0, R=2.9 -> top tip -6.10 vs hull -4.68 (+1.42m clear!)
    #   Inboard  hub at Y=-149.5, X=±5.8,  Z=-9.0, R=2.9 -> top tip -6.10 vs hull -2.95 (+3.15m clear!)
    # (prop_name, xr, yr, zr, xh, yh, zh, z_hull, side)
    shafts = [
        ("ford_prop_port_out", -11.4,  -94.0, -7.4, -11.6, -141.2, -9.0, -4.6, -1.0),
        ("ford_prop_port_in",   -5.5, -110.0, -7.2,  -5.8, -148.7, -9.0, -2.8, -1.0),
        ("ford_prop_stbd_in",    5.5, -110.0, -7.2,   5.8, -148.7, -9.0, -2.8,  1.0),
        ("ford_prop_stbd_out",  11.4,  -94.0, -7.4,  11.6, -141.2, -9.0, -4.6,  1.0),
    ]

    prop_objs = []
    for prop_name, xr, yr, zr, xh, yh, zh, z_hull, side in shafts:
        add_cylinder_between(bm, (xr, yr, zr), (xh, yh, zh), 0.52, 0.45, segs=12, mat_idx=0)
        # Main V-struts supporting shaft barrel just ahead of propeller hub
        ym, zm, xm = yh + 2.4, zh + 0.08, xh
        add_cylinder_between(bm, (xm, ym, zm), (xm - side * 2.5, ym + 1.4, z_hull + 0.8), 0.28, 0.36, segs=8, mat_idx=0)
        add_cylinder_between(bm, (xm, ym, zm), (xm + side * 1.8, ym + 1.4, z_hull + 1.2), 0.28, 0.36, segs=8, mat_idx=0)
        # Intermediate shaft strut
        yi, zi, xi = 0.5 * (yr + yh), 0.5 * (zr + zh), 0.5 * (xr + xh)
        add_cylinder_between(bm, (xi, yi, zi), (xi, yi + 1.0, zi + 3.6), 0.26, 0.34, segs=8, mat_idx=0)

        pbm = bmesh.new()
        add_five_blade_propeller(pbm, (0.0, 0.0, 0.0), radius=2.9, pitch_deg=32.0 * side, mat_idx=0)
        bmesh.ops.recalc_face_normals(pbm, faces=pbm.faces)
        pmesh = bpy.data.meshes.new(f"{prop_name}_mesh")
        pbm.to_mesh(pmesh)
        pbm.free()
        pobj = link_mesh_object(prop_name, pmesh, collection, materials=[mats["bronze"]], smooth=False)
        pobj.location = (xh, yh - 0.8, zh)
        prop_objs.append(pobj)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new("ford_propulsion_mesh")
    bm.to_mesh(mesh)
    bm.free()

    static_obj = link_mesh_object(
        "ford_propulsion",
        mesh,
        collection,
        materials=[mats["hull_red"]],
        smooth=False,
    )

    rudder_objs = [
        build_pivoting_rudder("ford_rudder_port", -6.2, -156.5, collection, mats),
        build_pivoting_rudder("ford_rudder_stbd",  6.2, -156.5, collection, mats),
    ]
    return [static_obj] + prop_objs + rudder_objs


# =============================================================================
# 8. CVN-78 STEALTH AFT ISLAND (ford_island)
# =============================================================================
def add_box_solid(bm, x0, x1, y0, y1, z0, z1, mat_idx=0):
    bv = [
        bm.verts.new((x0, y0, z0)), bm.verts.new((x1, y0, z0)),
        bm.verts.new((x1, y1, z0)), bm.verts.new((x0, y1, z0)),
        bm.verts.new((x0, y0, z1)), bm.verts.new((x1, y0, z1)),
        bm.verts.new((x1, y1, z1)), bm.verts.new((x0, y1, z1)),
    ]
    for q in [
        (0, 3, 2, 1), (4, 5, 6, 7),
        (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7),
    ]:
        bm.faces.new([bv[idx] for idx in q]).material_index = mat_idx


def add_chamfered_tower(bm, levels, mat_idx=0):
    """Loft a watertight 8-sided stealth tower across Z levels.

    Each level: (z, x0, x1, y0, y1, c_pf, c_sf, c_sa, c_pa)
      where c_* are 45-degree corner chamfer lengths at:
      port-fwd (x0,y1), stbd-fwd (x1,y1), stbd-aft (x1,y0), port-aft (x0,y0).
    Returns the list of 8-vertex rings (in CCW order looking from +Z).
    """
    rings = []
    for z, x0, x1, y0, y1, cpf, csf, csa, cpa in levels:
        pts = [
            (x0 + cpa, y0,       z),  # 0: aft-port corner (aft edge)
            (x1 - csa, y0,       z),  # 1: aft-stbd corner (aft edge)
            (x1,       y0 + csa, z),  # 2: aft-stbd corner (stbd edge)
            (x1,       y1 - csf, z),  # 3: fwd-stbd corner (stbd edge)
            (x1 - csf, y1,       z),  # 4: fwd-stbd corner (fwd edge)
            (x0 + cpf, y1,       z),  # 5: fwd-port corner (fwd edge)
            (x0,       y1 - cpf, z),  # 6: fwd-port corner (port edge)
            (x0,       y0 + cpa, z),  # 7: aft-port corner (port edge)
        ]
        rings.append([bm.verts.new(p) for p in pts])

    for i in range(len(rings) - 1):
        r0, r1 = rings[i], rings[i + 1]
        for j in range(8):
            jn = (j + 1) % 8
            bm.faces.new((r0[j], r0[jn], r1[jn], r1[j])).material_index = mat_idx

    bm.faces.new(list(reversed(rings[0]))).material_index = mat_idx
    bm.faces.new(rings[-1]).material_index = mat_idx
    return rings


def add_radar_array_on_quad(bm, v_bl, v_br, v_tr, v_tl, u_center, v_center,
                            panel_w, panel_h, thickness=0.35, chamfer=0.45,
                            mat_frame=4, mat_face=2):
    """Mount a flush chamfered octagonal AESA radar panel on a sloped tower face.

    v_bl, v_br, v_tr, v_tl are Vector positions of the host quad (CCW from outside).
    u_center, v_center in [0, 1] place the panel on the quad.
    """
    # Compute local orthonormal basis on the sloped face
    p_bot = v_bl.lerp(v_br, u_center)
    p_top = v_tl.lerp(v_tr, u_center)
    center = p_bot.lerp(p_top, v_center)

    u_dir = (v_br - v_bl).normalized()
    v_raw = (v_tl - v_bl)
    normal = u_dir.cross(v_raw).normalized()
    v_dir = normal.cross(u_dir).normalized()

    hw = panel_w * 0.5
    hh = panel_h * 0.5
    c = min(chamfer, hw * 0.45, hh * 0.45)

    # 8-point octagonal silhouette in local (u, v)
    oct_uv = [
        (-hw + c, -hh),
        ( hw - c, -hh),
        ( hw,     -hh + c),
        ( hw,      hh - c),
        ( hw - c,  hh),
        (-hw + c,  hh),
        (-hw,      hh - c),
        (-hw,     -hh + c),
    ]

    # Back ring embedded slightly inside wall (-0.12m) so zero gap on sloped faces
    back = [bm.verts.new(center + u_dir * u + v_dir * v - normal * 0.12) for u, v in oct_uv]
    front = [bm.verts.new(center + u_dir * u + v_dir * v + normal * thickness) for u, v in oct_uv]

    for j in range(8):
        jn = (j + 1) % 8
        bm.faces.new((back[j], back[jn], front[jn], front[j])).material_index = mat_frame
    bm.faces.new(list(reversed(back))).material_index = mat_frame
    bm.faces.new(front).material_index = mat_face


def add_uv_sphere_solid(bm, center, radius, segs=16, rings=10, mat_idx=3):
    """Add a closed UV sphere (for SATCOM radomes & TACAN dome)."""
    c = Vector(center)
    bot = bm.verts.new(c + Vector((0.0, 0.0, -radius)))
    top = bm.verts.new(c + Vector((0.0, 0.0,  radius)))
    lat_rings = []
    for r in range(1, rings):
        phi = -0.5 * math.pi + math.pi * r / rings
        z = radius * math.sin(phi)
        rad = radius * math.cos(phi)
        ring = []
        for s in range(segs):
            ang = 2.0 * math.pi * s / segs
            ring.append(bm.verts.new(c + Vector((rad * math.cos(ang), rad * math.sin(ang), z))))
        lat_rings.append(ring)

    for s in range(segs):
        sn = (s + 1) % segs
        bm.faces.new((bot, lat_rings[0][sn], lat_rings[0][s])).material_index = mat_idx
        bm.faces.new((top, lat_rings[-1][s], lat_rings[-1][sn])).material_index = mat_idx

    for r in range(len(lat_rings) - 1):
        r0, r1 = lat_rings[r], lat_rings[r + 1]
        for s in range(segs):
            sn = (s + 1) % segs
            bm.faces.new((r0[s], r0[sn], r1[sn], r1[s])).material_index = mat_idx


def add_glare_window_cab(bm, x0_bot, x1_bot, y0_bot, y1_bot,
                         z_chin, z_sill, z_head, z_roof,
                         rake_out=0.65, overhang=0.45,
                         glass_sides=("fwd", "port", "stbd"),
                         mat_hull=0, mat_glass=1):
    """Build a cantilevered bridge / Pri-Fly cab with glare-angled dark windows.

    Windows slant outward from bottom (z_sill) to top (z_head), just like real
    CVN-78 Navigation Bridge and Pri-Fly glazing.
    """
    # Sloped underside chin -> sill -> outward-raked window head -> overhanging roof
    levels_body = [
        (z_chin, x0_bot + 1.0, x1_bot - 0.6, y0_bot + 0.6, y1_bot - 0.8, 0.8, 0.8, 0.6, 0.6),
        (z_sill, x0_bot,       x1_bot,       y0_bot,       y1_bot,       1.2, 1.2, 0.8, 0.8),
    ]
    add_chamfered_tower(bm, levels_body, mat_idx=mat_hull)

    # Window band (outward raked)
    dx_p = -rake_out if "port" in glass_sides else 0.0
    dx_s =  rake_out if "stbd" in glass_sides else 0.0
    dy_f =  rake_out if "fwd"  in glass_sides else 0.0
    dy_a = -rake_out if "aft"  in glass_sides else 0.0

    r_sill_pts = [
        (x0_bot + 0.8, y0_bot,       z_sill),
        (x1_bot - 0.8, y0_bot,       z_sill),
        (x1_bot,       y0_bot + 0.8, z_sill),
        (x1_bot,       y1_bot - 1.2, z_sill),
        (x1_bot - 1.2, y1_bot,       z_sill),
        (x0_bot + 1.2, y1_bot,       z_sill),
        (x0_bot,       y1_bot - 1.2, z_sill),
        (x0_bot,       y0_bot + 0.8, z_sill),
    ]
    r_head_pts = [
        (x0_bot + dx_p + 0.8, y0_bot + dy_a,       z_head),
        (x1_bot + dx_s - 0.8, y0_bot + dy_a,       z_head),
        (x1_bot + dx_s,       y0_bot + dy_a + 0.8, z_head),
        (x1_bot + dx_s,       y1_bot + dy_f - 1.2, z_head),
        (x1_bot + dx_s - 1.2, y1_bot + dy_f,       z_head),
        (x0_bot + dx_p + 1.2, y1_bot + dy_f,       z_head),
        (x0_bot + dx_p,       y1_bot + dy_f - 1.2, z_head),
        (x0_bot + dx_p,       y0_bot + dy_a + 0.8, z_head),
    ]
    r0 = [bm.verts.new(p) for p in r_sill_pts]
    r1 = [bm.verts.new(p) for p in r_head_pts]

    # Map each of the 8 faces to its orientation to decide glass vs hull steel
    face_tags = [
        "aft",        # 0->1
        "aft_stbd",   # 1->2
        "stbd",       # 2->3
        "fwd_stbd",   # 3->4
        "fwd",        # 4->5
        "fwd_port",   # 5->6
        "port",       # 6->7
        "aft_port",   # 7->0
    ]
    for j in range(8):
        jn = (j + 1) % 8
        tag = face_tags[j]
        is_glass = any(s in tag for s in glass_sides)
        f = bm.faces.new((r0[j], r0[jn], r1[jn], r1[j]))
        f.material_index = mat_glass if is_glass else mat_hull
    bm.faces.new(list(reversed(r0))).material_index = mat_hull
    bm.faces.new(r1).material_index = mat_hull

    # Crisp overhanging eyebrow roof cap
    add_chamfered_tower(
        bm,
        [
            (z_head, x0_bot + dx_p - overhang, x1_bot + dx_s + overhang,
             y0_bot + dy_a - (overhang if "aft" in glass_sides else 0.1),
             y1_bot + dy_f + (overhang if "fwd" in glass_sides else 0.1),
             1.2, 1.2, 0.8, 0.8),
            (z_roof, x0_bot + dx_p - overhang * 0.6, x1_bot + dx_s + overhang * 0.6,
             y0_bot + dy_a - (overhang * 0.6 if "aft" in glass_sides else 0.1),
             y1_bot + dy_f + (overhang * 0.6 if "fwd" in glass_sides else 0.1),
             1.2, 1.2, 0.8, 0.8),
        ],
        mat_idx=mat_hull,
    )


def build_island(collection, mats):
    """Build an authentic USS Gerald R. Ford (CVN-78) aft stealth island.

    Materials slots:
      0: hull_gray
      1: glass (dark tinted bridge & Pri-Fly windows)
      2: radar_panel (AN/SPY-4 & AN/SPY-3 AESA phased arrays)
      3: radome_white (SATCOM & TACAN domes)
      4: catwalk (dark steel walkways, frames, yardarms)
    """
    bm = bmesh.new()

    # --- TIER 1: SLEEK LOWER ISLAND TOWER (Z = 19.65 .. 38.6) ---
    # Compact CVN-78 footprint at starboard aft deck edge (X=25.2..35.4, Y=-102..-75)
    # Tumblehome sides taper gently inward for radar cross-section reduction.
    add_chamfered_tower(
        bm,
        [
            (19.65, 25.2, 35.4, -102.0, -75.0, 1.2, 1.2, 1.2, 1.2),
            (26.50, 25.4, 35.2, -101.6, -75.2, 1.3, 1.3, 1.3, 1.3),
            (33.50, 25.6, 35.0, -101.0, -75.6, 1.5, 1.5, 1.5, 1.5),
            (38.60, 25.8, 34.8, -100.4, -76.2, 1.8, 1.8, 1.8, 1.8),
        ],
        mat_idx=0,
    )

    # Starboard deck-edge overhang sponson bracket beneath island outer edge
    add_box_solid(bm, 34.6, 36.4, -101.5, -75.5, 18.6, 22.8, mat_idx=0)
    # Lower port Flight Deck Control observation bay (overlooking flight deck)
    add_glare_window_cab(
        bm,
        x0_bot=24.1, x1_bot=26.0,
        y0_bot=-92.5, y1_bot=-82.5,
        z_chin=21.8, z_sill=23.0, z_head=25.1, z_roof=25.7,
        rake_out=0.35, overhang=0.25,
        glass_sides=("port", "fwd", "aft"),
        mat_hull=0, mat_glass=1,
    )

    # Exterior 02/03-level walkways wrapping around lower island
    add_box_solid(bm, 24.4, 36.0, -102.8, -74.3, 26.2, 26.8, mat_idx=4)
    add_box_solid(bm, 24.8, 35.8, -102.2, -74.5, 32.8, 33.4, mat_idx=4)

    # Flag Bridge forward window band (just below Navigation Bridge)
    add_glare_window_cab(
        bm,
        x0_bot=25.9, x1_bot=34.7,
        y0_bot=-77.5, y1_bot=-74.6,
        z_chin=28.6, z_sill=29.5, z_head=31.4, z_roof=32.0,
        rake_out=0.35, overhang=0.25,
        glass_sides=("fwd", "port", "stbd"),
        mat_hull=0, mat_glass=1,
    )

    # --- TIER 2: CANTILEVERED NAVIGATION BRIDGE & BRIDGE WINGS (Z = 33.2 .. 37.9) ---
    add_glare_window_cab(
        bm,
        x0_bot=24.4, x1_bot=36.6,
        y0_bot=-80.5, y1_bot=-72.8,
        z_chin=33.0, z_sill=34.4, z_head=37.0, z_roof=37.8,
        rake_out=0.60, overhang=0.45,
        glass_sides=("fwd", "port", "stbd"),
        mat_hull=0, mat_glass=1,
    )

    # --- TIER 3: ICONIC CANTILEVERED PRI-FLY CAB (Z = 36.8 .. 42.3) ---
    # Projects prominently inboard (-X out to X=21.8) above the flight deck
    # so the Air Boss has a 270-degree commanding view of launches & recoveries.
    add_glare_window_cab(
        bm,
        x0_bot=22.0, x1_bot=27.2,
        y0_bot=-95.2, y1_bot=-80.0,
        z_chin=36.6, z_sill=38.4, z_head=41.5, z_roof=42.2,
        rake_out=0.65, overhang=0.45,
        glass_sides=("port", "fwd", "aft"),
        mat_hull=0, mat_glass=1,
    )

    # --- TIER 4: FACETED DUAL-BAND RADAR (DBR) TOWER (Z = 38.4 .. 49.8) ---
    # Sloped stealth octagonal deckhouse carrying the 3 fixed faces of
    # AN/SPY-4 (S-band) + AN/SPY-3 (X-band) phased-array radar panels.
    dbr_rings = add_chamfered_tower(
        bm,
        [
            (38.4, 25.8, 34.8, -100.2, -76.5, 3.6, 3.6, 3.6, 3.6),
            (49.8, 27.1, 33.5,  -98.6, -78.1, 3.1, 3.1, 3.1, 3.1),
        ],
        mat_idx=0,
    )

    # Extract exact Vector coordinates of the sloped chamfered faces to mount
    # flush AN/SPY-4 (large lower) & AN/SPY-3 (smaller upper) AESA panels!
    # Ring vertex indices:
    #   face 1->2: aft-starboard chamfer
    #   face 3->4: fwd-starboard chamfer
    #   face 5->6: fwd-port chamfer
    #   face 7->0: aft-port chamfer
    # CVN-78 has 3 fixed DBR arrays covering 360°: fwd-stbd (3->4), aft-stbd (1->2), and port (6->7 / 5->6).
    r_lo = [v.co.copy() for v in dbr_rings[0]]
    r_hi = [v.co.copy() for v in dbr_rings[1]]

    # 1. Forward-Starboard chamfer (3 -> 4)
    add_radar_array_on_quad(bm, r_lo[3], r_lo[4], r_hi[4], r_hi[3], 0.50, 0.34, 3.5, 3.5, thickness=0.32, chamfer=0.55)
    add_radar_array_on_quad(bm, r_lo[3], r_lo[4], r_hi[4], r_hi[3], 0.50, 0.74, 2.3, 2.6, thickness=0.30, chamfer=0.35)

    # 2. Aft-Starboard chamfer (1 -> 2)
    add_radar_array_on_quad(bm, r_lo[1], r_lo[2], r_hi[2], r_hi[1], 0.50, 0.34, 3.5, 3.5, thickness=0.32, chamfer=0.55)
    add_radar_array_on_quad(bm, r_lo[1], r_lo[2], r_hi[2], r_hi[1], 0.50, 0.74, 2.3, 2.6, thickness=0.30, chamfer=0.35)

    # 3. Port broadside facing flight deck (6 -> 7 upper, clean clearance above Pri-Fly roof)
    add_radar_array_on_quad(bm, r_lo[6], r_lo[7], r_hi[7], r_hi[6], 0.50, 0.58, 3.6, 3.6, thickness=0.30, chamfer=0.55)
    # Smaller SPY-3 array on forward-port chamfer (5 -> 6)
    add_radar_array_on_quad(bm, r_lo[5], r_lo[6], r_hi[6], r_hi[5], 0.50, 0.72, 2.3, 2.6, thickness=0.30, chamfer=0.35)

    # --- TIER 5: ENCLOSED STEALTH UPPER DECKHOUSE & MAIN MAST (Z = 49.6 .. 65.8) ---
    add_chamfered_tower(
        bm,
        [
            (49.6, 27.6, 33.0, -94.2, -82.4, 1.5, 1.5, 1.5, 1.5),
            (54.2, 28.4, 32.2, -92.6, -84.0, 1.2, 1.2, 1.2, 1.2),
        ],
        mat_idx=0,
    )

    # Tapered enclosed main pole mast (Z = 54.0 .. 64.2 -> TACAN dome at 65.2, ~77m above keel)
    mx, my = 30.3, -88.3
    add_cylinder_between(bm, (mx, my, 53.8), (mx, my, 63.8), 0.92, 0.36, segs=12, mat_idx=0)
    # Masthead sensor platform + TACAN dome (URN-25) + lightning spire
    add_box_solid(bm, mx - 1.1, mx + 1.1, my - 1.1, my + 1.1, 61.6, 62.0, mat_idx=4)
    add_cylinder_between(bm, (mx, my, 63.6), (mx, my, 64.7), 0.58, 0.58, segs=14, mat_idx=3)
    add_uv_sphere_solid(bm, (mx, my, 64.7), 0.58, segs=14, rings=8, mat_idx=3)
    add_cylinder_between(bm, (mx, my, 65.2), (mx, my, 66.6), 0.08, 0.03, segs=6, mat_idx=4)

    # Clean horizontal stealth yardarms (port-stbd + fore-aft crossbars so mast reads crisply from broadside)
    add_cylinder_between(bm, (mx - 5.4, my, 58.0), (mx + 5.4, my, 58.0), 0.16, 0.16, segs=8, mat_idx=4)
    add_cylinder_between(bm, (mx - 3.8, my, 60.8), (mx + 3.8, my, 60.8), 0.13, 0.13, segs=8, mat_idx=4)
    add_cylinder_between(bm, (mx, my - 2.6, 58.0), (mx, my + 2.6, 58.0), 0.14, 0.14, segs=8, mat_idx=4)
    add_cylinder_between(bm, (mx, my, 56.0), (mx - 3.2, my, 58.0), 0.10, 0.10, segs=6, mat_idx=4)
    add_cylinder_between(bm, (mx, my, 56.0), (mx + 3.2, my, 58.0), 0.10, 0.10, segs=6, mat_idx=4)

    # Forward navigation radar mounted cleanly on Navigation Bridge roof (clear of SPY-4 arrays)
    add_cylinder_between(bm, (30.3, -74.6, 37.7), (30.3, -74.6, 39.2), 0.32, 0.26, segs=10, mat_idx=0)
    add_box_solid(bm, 28.5, 32.1, -74.8, -74.4, 39.15, 39.55, mat_idx=3)

    # Aft air-traffic-control radar sponson & SPN-43 dish pedestal
    add_box_solid(bm, 27.8, 32.8, -102.6, -98.2, 36.8, 38.2, mat_idx=0)
    add_cylinder_between(bm, (30.3, -100.8, 38.2), (30.3, -100.8, 40.6), 0.40, 0.35, segs=10, mat_idx=0)
    add_box_solid(bm, 28.6, 32.0, -101.3, -100.3, 40.4, 41.9, mat_idx=4)

    # Iconic white golf-ball SATCOM radomes on solidly supported upper & aft platforms
    radomes = [
        (30.3, -80.2, 51.0, 1.25),   # Forward upper SATCOM radome
        (30.3, -96.4, 51.0, 1.25),   # Aft upper SATCOM radome
        (33.4, -99.8, 39.4, 0.85),   # Starboard aft lower SATCOM radome
        (27.2, -99.8, 39.4, 0.85),   # Port aft lower SATCOM radome
    ]
    for rx, ry, rz, r_rad in radomes:
        add_box_solid(bm, rx - 0.95, rx + 0.95, ry - 0.95, ry + 0.95, rz - 1.7, rz - 1.15, mat_idx=0)
        add_cylinder_between(bm, (rx, ry, rz - 1.2), (rx, ry, rz - 0.3), r_rad * 0.48, r_rad * 0.48, segs=10, mat_idx=0)
        add_uv_sphere_solid(bm, (rx, ry, rz), r_rad, segs=16, rings=10, mat_idx=3)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new("ford_island_mesh")
    bm.to_mesh(mesh)
    bm.free()

    return link_mesh_object(
        "ford_island",
        mesh,
        collection,
        materials=[
            mats["hull_gray"],
            mats["glass"],
            mats["radar_panel"],
            mats["radome_white"],
            mats["catwalk"],
        ],
        auto_smooth_deg=35.0,
    )


# =============================================================================
# MAIN ENTRYPOINT
# =============================================================================
EXPORT_GLB = "/home/ken/dev/subgame/assets/ships/ford/ford.glb"


def rebuild():
    import sys
    bpy.ops.wm.open_mainfile(filepath=INPUT_BLEND)

    # Remove old placeholders (preserving Cube bounding box and reference empties)
    for name in [
        "carrier_hull", "bulb", "Cube.001", "Cylinder.001", "Cylinder.002",
        "ford_lower_hull", "ford_bulbous_bow", "ford_aft_skeg",
        "ford_flight_deck", "ford_sponsons", "ford_bilge_keels",
        "ford_propulsion", "ford_island",
        "ford_elevator_1", "ford_elevator_2", "ford_elevator_3",
        "ford_prop_port_out", "ford_prop_port_in",
        "ford_prop_stbd_in", "ford_prop_stbd_out",
        "ford_rudder_port", "ford_rudder_stbd",
        "ford_deck_marks", "ford_side_decals",
    ]:
        obj = bpy.data.objects.get(name)
        if obj is not None:
            bpy.data.objects.remove(obj, do_unlink=True)

    hull_col = bpy.data.collections.get("Ford_Hull")
    if hull_col is None:
        hull_col = bpy.data.collections.new("Ford_Hull")
        bpy.context.scene.collection.children.link(hull_col)

    mats = create_materials()

    objs = (
        [
            build_lower_hull(hull_col, mats),
            build_aft_skeg(hull_col, mats),
            build_flight_deck(hull_col, mats),
            build_sponsons(hull_col, mats),
            build_bilge_keels(hull_col, mats),
            build_island(hull_col, mats),
        ]
        + build_propulsion(hull_col, mats)
        + build_elevators(hull_col, mats)
    )

    print("\n=== Rebuilt Ford-Class (CVN-78) Hull Summary ===")
    for obj in objs:
        m = obj.data
        bb = [obj.matrix_world @ Vector(c) for c in obj.bound_box]
        xs = [v.x for v in bb]; ys = [v.y for v in bb]; zs = [v.z for v in bb]
        bm = bmesh.new()
        bm.from_mesh(m)
        non_man = sum(1 for e in bm.edges if not e.is_manifold)
        bm.free()
        print(
            f"  {obj.name:18s}: verts={len(m.vertices):4d} faces={len(m.polygons):4d} "
            f"non_manifold={non_man:2d} "
            f"X[{min(xs):6.2f},{max(xs):6.2f}] "
            f"Y[{min(ys):7.2f},{max(ys):6.2f}] "
            f"Z[{min(zs):6.2f},{max(zs):5.2f}]"
        )

    bpy.ops.wm.save_as_mainfile(filepath=OUTPUT_BLEND)
    print(f"\nSaved: {OUTPUT_BLEND}")
    print("Re-run assets/ships/ford/apply_ford_markings.py to restore deck marks, hull numbers, and export ford.glb.")

    if "--export-glb" in sys.argv:
        print("WARNING: --export-glb writes the rebuilt hull only. Run apply_ford_markings.py afterward so ford.glb includes markings.")
        bpy.ops.object.select_all(action="DESELECT")
        for obj in objs:
            obj.select_set(True)
        bpy.ops.export_scene.gltf(
            filepath=EXPORT_GLB,
            export_format="GLB",
            use_selection=True,
            export_apply=True,
        )
        print(f"Exported: {EXPORT_GLB}")


if __name__ == "__main__":
    rebuild()
