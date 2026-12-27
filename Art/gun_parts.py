"""Shared by scar_l.py and glock.py: splits a gun into moving parts, animates them, joins them for export."""
import bpy
from mathutils import Vector

# Same timing as Motion.reload in Sources/Core.swift: (progress, amount)
DROP = ((.10, 0), (.36, 1), (.46, 1), (.68, 0))
SLIDE = ((.72, 0), (.80, 1), (.82, 1), (.86, 0))
RELOAD_FRAMES = 50


def split(col, root, magazine, slide, drop, travel):
    """`magazine` and `slide` are object-name prefixes; `drop` and `travel` are how far each part moves."""
    parts = {}
    for name in ("Part_Body", "Part_Magazine", "Part_Slide"):
        e = bpy.data.objects.new(name, None)
        e.empty_display_size = .02
        e.parent = root
        parts[name] = e
    for o in list(col.objects):
        if o is root:
            continue
        key = "Part_Magazine" if o.name.startswith(magazine) else "Part_Slide" if o.name.startswith(slide) else "Part_Body"
        o.parent = parts[key]
    for e in parts.values():
        col.objects.link(e)

    def key(part, frame, offset):
        part.location = offset
        part.keyframe_insert("location", frame=frame)

    zero, drop, back = Vector((0, 0, 0)), Vector(drop), Vector((0, -travel, 0))
    for start in (0, 120):                      # three shots, then a reload; played twice
        for shot in (10, 17, 24):
            for f, amount in ((0, 0), (1, 1), (4, 0)):
                key(parts["Part_Slide"], start + shot + f, back * amount)
        for p, amount in SLIDE:
            key(parts["Part_Slide"], start + 45 + p * RELOAD_FRAMES, back * amount)
        for p, amount in DROP:
            key(parts["Part_Magazine"], start + 45 + p * RELOAD_FRAMES, drop * amount)
    for e in parts.values():
        e.location = zero
    return parts


def join(parts):
    """One mesh per moving part keeps draw calls low on the phone."""
    bpy.context.scene.frame_set(1)
    for name, e in parts.items():
        meshes = [o for o in e.children if o.type == "MESH"]
        bpy.ops.object.select_all(action="DESELECT")
        for o in meshes:
            o.select_set(True)
        bpy.context.view_layer.objects.active = meshes[0]
        bpy.ops.object.convert(target="MESH")
        bpy.ops.object.join()
        joined = bpy.context.view_layer.objects.active
        joined.name = joined.data.name = name.replace("Part_", "Mesh_")
