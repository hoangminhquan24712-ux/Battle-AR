"""Builds the Glock game prop in Blender (visual shell only, real-world scale, metres).

Barrel points along +Y, up is +Z, bore axis is x=0 z=0.
Works in an open Blender (rebuilds only its own "GLOCK" collection) or headless:
    blender -b --factory-startup -P Art/glock.py -- <output folder>
Side outlines are given in pixels of the reference photo and converted by P().
"""
import math
import os
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gun_parts

NAME = "GLOCK"
PX = .000283
SIGHT_Z = .0132   # top of the sights

old = bpy.data.collections.get(NAME)
if old:
    for ob in list(old.objects):
        bpy.data.objects.remove(ob, do_unlink=True)
    bpy.data.collections.remove(old)
COL = bpy.data.collections.new(NAME)
bpy.context.scene.collection.children.link(COL)


def P(px, py):
    return (px - 450) * PX, (115 - py) * PX


def material(name, rgb, metallic, roughness):
    name = "GLOCK_" + name
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    m.use_nodes = True
    m.diffuse_color = (*rgb, 1)
    b = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    b.inputs["Base Color"].default_value = (*rgb, 1)
    b.inputs["Metallic"].default_value = metallic
    b.inputs["Roughness"].default_value = roughness
    return m


SLIDE = material("Slide", (.022, .022, .024), .55, .38)
FRAME = material("Polymer", (.030, .030, .031), 0, .72)
BARREL = material("Barrel", (.050, .050, .054), .8, .3)
HOLE = material("Hole", (.003, .003, .003), 0, .9)
WHITE = material("SightWhite", (.85, .85, .85), 0, .5)


def add(name, bm, mat, bevel=0.0, segments=2):
    me = bpy.data.meshes.new(name)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    me.materials.append(mat)
    o = bpy.data.objects.new(name, me)
    COL.objects.link(o)
    return soften(o, bevel, segments)


def soften(o, bevel, segments=2):
    o.data.shade_smooth()
    o.data.set_sharp_from_angle(angle=math.radians(35))
    if bevel:
        b = o.modifiers.new("Bevel", "BEVEL")
        b.width, b.segments, b.limit_method, b.angle_limit = bevel, segments, "ANGLE", math.radians(30)
        b.harden_normals = True
    return o


def solid(bm, a, b):
    """Adds the solid between two matching outlines."""
    va, vb = [bm.verts.new(v) for v in a], [bm.verts.new(v) for v in b]
    n = len(va)
    bm.faces.new(va[::-1])
    bm.faces.new(vb)
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((va[i], va[j], vb[j], vb[i]))


def side(name, pixels, width, mat, bevel=.0006, x=0.0, segments=2):
    pts = [P(*p) for p in pixels]
    bm = bmesh.new()
    solid(bm, [(x - width / 2, y, z) for y, z in pts], [(x + width / 2, y, z) for y, z in pts])
    return add(name, bm, mat, bevel, segments)


def boxes(name, ranges, mat, bevel=0.0):
    """Many boxes in one mesh, each ((x0, x1), (y0, y1), (z0, z1))."""
    bm = bmesh.new()
    for (x0, x1), (y0, y1), (z0, z1) in ranges:
        ring = ((x0, z0), (x1, z0), (x1, z1), (x0, z1))
        solid(bm, [(x, y0, z) for x, z in ring], [(x, y1, z) for x, z in ring])
    return add(name, bm, mat, bevel)


def rod(name, p, q, r, mat, seg=32, bevel=0.0):
    p, q = Vector(p), Vector(q)
    bm = bmesh.new()
    m = Matrix.Translation((p + q) / 2) @ (q - p).to_track_quat("Z", "Y").to_matrix().to_4x4()
    bmesh.ops.create_cone(bm, cap_ends=True, segments=seg, radius1=r, radius2=r, depth=(q - p).length, matrix=m)
    return add(name, bm, mat, bevel)


def cut(o, cutter):
    mod = o.modifiers.new("Cut", "BOOLEAN")
    mod.operation, mod.object, mod.solver = "DIFFERENCE", cutter, "EXACT"
    deps = bpy.context.evaluated_depsgraph_get()
    deps.update()
    o_mesh = bpy.data.meshes.new_from_object(o.evaluated_get(deps))
    o.modifiers.clear()
    o.data = o_mesh
    bpy.data.objects.remove(cutter, do_unlink=True)


