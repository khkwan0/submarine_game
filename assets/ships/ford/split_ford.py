#!/usr/bin/env python3
"""Split assets/ships/ford/ford.glb into Defold per-part GLBs + palette texture.

- Merges all static hull/deck/island/propulsion nodes into `ford_body.glb`.
- Extracts the 3 movable starboard aircraft elevators into `ford_elevator_1.glb`,
  `ford_elevator_2.glb`, and `ford_elevator_3.glb`, re-centered around each
  elevator's top-center pivot so Defold child GameObjects animate cleanly along
  local Y (between flight deck and hangar deck).
- Merges all material primitives of each output part into a single primitive and
  bakes Blender PBR `baseColorFactor` colors into `ford_palette.png` swatch UVs
  so Defold's single-material `.model` renders every color accurately.
- Imports `ford_deck_marks` from the GLB with the same palette bake.
- Imports `ford_side_decals` with the source UVs preserved, and extracts the
  embedded hull-number image to `ford_decals.png`.
- Missing marking nodes warn and leave the previous output files in place.

Run with:
    python3 assets/ships/ford/split_ford.py
"""
import json
import os
import struct
import sys
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from ford_markings import print_catapult_specs

DIR = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(DIR, "ford.glb")
PALETTE_PATH = os.path.join(DIR, "ford_palette.png")

SWATCH_WIDTH = 16
SWATCH_HEIGHT = 8
DEFAULT_RGB = (158, 168, 178)  # fallback haze gray
SWATCH_MATCH_TOL_SQ = 3 * (6 ** 2)
SIDE_DECAL_NODES = ["ford_side_decals", "ford_side_decals.001"]
DECAL_PNG = "ford_decals.png"
UPWARD_NORMAL_NODES = {"Plane.002"}

# (output_glb_name, source_node_names, pivot_mode)
#   pivot_mode = "origin"      -> keep vertices in ship local space (0, 0, 0)
#   pivot_mode = "top_center"  -> re-center vertices around (cx, y_max, cz)
#   pivot_mode = "node_origin" -> re-center around the source node's exact world translation (zero-wobble hubs)
PART_SPECS = [
    (
        "ford_body.glb",
        [
            "ford_lower_hull",
            "ford_bow_anchors",
            "ford_bow_hawse_stbd",
            "ford_bow_hawse_port",
            "anchor",
            "lobe",
            "pin",
            "shank",
            "top_lobe",
            "anchor.001",
            "lobe.001",
            "pin.001",
            "anchor.002",
            "lobe.002",
            "pin.002",
            "shank.001",
            "ford_aft_skeg",
            "ford_flight_deck",
            "ford_sponsons",
            "ford_bilge_keels",
            "ford_propulsion",
            "ford_island",
            "cat3",
            "cat4",
            "cat4.001",
            "cat4.002",
            "landing stbd line",
            "Plane.002",
            "landing_centerline",
            "ford_lower_hull.001",
            "ford_iflols",
            "ford_arresting_wires",
            "ford_sponson_bow_port",
            "ford_sponson_bow_stbd",
            "ford_sponson_aft_port",
            "ford_sponson_aft_stbd",
        ],
        "origin",
    ),
    ("ford_elevator_1.glb",    ["ford_elevator_1"],    "top_center"),
    ("ford_elevator_2.glb",    ["ford_elevator_2"],    "top_center"),
    ("ford_elevator_3.glb",    ["ford_elevator_3"],    "top_center"),
    ("ford_prop_port_out.glb", ["ford_prop_port_out"], "node_origin"),
    ("ford_prop_port_in.glb",  ["ford_prop_port_in"],  "node_origin"),
    ("ford_prop_stbd_in.glb",  ["ford_prop_stbd_in"],  "node_origin"),
    ("ford_prop_stbd_out.glb", ["ford_prop_stbd_out"], "node_origin"),
    ("ford_rudder_port.glb",   ["ford_rudder_port"],   "node_origin"),
    ("ford_rudder_stbd.glb",   ["ford_rudder_stbd"],   "node_origin"),
    ("ford_deck_marks.glb",    ["ford_deck_marks"],    "origin"),
]


