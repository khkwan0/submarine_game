#!/usr/bin/env python3
"""Import / split assets/aircraft/mh60_seahawk/mh60_seahawk_maritime.glb into Defold per-part GLBs.

Splits the Blender glTF export into 4 Defold-friendly, single-primitive parts anchored
at `mh60_root` (CG/pitch pivot at `(0, 0, 0)`, nose `-Z`, up `+Y`, starboard `+X`):

  1. mh60_body.glb        — static airframe, gear, pylons, radar, FLIR, torpedo, tail gearbox
  2. mh60_decals.glb      — low-vis US Navy markings (`MAT_NavyDecals` / `mh60r_decals.png`),
                            preserving original `TEXCOORD_0` UVs
  3. mh60_main_rotor.glb  — `main_rotor_shaft` + all mesh descendants (`blade`, `Cylinder.001`,
                            `rotor_cap`), baked in `main_rotor_shaft`'s local frame (spins on local Y)
  4. mh60_tail_rotor.glb  — `tail_rotor_pivot` mesh descendants (`tail_roto_blade`) + `aft_rotor`
                            hub, baked in `tail_rotor_pivot`'s unscaled orthonormal frame so its
                            local X axis is its 20-deg tilted spin shaft axis

Also:
  - Bakes non-decal PBR `baseColorFactor` materials into `mh60_seahawk_palette.png` swatch UVs
    and merges all primitives of each part into a single glTF primitive for Defold `.model` files.
  - Transforms normals via exact inverse-transpose (handles non-uniform scales on `canopy`/`tail_pylon`).
  - Auto-fixes negative-determinant scales (e.g. `Cylinder.001`), inside-out solid meshes (negative
    signed volume), and inward-facing side decal patches so nothing is lost to Defold backface culling.
  - Syncs `main_rotor` and `tail_rotor` pivot positions/rotations into
    `main/aircraft/mh60_seahawk/mh60_seahawk.collection` (unless `--no-sync-collection` is passed).

Usage:
  python3 assets/aircraft/mh60_seahawk/split_mh60_seahawk.py
  python3 assets/aircraft/mh60_seahawk/split_mh60_seahawk.py path/to/other_mh60.glb
"""
import argparse
import json
import math
import os
import re
import struct
import sys

from PIL import Image

DIR = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.abspath(os.path.join(DIR, "..", "..", ".."))
DEFAULT_SRC = os.path.join(DIR, "mh60_seahawk_maritime.glb")
PALETTE_PATH = os.path.join(DIR, "mh60_seahawk_palette.png")
DECAL_PNG_PATH = os.path.join(DIR, "mh60r_decals.png")
COLLECTION_PATH = os.path.join(REPO_ROOT, "main", "aircraft", "mh60_seahawk", "mh60_seahawk.collection")

ROOT_NODE_NAME = "mh60_root"
MAIN_ROTOR_PIVOT_NODE = "main_rotor_shaft"
TAIL_ROTOR_PIVOT_NODE = "tail_rotor_pivot"
TAIL_ROTOR_EXTRA_NODES = {"aft_rotor"}  # tail rotor hub centered on tail_rotor_pivot axis

SWATCH_WIDTH = 16
SWATCH_HEIGHT = 8
DEFAULT_RGB = (148, 158, 165)  # FS 36375 haze gray fallback
SWATCH_MATCH_TOL_SQ = 3 * (4 ** 2)


# ---------------------------------------------------------------------------
# glTF binary I/O & math helpers
# ---------------------------------------------------------------------------

def read_glb(path):
    with open(path, "rb") as f:
        magic, ver, _length = struct.unpack("<III", f.read(12))
        if magic != 0x46546C67 or ver != 2:
            raise ValueError(f"{path} is not a valid glTF 2.0 binary (.glb)")
        jlen, jtype = struct.unpack("<II", f.read(8))
        if jtype != 0x4E4F534A:
            raise ValueError(f"{path} missing JSON chunk")
        gltf = json.loads(f.read(jlen).decode("utf-8"))
        blob = b""
        hdr = f.read(8)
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


