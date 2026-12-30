#!/usr/bin/env python3
"""Split assets/weapons/tomahawk/tomahawk.glb into Defold per-part GLBs.

- Merges all material primitives of each part into a single primitive so Defold's
  single-material `.model` files render every face (body, bands, nose cap).
- Bakes Blender PBR `baseColorFactor` colors into `tomahawk_palette.png` swatch
  UVs (appending new swatches if Blender introduces new colors, and rescaling UVs
  in skipped sibling GLBs so partial re-exports never shift color).
- Keeps wing geometry re-centered around each wing's pivot node so wing_port and
  wing_stbd rotate cleanly in main/weapons/tomahawk/tomahawk.collection.
"""
import json
import os
import struct

from PIL import Image

DIR = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(DIR, "tomahawk.glb")
PALETTE_PATH = os.path.join(DIR, "tomahawk_palette.png")
SWATCH_WIDTH = 16
SWATCH_HEIGHT = 8
DEFAULT_RGB = (224, 224, 224)
SWATCH_MATCH_TOL_SQ = 3 * (6 ** 2)  # tolerate tiny linear/sRGB rounding differences

PART_SPECS = [
    ("tomahawk_fuselage.glb", ["tomahawk fuselage", "fuselage"], None),
    ("tomahawk_booster.glb", ["booster"], None),
    ("tomahawk_casing_port.glb", ["casing_port"], None),
    ("tomahawk_casing_stbd.glb", ["casing_stbd"], None),
    ("tomahawk_wing_port.glb", ["portwing", "wing_port"], "port"),
    ("tomahawk_wing_stbd.glb", ["stbd_wing", "wing_stbd"], "stbd"),
]


def read_glb(path):
    with open(path, "rb") as f:
        magic, ver, _length = struct.unpack("<III", f.read(12))
        if magic != 0x46546C67 or ver != 2:
            raise ValueError(f"{path} is not a valid glTF 2.0 binary")
        jlen, _jtype = struct.unpack("<II", f.read(8))
        gltf = json.loads(f.read(jlen).decode("utf-8"))
        blen, _btype = struct.unpack("<II", f.read(8))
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


def linear_to_srgb_u8(c):
    c = max(0.0, min(1.0, c))
    s = 12.92 * c if c <= 0.0031308 else 1.055 * (c ** (1.0 / 2.4)) - 0.055
    return int(round(s * 255.0))


