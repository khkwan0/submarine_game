"""Build a low-poly, rigged, animated US Navy flight deck crewman in Blender.

Run headless:
    blender --background --python assets/crew/deck_crew/build_deck_crew.py

Outputs in assets/crew/deck_crew/:
    - deck_crew.blend          (rigged source with all NLA animation clips)
    - deck_crew.glb            (yellow director, default canonical export)
    - deck_crew_<color>.glb    (purple, green, red, blue, brown, white variants)
    - preview.png              (rendered preview showing the model & poses)

Coordinate convention:
    - 1 Blender unit = 1 foot (matches Defold subgame scale; sea level = 0)
    - Crewman height: ~5.9 ft (boots on Z = 0, top of cranial helmet ~5.9 ft)
    - Forward = -Y in Blender (glTF exporter converts to +Z forward, Y-up)
"""

import math
import os
import bpy
from mathutils import Euler, Vector

OUT_DIR = os.path.dirname(os.path.abspath(__file__))

# US Navy flight deck jersey/float-coat colors (sRGB-like linear-friendly values)
JERSEY_COLORS = {
    "yellow": (0.95, 0.78, 0.08, 1.0),  # Aircraft directors, shooters, catapult officers
    "purple": (0.48, 0.14, 0.65, 1.0),  # Aviation fuels ("grapes")
    "green":  (0.10, 0.58, 0.22, 1.0),  # Catapult/arresting gear, maintenance
    "red":    (0.82, 0.12, 0.12, 1.0),  # Ordnance, crash & salvage
    "blue":   (0.10, 0.34, 0.78, 1.0),  # Plane handlers, chocks & chains, tractor drivers
    "brown":  (0.45, 0.26, 0.12, 1.0),  # Plane captains
    "white":  (0.90, 0.90, 0.88, 1.0),  # Safety, LSO, medics, air transfer
}

FIXED_COLORS = {
    "pants":    (0.08, 0.11, 0.19, 1.0),  # Dark navy utility trousers
    "boots":    (0.06, 0.06, 0.06, 1.0),  # Black steel-toe boots
    "skin":     (0.72, 0.54, 0.42, 1.0),  # Face / lower neck
    "gloves":   (0.12, 0.12, 0.13, 1.0),  # Dark work gloves
    "helmet":   (0.88, 0.88, 0.86, 1.0),  # Cranial base (tinted slightly per role)
    "earcup":   (0.10, 0.10, 0.11, 1.0),  # Hearing protection cups
    "visor":    (0.05, 0.07, 0.09, 1.0),  # Dark goggles/visor
    "stripe":   (0.95, 0.95, 0.95, 1.0),  # Reflective float-coat tape
    "wand":     (1.00, 0.42, 0.04, 1.0),  # Illuminated orange marshalling wand
    "wand_grip":(0.12, 0.12, 0.12, 1.0),  # Wand handle
}

PALETTE_SLOTS = [
    "jersey", "pants", "boots", "skin", "gloves",
    "earcup", "visor", "stripe", "wand", "wand_grip",
]
PALETTE_SIZE = 16


def save_palette_png(path, jersey_rgba):
    """Write a 16x4 RGBA palette PNG with each slot color in its own column."""
    w, h = PALETTE_SIZE, 4
    img = bpy.data.images.new(os.path.basename(path), width=w, height=h, alpha=True)
    pixels = [0.0] * (w * h * 4)
    for col in range(w):
        if col < len(PALETTE_SLOTS):
            key = PALETTE_SLOTS[col]
            rgba = jersey_rgba if key == "jersey" else FIXED_COLORS[key]
        else:
            rgba = jersey_rgba
        for row in range(h):
            i = (row * w + col) * 4
            pixels[i] = rgba[0]
            pixels[i + 1] = rgba[1]
            pixels[i + 2] = rgba[2]
            pixels[i + 3] = 1.0
    img.pixels.foreach_set(pixels)
    img.filepath_raw = path
    img.file_format = "PNG"
    img.save()
    return img