def mat4_identity():
    return [
        [1.0, 0.0, 0.0, 0.0],
        [0.0, 1.0, 0.0, 0.0],
        [0.0, 0.0, 1.0, 0.0],
        [0.0, 0.0, 0.0, 1.0],
    ]


def q_to_mat(q):
    x, y, z, w = q
    return [
        [1.0 - 2.0 * (y * y + z * z), 2.0 * (x * y - z * w), 2.0 * (x * z + y * w), 0.0],
        [2.0 * (x * y + z * w), 1.0 - 2.0 * (x * x + z * z), 2.0 * (y * z - x * w), 0.0],
        [2.0 * (x * z - y * w), 2.0 * (y * z + x * w), 1.0 - 2.0 * (x * x + y * y), 0.0],
        [0.0, 0.0, 0.0, 1.0],
    ]


def mat_mul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(4)) for j in range(4)] for i in range(4)]


def node_mat(n):
    if "matrix" in n:
        m = n["matrix"]
        # glTF matrices are column-major
        return [
            [m[0], m[4], m[8], m[12]],
            [m[1], m[5], m[9], m[13]],
            [m[2], m[6], m[10], m[14]],
            [m[3], m[7], m[11], m[15]],
        ]
    t = n.get("translation", [0.0, 0.0, 0.0])
    r = n.get("rotation", [0.0, 0.0, 0.0, 1.0])
    s = n.get("scale", [1.0, 1.0, 1.0])
    T = [
        [1.0, 0.0, 0.0, t[0]],
        [0.0, 1.0, 0.0, t[1]],
        [0.0, 0.0, 1.0, t[2]],
        [0.0, 0.0, 0.0, 1.0],
    ]
    S = [
        [s[0], 0.0, 0.0, 0.0],
        [0.0, s[1], 0.0, 0.0],
        [0.0, 0.0, s[2], 0.0],
        [0.0, 0.0, 0.0, 1.0],
    ]
    return mat_mul(T, mat_mul(q_to_mat(r), S))


def det3(m):
    return (
        m[0][0] * (m[1][1] * m[2][2] - m[1][2] * m[2][1])
        - m[0][1] * (m[1][0] * m[2][2] - m[1][2] * m[2][0])
        + m[0][2] * (m[1][0] * m[2][1] - m[1][1] * m[2][0])
    )


def inv_transpose3(m):
    a, b, c = m[0][0], m[0][1], m[0][2]
    d, e, f = m[1][0], m[1][1], m[1][2]
    h, i, j = m[2][0], m[2][1], m[2][2]
    det = a * (e * j - f * i) - b * (d * j - f * h) + c * (d * i - e * h)
    if abs(det) < 1e-12:
        return [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]
    inv_det = 1.0 / det
    return [
        [(e * j - f * i) * inv_det, -(d * j - f * h) * inv_det, (d * i - e * h) * inv_det],
        [-(b * j - c * i) * inv_det, (a * j - c * h) * inv_det, -(a * i - b * h) * inv_det],
        [(b * f - c * e) * inv_det, -(a * f - c * d) * inv_det, (a * e - b * d) * inv_det],
    ]


def invert_affine4(m):
    """Invert a 4x4 affine matrix whose bottom row is [0, 0, 0, 1]."""
    it3 = inv_transpose3(m)
    # inv3 is transpose of inv_transpose3
    inv3 = [[it3[j][i] for j in range(3)] for i in range(3)]
    tx, ty, tz = m[0][3], m[1][3], m[2][3]
    nt = [
        -(inv3[0][0] * tx + inv3[0][1] * ty + inv3[0][2] * tz),
        -(inv3[1][0] * tx + inv3[1][1] * ty + inv3[1][2] * tz),
        -(inv3[2][0] * tx + inv3[2][1] * ty + inv3[2][2] * tz),
    ]
    return [
        [inv3[0][0], inv3[0][1], inv3[0][2], nt[0]],
        [inv3[1][0], inv3[1][1], inv3[1][2], nt[1]],
        [inv3[2][0], inv3[2][1], inv3[2][2], nt[2]],
        [0.0, 0.0, 0.0, 1.0],
    ]