def read_glb(path):
    with open(path, "rb") as f:
        magic, ver, _length = struct.unpack("<III", f.read(12))
        if magic != 0x46546C67 or ver != 2:
            raise ValueError(f"{path} is not a valid glTF 2.0 binary")
        jlen, jtype = struct.unpack("<II", f.read(8))
        if jtype != 0x4E4F534A:
            raise ValueError(f"{path} missing JSON chunk")
        gltf = json.loads(f.read(jlen).decode("utf-8"))
        hdr = f.read(8)
        blob = b""
        if len(hdr) == 8:
            blen, btype = struct.unpack("<II", hdr)
            if btype == 0x004E4942:
                blob = f.read(blen)
    return gltf, blob


def write_glb_raw(path, gltf, buf):
    jb = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    while len(jb) % 4 != 0:
        jb += b" "
    bb = bytearray(buf)
    while len(bb) % 4 != 0:
        bb.append(0)
    total = 12 + 8 + len(jb) + 8 + len(bb)
    with open(path, "wb") as out:
        out.write(struct.pack("<III", 0x46546C67, 2, total))
        out.write(struct.pack("<II", len(jb), 0x4E4F534A))
        out.write(jb)
        out.write(struct.pack("<II", len(bb), 0x004E4942))
        out.write(bb)
    return total


def write_rgb_png(path, width, height, rows_rgb):
    """Write a minimal valid 24-bit RGB PNG using only Python stdlib."""
    def chunk(ctype, data):
        crc = zlib.crc32(ctype + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + ctype + data + struct.pack(">I", crc)

    raw = bytearray()
    for row in rows_rgb:
        raw.append(0)  # filter type 0 (None)
        raw.extend(row)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    png = (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(bytes(raw), 9))
        + chunk(b"IEND", b"")
    )
    with open(path, "wb") as f:
        f.write(png)


def save_palette(path, swatches):
    width = len(swatches) * SWATCH_WIDTH
    row = bytearray()
    for r, g, b in swatches:
        row.extend(bytes((r, g, b)) * SWATCH_WIDTH)
    rows = [row for _ in range(SWATCH_HEIGHT)]
    write_rgb_png(path, width, SWATCH_HEIGHT, rows)


def linear_to_srgb_u8(c):
    c = max(0.0, min(1.0, c))
    s = 12.92 * c if c <= 0.0031308 else 1.055 * (c ** (1.0 / 2.4)) - 0.055
    return int(round(s * 255.0))


def material_rgb(gltf, mat_idx):
    if mat_idx is None:
        return DEFAULT_RGB
    mats = gltf.get("materials", [])
    if mat_idx < 0 or mat_idx >= len(mats):
        return DEFAULT_RGB
    bcf = mats[mat_idx].get("pbrMetallicRoughness", {}).get("baseColorFactor")
    if not bcf:
        return DEFAULT_RGB
    return (linear_to_srgb_u8(bcf[0]), linear_to_srgb_u8(bcf[1]), linear_to_srgb_u8(bcf[2]))


def find_or_add_swatch(swatches, rgb):
    best_idx = None
    best_dist = float("inf")
    for idx, existing in enumerate(swatches):
        d = (existing[0] - rgb[0]) ** 2 + (existing[1] - rgb[1]) ** 2 + (existing[2] - rgb[2]) ** 2
        if d < best_dist:
            best_dist = d
            best_idx = idx
    if best_idx is not None and best_dist <= SWATCH_MATCH_TOL_SQ:
        return best_idx
    swatches.append(rgb)
    return len(swatches) - 1


def q_to_mat(q):
    x, y, z, w = q
    return [
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w), 0],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w), 0],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y), 0],
        [0, 0, 0, 1],
    ]