def assign_palette_uv(obj, slot_name):
    """Set all face-corner UVs on obj to the center of slot_name in the palette."""
    slot_idx = PALETTE_SLOTS.index(slot_name)
    u = (slot_idx + 0.5) / float(PALETTE_SIZE)
    v = 0.5
    mesh = obj.data
    uv_layer = mesh.uv_layers.active or mesh.uv_layers.new(name="UVMap")
    for loop in uv_layer.data:
        loop.uv = (u, v)


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def make_material(name, rgba, roughness=0.65, metallic=0.0, emission_strength=0.0):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf:
        bsdf.inputs["Base Color"].default_value = rgba
        bsdf.inputs["Roughness"].default_value = roughness
        bsdf.inputs["Metallic"].default_value = metallic
        if emission_strength > 0.0 and "Emission Color" in bsdf.inputs:
            bsdf.inputs["Emission Color"].default_value = rgba
            bsdf.inputs["Emission Strength"].default_value = emission_strength
    return mat


def create_box(name, size, location, mat, bone_name, rig_obj, bevel=0.0):
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=location)
    obj = bpy.context.active_object
    obj.name = name
    obj.scale = (size[0], size[1], size[2])
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    if bevel > 0.0:
        mod = obj.modifiers.new("Bevel", "BEVEL")
        mod.width = bevel
        mod.segments = 1
        bpy.ops.object.modifier_apply(modifier="Bevel")
    obj.data.materials.append(mat)
    # Assign 100% weight to single bone for crisp low-poly articulation
    slot = mat.name.replace("mat_", "")
    if slot in PALETTE_SLOTS:
        assign_palette_uv(obj, slot)
    vg = obj.vertex_groups.new(name=bone_name)
    vg.add([v.index for v in obj.data.vertices], 1.0, "REPLACE")
    arm_mod = obj.modifiers.new("Armature", "ARMATURE")
    arm_mod.object = rig_obj
    obj.parent = rig_obj
    return obj


def create_cylinder(name, radius, depth, vertices, location, rotation, mat, bone_name, rig_obj):
    bpy.ops.mesh.primitive_cylinder_add(
        vertices=vertices, radius=radius, depth=depth, location=location, rotation=rotation
    )
    obj = bpy.context.active_object
    obj.name = name
    obj.data.materials.append(mat)
    slot = mat.name.replace("mat_", "")
    if slot in PALETTE_SLOTS:
        assign_palette_uv(obj, slot)
    vg = obj.vertex_groups.new(name=bone_name)
    vg.add([v.index for v in obj.data.vertices], 1.0, "REPLACE")
    arm_mod = obj.modifiers.new("Armature", "ARMATURE")
    arm_mod.object = rig_obj
    obj.parent = rig_obj
    return obj


def build_armature():
    arm_data = bpy.data.armatures.new("DeckCrewRigData")
    rig_obj = bpy.data.objects.new("DeckCrewRig", arm_data)
    bpy.context.collection.objects.link(rig_obj)
    bpy.context.view_layer.objects.active = rig_obj
    bpy.ops.object.mode_set(mode="EDIT")

    eb = arm_data.edit_bones

    def add_bone(name, head, tail, parent=None, connected=False):
        b = eb.new(name)
        b.head = Vector(head)
        b.tail = Vector(tail)
        if parent is not None:
            b.parent = eb[parent]
            b.use_connect = connected
        return b

    # Ground root & torso chain
    add_bone("root",  (0.0, 0.0, 0.00), (0.0, 0.0, 0.40))
    add_bone("hips",  (0.0, 0.0, 2.95), (0.0, 0.0, 3.30), "root")
    add_bone("spine", (0.0, 0.0, 3.30), (0.0, 0.0, 3.95), "hips", True)
    add_bone("chest", (0.0, 0.0, 3.95), (0.0, 0.0, 4.75), "spine", True)
    add_bone("neck",  (0.0, 0.0, 4.75), (0.0, 0.0, 5.05), "chest", True)
    add_bone("head",  (0.0, 0.0, 5.05), (0.0, 0.0, 5.85), "neck", True)

    # Arms (T-pose slightly relaxed downward in rest pose makes rotations intuitive)
    # Left = +X in Blender (when facing -Y)
    for side, sx in (("l", 1.0), ("r", -1.0)):
        add_bone(f"upper_arm_{side}", (sx * 0.72, 0.0, 4.62), (sx * 0.80, 0.0, 3.68), "chest")
        add_bone(f"forearm_{side}",   (sx * 0.80, 0.0, 3.68), (sx * 0.84, 0.0, 2.86), f"upper_arm_{side}", True)
        add_bone(f"hand_{side}",      (sx * 0.84, 0.0, 2.86), (sx * 0.86, 0.0, 2.52), f"forearm_{side}", True)

    # Legs
    for side, sx in (("l", 1.0), ("r", -1.0)):
        add_bone(f"thigh_{side}", (sx * 0.34, 0.0, 2.95), (sx * 0.36, 0.0, 1.58), "hips")
        add_bone(f"shin_{side}",  (sx * 0.36, 0.0, 1.58), (sx * 0.36, 0.0, 0.32), f"thigh_{side}", True)
        add_bone(f"foot_{side}",  (sx * 0.36, 0.0, 0.32), (sx * 0.36, -0.58, 0.14), f"shin_{side}", True)

    bpy.ops.object.mode_set(mode="OBJECT")
    return rig_obj