def extract_orthonormal_frame(m):
    """Extract (pos, R3, inv_rigid_4x4) from a node transform with scale stripped.

    Returns an exact right-handed orthonormal basis R3 (columns = local X, Y, Z axes)
    and the rigid inverse transform that maps root-space points into this pivot's
    unscaled local frame (so Defold child GOs use scale=(1,1,1), position=pos, rotation=quat(R3)).
    """
    pos = (m[0][3], m[1][3], m[2][3])

    def norm(v):
        l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
        return (v[0] / l, v[1] / l, v[2] / l) if l > 1e-10 else (0.0, 0.0, 0.0)

    def cross(a, b):
        return (
            a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0],
        )

    def dot(a, b):
        return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]

    # Gram-Schmidt orthonormalization preserving local X (spin axis for tail rotor) & local Y
    x = norm((m[0][0], m[1][0], m[2][0]))
    y_raw = (m[0][1], m[1][1], m[2][1])
    xy = dot(x, y_raw)
    y = norm((y_raw[0] - xy * x[0], y_raw[1] - xy * x[1], y_raw[2] - xy * x[2]))
    z = norm(cross(x, y))
    # Re-orthogonalize y = z x x to guarantee det(R) = +1
    y = norm(cross(z, x))

    R3 = [
        [x[0], y[0], z[0]],
        [x[1], y[1], z[1]],
        [x[2], y[2], z[2]],
    ]
    # Rigid inverse: [R^T | -R^T * pos]
    rt_p = (
        -(R3[0][0] * pos[0] + R3[1][0] * pos[1] + R3[2][0] * pos[2]),
        -(R3[0][1] * pos[0] + R3[1][1] * pos[1] + R3[2][1] * pos[2]),
        -(R3[0][2] * pos[0] + R3[1][2] * pos[1] + R3[2][2] * pos[2]),
    )
    inv_rigid = [
        [R3[0][0], R3[1][0], R3[2][0], rt_p[0]],
        [R3[0][1], R3[1][1], R3[2][1], rt_p[1]],
        [R3[0][2], R3[1][2], R3[2][2], rt_p[2]],
        [0.0, 0.0, 0.0, 1.0],
    ]
    return pos, R3, inv_rigid


def rot3_to_quat(R):
    """Convert right-handed 3x3 rotation matrix to unit quaternion (x, y, z, w)."""
    tr = R[0][0] + R[1][1] + R[2][2]
    if tr > 0.0:
        s = math.sqrt(tr + 1.0) * 2.0
        w = 0.25 * s
        x = (R[2][1] - R[1][2]) / s
        y = (R[0][2] - R[2][0]) / s
        z = (R[1][0] - R[0][1]) / s
    elif R[0][0] > R[1][1] and R[0][0] > R[2][2]:
        s = math.sqrt(1.0 + R[0][0] - R[1][1] - R[2][2]) * 2.0
        w = (R[2][1] - R[1][2]) / s
        x = 0.25 * s
        y = (R[0][1] + R[1][0]) / s
        z = (R[0][2] + R[2][0]) / s
    elif R[1][1] > R[2][2]:
        s = math.sqrt(1.0 + R[1][1] - R[0][0] - R[2][2]) * 2.0
        w = (R[0][2] - R[2][0]) / s
        x = (R[0][1] + R[1][0]) / s
        y = 0.25 * s
        z = (R[1][2] + R[2][1]) / s
    else:
        s = math.sqrt(1.0 + R[2][2] - R[0][0] - R[1][1]) * 2.0
        w = (R[1][0] - R[0][1]) / s
        x = (R[0][2] + R[2][0]) / s
        y = (R[1][2] + R[2][1]) / s
        z = 0.25 * s
    l = math.sqrt(x * x + y * y + z * z + w * w)
    if l > 1e-12:
        x, y, z, w = x / l, y / l, z / l, w / l
    if w < 0.0:
        x, y, z, w = -x, -y, -z, -w
    # Clean near-zero noise
    return tuple(0.0 if abs(c) < 1e-7 else c for c in (x, y, z, w))


