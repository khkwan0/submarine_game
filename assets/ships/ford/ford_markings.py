#!/usr/bin/env python3
"""Build Ford flight-deck markings and side hull-number decals.

`apply_ford_markings.py` writes these meshes into ford_v2.blend. Coordinates
are ship-local meters in the exported Ford frame: +Y up, -Z bow, +X starboard.
`split_ford.py` imports the exported GLB nodes; it does not regenerate them.

Outputs used when authoring the blend:
  ford_deck_marks       white catapult, foul, and angled-deck landing marks
  ford_side_decals      hull number 80 on the island and bow
  ford_decals.png       alpha atlas for those numbers
"""
import json
import math
import os
import struct
import zlib

MODEL_SCALE = 3.28084  # meters -> feet
DECK_Y = 19.84
CAT_LEN_M = 300.0 / MODEL_SCALE  # 300 ft EMALS stroke
# Angled deck on this hull cants about 6.6 deg to port. Waist cats and the
# landing lane follow that angle. Bow cats toe in toward each other.
LAND_ANGLE_DEG = 6.6
LAND_HALF_W_M = 10.0
LAND_CENTER_Z = 158.0
LAND_CENTER_X = -2.0
WAIST_SEP_M = 12.0
BOW_TOE_DEG = 3.2
BOW_FINISH_Z = -157.0
BOW_FINISH_X = 11.2

# Flight-deck perimeter, including the three elevator notches.
DECK_POLY = [
    (-21.5, 166.5), (-26.5, 134.0), (-33.0, 118.0), (-21.5, 118.0), (-21.5, 92.0),
    (-33.0, 92.0), (-36.8, 40.0), (-43.0, -44.0), (-43.0, -52.0), (-32.5, -74.0),
    (-21.5, -96.0), (-19.0, -112.0), (-16.8, -140.0), (-14.8, -166.5),
    (14.8, -166.5), (16.8, -140.0), (19.0, -112.0), (21.5, -96.0), (31.5, -78.0),
    (35.0, -66.0), (35.0, -54.0), (22.0, -54.0), (22.0, -28.0), (35.0, -28.0),
    (35.0, -8.0), (22.0, -8.0), (22.0, 18.0), (35.0, 18.0), (35.0, 74.0),
    (35.0, 100.0), (35.0, 133.0), (32.5, 146.0), (27.5, 166.5),
]

# 7x11 block glyphs. Rows are top to bottom.
GLYPHS = {
    "7": [
        "1111111",
        "1111111",
        "0000011",
        "0000110",
        "0000110",
        "0001100",
        "0001100",
        "0011000",
        "0011000",
        "0110000",
        "0110000",
    ],
    "8": [
        "0111110",
        "1100011",
        "1100011",
        "1100011",
        "0111110",
        "1100011",
        "1100011",
        "1100011",
        "1100011",
        "1100011",
        "0111110",
    ],
    "0": [
        "0111110",
        "1100011",
        "1100011",
        "1100011",
        "1100011",
        "1100011",
        "1100011",
        "1100011",
        "1100011",
        "1100011",
        "0111110",
    ],
}


def _landing_axes():
    ang = math.radians(LAND_ANGLE_DEG)
    # Forward along the angled deck: toward the bow and to port.
    fwd = (-math.sin(ang), -math.cos(ang))
    stbd = (math.cos(ang), -math.sin(ang))
    return ang, fwd, stbd


def landing_center_x(z):
    ang, _fwd, _stbd = _landing_axes()
    return LAND_CENTER_X - (LAND_CENTER_Z - z) * math.tan(ang)