def _finalize_part(obj, mat, bone_name, rig_obj, smooth=True):
    if smooth:
        for p in obj.data.polygons:
            p.use_smooth = True
    obj.data.materials.append(mat)
    slot = mat.name.replace("mat_", "")
    if slot in PALETTE_SLOTS:
        assign_palette_uv(obj, slot)
    vg = obj.vertex_groups.new(name=bone_name)
    vg.add([v.index for v in obj.data.vertices], 1.0, "REPLACE")
    arm_mod = obj.modifiers.new("Armature", "ARMATURE")
    arm_mod.object = rig_obj
    obj.parent = rig_obj
    return obj


def create_tapered_limb(name, radius1, radius2, depth, vertices, location, mat, bone_name, rig_obj, scale_xy=(1.0, 1.0)):
    """Create a smooth tapered cylinder (cone frustum) for realistic low-poly limbs."""
    bpy.ops.mesh.primitive_cone_add(
        vertices=vertices, radius1=radius1, radius2=radius2, depth=depth, location=location
    )
    obj = bpy.context.active_object
    obj.name = name
    obj.scale = (scale_xy[0], scale_xy[1], 1.0)
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    return _finalize_part(obj, mat, bone_name, rig_obj, smooth=True)


def create_sphere(name, radius, segments, rings, location, scale, mat, bone_name, rig_obj):
    bpy.ops.mesh.primitive_uv_sphere_add(
        segments=segments, ring_count=rings, radius=radius, location=location
    )
    obj = bpy.context.active_object
    obj.name = name
    obj.scale = scale
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    return _finalize_part(obj, mat, bone_name, rig_obj, smooth=True)