def apply_pt(m, v):
    x, y, z = v
    return (
        m[0][0] * x + m[0][1] * y + m[0][2] * z + m[0][3],
        m[1][0] * x + m[1][1] * y + m[1][2] * z + m[1][3],
        m[2][0] * x + m[2][1] * y + m[2][2] * z + m[2][3],
    )


def apply_nrm(it3, v):
    x, y, z = v
    nx = it3[0][0] * x + it3[0][1] * y + it3[0][2] * z
    ny = it3[1][0] * x + it3[1][1] * y + it3[1][2] * z
    nz = it3[2][0] * x + it3[2][1] * y + it3[2][2] * z
    l = math.sqrt(nx * nx + ny * ny + nz * nz)
    return (nx / l, ny / l, nz / l) if l > 1e-8 else (0.0, 1.0, 0.0)


# ---------------------------------------------------------------------------
# Palette & material helpers
# ---------------------------------------------------------------------------

def linear_to_srgb_u8(c):
    c = max(0.0, min(1.0, c))
    s = 12.92 * c if c <= 0.0031308 else 1.055 * (c ** (1.0 / 2.4)) - 0.055
    return int(round(s * 255.0))


def is_textured_decal_material(gltf, mat_idx):
    if mat_idx is None:
        return False
    mats = gltf.get("materials", [])
    if mat_idx < 0 or mat_idx >= len(mats):
        return False
    mat = mats[mat_idx]
    pbr = mat.get("pbrMetallicRoughness", {})
    if pbr.get("baseColorTexture") is not None:
        return True
    name = (mat.get("name") or "").lower()
    return "decal" in name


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


def save_palette(path, swatches):
    im = Image.new("RGB", (len(swatches) * SWATCH_WIDTH, SWATCH_HEIGHT))
    px = im.load()
    for idx, rgb in enumerate(swatches):
        x0 = idx * SWATCH_WIDTH
        for x in range(x0, x0 + SWATCH_WIDTH):
            for y in range(SWATCH_HEIGHT):
                px[x, y] = rgb
    im.save(path)


# ---------------------------------------------------------------------------
# Mesh winding & outward normal repair helpers
# ---------------------------------------------------------------------------

def signed_volume(pos, ind):
    if not pos or not ind:
        return 0.0
    cx = sum(p[0] for p in pos) / len(pos)
    cy = sum(p[1] for p in pos) / len(pos)
    cz = sum(p[2] for p in pos) / len(pos)
    vol = 0.0
    for k in range(0, len(ind), 3):
        if k + 2 >= len(ind):
            break
        p0, p1, p2 = pos[ind[k]], pos[ind[k + 1]], pos[ind[k + 2]]
        e1 = (p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2])
        e2 = (p2[0] - p0[0], p2[1] - p0[1], p2[2] - p0[2])
        fn = (
            e1[1] * e2[2] - e1[2] * e2[1],
            e1[2] * e2[0] - e1[0] * e2[2],
            e1[0] * e2[1] - e1[1] * e2[0],
        )
        q0 = (p0[0] - cx, p0[1] - cy, p0[2] - cz)
        vol += (q0[0] * fn[0] + q0[1] * fn[1] + q0[2] * fn[2]) / 6.0
    return vol


def flip_triangles(ind):
    out = list(ind)
    for k in range(0, len(out), 3):
        if k + 2 < len(out):
            out[k + 1], out[k + 2] = out[k + 2], out[k + 1]
    return out