# --- Slide ---------------------------------------------------------------------------------------
HALF = .01275
y0, y1 = P(122, 0)[0], P(782, 0)[0]
lo, hi = P(0, 163)[1], P(0, 84)[1]
section = [(-HALF, lo), (HALF, lo), (HALF, hi - .0042), (HALF - .0034, hi), (-HALF + .0034, hi), (-HALF, hi - .0042)]
bm = bmesh.new()
nose = [(x * .90, z * (.90 if z > 0 else 1)) for x, z in section]   # tapered front edge
rings = [(y0, section), (y1 - .0065, section), (y1, nose)]
loops = [[bm.verts.new((x, y, z)) for x, z in pts] for y, pts in rings]
for a, b in zip(loops, loops[1:]):
    for i in range(6):
        bm.faces.new((a[i], a[(i + 1) % 6], b[(i + 1) % 6], b[i]))
bm.faces.new(loops[0][::-1])
bm.faces.new(loops[-1])
slide = add("Slide", bm, SLIDE)

grooves = []
for start, count in ((163, 8), (623, 8)):
    for i in range(count):
        a, b = P(start + i * 15.5, 0)[0], P(start + i * 15.5 + 6, 0)[0]
        for s in (-1, 1):
            grooves.append((sorted((s * (HALF - .0007), s * (HALF + .002))), (a, b), (P(0, 153)[1], hi + .001)))
cut(slide, boxes("Grooves", grooves, SLIDE))
port_y = (P(390, 0)[0], P(494, 0)[0])
cut(slide, boxes("PortCut", [((-.0065, .02), port_y, (P(0, 126)[1], .02))], SLIDE))
soften(slide, .00045)

# What shows through the ejection port
boxes("BarrelHood", [((-.0060, HALF - .0007), (port_y[0] + .0012, port_y[1] - .0004), (-.0034, hi - .0005))], BARREL, .0006)
boxes("Extractor", [((HALF - .0010, HALF + .0002), (P(334, 0)[0], P(388, 0)[0]), (P(0, 118)[1], P(0, 103)[1]))], BARREL, .0003)

# Muzzle and guide rod
rod("Muzzle", (0, y1 - .050, 0), (0, y1 + .0012, 0), .0068, BARREL, bevel=.0005)
rod("Bore", (0, y1, 0), (0, y1 + .0014, 0), .0046, HOLE)
rod("GuideRod", (0, y1 - .050, -.0102), (0, y1 + .0003, -.0102), .0026, BARREL, seg=20, bevel=.0003)

# --- Sights --------------------------------------------------------------------------------------
side("RearSightBase", [(150, 86), (150, 78), (178, 78), (184, 86)], .0170, SLIDE, .0003)
for s in (-1, 1):
    side("RearSightPost", [(151, 80), (151, 69), (164, 69), (176, 80)], .0063, SLIDE, .0003, s * .0053)
    rod("RearSightDot", (s * .0048, P(151, 0)[0] - .0002, .0110), (s * .0048, P(151, 0)[0] + .0004, .0110), .0009, WHITE, 16)
side("FrontSight", [(731, 86), (739, 69), (751, 69), (760, 86)], .0036, SLIDE, .0002)
bm = bmesh.new()   # dot lying on the sloped rear face of the front sight
a, b = Vector((0, *P(731, 86))), Vector((0, *P(739, 69)))
normal = Vector((0, -(b - a).z, (b - a).y)).normalized()
bmesh.ops.create_cone(bm, cap_ends=True, segments=16, radius1=.0011, radius2=.0011, depth=.0005,
                      matrix=Matrix.Translation(a.lerp(b, .62)) @ normal.to_track_quat("Z", "Y").to_matrix().to_4x4())
add("FrontSightDot", bm, WHITE)

# --- Frame ---------------------------------------------------------------------------------------
side("FrameTop", [(118, 163.5), (775, 163.5), (775, 193), (766, 206), (706, 211), (699, 205), (694, 196), (690, 205),
                  (600, 207), (582, 214), (420, 222), (300, 262), (165, 262), (150, 215), (138, 192), (112, 178),
                  (112, 168)], .0252, FRAME, .0012)