def build_meshes(rig_obj, mats):
    """Build smooth, proportioned low-poly flight deck crewman bound to DeckCrewRig."""
    parts = []
    jersey_parts = []
    helmet_parts = []

    # Pelvis / waist (rounded tapered hip block)
    parts.append(create_tapered_limb(
        "pelvis", 0.56, 0.52, 0.58, 10, (0.0, 0.0, 3.06), mats["pants"], "hips", rig_obj, (1.06, 0.68)
    ))

    # Lower torso / abdomen (tapers up from waist to ribcage)
    p = create_tapered_limb(
        "torso_lower", 0.52, 0.62, 0.72, 10, (0.0, 0.0, 3.64), mats["jersey"], "spine", rig_obj, (1.05, 0.70)
    )
    parts.append(p); jersey_parts.append(p)

    # Upper torso / chest + float coat vest
    p = create_tapered_limb(
        "torso_chest", 0.62, 0.72, 0.88, 10, (0.0, 0.0, 4.35), mats["jersey"], "chest", rig_obj, (1.08, 0.66)
    )
    parts.append(p); jersey_parts.append(p)

    # Rounded shoulders (smooth transition into upper arms)
    for side, sx in (("l", 1.0), ("r", -1.0)):
        parts.append(create_sphere(
            f"shoulder_{side}", 0.24, 8, 6, (sx * 0.74, 0.0, 4.58), (0.95, 0.90, 0.88),
            mats["jersey"], f"upper_arm_{side}", rig_obj
        ))

    # Reflective chest/back tape strips
    parts.append(create_box("stripe_front", (1.02, 0.05, 0.10), (0.0, -0.45, 4.44), mats["stripe"], "chest", rig_obj))
    parts.append(create_box("stripe_back",  (1.02, 0.05, 0.10), (0.0,  0.45, 4.44), mats["stripe"], "chest", rig_obj))

    # Neck
    parts.append(create_tapered_limb(
        "neck_mesh", 0.20, 0.18, 0.38, 8, (0.0, 0.0, 4.92), mats["skin"], "neck", rig_obj
    ))

    # Head (slightly elongated low-poly oval)
    parts.append(create_sphere(
        "head_mesh", 0.34, 10, 8, (0.0, -0.02, 5.36), (0.86, 0.92, 1.02),
        mats["skin"], "head", rig_obj
    ))

    # Domed cranial helmet shell
    h = create_sphere(
        "cranial_shell", 0.41, 10, 8, (0.0, 0.02, 5.56), (0.92, 0.96, 0.68),
        mats["jersey"], "head", rig_obj
    )
    parts.append(h); helmet_parts.append(h)

    # Hearing-protection ear cups
    for side, sx in (("l", 1.0), ("r", -1.0)):
        parts.append(create_sphere(
            f"earcup_{side}", 0.18, 8, 6, (sx * 0.35, 0.02, 5.38), (0.55, 0.88, 1.0),
            mats["earcup"], "head", rig_obj
        ))

    # Curved goggles/visor on front (-Y)
    parts.append(create_sphere(
        "visor", 0.29, 10, 6, (0.0, -0.22, 5.42), (0.98, 0.56, 0.38),
        mats["visor"], "head", rig_obj
    ))

    # Arms (tapered sleeves + elbow joint sphere + rounded gloves)
    for side, sx in (("l", 1.0), ("r", -1.0)):
        ua = create_tapered_limb(
            f"upper_arm_{side}_mesh", 0.16, 0.21, 0.94, 8, (sx * 0.78, 0.0, 4.16),
            mats["jersey"], f"upper_arm_{side}", rig_obj
        )
        parts.append(ua); jersey_parts.append(ua)
        parts.append(create_sphere(
            f"elbow_{side}", 0.15, 8, 6, (sx * 0.80, 0.0, 3.68), (1.0, 1.0, 1.0),
            mats["jersey"], f"forearm_{side}", rig_obj
        ))
        fa = create_tapered_limb(
            f"forearm_{side}_mesh", 0.12, 0.16, 0.82, 8, (sx * 0.82, 0.0, 3.26),
            mats["jersey"], f"forearm_{side}", rig_obj
        )
        parts.append(fa); jersey_parts.append(fa)
        parts.append(create_sphere(
            f"hand_{side}_mesh", 0.14, 8, 6, (sx * 0.85, 0.0, 2.70), (0.85, 0.72, 1.25),
            mats["gloves"], f"hand_{side}", rig_obj
        ))

        # Marshalling wand (slimmer grip + glowing orange tip)
        parts.append(create_cylinder(
            f"wand_grip_{side}", 0.04, 0.28, 6,
            (sx * 0.85, -0.10, 2.66), (math.pi / 2.0, 0.0, 0.0),
            mats["wand_grip"], f"hand_{side}", rig_obj
        ))
        parts.append(create_cylinder(
            f"wand_{side}", 0.048, 0.82, 8,
            (sx * 0.85, -0.60, 2.66), (math.pi / 2.0, 0.0, 0.0),
            mats["wand"], f"hand_{side}", rig_obj
        ))

    # Legs (tapered thighs + knees + tapered shins + rounded boots)
    for side, sx in (("l", 1.0), ("r", -1.0)):
        parts.append(create_tapered_limb(
            f"thigh_{side}_mesh", 0.20, 0.27, 1.38, 10, (sx * 0.35, 0.0, 2.26),
            mats["pants"], f"thigh_{side}", rig_obj
        ))
        parts.append(create_sphere(
            f"knee_{side}", 0.19, 8, 6, (sx * 0.36, 0.0, 1.58), (0.98, 1.02, 1.0),
            mats["pants"], f"shin_{side}", rig_obj
        ))
        parts.append(create_tapered_limb(
            f"shin_{side}_mesh", 0.15, 0.21, 1.26, 10, (sx * 0.36, 0.0, 0.96),
            mats["pants"], f"shin_{side}", rig_obj
        ))
        parts.append(create_sphere(
            f"boot_{side}_mesh", 0.23, 10, 6, (sx * 0.36, -0.22, 0.18), (0.86, 1.85, 0.78),
            mats["boots"], f"foot_{side}", rig_obj
        ))

    return parts, jersey_parts, helmet_parts