def catapults_m():
    """Return the four launch tracks in ship-local meters.

    start is the holdback, finish is the bow end of the stroke.
    Bow cats 1 and 2 toe in toward each other. Waist cats 3 and 4 follow
    the angled deck, stay parallel, and stop aft of the bow-cat holdbacks.
    """
    ang, fwd, stbd = _landing_axes()
    waist_hold_z = 152.0
    center = landing_center_x(waist_hold_z)
    # Cat 3 sits inside the landing lane, starboard of the centerline.
    # Cat 4 sits just starboard of the landing-area starboard sideline.
    start3 = (center + 4.5, waist_hold_z)
    start4 = (start3[0] + WAIST_SEP_M, waist_hold_z)
    finish3 = (start3[0] + fwd[0] * CAT_LEN_M, start3[1] + fwd[1] * CAT_LEN_M)
    finish4 = (start4[0] + fwd[0] * CAT_LEN_M, start4[1] + fwd[1] * CAT_LEN_M)

    toe = math.radians(BOW_TOE_DEG)
    bow_run = CAT_LEN_M * math.cos(toe)
    bow_shift = CAT_LEN_M * math.sin(toe)
    bow_start_z = BOW_FINISH_Z + bow_run
    return [
        {
            "id": 1,
            "start": (BOW_FINISH_X + bow_shift, bow_start_z),
            "finish": (BOW_FINISH_X, BOW_FINISH_Z),
        },
        {
            "id": 2,
            "start": (-(BOW_FINISH_X + bow_shift), bow_start_z),
            "finish": (-BOW_FINISH_X, BOW_FINISH_Z),
        },
        {"id": 3, "start": start3, "finish": finish3},
        {"id": 4, "start": start4, "finish": finish4},
    ]


def _read_glb(path):
    with open(path, "rb") as f:
        magic, ver, _length = struct.unpack("<III", f.read(12))
        if magic != 0x46546C67 or ver != 2:
            raise ValueError(f"{path} is not a glTF 2.0 binary")
        jlen, jtype = struct.unpack("<II", f.read(8))
        if jtype != 0x4E4F534A:
            raise ValueError(f"{path} missing JSON chunk")
        gltf = json.loads(f.read(jlen).decode("utf-8"))
        blen, btype = struct.unpack("<II", f.read(8))
        blob = f.read(blen) if btype == 0x004E4942 else b""
    return gltf, blob


def _read_accessor(gltf, blob, idx):
    acc = gltf["accessors"][idx]
    bv = gltf["bufferViews"][acc["bufferView"]]
    off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
    ncomp = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[acc["type"]]
    fmt = {5120: "b", 5121: "B", 5122: "h", 5123: "H", 5125: "I", 5126: "f"}[acc["componentType"]]
    stride = bv.get("byteStride", struct.calcsize(fmt) * ncomp)
    return [struct.unpack_from("<" + fmt * ncomp, blob, off + k * stride) for k in range(acc["count"])]


def _node_tris(gltf, blob, name, material=None):
    node = next(n for n in gltf["nodes"] if n.get("name") == name)
    mesh = gltf["meshes"][node["mesh"]]
    tris = []
    for prim in mesh["primitives"]:
        if material is not None and prim.get("material") != material:
            continue
        pos = _read_accessor(gltf, blob, prim["attributes"]["POSITION"])
        nrm = _read_accessor(gltf, blob, prim["attributes"]["NORMAL"])
        if "indices" in prim:
            ind = [v[0] for v in _read_accessor(gltf, blob, prim["indices"])]
        else:
            ind = list(range(len(pos)))
        for k in range(0, len(ind), 3):
            i0, i1, i2 = ind[k], ind[k + 1], ind[k + 2]
            tris.append((pos[i0], pos[i1], pos[i2], nrm[i0], nrm[i1], nrm[i2]))
    return tris


def _hit_axis(tris, a, b, axis, sign, min_n=0.2):
    """Outermost intersection of a line parallel to `axis` with side-facing tris.

    axis 0 = X (query YZ), axis 2 = Z (query XY).
    """
    best = None
    for p0, p1, p2, n0, n1, n2 in tris:
        if axis == 0:
            q = ((p0[1], p0[2]), (p1[1], p1[2]), (p2[1], p2[2]))
            ncomp = 0
            outro = 0
        else:
            q = ((p0[0], p0[1]), (p1[0], p1[1]), (p2[0], p2[1]))
            ncomp = 2
            outro = 2
        (ay, az), (by, bz), (cy, cz) = q
        denom = (by - ay) * (cz - az) - (bz - az) * (cy - ay)
        if abs(denom) < 1e-8:
            continue
        w1 = ((a - ay) * (cz - az) - (b - az) * (cy - ay)) / denom
        w2 = ((by - ay) * (b - az) - (bz - az) * (a - ay)) / denom
        w0 = 1.0 - w1 - w2
        if w0 < -1e-4 or w1 < -1e-4 or w2 < -1e-4:
            continue
        n = w0 * n0[ncomp] + w1 * n1[ncomp] + w2 * n2[ncomp]
        if sign > 0 and n < min_n:
            continue
        if sign < 0 and n > -min_n:
            continue
        val = w0 * p0[outro] + w1 * p1[outro] + w2 * p2[outro]
        if best is None or (sign > 0 and val > best) or (sign < 0 and val < best):
            best = val
    return best


