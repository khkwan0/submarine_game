#!/usr/bin/env python3
"""Split assets/submarines/virginia/vasub23.glb into Defold per-part GLBs and print tube muzzles."""
import struct, json, os

DIR = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(DIR, "vasub23.glb")

with open(SRC, "rb") as f:
    magic, ver, length = struct.unpack("<III", f.read(12))
    jlen, jtype = struct.unpack("<II", f.read(8))
    g = json.loads(f.read(jlen))
    blen, btype = struct.unpack("<II", f.read(8))
    bin_data = f.read(blen)

def q_to_mat(q):
    x, y, z, w = q
    return [
        [1-2*(y*y+z*z), 2*(x*y-z*w), 2*(x*z+y*w), 0],
        [2*(x*y+z*w), 1-2*(x*x+z*z), 2*(y*z-x*w), 0],
        [2*(x*z-y*w), 2*(y*z+x*w), 1-2*(x*x+y*y), 0],
        [0, 0, 0, 1]
    ]
def mat_mul(a, b):
    return [[sum(a[i][k]*b[k][j] for k in range(4)) for j in range(4)] for i in range(4)]
def node_mat(n):
    t, r, s = n.get("translation", [0,0,0]), n.get("rotation", [0,0,0,1]), n.get("scale", [1,1,1])
    T = [[1,0,0,t[0]],[0,1,0,t[1]],[0,0,1,t[2]],[0,0,0,1]]
    S = [[s[0],0,0,0],[0,s[1],0,0],[0,0,s[2],0],[0,0,0,1]]
    return mat_mul(T, mat_mul(q_to_mat(r), S))

parents, by_name = {}, {}
for i, n in enumerate(g["nodes"]):
    by_name[n["name"]] = i
    for c in n.get("children", []):
        parents[c] = i

def world_mat(i):
    m = node_mat(g["nodes"][i])
    p = parents.get(i)
    while p is not None:
        m = mat_mul(node_mat(g["nodes"][p]), m)
        p = parents.get(p)
    return m
def apply_pt(m, v):
    x, y, z = v
    return (m[0][0]*x+m[0][1]*y+m[0][2]*z+m[0][3], m[1][0]*x+m[1][1]*y+m[1][2]*z+m[1][3], m[2][0]*x+m[2][1]*y+m[2][2]*z+m[2][3])
def apply_vec(m, v):
    x, y, z = v
    nx, ny, nz = m[0][0]*x+m[0][1]*y+m[0][2]*z, m[1][0]*x+m[1][1]*y+m[1][2]*z, m[2][0]*x+m[2][1]*y+m[2][2]*z
    l = (nx*nx + ny*ny + nz*nz) ** 0.5
    return (nx/l, ny/l, nz/l) if l > 1e-8 else (0.0, 1.0, 0.0)
def read_accessor(idx):
    acc = g["accessors"][idx]
    bv = g["bufferViews"][acc["bufferView"]]
    off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
    ncomp = {"SCALAR":1, "VEC2":2, "VEC3":3, "VEC4":4}[acc["type"]]
    fmt = {5120:"b", 5121:"B", 5122:"h", 5123:"H", 5125:"I", 5126:"f"}[acc["componentType"]]
    stride = bv.get("byteStride", struct.calcsize(fmt) * ncomp)
    return [struct.unpack_from("<" + fmt*ncomp, bin_data, off + k*stride) for k in range(acc["count"])]