def reset_pose(rig_obj):
    for pb in rig_obj.pose.bones:
        pb.rotation_mode = "XYZ"
        pb.rotation_euler = Euler((0.0, 0.0, 0.0), "XYZ")
        pb.location = Vector((0.0, 0.0, 0.0))


def key_pose(rig_obj, frame, rotations=None, locations=None):
    """Set keyframe for given bone euler rotations (degrees) and locations."""
    reset_pose(rig_obj)
    if rotations:
        for bname, deg in rotations.items():
            pb = rig_obj.pose.bones[bname]
            pb.rotation_euler = Euler(
                (math.radians(deg[0]), math.radians(deg[1]), math.radians(deg[2])),
                "XYZ",
            )
    if locations:
        for bname, loc in locations.items():
            pb = rig_obj.pose.bones[bname]
            pb.location = Vector(loc)

    for pb in rig_obj.pose.bones:
        pb.keyframe_insert(data_path="rotation_euler", frame=frame)
        if locations and pb.name in locations:
            pb.keyframe_insert(data_path="location", frame=frame)


def create_action(rig_obj, name, frame_end, keyframes):
    """Create an action, keyframe it, and push to an NLA track for glTF export."""
    act = bpy.data.actions.new(name=name)
    rig_obj.animation_data.action = act
    for frame, rots, locs in keyframes:
        key_pose(rig_obj, frame, rots, locs)
    # Set linear/smooth interpolation
    if act.fcurves if hasattr(act, "fcurves") else False:
        for fc in act.fcurves:
            for kp in fc.keyframe_points:
                kp.interpolation = "BEZIER"
    # Push onto NLA track so glTF exporter writes every clip individually
    track = rig_obj.animation_data.nla_tracks.new()
    track.name = name
    strip = track.strips.new(name, 1, act)
    strip.frame_end = frame_end
    rig_obj.animation_data.action = None
    return act