def mat_mul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(4)) for j in range(4)] for i in range(4)]


def mat_det3(m):
    return (
        m[0][0] * (m[1][1] * m[2][2] - m[1][2] * m[2][1])
        - m[0][1] * (m[1][0] * m[2][2] - m[1][2] * m[2][0])
        + m[0][2] * (m[1][0] * m[2][1] - m[1][1] * m[2][0])
    )


def node_mat(n):
    t = n.get("translation", [0.0, 0.0, 0.0])
    r = n.get("rotation", [0.0, 0.0, 0.0, 1.0])
    s = n.get("scale", [1.0, 1.0, 1.0])
    T = [[1, 0, 0, t[0]], [0, 1, 0, t[1]], [0, 0, 1, t[2]], [0, 0, 0, 1]]
    S = [[s[0], 0, 0, 0], [0, s[1], 0, 0], [0, 0, s[2], 0], [0, 0, 0, 1]]
    return mat_mul(T, mat_mul(q_to_mat(r), S))


def apply_pt(m, v):
    x, y, z = v
    return (
        m[0][0] * x + m[0][1] * y + m[0][2] * z + m[0][3],
        m[1][0] * x + m[1][1] * y + m[1][2] * z + m[1][3],
        m[2][0] * x + m[2][1] * y + m[2][2] * z + m[2][3],
    )


def apply_vec(m, v):
    x, y, z = v
    nx = m[0][0] * x + m[0][1] * y + m[0][2] * z
    ny = m[1][0] * x + m[1][1] * y + m[1][2] * z
    nz = m[2][0] * x + m[2][1] * y + m[2][2] * z
    l = (nx * nx + ny * ny + nz * nz) ** 0.5
    return (nx / l, ny / l, nz / l) if l > 1e-8 else (0.0, 1.0, 0.0)