def write_glb(fname, node_names, offset=(0.0, 0.0, 0.0), flip_normals=False):
    buf, bvs, accs, meshes, nodes = bytearray(), [], [], [], []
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
    for name in node_names:
        if name not in by_name:
            continue
        ni = by_name[name]
        n = g["nodes"][ni]
        if n.get("mesh") is None:
            continue
        wm = world_mat(ni)
        prims = []
        for prim in g["meshes"][n["mesh"]]["primitives"]:
            attrs = {}
            pos = [(p[0]-offset[0], p[1]-offset[1], p[2]-offset[2])
                   for p in (apply_pt(wm, v) for v in read_accessor(prim["attributes"]["POSITION"]))]
            bv_i = add_bv(b"".join(struct.pack("<fff", *p) for p in pos), 34962)
            accs.append({"bufferView": bv_i, "componentType": 5126, "count": len(pos), "type": "VEC3",
                         "min": [min(p[k] for p in pos) for k in range(3)],
                         "max": [max(p[k] for p in pos) for k in range(3)]})
            attrs["POSITION"] = len(accs) - 1
            if "NORMAL" in prim["attributes"]:
                nrm = [apply_vec(wm, v) for v in read_accessor(prim["attributes"]["NORMAL"])]
                if flip_normals:
                    nrm = [(-v[0], -v[1], -v[2]) for v in nrm]
                bv_i = add_bv(b"".join(struct.pack("<fff", *v) for v in nrm), 34962)
                accs.append({"bufferView": bv_i, "componentType": 5126, "count": len(nrm), "type": "VEC3"})
                attrs["NORMAL"] = len(accs) - 1
            if "TEXCOORD_0" in prim["attributes"]:
                uv = read_accessor(prim["attributes"]["TEXCOORD_0"])
                bv_i = add_bv(b"".join(struct.pack("<ff", v[0], v[1]) for v in uv), 34962)
                accs.append({"bufferView": bv_i, "componentType": 5126, "count": len(uv), "type": "VEC2"})
                attrs["TEXCOORD_0"] = len(accs) - 1
            p_out = {"attributes": attrs}
            if "indices" in prim:
                ind = read_accessor(prim["indices"])
                if flip_normals:
                    raw = [v[0] for v in ind]
                    flipped = []
                    for k in range(0, len(raw), 3):
                        if k + 2 < len(raw):
                            flipped.extend([raw[k], raw[k+2], raw[k+1]])
                    bv_i = add_bv(b"".join(struct.pack("<I", x) for x in flipped), 34963)
                else:
                    bv_i = add_bv(b"".join(struct.pack("<I", v[0]) for v in ind), 34963)
                accs.append({"bufferView": bv_i, "componentType": 5125, "count": len(ind), "type": "SCALAR"})
                p_out["indices"] = len(accs) - 1
            prims.append(p_out)
        meshes.append({"name": name, "primitives": prims})
        nodes.append({"name": name, "mesh": len(meshes) - 1})
    gltf = {
        "asset": {"version": "2.0", "generator": "split_vasub.py"},
        "scene": 0, "scenes": [{"nodes": list(range(len(nodes)))}],
        "nodes": nodes, "meshes": meshes, "accessors": accs, "bufferViews": bvs,
        "buffers": [{"byteLength": len(buf)}],
    }
    jb = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    while len(jb) % 4 != 0:
        jb += b" "
    while len(buf) % 4 != 0:
        buf.append(0)
    total = 12 + 8 + len(jb) + 8 + len(buf)
    out_path = os.path.join(DIR, fname)
    with open(out_path, "wb") as out:
        out.write(struct.pack("<III", 0x46546C67, 2, total))
        out.write(struct.pack("<II", len(jb), 0x4E4F534A))
        out.write(jb)
        out.write(struct.pack("<II", len(buf), 0x004E4942))
        out.write(buf)
    print(f"Wrote {fname} ({total} bytes, {len(nodes)} nodes)")

