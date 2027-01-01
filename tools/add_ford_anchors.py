"""Place CVN-78 bow anchors into ford_v2.blend (background Blender only).

Run with:
    blender --background --factory-startup ford_v2.blend \\
        --python tools/add_ford_anchors.py
"""
import os
import sys

import bpy

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
ASSET_DIR = os.path.join(ROOT, "assets", "ships", "ford")
sys.path.insert(0, ASSET_DIR)

from ford_anchors import ensure_bow_anchors  # noqa: E402

BLEND_PATH = os.path.join(ROOT, "ford_v2.blend")


def main():
    ensure_bow_anchors()
    bpy.ops.wm.save_as_mainfile(filepath=BLEND_PATH)
    print(f"Saved {BLEND_PATH}")


if __name__ == "__main__":
    main()