def build_animations(rig_obj):
    rig_obj.animation_data_create()

    # 1. Idle (48 frames = 2.0s @ 24fps) — subtle breathing & weight shift
    create_action(rig_obj, "idle", 48, [
        (1,  {"chest": (0, 0, 0),   "upper_arm_l": (4, 0, 5),  "upper_arm_r": (4, 0, -5),  "head": (0, 0, 0)},   {"hips": (0, 0, 0.0)}),
        (24, {"chest": (2.5, 0, 0), "upper_arm_l": (6, 0, 7),  "upper_arm_r": (6, 0, -7),  "head": (-2, 4, 0)},  {"hips": (0, 0, -0.05)}),
        (48, {"chest": (0, 0, 0),   "upper_arm_l": (4, 0, 5),  "upper_arm_r": (4, 0, -5),  "head": (0, 0, 0)},   {"hips": (0, 0, 0.0)}),
    ])

    # 2. Walk cycle (24 frames = 1.0s @ 24fps)
    create_action(rig_obj, "walk", 24, [
        (1,  {"thigh_l": (26, 0, 0),  "shin_l": (-8, 0, 0),  "thigh_r": (-24, 0, 0), "shin_r": (-24, 0, 0),
              "upper_arm_l": (-22, 0, 4), "forearm_l": (-18, 0, 0), "upper_arm_r": (20, 0, -4), "forearm_r": (-12, 0, 0),
              "chest": (3, 0, -5)}, {"hips": (0, 0, -0.10)}),
        (7,  {"thigh_l": (2, 0, 0),   "shin_l": (-4, 0, 0),  "thigh_r": (4, 0, 0),   "shin_r": (-32, 0, 0),
              "upper_arm_l": (0, 0, 4),   "forearm_l": (-14, 0, 0), "upper_arm_r": (0, 0, -4),  "forearm_r": (-14, 0, 0),
              "chest": (2, 0, 0)},  {"hips": (0, 0, 0.06)}),
        (13, {"thigh_l": (-24, 0, 0), "shin_l": (-24, 0, 0), "thigh_r": (26, 0, 0),  "shin_r": (-8, 0, 0),
              "upper_arm_l": (20, 0, 4),  "forearm_l": (-12, 0, 0), "upper_arm_r": (-22, 0, -4), "forearm_r": (-18, 0, 0),
              "chest": (3, 0, 5)},  {"hips": (0, 0, -0.10)}),
        (19, {"thigh_l": (4, 0, 0),   "shin_l": (-32, 0, 0), "thigh_r": (2, 0, 0),   "shin_r": (-4, 0, 0),
              "upper_arm_l": (0, 0, 4),   "forearm_l": (-14, 0, 0), "upper_arm_r": (0, 0, -4),  "forearm_r": (-14, 0, 0),
              "chest": (2, 0, 0)},  {"hips": (0, 0, 0.06)}),
        (24, {"thigh_l": (26, 0, 0),  "shin_l": (-8, 0, 0),  "thigh_r": (-24, 0, 0), "shin_r": (-24, 0, 0),
              "upper_arm_l": (-22, 0, 4), "forearm_l": (-18, 0, 0), "upper_arm_r": (20, 0, -4), "forearm_r": (-12, 0, 0),
              "chest": (3, 0, -5)}, {"hips": (0, 0, -0.10)}),
    ])

    # 3. Signal: Come Ahead (24 frames) — both arms raised forward, beckoning inward
    create_action(rig_obj, "signal_come_ahead", 24, [
        (1,  {"upper_arm_l": (-110, 0, 22), "forearm_l": (-28, 0, 0),
              "upper_arm_r": (-110, 0, -22), "forearm_r": (-28, 0, 0),
              "chest": (-4, 0, 0)}, {"hips": (0, 0, 0)}),
        (12, {"upper_arm_l": (-118, 0, 22), "forearm_l": (-92, 0, 0),
              "upper_arm_r": (-118, 0, -22), "forearm_r": (-92, 0, 0),
              "chest": (-6, 0, 0)}, {"hips": (0, 0, -0.05)}),
        (24, {"upper_arm_l": (-110, 0, 22), "forearm_l": (-28, 0, 0),
              "upper_arm_r": (-110, 0, -22), "forearm_r": (-28, 0, 0),
              "chest": (-4, 0, 0)}, {"hips": (0, 0, 0)}),
    ])

    # 4. Signal: Turn Left (24 frames) — left arm points left, right arm beckons
    create_action(rig_obj, "signal_turn_left", 24, [
        (1,  {"upper_arm_l": (-8, 0, 88),    "forearm_l": (-10, 0, 0),
              "upper_arm_r": (-108, 0, -20), "forearm_r": (-28, 0, 0),
              "head": (0, 0, 14)}, None),
        (12, {"upper_arm_l": (-8, 0, 88),    "forearm_l": (-10, 0, 0),
              "upper_arm_r": (-116, 0, -20), "forearm_r": (-95, 0, 0),
              "head": (0, 0, 14)}, None),
        (24, {"upper_arm_l": (-8, 0, 88),    "forearm_l": (-10, 0, 0),
              "upper_arm_r": (-108, 0, -20), "forearm_r": (-28, 0, 0),
              "head": (0, 0, 14)}, None),
    ])

    # 5. Signal: Turn Right (24 frames) — right arm points right, left arm beckons
    create_action(rig_obj, "signal_turn_right", 24, [
        (1,  {"upper_arm_r": (-8, 0, -88),   "forearm_r": (-10, 0, 0),
              "upper_arm_l": (-108, 0, 20),  "forearm_l": (-28, 0, 0),
              "head": (0, 0, -14)}, None),
        (12, {"upper_arm_r": (-8, 0, -88),   "forearm_r": (-10, 0, 0),
              "upper_arm_l": (-116, 0, 20),  "forearm_l": (-95, 0, 0),
              "head": (0, 0, -14)}, None),
        (24, {"upper_arm_r": (-8, 0, -88),   "forearm_r": (-10, 0, 0),
              "upper_arm_l": (-108, 0, 20),  "forearm_l": (-28, 0, 0),
              "head": (0, 0, -14)}, None),
    ])

    # 6. Signal: Stop / Hold Brakes (24 frames) — arms crossed high overhead
    create_action(rig_obj, "signal_stop", 24, [
        (1,  {"upper_arm_l": (-148, 0, -28), "forearm_l": (-18, 0, 0),
              "upper_arm_r": (-148, 0, 28),  "forearm_r": (-18, 0, 0),
              "chest": (4, 0, 0)}, None),
        (12, {"upper_arm_l": (-152, 0, -32), "forearm_l": (-24, 0, 0),
              "upper_arm_r": (-152, 0, 32),  "forearm_r": (-24, 0, 0),
              "chest": (6, 0, 0)}, None),
        (24, {"upper_arm_l": (-148, 0, -28), "forearm_l": (-18, 0, 0),
              "upper_arm_r": (-148, 0, 28),  "forearm_r": (-18, 0, 0),
              "chest": (4, 0, 0)}, None),
    ])

    # 7. Signal: Launch / Shooter (36 frames) — crouch & sweep right arm forward
    create_action(rig_obj, "signal_launch", 36, [
        (1,  {"thigh_l": (48, 0, 0), "shin_l": (-56, 0, 0), "thigh_r": (-12, 0, 0), "shin_r": (-48, 0, 0),
              "chest": (22, 0, 0), "upper_arm_r": (135, 0, -20), "forearm_r": (-20, 0, 0),
              "upper_arm_l": (-18, 0, 22)}, {"hips": (0, 0, -0.82)}),
        (14, {"thigh_l": (56, 0, 0), "shin_l": (-66, 0, 0), "thigh_r": (-16, 0, 0), "shin_r": (-56, 0, 0),
              "chest": (28, 0, 0), "upper_arm_r": (145, 0, -14), "forearm_r": (-10, 0, 0),
              "upper_arm_l": (-22, 0, 24)}, {"hips": (0, 0, -0.96)}),
        (24, {"thigh_l": (58, 0, 0), "shin_l": (-68, 0, 0), "thigh_r": (-18, 0, 0), "shin_r": (-58, 0, 0),
              "chest": (30, 0, 0), "upper_arm_r": (68, 0, -10),  "forearm_r": (-4, 0, 0),
              "upper_arm_l": (-24, 0, 26)}, {"hips": (0, 0, -1.00)}),
        (36, {"thigh_l": (48, 0, 0), "shin_l": (-56, 0, 0), "thigh_r": (-12, 0, 0), "shin_r": (-48, 0, 0),
              "chest": (22, 0, 0), "upper_arm_r": (135, 0, -20), "forearm_r": (-20, 0, 0),
              "upper_arm_l": (-18, 0, 22)}, {"hips": (0, 0, -0.82)}),
    ])

    # 8. Kneel / Chocks (24 frames) — crouched deck-hand working pose
    create_action(rig_obj, "kneel_chocks", 24, [
        (1,  {"thigh_l": (72, 0, 0), "shin_l": (-84, 0, 0), "thigh_r": (-4, 0, 0), "shin_r": (-88, 0, 0),
              "chest": (26, 0, 0), "upper_arm_l": (48, 0, 8), "forearm_l": (-42, 0, 0),
              "upper_arm_r": (48, 0, -8), "forearm_r": (-42, 0, 0), "head": (18, 0, 0)}, {"hips": (0, 0, -1.32)}),
        (12, {"thigh_l": (72, 0, 0), "shin_l": (-84, 0, 0), "thigh_r": (-4, 0, 0), "shin_r": (-88, 0, 0),
              "chest": (30, 0, 0), "upper_arm_l": (56, 0, 8), "forearm_l": (-54, 0, 0),
              "upper_arm_r": (56, 0, -8), "forearm_r": (-54, 0, 0), "head": (20, 0, 0)}, {"hips": (0, 0, -1.36)}),
        (24, {"thigh_l": (72, 0, 0), "shin_l": (-84, 0, 0), "thigh_r": (-4, 0, 0), "shin_r": (-88, 0, 0),
              "chest": (26, 0, 0), "upper_arm_l": (48, 0, 8), "forearm_l": (-42, 0, 0),
              "upper_arm_r": (48, 0, -8), "forearm_r": (-42, 0, 0), "head": (18, 0, 0)}, {"hips": (0, 0, -1.32)}),
    ])


