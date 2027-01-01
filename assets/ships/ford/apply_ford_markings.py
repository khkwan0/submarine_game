#!/usr/bin/env python3
"""Author Ford non-skid, deck marks, and hull-number decals into ford_v2.blend.

Also restores the articulated propellers, rudders, and shafts-only propulsion
mesh from the current ford.glb when the blend is missing them. The blend's
old propulsion mesh still has the propellers baked in, so exporting it as-is
would drop the separate prop and rudder nodes or double the screws.

Blender frame is Z-up, +Y bow, +X starboard. Exported ford.glb is Y-up,
-Z bow. Game point (x, y, z) is Blender (x, -z, y).

Run with:
    blender --background --factory-startup ford_v2.blend --python assets/ships/ford/apply_ford_markings.py
"""
import json
import math
import os
import struct
import sys

import bpy
from mathutils import Vector

ASSET_DIR = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(ASSET_DIR, "..", "..", ".."))
BLEND_PATH = os.path.join(ROOT, "ford_v2.blend")
GLB_PATH = os.path.join(ASSET_DIR, "ford.glb")
DECAL_PNG = os.path.join(ASSET_DIR, "ford_decals.png")

sys.path.insert(0, ASSET_DIR)
from ford_anchors import ensure_bow_anchors
from ford_markings import make_deck_mark_mesh, make_side_decal_mesh, write_decal_atlas

# sRGB bytes the palette bake should produce. ford.fp treats upward fragments
# below luminance 0.09 as non-skid, and bright fragments as painted lines.
NONSKID_SRGB = (14, 14, 13)
MARK_SRGB = (232, 230, 222)

EXPORT_NAMES = [
    "ford_lower_hull",
    "ford_bow_anchors",
    "ford_aft_skeg",
    "ford_flight_deck",
    "ford_sponsons",
    "ford_bilge_keels",
    "ford_propulsion",
    "ford_island",
    "ford_elevator_1",
    "ford_elevator_2",
    "ford_elevator_3",
    "ford_prop_port_out",
    "ford_prop_port_in",
    "ford_prop_stbd_in",
    "ford_prop_stbd_out",
    "ford_rudder_port",
    "ford_rudder_stbd",
    "ford_deck_marks",
    "ford_side_decals",
]

ARTICULATED = [
    "ford_prop_port_out",
    "ford_prop_port_in",
    "ford_prop_stbd_in",
    "ford_prop_stbd_out",
    "ford_rudder_port",
    "ford_rudder_stbd",
]


def srgb_to_linear(u8):
    s = u8 / 255.0
    if s <= 0.04045:
        return s / 12.92
    return ((s + 0.055) / 1.055) ** 2.4


def game_to_blender(p):
    return (p[0], -p[2], p[1])


def read_glb(path):
    with open(path, "rb") as f:
        magic, ver, _length = struct.unpack("<III", f.read(12))
        if magic != 0x46546C67 or ver != 2:
            raise ValueError(f"{path} is not a glTF 2.0 binary")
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


def read_accessor(gltf, blob, idx):
    acc = gltf["accessors"][idx]
    bv = gltf["bufferViews"][acc["bufferView"]]
    off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
    ncomp = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[acc["type"]]
    fmt = {5120: "b", 5121: "B", 5122: "h", 5123: "H", 5125: "I", 5126: "f"}[acc["componentType"]]
    stride = bv.get("byteStride", struct.calcsize(fmt) * ncomp)
    return [struct.unpack_from("<" + fmt * ncomp, blob, off + k * stride) for k in range(acc["count"])]