parts = [
    ("vasub_body.glb", ["hull", "sail", "shroud", "torpoedo_casing", "torpedo_casing", "decoy_tube_interior",
                        "big_tube", "big_tube.001", "big_tube.002",
                        "torpedo_tube_port_bottom", "torpedo_tube_port_top",
                        "torpedo_tube_stbd_bottom", "torpedo_tube_stbd_top"], (0,0,0)),
    ("vasub_bow_plane.glb", ["planes_bow"], (0.0, 0.8019962310791016, -48.42341232299805)),
    ("vasub_stern_planes.glb", ["planes_stern"], (0.0, 0.0, 57.900150299072266)),
    ("vasub_rudder_top.glb", ["rudder"], (0.0, 4.640170097351074, 57.380706787109375)),
    ("vasub_rotor.glb", ["rotor", "blades"], (0.0, 0.0, 0.0)),
    ("vasub_shutter_port_lower.glb", ["shutter_port_btm", "torpedo_shutter_port_bottom"], (0,0,0)),
    ("vasub_shutter_port_upper.glb", ["shutter_port_top", "torpedo_shutter_port_top"], (0,0,0)),
    ("vasub_shutter_stbd_lower.glb", ["shutter_stbd_btm", "torpoedo_shutter_stbd_bottom"], (0,0,0)),
    ("vasub_shutter_stbd_upper.glb", ["shutter_stbd_top", "torpedo_shutter_stbd_top"], (0,0,0)),
    ("vasub_decals.glb", ["rescue_bow", "rescue_stern", "hull_number_stbd", "hullnumber_port",
                          "proj_stbd_mid", "proj_port_mid", "proj_stbd_bow", "proj_port_bow",
                          "proj_stbd_stern", "proj_port_stern"], (0,0,0)),
    ("vasub_rudder_decals.glb", ["vaclass_decals", "vaclass_decals.002", "port_rudder", "stbd_rudder"], (0.0, 4.640170097351074, 57.380706787109375)),
    # Masts and sail lids (exported at world origin offset (0,0,0) so they sit flush in /submarine local space)
    ("vasub_radar_mast.glb", ["radar_mast"], (0,0,0)),
    ("vasub_radar_head.glb", ["radar"], (0.0, 0.0, -40.96831512451172)),
    ("vasub_radar_lid.glb", ["mast lid"], (0,0,0)),
    ("vasub_photonics_mast.glb", ["mast", "Cylinder", "Cylinder.001"], (0,0,0)),
    ("vasub_photonics_lid.glb", ["mast_lid"], (0,0,0)),
    ("vasub_radio_outer_port.glb", ["radio_mast_outer_port"], (0,0,0)),
    ("vasub_radio_inner_port.glb", ["radio_mast_inner_port"], (0,0,0)),
    ("vasub_radio_lid_port.glb", ["radio_mast_lid_port"], (0,0,0)),
    ("vasub_radio_outer_stbd.glb", ["radio_mast_outer_stbd"], (0,0,0)),
    ("vasub_radio_inner_stbd.glb", ["radio_mast_inner_stbd"], (0,0,0)),
    ("vasub_radio_lid_stbd.glb", ["radio_mast_lid_stbd"], (0,0,0)),
    ("vasub_ewm_mast_stbd.glb", ["ewm_mast"], (0,0,0)),
    ("vasub_ewm_lid_stbd.glb", ["ewm_lid"], (0,0,0)),
    ("vasub_ewm_mast_port.glb", ["ewm_mast.001"], (0,0,0)),
    ("vasub_ewm_lid_port.glb", ["ewm_lid.001"], (0,0,0)),
    ("vasub_diesel_mast.glb", ["diesel_mast", "diesel_hood"], (0,0,0)),
    ("vasub_diesel_lid.glb", ["diesel_lid"], (0,0,0)),
    ("vasub_fwd_big_tube_lid.glb", ["fwd_big_tube_lid"], (-2.4457175731658936, 3.63948644405133, -57.669601070459706)),
    ("vasub_big_tube_fwd_mid_lid.glb", ["big_tube_fwd_mid_lid"], (-2.4457173347473145, 4.043154716491699, -48.36142349243164)),
    ("vasub_big_tube_lids_002.glb", ["big_tube_lids.002"], (-2.4457173347473145, 4.61805029972345, -21.07796859741211)),
]
lid_map = [
    ("p1", "decoy_lid"), ("p2", "decoy_lid.001"), ("p3", "decoy_lid.002"),
    ("p4", "decoy_lid.003"), ("p5", "decoy_lid.004"), ("p6", "decoy_lid.005"), ("p7", "decoy_lid.006"),
    ("s1", "decoy_lid.007"), ("s2", "decoy_lid.008"), ("s3", "decoy_lid.009"),
    ("s4", "decoy_lid.010"), ("s5", "decoy_lid.011"), ("s6", "decoy_lid.012"), ("s7", "decoy_lid.013"),
]
for key, node_name in lid_map:
    parts.append((f"vasub_decoy_lid_{key}.glb", [node_name], (0,0,0)))

for entry in parts:
    fname, names, off = entry[0], entry[1], entry[2]
    flip = entry[3] if len(entry) > 3 else False
    write_glb(fname, names, off, flip_normals=flip)