class Mesh:
    def __init__(self):
        self.pos = []
        self.nrm = []
        self.uv = []
        self.ind = []

    def add_tri(self, p0, p1, p2, n, uv0, uv1, uv2):
        e1 = (p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2])
        e2 = (p2[0] - p0[0], p2[1] - p0[1], p2[2] - p0[2])
        cx = e1[1] * e2[2] - e1[2] * e2[1]
        cy = e1[2] * e2[0] - e1[0] * e2[2]
        cz = e1[0] * e2[1] - e1[1] * e2[0]
        if cx * n[0] + cy * n[1] + cz * n[2] < 0.0:
            p1, p2 = p2, p1
            uv1, uv2 = uv2, uv1
        base = len(self.pos)
        self.pos.extend((p0, p1, p2))
        self.nrm.extend((n, n, n))
        self.uv.extend((uv0, uv1, uv2))
        self.ind.extend((base, base + 1, base + 2))

    def add_quad(self, p0, p1, p2, p3, n, uv0, uv1, uv2, uv3):
        # p0-p1-p2-p3 wound so the geometric normal matches n
        self.add_tri(p0, p1, p2, n, uv0, uv1, uv2)
        self.add_tri(p0, p2, p3, n, uv0, uv2, uv3)


def _write_glb(path, name, mesh):
    buf = bytearray()
    bvs = []
    accs = []

    def add_bv(data, target=None):
        while len(buf) % 4:
            buf.append(0)
        off = len(buf)
        buf.extend(data)
        bv = {"buffer": 0, "byteOffset": off, "byteLength": len(data)}
        if target:
            bv["target"] = target
        bvs.append(bv)
        return len(bvs) - 1

    bv_p = add_bv(b"".join(struct.pack("<fff", *p) for p in mesh.pos), 34962)
    accs.append({
        "bufferView": bv_p, "componentType": 5126, "count": len(mesh.pos), "type": "VEC3",
        "min": [min(p[k] for p in mesh.pos) for k in range(3)],
        "max": [max(p[k] for p in mesh.pos) for k in range(3)],
    })
    bv_n = add_bv(b"".join(struct.pack("<fff", *v) for v in mesh.nrm), 34962)
    accs.append({"bufferView": bv_n, "componentType": 5126, "count": len(mesh.nrm), "type": "VEC3"})
    bv_u = add_bv(b"".join(struct.pack("<ff", u, v) for u, v in mesh.uv), 34962)
    accs.append({"bufferView": bv_u, "componentType": 5126, "count": len(mesh.uv), "type": "VEC2"})
    bv_i = add_bv(b"".join(struct.pack("<I", i) for i in mesh.ind), 34963)
    accs.append({"bufferView": bv_i, "componentType": 5125, "count": len(mesh.ind), "type": "SCALAR"})

    gltf = {
        "asset": {"version": "2.0", "generator": "ford_markings.py"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": name, "mesh": 0}],
        "meshes": [{
            "name": name,
            "primitives": [{
                "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
                "indices": 3,
            }],
        }],
        "accessors": accs,
        "bufferViews": bvs,
        "buffers": [{"byteLength": len(buf)}],
    }
    jb = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    while len(jb) % 4:
        jb += b" "
    while len(buf) % 4:
        buf.append(0)
    total = 12 + 8 + len(jb) + 8 + len(buf)
    with open(path, "wb") as out:
        out.write(struct.pack("<III", 0x46546C67, 2, total))
        out.write(struct.pack("<II", len(jb), 0x4E4F534A))
        out.write(jb)
        out.write(struct.pack("<II", len(buf), 0x004E4942))
        out.write(buf)
    return total


def _write_rgba_png(path, width, height, pixels):
    def chunk(ctype, data):
        crc = zlib.crc32(ctype + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + ctype + data + struct.pack(">I", crc)

    raw = bytearray()
    for y in range(height):
        raw.append(0)
        raw.extend(pixels[y * width * 4:(y + 1) * width * 4])
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    png = (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(bytes(raw), 9))
        + chunk(b"IEND", b"")
    )
    with open(path, "wb") as f:
        f.write(png)


def write_decal_atlas(path):
    """White '80' with a dark edge, transparent background. 256x128."""
    width, height = 256, 128
    pix = bytearray(width * height * 4)
    scale = 8
    glyph_w, glyph_h = 7, 11
    gap = 2
    text_w = (glyph_w * 2 + gap) * scale
    text_h = glyph_h * scale
    ox = (width - text_w) // 2
    oy = (height - text_h) // 2

    def put(x, y, rgba):
        if 0 <= x < width and 0 <= y < height:
            i = (y * width + x) * 4
            pix[i:i + 4] = bytes(rgba)

    ink = []
    for gi, ch in enumerate("80"):
        glyph = GLYPHS[ch]
        gx = ox + gi * (glyph_w + gap) * scale
        for row, bits in enumerate(glyph):
            for col, bit in enumerate(bits):
                if bit != "1":
                    continue
                for dy in range(scale):
                    for dx in range(scale):
                        ink.append((gx + col * scale + dx, oy + row * scale + dy))

    for x, y in ink:
        for oy2 in range(-2, 3):
            for ox2 in range(-2, 3):
                if ox2 * ox2 + oy2 * oy2 <= 5:
                    put(x + ox2, y + oy2, (12, 14, 16, 230))
    for x, y in ink:
        put(x, y, (236, 236, 232, 255))
    _write_rgba_png(path, width, height, pix)


def _inside(x, z, poly=DECK_POLY):
    n = len(poly)
    c = False
    j = n - 1
    for i in range(n):
        xi, zi = poly[i]
        xj, zj = poly[j]
        if (zi > z) != (zj > z):
            xint = (xj - xi) * (z - zi) / (zj - zi + 1e-12) + xi
            if x < xint:
                c = not c
        j = i
    return c


def _add_deck_strip(mesh, a, b, width, uv, y=DECK_Y):
    dx, dz = b[0] - a[0], b[1] - a[1]
    length = math.hypot(dx, dz)
    if length < 0.05:
        return
    nx, nz = -dz / length, dx / length
    hw = width * 0.5
    p0 = (a[0] + nx * hw, y, a[1] + nz * hw)
    p1 = (a[0] - nx * hw, y, a[1] - nz * hw)
    p2 = (b[0] - nx * hw, y, b[1] - nz * hw)
    p3 = (b[0] + nx * hw, y, b[1] + nz * hw)
    # Upward normal, CCW when viewed from above.
    mesh.add_quad(p0, p3, p2, p1, (0.0, 1.0, 0.0), uv, uv, uv, uv)


def _add_dashed(mesh, a, b, width, uv, dash=6.0, gap=4.0):
    dx, dz = b[0] - a[0], b[1] - a[1]
    length = math.hypot(dx, dz)
    if length < 0.05:
        return
    ux, uz = dx / length, dz / length
    t = 0.0
    while t < length - 0.2:
        t1 = min(length, t + dash)
        _add_deck_strip(
            mesh,
            (a[0] + ux * t, a[1] + uz * t),
            (a[0] + ux * t1, a[1] + uz * t1),
            width,
            uv,
        )
        t = t1 + gap


def _foul_lines(mesh, uv):
    """Continuous white foul line inset from the flight-deck edge."""
    inset = 1.45
    samples = []
    n = len(DECK_POLY)
    for i in range(n):
        x0, z0 = DECK_POLY[i]
        x1, z1 = DECK_POLY[(i + 1) % n]
        dx, dz = x1 - x0, z1 - z0
        length = math.hypot(dx, dz)
        if length < 1e-4:
            continue
        steps = max(1, int(math.ceil(length / 1.6)))
        nx, nz = -dz / length, dx / length
        mx, mz = 0.5 * (x0 + x1), 0.5 * (z0 + z1)
        if not _inside(mx + nx * 0.35, mz + nz * 0.35):
            nx, nz = -nx, -nz
        for s in range(steps):
            t = s / float(steps)
            samples.append((x0 + dx * t + nx * inset, z0 + dz * t + nz * inset))
    for i, a in enumerate(samples):
        b = samples[(i + 1) % len(samples)]
        if not (_inside(a[0], a[1]) and _inside(b[0], b[1])):
            continue
        if math.hypot(b[0] - a[0], b[1] - a[1]) > 5.5:
            continue
        _add_deck_strip(mesh, a, b, 0.36, uv)


def _catapult_marks(mesh, uv):
    for cat in catapults_m():
        start, finish = cat["start"], cat["finish"]
        _add_deck_strip(mesh, start, finish, 0.72, uv)
        dx, dz = finish[0] - start[0], finish[1] - start[1]
        length = math.hypot(dx, dz)
        nx, nz = -dz / length, dx / length
        for side in (-1.0, 1.0):
            ox, oz = nx * 0.95 * side, nz * 0.95 * side
            _add_deck_strip(
                mesh,
                (start[0] + ox, start[1] + oz),
                (finish[0] + ox, finish[1] + oz),
                0.16,
                uv,
            )
        # Holdback bar just aft of the stroke start.
        ux, uz = dx / length, dz / length
        hx, hz = start[0] - ux * 1.6, start[1] - uz * 1.6
        _add_deck_strip(
            mesh,
            (hx - nx * 1.7, hz - nz * 1.7),
            (hx + nx * 1.7, hz + nz * 1.7),
            0.38,
            uv,
        )


def _deck_margin(x, z, margin=1.2):
    if not _inside(x, z):
        return False
    for dx, dz in ((margin, 0.0), (-margin, 0.0), (0.0, margin), (0.0, -margin)):
        if not _inside(x + dx, z + dz):
            return False
    return True


def _add_deck_line(mesh, a, b, width, uv, step=1.4):
    dx, dz = b[0] - a[0], b[1] - a[1]
    length = math.hypot(dx, dz)
    if length < 0.05:
        return
    n = max(1, int(math.ceil(length / step)))
    prev = None
    for i in range(n + 1):
        t = i / float(n)
        p = (a[0] + dx * t, a[1] + dz * t)
        if _deck_margin(p[0], p[1], 0.8):
            if prev is not None:
                _add_deck_strip(mesh, prev, p, width, uv)
            prev = p
        else:
            prev = None


def _landing_marks(mesh, uv):
    """Full-width angled-deck landing pattern: ladder, sidelines, dashed centerline."""
    _ang, fwd, stbd = _landing_axes()
    stern_z = 163.0
    bow_z = -28.0
    center_stern = (landing_center_x(stern_z), stern_z)
    center_bow = (landing_center_x(bow_z), bow_z)

    def offset(p, dist):
        return (p[0] + stbd[0] * dist, p[1] + stbd[1] * dist)

    port_stern = offset(center_stern, -LAND_HALF_W_M)
    port_bow = offset(center_bow, -LAND_HALF_W_M)
    stbd_stern = offset(center_stern, LAND_HALF_W_M)
    stbd_bow = offset(center_bow, LAND_HALF_W_M)
    _add_deck_line(mesh, port_stern, port_bow, 0.48, uv)
    _add_deck_line(mesh, stbd_stern, stbd_bow, 0.48, uv)

    # Thick dashed centerline, matching the landing-lane blocks.
    dx = center_bow[0] - center_stern[0]
    dz = center_bow[1] - center_stern[1]
    length = math.hypot(dx, dz)
    ux, uz = dx / length, dz / length
    dash, gap = 11.0, 7.5
    t = 2.0
    while t < length - 1.0:
        t1 = min(length, t + dash)
        a = (center_stern[0] + ux * t, center_stern[1] + uz * t)
        b = (center_stern[0] + ux * t1, center_stern[1] + uz * t1)
        if _deck_margin(a[0], a[1], 0.8) and _deck_margin(b[0], b[1], 0.8):
            _add_deck_strip(mesh, a, b, 1.85, uv)
        t = t1 + gap

    # Port ladder spans from the landing sideline out toward the deck edge.
    spacing = 8.5
    t = 4.0
    rail_pts = []
    while t < length - 2.0:
        cx = center_stern[0] + ux * t
        cz = center_stern[1] + uz * t
        inner = (cx - stbd[0] * (LAND_HALF_W_M + 0.7), cz - stbd[1] * (LAND_HALF_W_M + 0.7))
        outer = None
        for dist in range(2, 16):
            px = inner[0] - stbd[0] * dist
            pz = inner[1] - stbd[1] * dist
            if not _deck_margin(px, pz, 1.5):
                break
            outer = (px, pz)
        if outer is not None and math.hypot(outer[0] - inner[0], outer[1] - inner[1]) > 2.5:
            _add_deck_strip(mesh, inner, outer, 0.38, uv)
            rail_pts.append(outer)
        t += spacing
    for i in range(len(rail_pts) - 1):
        if math.hypot(rail_pts[i + 1][0] - rail_pts[i][0], rail_pts[i + 1][1] - rail_pts[i][1]) < spacing * 1.6:
            _add_deck_strip(mesh, rail_pts[i], rail_pts[i + 1], 0.32, uv)


def make_deck_mark_mesh(uv=(0.0, 0.0)):
    mesh = Mesh()
    _foul_lines(mesh, uv)
    _catapult_marks(mesh, uv)
    _landing_marks(mesh, uv)
    if not mesh.pos:
        raise RuntimeError("deck marks mesh is empty")
    return mesh


def build_deck_marks(path, swatch_u):
    mesh = make_deck_mark_mesh((swatch_u, 0.5))
    total = _write_glb(path, "ford_deck_marks", mesh)
    print(f"Wrote ford_deck_marks.glb ({total} bytes, {len(mesh.pos)} verts, {len(mesh.ind)//3} tris)")


def _decal_quad(mesh, corners, normal, u0, v0, u1, v1):
    """corners are BL, BR, TR, TL as seen from outside.

    v0/v1 are number-local, with 0 at the bottom of the digit. Defold samples
    the atlas with v=0 at the top, matching the Virginia hull-number UVs, so
    the stored V is flipped.
    """
    bl, br, tr, tl = corners
    mesh.add_quad(
        bl, br, tr, tl, normal,
        (u0, 1.0 - v0), (u1, 1.0 - v0), (u1, 1.0 - v1), (u0, 1.0 - v1),
    )


def _side_number(mesh, tris, side, z_left, z_right, y0, y1, offset):
    """Conform a hull number to the bow side. z_left/z_right are screen left/right."""
    cols, rows = 10, 6
    grid = []
    for r in range(rows + 1):
        y = y0 + (y1 - y0) * r / rows
        row = []
        for c in range(cols + 1):
            z = z_left + (z_right - z_left) * c / cols
            x = _hit_axis(tris, y, z, 0, side)
            if x is None:
                return False
            row.append((x + side * offset, y, z))
        grid.append(row)
    normal = (float(side), 0.0, 0.0)
    for r in range(rows):
        for c in range(cols):
            u_a = c / cols
            u_b = (c + 1) / cols
            # r=0 is the bottom of the number. Defold samples v=0 at the top of the atlas.
            v_a = 1.0 - r / rows
            v_b = 1.0 - (r + 1) / rows
            p00 = grid[r][c]
            p10 = grid[r][c + 1]
            p11 = grid[r + 1][c + 1]
            p01 = grid[r + 1][c]
            # Screen-left is z_left. On starboard, screen left is +Z, so c increases toward -Z
            # only if z_right < z_left. UV u follows the column order we pass in.
            if side > 0:
                mesh.add_quad(p00, p10, p11, p01, normal, (u_a, v_a), (u_b, v_a), (u_b, v_b), (u_a, v_b))
            else:
                mesh.add_quad(p10, p00, p01, p11, normal, (u_b, v_a), (u_a, v_a), (u_a, v_b), (u_b, v_b))
    return True


def make_side_decal_mesh(src_glb):
    gltf, blob = _read_glb(src_glb)
    hull = _node_tris(gltf, blob, "ford_lower_hull", 0)
    island = _node_tris(gltf, blob, "ford_island")
    mesh = Mesh()

    # Island numbers sit on the flat mid-island sides.
    island_y0, island_y1 = 27.7, 33.3
    island_z_a, island_z_b = 84.4, 92.2
    for side in (1.0, -1.0):
        samples = []
        for y in (island_y0, 0.5 * (island_y0 + island_y1), island_y1):
            for z in (island_z_a, 0.5 * (island_z_a + island_z_b), island_z_b):
                hit = _hit_axis(island, y, z, 0, side, min_n=0.15)
                if hit is not None:
                    samples.append(hit)
        if len(samples) < 6:
            print(f"WARNING: island side {side:+.0f} missed hull-number samples")
            continue
        x = (max(samples) if side > 0 else min(samples)) + side * 0.10
        if side > 0:
            # Viewed from starboard, screen left is +Z.
            corners = [
                (x, island_y0, island_z_b),
                (x, island_y0, island_z_a),
                (x, island_y1, island_z_a),
                (x, island_y1, island_z_b),
            ]
        else:
            # Viewed from port, screen left is -Z.
            corners = [
                (x, island_y0, island_z_a),
                (x, island_y0, island_z_b),
                (x, island_y1, island_z_b),
                (x, island_y1, island_z_a),
            ]
        _decal_quad(mesh, corners, (side, 0.0, 0.0), 0.0, 0.0, 1.0, 1.0)

    # Bow numbers follow the flared hull. Screen-left/right chosen per side.
    bow_y0, bow_y1 = 6.3, 12.1
    if not _side_number(mesh, hull, 1.0, -120.0, -133.5, bow_y0, bow_y1, 0.12):
        print("WARNING: starboard bow number could not follow the hull")
    if not _side_number(mesh, hull, -1.0, -133.5, -120.0, bow_y0, bow_y1, 0.12):
        print("WARNING: port bow number could not follow the hull")

    if not mesh.pos:
        raise RuntimeError("side decal mesh is empty")
    return mesh


def build_side_decals(src_glb, glb_path, png_path):
    write_decal_atlas(png_path)
    mesh = make_side_decal_mesh(src_glb)
    total = _write_glb(glb_path, "ford_side_decals", mesh)
    print(f"Wrote ford_side_decals.glb ({total} bytes, {len(mesh.pos)} verts, {len(mesh.ind)//3} tris)")
    print(f"Wrote {os.path.basename(png_path)}")


def print_catapult_specs():
    print("\nCatapult launch references (ship-local feet, bow -Z, +X starboard):")
    y_ft = 19.8 * MODEL_SCALE
    for cat in catapults_m():
        sx, sz = cat["start"]
        fx, fz = cat["finish"]
        dx, dz = fx - sx, fz - sz
        length = math.hypot(dx, dz)
        print(
            f"  cat {cat['id']}: start ({sx * MODEL_SCALE:.2f}, {y_ft:.2f}, {sz * MODEL_SCALE:.2f}) "
            f"finish ({fx * MODEL_SCALE:.2f}, {y_ft:.2f}, {fz * MODEL_SCALE:.2f}) "
            f"dir ({dx / length:.4f}, {dz / length:.4f}) length_ft {length * MODEL_SCALE:.1f}"
        )


def build_markings(asset_dir, swatch_index, swatch_count):
    swatch_u = (swatch_index + 0.5) / float(swatch_count)
    build_deck_marks(os.path.join(asset_dir, "ford_deck_marks.glb"), swatch_u)
    build_side_decals(
        os.path.join(asset_dir, "ford.glb"),
        os.path.join(asset_dir, "ford_side_decals.glb"),
        os.path.join(asset_dir, "ford_decals.png"),
    )
    print_catapult_specs()
