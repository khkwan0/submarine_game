#!/usr/bin/env python3
"""Regenerate the camera-centered ocean disc used by water_surface.model.

The mesh is a radial grid: dense near the camera so Gerstner swell can
silhouette, coarser toward the 24500 ft horizon. Rest pose stays at y = 0;
runtime waves are applied in water_surface.vp.

Run:
  python3 main/ocean/build_water_surface.py
"""

import json
import math
import os
import struct

OUT_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "water_surface.glb")

RADIUS_FT = 24500.0
SEGMENTS = 1024
# Radial bands: (end_radius_ft, spacing_ft). Near-camera rings stay tight
# enough to carry sea-state swell; far rings only need the long primary swell.
# Keep mid-range spacing under ~1/4 of the sea-state swell so a distance band
# cannot beat against the ring spacing. water_surface.vp/.fp mirror these bands.
RADIAL_BANDS = (
    (240.0, 6.0),
    (700.0, 12.0),
    (1800.0, 18.0),
    (4500.0, 22.0),
    (9000.0, 32.0),
    (16000.0, 56.0),
    (RADIUS_FT, 90.0),
)


def radial_rings():
    rings = [0.0]
    r = 0.0
    for end_r, spacing in RADIAL_BANDS:
        while r + spacing < end_r - 0.01:
            r += spacing
            rings.append(r)
        if rings[-1] < end_r - 0.01:
            rings.append(end_r)
        r = end_r
    return rings


def build_mesh():
    rings = radial_rings()
    positions = [(0.0, 0.0, 0.0)]
    normals = [(0.0, 1.0, 0.0)]
    uvs = [(0.5, 0.5)]

    for radius in rings[1:]:
        for s in range(SEGMENTS):
            ang = (2.0 * math.pi * s) / SEGMENTS
            x = math.cos(ang) * radius
            z = math.sin(ang) * radius
            positions.append((x, 0.0, z))
            normals.append((0.0, 1.0, 0.0))
            uvs.append((0.5 + 0.5 * x / RADIUS_FT, 0.5 + 0.5 * z / RADIUS_FT))

    indices = []
    # Center fan. Winding matches the previous disc: clockwise in XZ so the
    # +Y face is front-facing with Defold back-face culling.
    for s in range(SEGMENTS):
        i0 = 1 + s
        i1 = 1 + ((s + 1) % SEGMENTS)
        indices.extend((0, i1, i0))

    ring_count = len(rings) - 1
    for r in range(ring_count - 1):
        inner = 1 + r * SEGMENTS
        outer = 1 + (r + 1) * SEGMENTS
        for s in range(SEGMENTS):
            s1 = (s + 1) % SEGMENTS
            a = inner + s
            b = inner + s1
            c = outer + s
            d = outer + s1
            indices.extend((a, b, d, a, d, c))

    return positions, normals, uvs, indices, rings


def pack_f32(values):
    flat = []
    for item in values:
        flat.extend(item)
    return struct.pack("<%df" % len(flat), *flat)


def write_glb(path, positions, normals, uvs, indices):
    pos_b = pack_f32(positions)
    nrm_b = pack_f32(normals)
    uv_b = pack_f32(uvs)
    if len(positions) > 65535:
        idx_b = struct.pack("<%dI" % len(indices), *indices)
        idx_comp = 5125
        idx_stride = 4
    else:
        idx_b = struct.pack("<%dH" % len(indices), *indices)
        idx_comp = 5123
        idx_stride = 2

    def pad4(blob, fill=b"\x00"):
        pad = (4 - (len(blob) % 4)) % 4
        return blob + fill * pad

    pos_b = pad4(pos_b)
    nrm_b = pad4(nrm_b)
    uv_b = pad4(uv_b)
    idx_b = pad4(idx_b)

    blobs = [pos_b, nrm_b, uv_b, idx_b]
    offsets = []
    cursor = 0
    for blob in blobs:
        offsets.append(cursor)
        cursor += len(blob)
    bin_bytes = b"".join(blobs)

    xs = [p[0] for p in positions]
    ys = [p[1] for p in positions]
    zs = [p[2] for p in positions]
    us = [uv[0] for uv in uvs]
    vs = [uv[1] for uv in uvs]

    gltf = {
        "asset": {"version": "2.0", "generator": "subgame-build_water_surface"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"mesh": 0, "name": "water_surface"}],
        "meshes": [{
            "name": "water_surface",
            "primitives": [{
                "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
                "indices": 3,
            }],
        }],
        "buffers": [{"byteLength": len(bin_bytes)}],
        "bufferViews": [
            {"buffer": 0, "byteOffset": offsets[0], "byteLength": len(pos_b), "target": 34962},
            {"buffer": 0, "byteOffset": offsets[1], "byteLength": len(nrm_b), "target": 34962},
            {"buffer": 0, "byteOffset": offsets[2], "byteLength": len(uv_b), "target": 34962},
            {"buffer": 0, "byteOffset": offsets[3], "byteLength": len(idx_b), "target": 34963},
        ],
        "accessors": [
            {
                "bufferView": 0, "componentType": 5126, "count": len(positions), "type": "VEC3",
                "min": [min(xs), min(ys), min(zs)], "max": [max(xs), max(ys), max(zs)],
            },
            {
                "bufferView": 1, "componentType": 5126, "count": len(normals), "type": "VEC3",
                "min": [0.0, 1.0, 0.0], "max": [0.0, 1.0, 0.0],
            },
            {
                "bufferView": 2, "componentType": 5126, "count": len(uvs), "type": "VEC2",
                "min": [min(us), min(vs)], "max": [max(us), max(vs)],
            },
            {
                "bufferView": 3, "componentType": idx_comp, "count": len(indices), "type": "SCALAR",
                "min": [min(indices)], "max": [max(indices)],
            },
        ],
    }

    jb = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    jb = pad4(jb, b" ")
    bb = pad4(bin_bytes)
    total = 12 + 8 + len(jb) + 8 + len(bb)
    with open(path, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, total))
        f.write(struct.pack("<II", len(jb), 0x4E4F534A))
        f.write(jb)
        f.write(struct.pack("<II", len(bb), 0x004E4942))
        f.write(bb)


def main():
    positions, normals, uvs, indices, rings = build_mesh()
    write_glb(OUT_PATH, positions, normals, uvs, indices)
    print("wrote", OUT_PATH)
    print("rings", len(rings), "segments", SEGMENTS)
    print("verts", len(positions), "tris", len(indices) // 3)
    print("radius", RADIUS_FT, "near spacing", RADIAL_BANDS[0][1], "ft")


if __name__ == "__main__":
    main()
