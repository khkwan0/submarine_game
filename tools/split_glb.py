#!/usr/bin/env python3
"""Split a multi-node .glb into per-part .glb files and Defold .model files.

Examples:
  # List nodes in a .glb
  python3 tools/split_glb.py assets/weapons/tomahawk/tomahawk.glb --list

  # Split into per-part .glb + .model files
  python3 tools/split_glb.py assets/weapons/tomahawk/tomahawk.glb \
      --out-assets assets/weapons/tomahawk \
      --out-models main/weapons/tomahawk \
      --prefix tomahawk_ \
      --material /main/submarines/virginia/submarine.material \
      --strip-translation portwing,stbd_wing
"""

import argparse
import copy
import json
import os
import re
import struct
import sys


def read_glb(path):
    with open(path, "rb") as f:
        magic, version, _length = struct.unpack("<III", f.read(12))
        if magic != 0x46546C67 or version != 2:
            raise ValueError(f"{path} is not a valid glTF 2.0 binary (.glb)")
        jlen, jtype = struct.unpack("<II", f.read(8))
        if jtype != 0x4E4F534A:
            raise ValueError(f"{path} missing JSON chunk")
        jdata = json.loads(f.read(jlen).decode("utf-8"))
        bdata = b""
        hdr = f.read(8)
        if len(hdr) == 8:
            blen, btype = struct.unpack("<II", hdr)
            if btype == 0x004E4942:
                bdata = f.read(blen)
    return jdata, bdata


def write_glb(path, gltf_dict, bin_bytes):
    jb = json.dumps(gltf_dict, separators=(",", ":")).encode("utf-8")
    jb += b" " * ((4 - (len(jb) % 4)) % 4)
    bb = bin_bytes + (b"\x00" * ((4 - (len(bin_bytes) % 4)) % 4))
    total = 12 + 8 + len(jb) + 8 + len(bb)
    with open(path, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, total))
        f.write(struct.pack("<II", len(jb), 0x4E4F534A))
        f.write(jb)
        f.write(struct.pack("<II", len(bb), 0x004E4942))
        f.write(bb)


def sanitize_name(name):
    s = name.strip().lower()
    s = re.sub(r"[^a-z0-9]+", "_", s).strip("_")
    return s or "part"


def write_model(path, mesh_res_path, name, material_res_path, texture_res_path=None):
    lines = [
        f'mesh: "{mesh_res_path}"',
        f'name: "{name}"',
        "materials {",
        '  name: "default"',
        f'  material: "{material_res_path}"',
    ]
    if texture_res_path:
        lines += [
            "  textures {",
            '    sampler: "tex0"',
            f'    texture: "{texture_res_path}"',
            "  }",
        ]
    lines.append("}")
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")


def main():
    parser = argparse.ArgumentParser(description="Split a .glb into per-node .glb and Defold .model files.")
    parser.add_argument("glb", help="Path to source .glb file")
    parser.add_argument("--list", action="store_true", help="List nodes and exit")
    parser.add_argument("--out-assets", help="Output directory for split .glb files")
    parser.add_argument("--out-models", help="Output directory for Defold .model files")
    parser.add_argument("--prefix", default="", help="Filename prefix for split parts (e.g. 'tomahawk_')")
    parser.add_argument(
        "--material",
        default="/main/submarines/virginia/submarine.material",
        help="Defold material resource path for generated .model files",
    )
    parser.add_argument("--texture", default=None, help="Optional Defold texture path (sampler tex0)")
    parser.add_argument(
        "--strip-translation",
        default="",
        help="Comma-separated node names whose translation should be stripped (for pivoted parts)",
    )
    parser.add_argument(
        "--only",
        default="",
        help="Comma-separated node names to export (default: all mesh nodes)",
    )
    args = parser.parse_args()

    jdata, bdata = read_glb(args.glb)
    nodes = jdata.get("nodes", [])

    if args.list:
        for i, n in enumerate(nodes):
            kind = f"mesh={n['mesh']}" if "mesh" in n else "empty/pivot"
            print(f"[{i:2d}] {n.get('name', '<unnamed>'):24s} ({kind}) t={n.get('translation')}")
        return 0

    if not args.out_assets and not args.out_models:
        parser.error("Provide --out-assets and/or --out-models (or use --list).")

    strip_set = {x.strip() for x in args.strip_translation.split(",") if x.strip()}
    only_set = {x.strip() for x in args.only.split(",") if x.strip()}

    if args.out_assets:
        os.makedirs(args.out_assets, exist_ok=True)
    if args.out_models:
        os.makedirs(args.out_models, exist_ok=True)

    exported = 0
    for n in nodes:
        if "mesh" not in n:
            continue
        raw_name = n.get("name", f"mesh_{n['mesh']}")
        if only_set and raw_name not in only_set:
            continue

        part_base = f"{args.prefix}{sanitize_name(raw_name)}"

        if args.out_assets:
            g = copy.deepcopy(jdata)
            node = {"name": part_base, "mesh": n["mesh"]}
            if raw_name not in strip_set and "translation" in n:
                node["translation"] = n["translation"]
            if "rotation" in n:
                node["rotation"] = n["rotation"]
            if "scale" in n:
                node["scale"] = n["scale"]
            g["nodes"] = [node]
            g["scenes"] = [{"name": "Scene", "nodes": [0]}]
            g["scene"] = 0
            out_glb = os.path.join(args.out_assets, f"{part_base}.glb")
            write_glb(out_glb, g, bdata)
            print(f"wrote {out_glb}")

        if args.out_models:
            if args.out_assets:
                mesh_res = "/" + os.path.join(args.out_assets, f"{part_base}.glb").replace("\\", "/").lstrip("/")
            else:
                mesh_res = "/" + args.glb.replace("\\", "/").lstrip("/")
            out_model = os.path.join(args.out_models, f"{part_base}.model")
            write_model(out_model, mesh_res, part_base, args.material, args.texture)
            print(f"wrote {out_model}")

        exported += 1

    print(f"Done. Exported {exported} part(s).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