def write_split_silo_lids():
    """Split combined aft silo lid mesh (big_tube_lids.002) into 4 individual silo lids (3-6)."""
    node_name = "big_tube_lids.002"
    if node_name not in by_name:
        print(f"Skipping silo 3-6 lid split ({node_name} not found)")
        return
    ni = by_name[node_name]
    n = g["nodes"][ni]
    if n.get("mesh") is None:
        return
    pivot = (-2.4457173347473145, 4.61805029972345, -21.07796859741211)
    wm = world_mat(ni)
    prim = g["meshes"][n["mesh"]]["primitives"][0]
    pos_all = [(p[0] - pivot[0], p[1] - pivot[1], p[2] - pivot[2])
               for p in (apply_pt(wm, v) for v in read_accessor(prim["attributes"]["POSITION"]))]
    nrm_all = [apply_vec(wm, v) for v in read_accessor(prim["attributes"]["NORMAL"])] if "NORMAL" in prim["attributes"] else None
    uv_all = read_accessor(prim["attributes"]["TEXCOORD_0"]) if "TEXCOORD_0" in prim["attributes"] else None
    ind_all = [v[0] for v in read_accessor(prim["indices"])]

    # 4 aft silo lids sit at z_local centers ~0.0, 6.065, 12.131, 18.196 (each radius ~2.446)
    z_bands = [
        ("vasub_silo_3_lid.glb", "silo_3_lid", -3.0,  3.0),
        ("vasub_silo_4_lid.glb", "silo_4_lid",  3.0,  9.1),
        ("vasub_silo_5_lid.glb", "silo_5_lid",  9.1, 15.1),
        ("vasub_silo_6_lid.glb", "silo_6_lid", 15.1, 22.0),
    ]
    for fname, mname, z_lo, z_hi in z_bands:
        tris = []
        for k in range(0, len(ind_all), 3):
            i0, i1, i2 = ind_all[k], ind_all[k + 1], ind_all[k + 2]
            zc = (pos_all[i0][2] + pos_all[i1][2] + pos_all[i2][2]) / 3.0
            if z_lo <= zc < z_hi:
                tris.append((i0, i1, i2))
        remap, new_pos, new_nrm, new_uv, new_ind = {}, [], [], [], []
        for i0, i1, i2 in tris:
            for idx in (i0, i1, i2):
                if idx not in remap:
                    remap[idx] = len(new_pos)
                    new_pos.append(pos_all[idx])
                    if nrm_all is not None:
                        new_nrm.append(nrm_all[idx])
                    if uv_all is not None:
                        new_uv.append(uv_all[idx])
                new_ind.append(remap[idx])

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

        attrs = {}
        bv_p = add_bv(b"".join(struct.pack("<fff", *p) for p in new_pos), 34962)
        accs.append({"bufferView": bv_p, "componentType": 5126, "count": len(new_pos), "type": "VEC3",
                     "min": [min(p[c] for p in new_pos) for c in range(3)],
                     "max": [max(p[c] for p in new_pos) for c in range(3)]})
        attrs["POSITION"] = len(accs) - 1
        if nrm_all is not None:
            bv_n = add_bv(b"".join(struct.pack("<fff", *v) for v in new_nrm), 34962)
            accs.append({"bufferView": bv_n, "componentType": 5126, "count": len(new_nrm), "type": "VEC3"})
            attrs["NORMAL"] = len(accs) - 1
        if uv_all is not None:
            bv_u = add_bv(b"".join(struct.pack("<ff", v[0], v[1]) for v in new_uv), 34962)
            accs.append({"bufferView": bv_u, "componentType": 5126, "count": len(new_uv), "type": "VEC2"})
            attrs["TEXCOORD_0"] = len(accs) - 1
        bv_i = add_bv(b"".join(struct.pack("<I", x) for x in new_ind), 34963)
        accs.append({"bufferView": bv_i, "componentType": 5125, "count": len(new_ind), "type": "SCALAR"})
        p_out = {"attributes": attrs, "indices": len(accs) - 1}
        gltf = {
            "asset": {"version": "2.0", "generator": "split_vasub.py"},
            "scene": 0, "scenes": [{"nodes": [0]}],
            "nodes": [{"name": mname, "mesh": 0}],
            "meshes": [{"name": mname, "primitives": [p_out]}],
            "accessors": accs, "bufferViews": bvs,
            "buffers": [{"byteLength": len(buf)}],
        }
        jb = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
        while len(jb) % 4 != 0:
            jb += b" "
        while len(buf) % 4 != 0:
            buf.append(0)
        total = 12 + 8 + len(jb) + 8 + len(buf)
        out_path = os.path.join(DIR, fname)
        with open(out_path, "wb") as out:
            out.write(struct.pack("<III", 0x46546C67, 2, total))
            out.write(struct.pack("<II", len(jb), 0x4E4F534A))
            out.write(jb)
            out.write(struct.pack("<II", len(buf), 0x004E4942))
            out.write(buf)
        print(f"Wrote {fname} ({total} bytes, {len(new_pos)} verts)")


write_split_silo_lids()