def main():
    g, bin_data = read_glb(SRC)

    parents, by_name = {}, {}
    for i, n in enumerate(g.get("nodes", [])):
        by_name[n.get("name", "")] = i
        for c in n.get("children", []):
            parents[c] = i

    def world_mat(i):
        m = node_mat(g["nodes"][i])
        p = parents.get(i)
        while p is not None:
            m = mat_mul(node_mat(g["nodes"][p]), m)
            p = parents.get(p)
        return m

    def read_accessor(idx):
        acc = g["accessors"][idx]
        bv = g["bufferViews"][acc["bufferView"]]
        off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
        ncomp = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[acc["type"]]
        fmt = {5120: "b", 5121: "B", 5122: "h", 5123: "H", 5125: "I", 5126: "f"}[acc["componentType"]]
        stride = bv.get("byteStride", struct.calcsize(fmt) * ncomp)
        return [struct.unpack_from("<" + fmt * ncomp, bin_data, off + k * stride) for k in range(acc["count"])]

    # Pass 1: resolve nodes, warn on missing / negative-scale nodes, register palette swatches
    swatches = []
    resolved = []
    for fname, node_names, pivot_mode in PART_SPECS:
        found = []
        for name in node_names:
            if name not in by_name or g["nodes"][by_name[name]].get("mesh") is None:
                print(f"WARNING: node '{name}' missing from {os.path.basename(SRC)}")
                continue
            ni = by_name[name]
            wm = world_mat(ni)
            if mat_det3(wm) < 0.0:
                print(f"WARNING: node '{name}' has negative scale; flipping triangle winding")
            found.append(name)
            for prim in g["meshes"][g["nodes"][ni]["mesh"]]["primitives"]:
                find_or_add_swatch(swatches, material_rgb(g, prim.get("material")))
        if not found:
            print(f"Skipping {fname} (no matching nodes)")
            continue
        resolved.append((fname, found, pivot_mode))

    if not swatches:
        swatches.append(DEFAULT_RGB)
    save_palette(PALETTE_PATH, swatches)
    print(f"Wrote {os.path.basename(PALETTE_PATH)} ({len(swatches)} swatches: {swatches})")
    num_swatches = len(swatches)
    deck_swatch = next((rgb for rgb in swatches if rgb[0] <= 20 and rgb[1] <= 20 and rgb[2] <= 20), None)
    if deck_swatch is None:
        print("WARNING: no dark flight-deck swatch in the imported palette; non-skid shading needs luminance below 0.09")
    else:
        lum = (0.299 * deck_swatch[0] + 0.587 * deck_swatch[1] + 0.114 * deck_swatch[2]) / 255.0
        if lum > 0.09:
            print(f"WARNING: darkest palette swatch {deck_swatch} luminance {lum:.3f} is too bright for non-skid shading")

    # Pre-compute elevator cutout XZ bounds so we can strip any flat horizontal
    # artifact faces left inside the elevator wells of ford_flight_deck.
    elev_well_bounds = []
    for ename in ("ford_elevator_1", "ford_elevator_2", "ford_elevator_3"):
        if ename not in by_name or g["nodes"][by_name[ename]].get("mesh") is None:
            continue
        ni = by_name[ename]
        wm = world_mat(ni)
        pts = []
        for prim in g["meshes"][g["nodes"][ni]["mesh"]]["primitives"]:
            pts.extend(apply_pt(wm, v) for v in read_accessor(prim["attributes"]["POSITION"]))
        if pts:
            xs = [p[0] for p in pts]
            zs = [p[2] for p in pts]
            elev_well_bounds.append((min(xs) - 0.5, max(xs) + 0.5, min(zs) - 0.5, max(zs) + 0.5))

    def is_elevator_well_artifact(name, pos, nrm, i0, i1, i2):
        if name != "ford_flight_deck" or not elev_well_bounds:
            return False
        p0, p1, p2 = pos[i0], pos[i1], pos[i2]
        # Horizontal upward-facing face inside an elevator well below the deck top (y=19.8)
        if not (abs(p0[1] - 18.5) < 0.25 and abs(p1[1] - 18.5) < 0.25 and abs(p2[1] - 18.5) < 0.25):
            return False
        if nrm[i0][1] < 0.9:
            return False
        cx = (p0[0] + p1[0] + p2[0]) / 3.0
        cz = (p0[2] + p1[2] + p2[2]) / 3.0
        return any(x0 <= cx <= x1 and z0 <= cz <= z1 for x0, x1, z0, z1 in elev_well_bounds)

    # Pass 2: merge primitives per output GLB with baked palette UVs and computed pivots
    extracted_pivots = {}
    for fname, found, pivot_mode in resolved:
        # Compute world positions first so we can determine pivot if pivot_mode == "top_center"
        raw_prims = []
        all_world_pts = []
        stripped_tris = 0
        for name in found:
            ni = by_name[name]
            wm = world_mat(ni)
            flip = mat_det3(wm) < 0.0
            for prim in g["meshes"][g["nodes"][ni]["mesh"]]["primitives"]:
                pos = [apply_pt(wm, v) for v in read_accessor(prim["attributes"]["POSITION"])]
                if "NORMAL" in prim["attributes"]:
                    nrm = [apply_vec(wm, v) for v in read_accessor(prim["attributes"]["NORMAL"])]
                    if flip:
                        nrm = [(-v[0], -v[1], -v[2]) for v in nrm]
                else:
                    nrm = [(0.0, 1.0, 0.0)] * len(pos)
                if "indices" in prim:
                    ind = [v[0] for v in read_accessor(prim["indices"])]
                else:
                    ind = list(range(len(pos)))
                # Apply node flip if negative scale OR upside-down upward-normal node
                local_flip = flip
                if name in UPWARD_NORMAL_NODES and nrm:
                    avg_ny = sum(v[1] for v in nrm) / len(nrm)
                    if avg_ny < 0.0:
                        local_flip = not local_flip
                        nrm = [(-v[0], -v[1], -v[2]) for v in nrm]
                        print(f"Flipped upside-down normals/winding for '{name}'")
                if local_flip:
                    flipped = []
                    for k in range(0, len(ind), 3):
                        if k + 2 < len(ind):
                            flipped.extend([ind[k], ind[k + 2], ind[k + 1]])
                    ind = flipped
                if name == "ford_flight_deck" and elev_well_bounds:
                    kept = []
                    for k in range(0, len(ind), 3):
                        if k + 2 < len(ind) and is_elevator_well_artifact(name, pos, nrm, ind[k], ind[k + 1], ind[k + 2]):
                            stripped_tris += 1
                        else:
                            kept.extend(ind[k : k + 3])
                    ind = kept
                rgb = material_rgb(g, prim.get("material"))
                before = len(swatches)
                s_idx = find_or_add_swatch(swatches, rgb)
                if len(swatches) != before:
                    raise RuntimeError(f"material color {rgb} on '{name}' was not registered before palette UVs were baked")
                raw_prims.append((pos, nrm, ind, s_idx))
                all_world_pts.extend(pos)
        if stripped_tris:
            print(f"Stripped {stripped_tris} elevator-well artifact triangles from {fname}")

        if pivot_mode == "top_center" and all_world_pts:
            xs = [p[0] for p in all_world_pts]
            ys = [p[1] for p in all_world_pts]
            zs = [p[2] for p in all_world_pts]
            pivot = (0.5 * (min(xs) + max(xs)), max(ys), 0.5 * (min(zs) + max(zs)))
        elif pivot_mode == "node_origin" and found:
            wm0 = world_mat(by_name[found[0]])
            pivot = (wm0[0][3], wm0[1][3], wm0[2][3])
        else:
            pivot = (0.0, 0.0, 0.0)
        extracted_pivots[fname] = pivot

        all_pos, all_nrm, all_uv, all_ind = [], [], [], []
        used_swatches = []
        for pos, nrm, ind, s_idx in raw_prims:
            base = len(all_pos)
            u = (s_idx + 0.5) / float(num_swatches)
            if s_idx not in used_swatches:
                used_swatches.append(s_idx)
            all_pos.extend((p[0] - pivot[0], p[1] - pivot[1], p[2] - pivot[2]) for p in pos)
            all_nrm.extend(nrm)
            all_uv.extend([(u, 0.5)] * len(pos))
            all_ind.extend(base + idx for idx in ind)

        buf, bvs, accs = bytearray(), [], []

        def add_bv(data, target=None):
            while len(buf) % 4 != 0:
                buf.append(0)
            off = len(buf)
            buf.extend(data)
            bv = {"buffer": 0, "byteOffset": off, "byteLength": len(data)}
            if target:
                bv["target"] = target
            bvs.append(bv)
            return len(bvs) - 1

        bv_p = add_bv(b"".join(struct.pack("<fff", *p) for p in all_pos), 34962)
        accs.append({
            "bufferView": bv_p,
            "componentType": 5126,
            "count": len(all_pos),
            "type": "VEC3",
            "min": [min(p[k] for p in all_pos) for k in range(3)],
            "max": [max(p[k] for p in all_pos) for k in range(3)],
        })
        bv_n = add_bv(b"".join(struct.pack("<fff", *v) for v in all_nrm), 34962)
        accs.append({"bufferView": bv_n, "componentType": 5126, "count": len(all_nrm), "type": "VEC3"})
        bv_u = add_bv(b"".join(struct.pack("<ff", v[0], v[1]) for v in all_uv), 34962)
        accs.append({"bufferView": bv_u, "componentType": 5126, "count": len(all_uv), "type": "VEC2"})
        bv_i = add_bv(b"".join(struct.pack("<I", idx) for idx in all_ind), 34963)
        accs.append({"bufferView": bv_i, "componentType": 5125, "count": len(all_ind), "type": "SCALAR"})

        part_name = os.path.splitext(fname)[0]
        gltf = {
            "asset": {"version": "2.0", "generator": "split_ford.py"},
            "scene": 0,
            "scenes": [{"nodes": [0]}],
            "nodes": [{"name": part_name, "mesh": 0}],
            "meshes": [{
                "name": part_name,
                "primitives": [{
                    "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
                    "indices": 3,
                }],
            }],
            "accessors": accs,
            "bufferViews": bvs,
            "buffers": [{"byteLength": len(buf)}],
        }
        total = write_glb_raw(os.path.join(DIR, fname), gltf, buf)
        mn = accs[0]["min"]
        mx = accs[0]["max"]
        print(
            f"Wrote {fname:20s} ({total:6d} bytes, merged {len(raw_prims):2d}->1 prim, "
            f"{len(all_pos):5d} verts, {len(all_ind)//3:5d} tris, "
            f"pivot={[round(c, 4) for c in pivot]}, "
            f"local_bbox=[{[round(c,2) for c in mn]} .. {[round(c,2) for c in mx]}])"
        )

    print("\nDefold child GameObject pivot positions (copy into main/main.collection):")
    for fname, piv in extracted_pivots.items():
        if fname != "ford_body.glb":
            print(f"  {os.path.splitext(fname)[0]}: x={piv[0]:.4f}, y={piv[1]:.4f}, z={piv[2]:.4f}")

    import_side_decals(g, bin_data, by_name, world_mat, read_accessor)
    print_catapult_specs()