def export_glb(filepath):
    bpy.ops.export_scene.gltf(
        filepath=filepath,
        export_format="GLB",
        export_apply=False,
        export_animations=True,
        export_animation_mode="NLA_TRACKS",
        export_nla_strips=True,
        export_yup=True,
        export_skins=True,
        export_all_influences=False,
        export_materials="EXPORT",
    )


def render_preview(rig_obj, out_path):
    """Render a quick front-3/4 preview image using Workbench or EEVEE."""
    scene = bpy.context.scene
    scene.render.engine = "BLENDER_EEVEE"
    scene.render.resolution_x = 800
    scene.render.resolution_y = 600
    scene.render.filepath = out_path
    scene.world = bpy.data.worlds.new("PreviewWorld")
    scene.world.use_nodes = True
    bg = scene.world.node_tree.nodes.get("Background")
    if bg:
        bg.inputs["Color"].default_value = (0.14, 0.17, 0.21, 1.0)

    # Simple grey deck plane
    bpy.ops.mesh.primitive_plane_add(size=16.0, location=(0.0, 0.0, 0.0))
    deck = bpy.context.active_object
    deck.name = "_preview_deck"
    deck_mat = make_material("_deck_mat", (0.20, 0.22, 0.24, 1.0), roughness=0.85)
    deck.data.materials.append(deck_mat)

    # Key light
    bpy.ops.object.light_add(type="SUN", location=(5.0, -6.0, 10.0), rotation=(0.65, 0.2, 0.5))
    sun = bpy.context.active_object
    sun.name = "_preview_sun"
    sun.data.energy = 3.0

    # Camera looking at crewman from front-3/4
    bpy.ops.object.camera_add(location=(5.6, -12.0, 4.3))
    cam = bpy.context.active_object
    cam.name = "_preview_cam"
    direction = Vector((0.0, 0.0, 3.0)) - cam.location
    cam.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam

    # Pose crewman in signal_come_ahead for preview
    act = bpy.data.actions.get("signal_come_ahead")
    if act:
        rig_obj.animation_data.action = act
        scene.frame_set(6)

    bpy.ops.render.render(write_still=True)

    # Clean up preview helpers before saving/exiting
    for obj_name in ("_preview_deck", "_preview_sun", "_preview_cam"):
        o = bpy.data.objects.get(obj_name)
        if o:
            bpy.data.objects.remove(o, do_unlink=True)
    if act:
        rig_obj.animation_data.action = None


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    clear_scene()

    mats = {k: make_material(f"mat_{k}", v, roughness=0.68) for k, v in FIXED_COLORS.items()}
    mats["wand"] = make_material("mat_wand", FIXED_COLORS["wand"], roughness=0.35, emission_strength=2.5)
    mats["jersey"] = make_material("mat_jersey", JERSEY_COLORS["yellow"], roughness=0.62)

    rig_obj = build_armature()
    build_meshes(rig_obj, mats)
    build_animations(rig_obj)

    # Save canonical .blend (yellow director)
    blend_path = os.path.join(OUT_DIR, "deck_crew.blend")
    bpy.ops.wm.save_as_mainfile(filepath=blend_path)
    print(f"Saved {blend_path}")

    # Export canonical yellow GLB
    default_glb = os.path.join(OUT_DIR, "deck_crew.glb")
    export_glb(default_glb)
    print(f"Exported {default_glb}")

    # Export all 7 jersey color variants + matching palette PNGs
    bsdf = mats["jersey"].node_tree.nodes.get("Principled BSDF")
    for color_name, rgba in JERSEY_COLORS.items():
        if bsdf:
            bsdf.inputs["Base Color"].default_value = rgba
        pal_path = os.path.join(OUT_DIR, f"deck_crew_palette_{color_name}.png")
        save_palette_png(pal_path, rgba)
        out_glb = os.path.join(OUT_DIR, f"deck_crew_{color_name}.glb")
        export_glb(out_glb)
        print(f"Exported {out_glb} + {pal_path}")

    # Restore yellow and render preview
    if bsdf:
        bsdf.inputs["Base Color"].default_value = JERSEY_COLORS["yellow"]
    preview_path = os.path.join(OUT_DIR, "preview.png")
    render_preview(rig_obj, preview_path)
    print(f"Rendered {preview_path}")


if __name__ == "__main__":
    main()