def fix_side_decal_patches(pos, nrm, ind):
    """Ensure every connected side-mounted decal patch faces outward (away from centerline X=0)."""
    nverts = len(pos)
    parent = list(range(nverts))

    def find(x):
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x

    for k in range(0, len(ind), 3):
        if k + 2 >= len(ind):
            break
        ra, rb, rc = find(ind[k]), find(ind[k + 1]), find(ind[k + 2])
        parent[rb] = ra
        parent[rc] = ra

    comps = {}
    for v_i in range(nverts):
        comps.setdefault(find(v_i), []).append(v_i)

    flip_roots = set()
    for root, idxs in comps.items():
        avg_x = sum(pos[i][0] for i in idxs) / len(idxs)
        avg_nx = sum(nrm[i][0] for i in idxs) / len(idxs)
        # Side decal patch (clearly off centerline, mostly X-facing) pointing inward
        if abs(avg_x) > 0.02 and abs(avg_nx) > 0.4 and (avg_x * avg_nx < 0.0):
            flip_roots.add(root)

    if not flip_roots:
        return nrm, ind, 0

    new_nrm = list(nrm)
    for root in flip_roots:
        for v_i in comps[root]:
            nx, ny, nz = new_nrm[v_i]
            new_nrm[v_i] = (-nx, -ny, -nz)

    new_ind = list(ind)
    for k in range(0, len(new_ind), 3):
        if k + 2 < len(new_ind) and find(new_ind[k]) in flip_roots:
            new_ind[k + 1], new_ind[k + 2] = new_ind[k + 2], new_ind[k + 1]

    return new_nrm, new_ind, len(flip_roots)


def pack_single_primitive_glb(out_path, part_name, all_pos, all_nrm, all_uv, all_ind):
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
        "asset": {"version": "2.0", "generator": "split_mh60_seahawk.py"},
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
    return write_glb_raw(out_path, gltf, buf)


# ---------------------------------------------------------------------------
# Defold collection pivot sync
# ---------------------------------------------------------------------------

def sync_collection_pivots(collection_path, pivots):
    """Update exact `position` and `rotation` blocks for `main_rotor` and `tail_rotor`
    inside `mh60_seahawk.collection` so re-exports stay 100% aligned with Blender."""
    if not os.path.exists(collection_path):
        return False

    with open(collection_path, "r", encoding="utf-8") as f:
        text = f.read()

    changed = False
    for inst_id, (pos, quat) in pivots.items():
        pattern = re.compile(
            r'(embedded_instances\s*\{\s*id:\s*"' + re.escape(inst_id) + r'".*?'
            r'position\s*\{)([^}]*)(\}\s*'
            r'rotation\s*\{)([^}]*)(\})',
            re.DOTALL,
        )
        pos_body = (
            f"\n    x: {pos[0]:.6f}\n"
            f"    y: {pos[1]:.6f}\n"
            f"    z: {pos[2]:.6f}\n  "
        )
        rot_body = (
            f"\n    x: {quat[0]:.6f}\n"
            f"    y: {quat[1]:.6f}\n"
            f"    z: {quat[2]:.6f}\n"
            f"    w: {quat[3]:.6f}\n  "
        )
        new_text, count = pattern.subn(
            lambda m: m.group(1) + pos_body + m.group(3) + rot_body + m.group(5),
            text,
            count=1,
        )
        if count == 1 and new_text != text:
            text = new_text
            changed = True

    if changed:
        with open(collection_path, "w", encoding="utf-8") as f:
            f.write(text)
    return changed


# ---------------------------------------------------------------------------
# Main import pipeline
# ---------------------------------------------------------------------------