boxes("DustGroove", [(sorted((s * .0120, s * .0128)), (P(598, 0)[0], P(772, 0)[0]), (P(0, 190)[1], P(0, 180)[1]))
                     for s in (-1, 1)], HOLE)
grip = [P(*p) for p in ((150, 200), (384, 200), (374, 245), (364, 290), (322, 335), (298, 425), (268, 540), (104, 540),
                        (70, 510), (84, 432), (142, 318), (156, 262))]
bm = bmesh.new()
solid(bm, [(-.015, y, z) for y, z in grip], [(.015, y, z) for y, z in grip])
# Narrow the top so the grip flows out of the frame instead of ending in a step
bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], dist=1e-5, plane_co=(0, 0, P(0, 290)[1]), plane_no=(0, 0, 1))
for v in bm.verts:
    if v.co.z > P(0, 289)[1]:
        t = min(1, (v.co.z - P(0, 290)[1]) / (P(0, 225)[1] - P(0, 290)[1]))
        v.co.x *= 1 - .175 * t
add("Grip", bm, FRAME, .0056, 4)
side("TriggerGuard", [(350, 285), (372, 308), (392, 321), (533, 321), (540, 314), (531, 275), (533, 240), (555, 210),
                      (517, 210), (517, 250), (507, 287), (490, 303), (400, 303), (384, 289), (371, 262), (352, 262)],
     .0150, FRAME, .0012)
side("Trigger", [(394, 216), (425, 216), (428, 254), (446, 284), (448, 292), (438, 299), (416, 290), (402, 268)],
     .0080, FRAME, .0010)
side("TriggerSafety", [(418, 226), (428, 226), (433, 254), (450, 282), (446, 290), (430, 272)], .0028, SLIDE, .0003)
side("Magazine", [(118, 538), (266, 536), (268, 548), (258, 556), (131, 569), (117, 566)], .0285, SLIDE, .0016)
side("MagazineBody", [(212, 235), (298, 235), (262, 545), (134, 545)], .0205, SLIDE, .0015)   # hidden inside the grip

# --- Controls ------------------------------------------------------------------------------------
for s in (-1, 1):
    x = s * .0126
    side("SlideStop", [(290, 187), (303, 172), (338, 171), (338, 187), (345, 191), (345, 199), (292, 199)],
         .0024, SLIDE, .0004, s * .0132)
    side("Takedown", [(456, 178), (467, 178), (463, 207), (452, 207)], .0018, SLIDE, .0004, x)
    for (px, py), r in (((420, 201), .0022), ((192, 252), .0021)):
        y, z = P(px, py)
        rod("Pin", (x - s * .001, y, z), (x + s * .0005, y, z), r, SLIDE, 20, .0003)
side("MagRelease", [(309, 266), (344, 271), (337, 304), (306, 297)], .0030, FRAME, .0006, -.0147)
side("MagReleaseEnd", [(309, 266), (344, 271), (337, 304), (306, 297)], .0012, FRAME, .0004, .0150)


# --- Grip texture --------------------------------------------------------------------------------
def stipple():
    bm = bmesh.new()
    tl, tr, bl, br = (Vector(p) for p in ((203, 300), (318, 312), (128, 505), (258, 505)))
    rows, cols = 17, 10
    for r in range(rows):
        a, b = tl.lerp(bl, r / (rows - 1)), tr.lerp(br, r / (rows - 1))
        for c in range(cols):
            y, z = P(*a.lerp(b, c / (cols - 1)))
            for s in (-1, 1):
                big, small = .00095, .00055
                ring = lambda h, x: [(s * x, y - h, z - h), (s * x, y + h, z - h), (s * x, y + h, z + h), (s * x, y - h, z + h)]
                solid(bm, ring(big, .0148), ring(small, .01545))
    add("GripTexture", bm, FRAME)