def load_palette(path):
    if not os.path.exists(path):
        return [DEFAULT_RGB]
    im = Image.open(path).convert("RGB")
    w, _h = im.size
    swatches = []
    for x0 in range(0, w, SWATCH_WIDTH):
        cx = min(x0 + SWATCH_WIDTH // 2, w - 1)
        swatches.append(im.getpixel((cx, 0)))
    return swatches or [DEFAULT_RGB]


def save_palette(path, swatches):
    im = Image.new("RGB", (len(swatches) * SWATCH_WIDTH, SWATCH_HEIGHT))
    px = im.load()
    for idx, rgb in enumerate(swatches):
        x0 = idx * SWATCH_WIDTH
        for x in range(x0, x0 + SWATCH_WIDTH):
            for y in range(SWATCH_HEIGHT):
                px[x, y] = rgb
    im.save(path)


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


def rescale_glb_u(path, u_scale):
    """Rescale TEXCOORD_0.u in an existing GLB when new swatches are appended to the palette."""
    if not os.path.exists(path):
        return
    g, bin_data = read_glb(path)
    buf = bytearray(bin_data)
    for mesh in g.get("meshes", []):
        for prim in mesh.get("primitives", []):
            uv_idx = prim.get("attributes", {}).get("TEXCOORD_0")
            if uv_idx is None:
                continue
            acc = g["accessors"][uv_idx]
            if acc["componentType"] != 5126 or acc["type"] != "VEC2":
                continue
            bv = g["bufferViews"][acc["bufferView"]]
            off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
            stride = bv.get("byteStride", 8)
            for k in range(acc["count"]):
                u, v = struct.unpack_from("<ff", buf, off + k * stride)
                struct.pack_into("<ff", buf, off + k * stride, u * u_scale, v)
    write_glb_raw(path, g, buf)
    print(f"Rescaled palette UVs in skipped {os.path.basename(path)} (factor={u_scale:.6f})")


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
    swatches = load_palette(PALETTE_PATH)
    orig_swatch_count = len(swatches)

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

    def pivot_of(pivot_node, fallback):
        if pivot_node and pivot_node in by_name:
            wm = world_mat(by_name[pivot_node])
            return (wm[0][3], wm[1][3], wm[2][3])
        return fallback

    port_pivot = pivot_of("port_wing pivot", (-0.23559314012527466, 0.09792115539312363, -0.3259114623069763))
    stbd_pivot = pivot_of("stbd_wing_pivot", (0.23559311032295227, 0.09792115539312363, -0.3259114623069763))
    pivots = {None: (0.0, 0.0, 0.0), "port": port_pivot, "stbd": stbd_pivot}

    # Pass 1: register all material colors present in this export into the palette first
    # so the final palette width is known before baking any UV coordinates.
    resolved_parts = []
    skipped_files = []
    for fname, candidates, pivot_key in PART_SPECS:
        found = [name for name in candidates if name in by_name and g["nodes"][by_name[name]].get("mesh") is not None]
        if not found:
            skipped_files.append((fname, candidates))
            continue
        for name in found:
            mesh = g["meshes"][g["nodes"][by_name[name]]["mesh"]]
            for prim in mesh["primitives"]:
                find_or_add_swatch(swatches, material_rgb(g, prim.get("material")))
        resolved_parts.append((fname, found, pivots[pivot_key]))

    if len(swatches) != orig_swatch_count or not os.path.exists(PALETTE_PATH):
        save_palette(PALETTE_PATH, swatches)
        print(f"Updated {os.path.basename(PALETTE_PATH)} ({orig_swatch_count} -> {len(swatches)} swatches)")
        if orig_swatch_count > 0 and len(swatches) != orig_swatch_count:
            u_scale = float(orig_swatch_count) / float(len(swatches))
            for fname, _candidates in skipped_files:
                rescale_glb_u(os.path.join(DIR, fname), u_scale)

    for fname, candidates in skipped_files:
        print(f"Skipping {fname} (none of {candidates} found in {os.path.basename(SRC)})")

    num_swatches = len(swatches)

    # Pass 2: merge all primitives of each part into a single Defold-friendly primitive
    # with baked per-vertex palette UVs.
    for fname, found, pivot in resolved_parts:
        all_pos, all_nrm, all_uv, all_ind = [], [], [], []
        used_swatches = []
        prim_count = 0

        for name in found:
            ni = by_name[name]
            n = g["nodes"][ni]
            wm = world_mat(ni)
            for prim in g["meshes"][n["mesh"]]["primitives"]:
                prim_count += 1
                base_vert = len(all_pos)
                pos = [
                    (p[0] - pivot[0], p[1] - pivot[1], p[2] - pivot[2])
                    for p in (apply_pt(wm, v) for v in read_accessor(prim["attributes"]["POSITION"]))
                ]
                if "NORMAL" in prim["attributes"]:
                    nrm = [apply_vec(wm, v) for v in read_accessor(prim["attributes"]["NORMAL"])]
                else:
                    nrm = [(0.0, 1.0, 0.0)] * len(pos)

                rgb = material_rgb(g, prim.get("material"))
                s_idx = find_or_add_swatch(swatches, rgb)
                u = (s_idx + 0.5) / float(num_swatches)
                if s_idx not in used_swatches:
                    used_swatches.append(s_idx)

                all_pos.extend(pos)
                all_nrm.extend(nrm)
                all_uv.extend([(u, 0.5)] * len(pos))

                if "indices" in prim:
                    ind = read_accessor(prim["indices"])
                    all_ind.extend(base_vert + v[0] for v in ind)
                else:
                    all_ind.extend(range(base_vert, base_vert + len(pos)))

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

        part_name = found[0]
        gltf = {
            "asset": {"version": "2.0", "generator": "split_tomahawk.py"},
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
        swatch_desc = [f"#{i}{swatches[i]}" for i in used_swatches]
        print(
            f"Wrote {fname} ({total} bytes, merged {prim_count}->1 prim, "
            f"{len(all_pos)} verts, {len(all_ind)//3} tris, swatches={swatch_desc}, "
            f"pivot={[round(x, 6) for x in pivot]})"
        )


if __name__ == "__main__":
    main()