def main():
    parser = argparse.ArgumentParser(description="Split MH-60 Seahawk GLB into Defold parts.")
    parser.add_argument("glb", nargs="?", default=DEFAULT_SRC, help="Source .glb path")
    parser.add_argument("--no-sync-collection", action="store_true", help="Do not update pivots in mh60_seahawk.collection")
    args = parser.parse_args()

    src_path = os.path.abspath(args.glb)
    if not os.path.exists(src_path):
        print(f"ERROR: Source GLB not found: {src_path}", file=sys.stderr)
        return 1

    g, bin_data = read_glb(src_path)
    nodes = g.get("nodes", [])

    parents = {}
    children_map = {}
    by_name = {}
    for i, n in enumerate(nodes):
        nm = n.get("name", f"node_{i}")
        by_name[nm] = i
        ch = n.get("children", [])
        children_map[i] = ch
        for c in ch:
            parents[c] = i

    def world_mat(i):
        m = node_mat(nodes[i])
        p = parents.get(i)
        while p is not None:
            m = mat_mul(node_mat(nodes[p]), m)
            p = parents.get(p)
        return m

    def subtree_indices(root_idx):
        out = []
        stack = [root_idx]
        while stack:
            cur = stack.pop()
            out.append(cur)
            for c in reversed(children_map.get(cur, [])):
                stack.append(c)
        return out

    def read_accessor(idx):
        acc = g["accessors"][idx]
        bv = g["bufferViews"][acc["bufferView"]]
        off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
        ncomp = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[acc["type"]]
        fmt = {5120: "b", 5121: "B", 5122: "h", 5123: "H", 5125: "I", 5126: "f"}[acc["componentType"]]
        stride = bv.get("byteStride", struct.calcsize(fmt) * ncomp)
        return [struct.unpack_from("<" + fmt * ncomp, bin_data, off + k * stride) for k in range(acc["count"])]

    # 1. Root frame (`mh60_root`) so CG/pitch pivot sits cleanly at (0, 0, 0) in Defold
    if ROOT_NODE_NAME in by_name:
        root_wm = world_mat(by_name[ROOT_NODE_NAME])
        root_inv = invert_affine4(root_wm)
    else:
        print(f"WARNING: '{ROOT_NODE_NAME}' not found; using world origin (0,0,0).")
        root_inv = mat4_identity()

    def root_local_mat(i):
        return mat_mul(root_inv, world_mat(i))

    # 2. Extract exact orthonormal pivot frames for spinning rotors
    if MAIN_ROTOR_PIVOT_NODE not in by_name:
        print(f"ERROR: Required main rotor pivot node '{MAIN_ROTOR_PIVOT_NODE}' not found.", file=sys.stderr)
        return 1
    if TAIL_ROTOR_PIVOT_NODE not in by_name:
        print(f"ERROR: Required tail rotor pivot node '{TAIL_ROTOR_PIVOT_NODE}' not found.", file=sys.stderr)
        return 1

    main_pivot_idx = by_name[MAIN_ROTOR_PIVOT_NODE]
    tail_pivot_idx = by_name[TAIL_ROTOR_PIVOT_NODE]

    main_pos, main_R3, main_inv_rigid = extract_orthonormal_frame(root_local_mat(main_pivot_idx))
    main_quat = rot3_to_quat(main_R3)

    tail_pos, tail_R3, tail_inv_rigid = extract_orthonormal_frame(root_local_mat(tail_pivot_idx))
    tail_quat = rot3_to_quat(tail_R3)
    tail_axis_x = (tail_R3[0][0], tail_R3[1][0], tail_R3[2][0])
    tail_tilt_deg = math.degrees(math.atan2(tail_axis_x[1], tail_axis_x[0]))

    # 3. Extract embedded decal PNG if not already present on disk
    if not os.path.exists(DECAL_PNG_PATH):
        for img in g.get("images", []):
            if "bufferView" in img and img.get("mimeType") == "image/png":
                bv = g["bufferViews"][img["bufferView"]]
                off = bv.get("byteOffset", 0)
                length = bv["byteLength"]
                with open(DECAL_PNG_PATH, "wb") as f:
                    f.write(bin_data[off : off + length])
                print(f"Extracted embedded decal texture -> {os.path.basename(DECAL_PNG_PATH)}")
                break

    # 4. Partition mesh nodes into body / decals / main_rotor / tail_rotor
    main_rotor_set = {
        i for i in subtree_indices(main_pivot_idx) if nodes[i].get("mesh") is not None
    }
    tail_rotor_set = {
        i for i in subtree_indices(tail_pivot_idx) if nodes[i].get("mesh") is not None
    }
    for extra_name in TAIL_ROTOR_EXTRA_NODES:
        if extra_name in by_name and nodes[by_name[extra_name]].get("mesh") is not None:
            tail_rotor_set.add(by_name[extra_name])

    decal_nodes = []
    body_nodes = []
    main_rotor_nodes = []
    tail_rotor_nodes = []

    for i, n in enumerate(nodes):
        if n.get("mesh") is None:
            continue
        mesh = g["meshes"][n["mesh"]]
        has_decal_mat = any(is_textured_decal_material(g, p.get("material")) for p in mesh["primitives"])
        if i in main_rotor_set:
            main_rotor_nodes.append(i)
        elif i in tail_rotor_set:
            tail_rotor_nodes.append(i)
        elif has_decal_mat:
            decal_nodes.append(i)
        else:
            body_nodes.append(i)

    # 5. Build deterministic palette from all non-decal materials used in opaque parts
    swatches = []
    for ni in body_nodes + main_rotor_nodes + tail_rotor_nodes:
        mesh = g["meshes"][nodes[ni]["mesh"]]
        for prim in mesh["primitives"]:
            find_or_add_swatch(swatches, material_rgb(g, prim.get("material")))
    if not swatches:
        swatches = [DEFAULT_RGB]
    save_palette(PALETTE_PATH, swatches)
    num_swatches = len(swatches)
    print(f"Wrote {os.path.basename(PALETTE_PATH)} ({num_swatches} swatches: {swatches})")

    # 6. Export each part as a single merged primitive
    part_specs = [
        ("mh60_body.glb", "mh60_body", body_nodes, mat4_identity(), False),
        ("mh60_main_rotor.glb", "mh60_main_rotor", main_rotor_nodes, main_inv_rigid, False),
        ("mh60_tail_rotor.glb", "mh60_tail_rotor", tail_rotor_nodes, tail_inv_rigid, False),
        ("mh60_decals.glb", "mh60_decals", decal_nodes, mat4_identity(), True),
    ]

    for fname, part_name, node_list, frame_inv, is_decal in part_specs:
        if not node_list:
            print(f"WARNING: Skipping {fname} (0 matching mesh nodes)")
            continue

        all_pos, all_nrm, all_uv, all_ind = [], [], [], []
        used_swatches = []
        prim_count = 0
        fixes = []

        for ni in node_list:
            n = nodes[ni]
            nm = n.get("name", f"node_{ni}")
            m_local = mat_mul(frame_inv, root_local_mat(ni))
            d = det3(m_local)
            it3 = inv_transpose3(m_local)

            # Collect this node's transformed primitives first so we can check signed volume per node
            node_prims = []
            for prim in g["meshes"][n["mesh"]]["primitives"]:
                prim_count += 1
                pos = [apply_pt(m_local, v) for v in read_accessor(prim["attributes"]["POSITION"])]
                if "NORMAL" in prim["attributes"]:
                    nrm = [apply_nrm(it3, v) for v in read_accessor(prim["attributes"]["NORMAL"])]
                else:
                    nrm = [(0.0, 1.0, 0.0)] * len(pos)

                if "indices" in prim:
                    ind = [v[0] for v in read_accessor(prim["indices"])]
                else:
                    ind = list(range(len(pos)))

                # Negative-determinant scale flips triangle winding (inv_transpose3 already fixes normal direction)
                if d < 0.0:
                    ind = flip_triangles(ind)
                    if f"{nm}(neg_scale)" not in fixes:
                        fixes.append(f"{nm}(neg_scale)")

                if is_decal:
                    if "TEXCOORD_0" in prim["attributes"]:
                        uv = [(v[0], v[1]) for v in read_accessor(prim["attributes"]["TEXCOORD_0"])]
                    else:
                        uv = [(0.5, 0.5)] * len(pos)
                else:
                    rgb = material_rgb(g, prim.get("material"))
                    s_idx = find_or_add_swatch(swatches, rgb)
                    u = (s_idx + 0.5) / float(num_swatches)
                    if s_idx not in used_swatches:
                        used_swatches.append(s_idx)
                    uv = [(u, 0.5)] * len(pos)

                node_prims.append([pos, nrm, uv, ind])

            if nm == "windshield_panes":
                # Glass panes are single-sided with doubleSided=true in Blender; emit both windings for Defold
                for item in node_prims:
                    p_len = len(item[0])
                    item[0] = item[0] + list(item[0])
                    item[1] = item[1] + [(-v[0], -v[1], -v[2]) for v in item[1]]
                    item[2] = item[2] + list(item[2])
                    rev_ind = flip_triangles(item[3])
                    item[3] = item[3] + [p_len + idx for idx in rev_ind]
                fixes.append(f"{nm}(double_sided)")
            elif is_decal:
                # Fix any side-mounted decal patch whose normal points inward toward X=0
                for item in node_prims:
                    new_nrm, new_ind, n_flipped = fix_side_decal_patches(item[0], item[1], item[3])
                    if n_flipped > 0:
                        item[1] = new_nrm
                        item[3] = new_ind
                        fixes.append(f"{nm}(flipped_{n_flipped}_decal_patch)")
            else:
                # Detect inside-out closed/solid Blender meshes (negative total signed volume)
                total_vol = sum(signed_volume(item[0], item[3]) for item in node_prims)
                if total_vol < -1e-4:
                    for item in node_prims:
                        item[1] = [(-v[0], -v[1], -v[2]) for v in item[1]]
                        item[3] = flip_triangles(item[3])
                    fixes.append(f"{nm}(inverted_normals)")

            for pos, nrm, uv, ind in node_prims:
                base_v = len(all_pos)
                all_pos.extend(pos)
                all_nrm.extend(nrm)
                all_uv.extend(uv)
                all_ind.extend(base_v + idx for idx in ind)

        out_path = os.path.join(DIR, fname)
        total_bytes = pack_single_primitive_glb(out_path, part_name, all_pos, all_nrm, all_uv, all_ind)
        bmin = [min(p[k] for p in all_pos) for k in range(3)]
        bmax = [max(p[k] for p in all_pos) for k in range(3)]
        fix_str = f" auto_fixes={fixes}" if fixes else ""
        print(
            f"Wrote {fname:20s} ({total_bytes:7d} B, {len(node_list):2d} nodes, "
            f"{prim_count:2d}->1 prim, {len(all_pos):5d} verts, {len(all_ind)//3:5d} tris, "
            f"bbox=({bmin[0]:+.2f}..{bmax[0]:+.2f}, {bmin[1]:+.2f}..{bmax[1]:+.2f}, {bmin[2]:+.2f}..{bmax[2]:+.2f})){fix_str}"
        )

    # 7. Print exact pivot transforms & optionally sync into Defold collection
    print("\n=== Extracted Defold Rotor Pivots (mh60_root local, meters; scale3 = 3.28084 for ft) ===")
    print(
        f"  main_rotor  pos=({main_pos[0]:+.6f}, {main_pos[1]:+.6f}, {main_pos[2]:+.6f}) "
        f"quat=({main_quat[0]:+.6f}, {main_quat[1]:+.6f}, {main_quat[2]:+.6f}, {main_quat[3]:+.6f}) "
        f"spin_axis=local +Y"
    )
    print(
        f"  tail_rotor  pos=({tail_pos[0]:+.6f}, {tail_pos[1]:+.6f}, {tail_pos[2]:+.6f}) "
        f"quat=({tail_quat[0]:+.6f}, {tail_quat[1]:+.6f}, {tail_quat[2]:+.6f}, {tail_quat[3]:+.6f}) "
        f"spin_axis=local +X -> world ({tail_axis_x[0]:+.6f}, {tail_axis_x[1]:+.6f}, {tail_axis_x[2]:+.6f}) "
        f"(tilt={tail_tilt_deg:+.2f} deg)"
    )

    if not args.no_sync_collection:
        updated = sync_collection_pivots(
            COLLECTION_PATH,
            {
                "main_rotor": (main_pos, main_quat),
                "tail_rotor": (tail_pos, tail_quat),
            },
        )
        if updated:
            print(f"Synced pivot transforms -> {os.path.relpath(COLLECTION_PATH, REPO_ROOT)}")

    return 0


if __name__ == "__main__":
    sys.exit(main())