def principled(mat):
    if mat.node_tree is None:
        return None
    return next((n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)


def set_material_color(name, srgb, roughness, metallic):
    mat = bpy.data.materials.get(name)
    if mat is None:
        mat = bpy.data.materials.new(name)
    linear = tuple(srgb_to_linear(c) for c in srgb) + (1.0,)
    bsdf = principled(mat)
    if bsdf is not None:
        bsdf.inputs["Base Color"].default_value = linear
        bsdf.inputs["Roughness"].default_value = roughness
        bsdf.inputs["Metallic"].default_value = metallic
    mat.diffuse_color = linear
    return mat


def link_object(name, mesh, materials):
    old = bpy.data.objects.get(name)
    if old is not None:
        bpy.data.objects.remove(old, do_unlink=True)
    obj = bpy.data.objects.new(name, mesh)
    col = bpy.data.collections.get("Ford_Hull") or bpy.context.scene.collection
    col.objects.link(obj)
    for mat in materials:
        obj.data.materials.append(mat)
    return obj


def mesh_from_triangles(name, positions, normals, uvs, indices):
    mesh = bpy.data.meshes.new(name + "_mesh")
    verts = [game_to_blender(p) for p in positions]
    faces = [tuple(indices[k:k + 3]) for k in range(0, len(indices), 3)]
    mesh.from_pydata(verts, [], faces)
    mesh.update()
    if uvs is not None:
        uv_layer = mesh.uv_layers.new(name="UVMap")
        # Blender's glTF exporter flips V. Store 1-v so the exported UV matches
        # the game atlas, where v=0 is the top of the hull number.
        for poly in mesh.polygons:
            for li in poly.loop_indices:
                vi = mesh.loops[li].vertex_index
                u, v = uvs[vi]
                uv_layer.data[li].uv = (u, 1.0 - v)
    if normals:
        converted = [game_to_blender(n) for n in normals]
        try:
            mesh.normals_split_custom_set_from_vertices(converted)
        except (AttributeError, RuntimeError, TypeError) as exc:
            print(f"WARNING: custom normals unavailable for {name}: {exc}")
    mesh.update()
    return mesh


def material_from_gltf(gltf, mat_idx):
    mats = gltf.get("materials", [])
    name = "Ford_Hull_Gray"
    if mat_idx is not None and 0 <= mat_idx < len(mats) and mats[mat_idx].get("name"):
        name = mats[mat_idx]["name"]
    mat = bpy.data.materials.get(name)
    if mat is not None:
        return mat
    bcf = [0.6, 0.6, 0.6, 1.0]
    if mat_idx is not None and 0 <= mat_idx < len(mats):
        bcf = mats[mat_idx].get("pbrMetallicRoughness", {}).get("baseColorFactor", bcf)
    mat = bpy.data.materials.new(name)
    bsdf = principled(mat)
    if bsdf is not None:
        bsdf.inputs["Base Color"].default_value = tuple(bcf)
    mat.diffuse_color = tuple(bcf)
    return mat


def import_glb_node(gltf, blob, name):
    node = next((n for n in gltf.get("nodes", []) if n.get("name") == name), None)
    if node is None or node.get("mesh") is None:
        raise RuntimeError(f"{name} missing from {GLB_PATH}")
    mesh_src = gltf["meshes"][node["mesh"]]
    positions, normals, uvs, indices = [], [], [], []
    materials = []
    for prim in mesh_src["primitives"]:
        base = len(positions)
        pos = read_accessor(gltf, blob, prim["attributes"]["POSITION"])
        positions.extend(pos)
        if "NORMAL" in prim["attributes"]:
            normals.extend(read_accessor(gltf, blob, prim["attributes"]["NORMAL"]))
        else:
            normals.extend([(0.0, 1.0, 0.0)] * len(pos))
        if "TEXCOORD_0" in prim["attributes"]:
            uvs.extend(read_accessor(gltf, blob, prim["attributes"]["TEXCOORD_0"]))
        else:
            uvs.extend([(0.0, 0.0)] * len(pos))
        if "indices" in prim:
            indices.extend(base + v[0] for v in read_accessor(gltf, blob, prim["indices"]))
        else:
            indices.extend(range(base, base + len(pos)))
        mat = material_from_gltf(gltf, prim.get("material"))
        if mat not in materials:
            materials.append(mat)
    # Source GLB UVs are already game/glTF UVs. mesh_from_triangles flips V for
    # Blender, which is correct when re-exporting those same UVs.
    mesh = mesh_from_triangles(name, positions, normals, uvs, indices)
    obj = link_object(name, mesh, materials)
    t = node.get("translation", [0.0, 0.0, 0.0])
    obj.location = game_to_blender(t)
    return obj


def propulsion_has_baked_props(obj):
    if obj is None or obj.type != "MESH":
        return False
    return any(slot.material and slot.material.name == "Ford_Propeller_Bronze" for slot in obj.material_slots)


def restore_running_gear(gltf, blob):
    propulsion = bpy.data.objects.get("ford_propulsion")
    missing = [name for name in ARTICULATED if bpy.data.objects.get(name) is None]
    if propulsion_has_baked_props(propulsion) or propulsion is None:
        print("Replacing ford_propulsion with the shafts-only mesh from ford.glb")
        import_glb_node(gltf, blob, "ford_propulsion")
    if missing:
        print("Restoring missing articulated parts: " + ", ".join(missing))
        for name in missing:
            import_glb_node(gltf, blob, name)
    elif not missing:
        print("Articulated propellers and rudders already present")


def make_decal_material():
    write_decal_atlas(DECAL_PNG)
    mat = bpy.data.materials.get("Ford_Hull_Number")
    if mat is None:
        mat = bpy.data.materials.new("Ford_Hull_Number")
    mat.use_nodes = True
    tree = mat.node_tree
    tree.nodes.clear()
    output = tree.nodes.new("ShaderNodeOutputMaterial")
    bsdf = tree.nodes.new("ShaderNodeBsdfPrincipled")
    tex = tree.nodes.new("ShaderNodeTexImage")
    image = bpy.data.images.load(DECAL_PNG, check_existing=True)
    image.name = "ford_decals"
    image.colorspace_settings.name = "sRGB"
    image.pack()
    tex.image = image
    bsdf.inputs["Roughness"].default_value = 0.85
    bsdf.inputs["Metallic"].default_value = 0.0
    tree.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    tree.links.new(tex.outputs["Alpha"], bsdf.inputs["Alpha"])
    tree.links.new(bsdf.outputs["BSDF"], output.inputs["Surface"])
    if hasattr(mat, "blend_method"):
        try:
            mat.blend_method = "CLIP"
        except TypeError:
            pass
    mat.diffuse_color = (0.9, 0.9, 0.88, 1.0)
    return mat


def add_marking_meshes(src_glb):
    deck_mat = set_material_color("Ford_Deck_Mark", MARK_SRGB, roughness=0.78, metallic=0.0)
    decal_mat = make_decal_material()

    deck = make_deck_mark_mesh((0.0, 0.0))
    deck_mesh = mesh_from_triangles("ford_deck_marks", deck.pos, deck.nrm, deck.uv, deck.ind)
    deck_obj = link_object("ford_deck_marks", deck_mesh, [deck_mat])
    deck_obj.location = (0.0, 0.0, 0.0)

    side = make_side_decal_mesh(src_glb)
    side_mesh = mesh_from_triangles("ford_side_decals", side.pos, side.nrm, side.uv, side.ind)
    side_obj = link_object("ford_side_decals", side_mesh, [decal_mat])
    side_obj.location = (0.0, 0.0, 0.0)
    print(
        f"Authored ford_deck_marks ({len(deck.pos)} verts) and "
        f"ford_side_decals ({len(side.pos)} verts)"
    )


def export_glb():
    bpy.ops.object.select_all(action="DESELECT")
    missing = []
    for name in EXPORT_NAMES:
        obj = bpy.data.objects.get(name)
        if obj is None:
            missing.append(name)
            continue
        obj.hide_set(False)
        obj.select_set(True)
    if missing:
        raise RuntimeError("Cannot export ford.glb; missing " + ", ".join(missing))
    bpy.context.view_layer.objects.active = bpy.data.objects["ford_lower_hull"]
    bpy.ops.export_scene.gltf(
        filepath=GLB_PATH,
        export_format="GLB",
        use_selection=True,
        export_apply=True,
        export_texcoords=True,
        export_normals=True,
        export_materials="EXPORT",
        export_yup=True,
        export_animations=False,
        export_cameras=False,
        export_lights=False,
    )
    print(f"Exported {GLB_PATH}")


def main():
    if not os.path.isfile(GLB_PATH):
        raise RuntimeError(f"missing source GLB {GLB_PATH}")
    # Hull-number placement samples the current hull before this export replaces it.
    src_glb = GLB_PATH
    gltf, blob = read_glb(src_glb)

    set_material_color("Ford_Flight_Deck", NONSKID_SRGB, roughness=0.96, metallic=0.02)
    restore_running_gear(gltf, blob)
    ensure_bow_anchors()
    add_marking_meshes(src_glb)

    bpy.ops.wm.save_as_mainfile(filepath=BLEND_PATH)
    print(f"Saved {BLEND_PATH}")
    export_glb()

    # Confirm the export kept the nodes the importer requires.
    exported, _blob = read_glb(GLB_PATH)
    names = [n.get("name") for n in exported.get("nodes", [])]
    absent = [name for name in EXPORT_NAMES if name not in names]
    if absent:
        raise RuntimeError("Exported GLB missing " + ", ".join(absent))
    if not exported.get("images"):
        raise RuntimeError("Exported GLB has no embedded decal image")
    deck = next(m for m in exported["materials"] if m.get("name") == "Ford_Flight_Deck")
    bcf = deck["pbrMetallicRoughness"]["baseColorFactor"]
    print(f"Exported Ford_Flight_Deck baseColorFactor={[round(c, 5) for c in bcf]}")
    print("Exported nodes: " + ", ".join(names))


if __name__ == "__main__":
    main()