def extract_image_bytes(gltf, blob, image_index):
    images = gltf.get("images", [])
    if image_index < 0 or image_index >= len(images):
        raise RuntimeError(f"decal image index {image_index} is out of range")
    image = images[image_index]
    if "bufferView" in image:
        bv = gltf["bufferViews"][image["bufferView"]]
        off = bv.get("byteOffset", 0)
        return blob[off:off + bv["byteLength"]], image.get("mimeType", "")
    uri = image.get("uri", "")
    if uri.startswith("data:"):
        import base64
        header, encoded = uri.split(",", 1)
        mime = header[5:].split(";")[0]
        return base64.b64decode(encoded), mime
    raise RuntimeError("side-decal image is neither embedded nor a data URI")


def import_side_decals(g, bin_data, by_name, world_mat, read_accessor):
    """Write ford_side_decals.glb with source UVs, plus the embedded atlas."""
    out_glb = os.path.join(DIR, "ford_side_decals.glb")
    out_png = os.path.join(DIR, DECAL_PNG)
    present = [name for name in SIDE_DECAL_NODES if name in by_name and g["nodes"][by_name[name]].get("mesh") is not None]
    if not present:
        print(f"WARNING: nodes {SIDE_DECAL_NODES} missing from {os.path.basename(SRC)}; leaving existing side decals unchanged")
        return

    all_pos, all_nrm, all_uv, all_ind = [], [], [], []
    image_index = None
    for sname in present:
        ni = by_name[sname]
        wm = world_mat(ni)
        flip = mat_det3(wm) < 0.0
        if flip:
            print(f"WARNING: node '{sname}' has negative scale; flipping triangle winding")

        for prim in g["meshes"][g["nodes"][ni]["mesh"]]["primitives"]:
            if "TEXCOORD_0" not in prim["attributes"]:
                print(f"WARNING: '{sname}' primitive has no UVs; skipping")
                continue
            pos = [apply_pt(wm, v) for v in read_accessor(prim["attributes"]["POSITION"])]
            if "NORMAL" in prim["attributes"]:
                nrm = [apply_vec(wm, v) for v in read_accessor(prim["attributes"]["NORMAL"])]
                if flip:
                    nrm = [(-v[0], -v[1], -v[2]) for v in nrm]
            else:
                nrm = [(0.0, 1.0, 0.0)] * len(pos)
            uv = [tuple(v) for v in read_accessor(prim["attributes"]["TEXCOORD_0"])]
            if "indices" in prim:
                ind = [v[0] for v in read_accessor(prim["indices"])]
            else:
                ind = list(range(len(pos)))
            if flip:
                flipped = []
                for k in range(0, len(ind), 3):
                    if k + 2 < len(ind):
                        flipped.extend([ind[k], ind[k + 2], ind[k + 1]])
                ind = flipped
            base = len(all_pos)
            all_pos.extend(pos)
            all_nrm.extend(nrm)
            all_uv.extend(uv)
            all_ind.extend(base + idx for idx in ind)

            if image_index is None:
                mat_idx = prim.get("material")
                if mat_idx is not None:
                    tex = g["materials"][mat_idx].get("pbrMetallicRoughness", {}).get("baseColorTexture")
                    if tex is not None:
                        image_index = g["textures"][tex["index"]].get("source")

    if not all_pos:
        print(f"WARNING: '{SIDE_DECAL_NODE}' is empty; leaving existing side decals unchanged")
        return
    if image_index is None:
        print(f"WARNING: '{SIDE_DECAL_NODE}' has no base-color texture; leaving {DECAL_PNG} unchanged")
    else:
        data, mime = extract_image_bytes(g, bin_data, image_index)
        if mime not in ("", "image/png") or not data.startswith(b"\x89PNG\r\n\x1a\n"):
            raise RuntimeError(f"side-decal image is not a PNG ({mime or 'unknown'})")
        with open(out_png, "wb") as f:
            f.write(data)
        print(f"Wrote {DECAL_PNG} ({len(data)} bytes from the GLB)")

    buf, bvs, accs = bytearray(), [], []

    def add_bv(data, target=None):
        while len(buf) % 4 != 0:
            buf.append(0)
        off = len(buf)
        buf.extend(data)
        bv = {"buffer": 0, "byteOffset": off, "byteLength": len(data)}
        if target:
            bv["target"] = target
        bvs.append(bv)
        return len(bvs) - 1

    bv_p = add_bv(b"".join(struct.pack("<fff", *p) for p in all_pos), 34962)
    accs.append({
        "bufferView": bv_p,
        "componentType": 5126,
        "count": len(all_pos),
        "type": "VEC3",
        "min": [min(p[k] for p in all_pos) for k in range(3)],
        "max": [max(p[k] for p in all_pos) for k in range(3)],
    })
    bv_n = add_bv(b"".join(struct.pack("<fff", *v) for v in all_nrm), 34962)
    accs.append({"bufferView": bv_n, "componentType": 5126, "count": len(all_nrm), "type": "VEC3"})
    bv_u = add_bv(b"".join(struct.pack("<ff", v[0], v[1]) for v in all_uv), 34962)
    accs.append({"bufferView": bv_u, "componentType": 5126, "count": len(all_uv), "type": "VEC2"})
    bv_i = add_bv(b"".join(struct.pack("<I", idx) for idx in all_ind), 34963)
    accs.append({"bufferView": bv_i, "componentType": 5125, "count": len(all_ind), "type": "SCALAR"})

    gltf = {
        "asset": {"version": "2.0", "generator": "split_ford.py"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "ford_side_decals", "mesh": 0}],
        "meshes": [{
            "name": "ford_side_decals",
            "primitives": [{
                "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
                "indices": 3,
            }],
        }],
        "accessors": accs,
        "bufferViews": bvs,
        "buffers": [{"byteLength": len(buf)}],
    }
    total = write_glb_raw(out_glb, gltf, buf)
    print(
        f"Wrote {'ford_side_decals.glb':20s} ({total:6d} bytes, {len(all_pos):5d} verts, "
        f"{len(all_ind)//3:5d} tris, uv preserved)"
    )


if __name__ == "__main__":
    main()