stipple()
for name, a, b, count in (("BackRibs", (137, 332), (76, 492), 16), ("FrontRibs", (318, 348), (277, 505), 16)):
    a, b = Vector((0, *P(*a))), Vector((0, *P(*b)))
    bm = bmesh.new()
    along = (b - a).normalized()
    nrm = Vector((0, along.z, -along.y)) * (1 if name == "BackRibs" else -1)
    for i in range(count):
        c = a.lerp(b, i / (count - 1))
        for k in range(-2, 3):   # five short studs per row
            quad = lambda h, d: [c + nrm * d + along * u * h + Vector((k * .0030 + v * h, 0, 0))
                                 for u, v in ((-1, -1), (-1, 1), (1, 1), (1, -1))]
            solid(bm, quad(.0011, -.0012), quad(.0007, .0005))
    add(name, bm, FRAME)

root = bpy.data.objects.new("Glock", None)
root.empty_display_size = .03
COL.objects.link(root)
parts = gun_parts.split(COL, root, magazine=("Magazine",),
                        slide=("Slide", "RearSight", "FrontSight", "Extractor"), drop=(0, -.052, -.224), travel=.032)
# The slide-stop lever belongs to the frame even though its name starts with "Slide"
for o in COL.objects:
    if o.name.startswith("SlideStop"):
        o.parent = parts["Part_Body"]

deps = bpy.context.evaluated_depsgraph_get()
tris = 0
for o in COL.objects:
    if o.type == "MESH":
        tris += sum(len(p.vertices) - 2 for p in o.evaluated_get(deps).to_mesh().polygons)
result = {"objects": len(COL.objects), "triangles": tris}


# --- Headless only -------------------------------------------------------------------------------
def export(folder):
    for o in list(bpy.context.scene.objects):
        if o.name not in COL.objects:
            bpy.data.objects.remove(o, do_unlink=True)
    bpy.ops.wm.save_as_mainfile(filepath=f"{folder}/glock.blend")
    gun_parts.join(parts)
    bpy.ops.wm.usd_export(filepath=f"{folder}/glock.usdz", export_animation=False, export_materials=True,
                          generate_preview_surface=True, convert_orientation=True,
                          export_global_forward_selection="NEGATIVE_Z", export_global_up_selection="Y",
                          export_uvmaps=False, export_lights=False, export_cameras=False)


def previews(folder):
    sc = bpy.context.scene
    ids = [e.identifier for e in sc.render.bl_rna.properties["engine"].enum_items]
    sc.render.engine = next(e for e in ids if "EEVEE" in e)
    sc.render.resolution_x, sc.render.resolution_y = 850, 640
    sc.view_settings.view_transform = "Standard"
    world = bpy.data.worlds.new("Preview")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs[0].default_value = (.8, .8, .8, 1)
    sc.world = world
    for loc, energy in (((.4, .2, .5), 9), ((-.4, -.3, .3), 5)):
        lamp = bpy.data.lights.new("Key", "AREA")
        lamp.energy, lamp.size = energy, .3
        lo_ = bpy.data.objects.new("Key", lamp)
        lo_.location = loc
        lo_.rotation_euler = (-Vector(loc)).to_track_quat("-Z", "Y").to_euler()
        sc.collection.objects.link(lo_)
    cam = bpy.data.cameras.new("Preview")
    cam.clip_start = .005
    co = bpy.data.objects.new("Preview", cam)
    sc.collection.objects.link(co)
    sc.camera = co
    shots = {"glock_right": ((.75, -.007, -.055), (0, -.007, -.055), 110),
             "glock_left": ((-.36, .34, .16), (0, -.005, -.045), 70),
             "glock_aim": ((0, -.42, SIGHT_Z), (0, 1, SIGHT_Z), 60)}
    shots["glock_reload"] = ((-.5, .42, .12), (0, -.02, -.10), 62)
    shots["glock_fire"] = ((.45, .3, .16), (0, 0, -.03), 70)
    for nm, (at, to, mm) in shots.items():
        sc.frame_set({"glock_reload": 65, "glock_fire": 11}.get(nm, 1))
        cam.lens = mm
        co.location = at
        co.rotation_euler = (Vector(to) - Vector(at)).to_track_quat("-Z", "Y").to_euler()
        sc.render.filepath = f"{folder}/{nm}.png"
        bpy.ops.render.render(write_still=True)


if bpy.app.background and "--" in sys.argv:
    out = sys.argv[sys.argv.index("--") + 1]
    export(out)
    previews(out)
    print("RESULT", result)
