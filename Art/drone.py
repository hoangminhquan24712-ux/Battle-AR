"""Builds the enemy quadcopter in Blender (metres). Its cameras face +Y, up is +Z.

Works in an open Blender (rebuilds only its own "DRONE" collection) or headless:
    blender -b --factory-startup -P Art/drone.py -- <output folder>
The four Rotor_* objects stay separate so the game can spin them.
"""
import math
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector

NAME = "DRONE"
ARM = .235        # body centre to motor
BLADE = .125
HUB_Z = .050

old = bpy.data.collections.get(NAME)
if old:
    for ob in list(old.objects):
        bpy.data.objects.remove(ob, do_unlink=True)
    bpy.data.collections.remove(old)
COL = bpy.data.collections.new(NAME)
bpy.context.scene.collection.children.link(COL)


def material(name, rgb, metallic, roughness, alpha=1.0):
    name = "DRONE_" + name
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    m.use_nodes = True
    m.diffuse_color = (*rgb, alpha)
    b = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    b.inputs["Base Color"].default_value = (*rgb, 1)
    b.inputs["Metallic"].default_value = metallic
    b.inputs["Roughness"].default_value = roughness
    b.inputs["Alpha"].default_value = alpha
    return m


WHITE = material("White", (.80, .81, .84), 0, .32)
GREY = material("Grey", (.30, .32, .36), 0, .45)
RED = material("Red", (.62, .012, .018), 0, .3)
BLACK = material("Black", (.012, .012, .016), .2, .3)
GLASS = material("Lens", (.02, .025, .07), .5, .06)
BLADE_RED = material("BladeRed", (.85, .16, .12), 0, .5, .55)
BLADE_BLUE = material("BladeBlue", (.55, .85, .95), 0, .5, .38)


def add(name, bm, mats, bevel=0.0, subdiv=0, smooth=40):
    me = bpy.data.meshes.new(name)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    for m in mats if isinstance(mats, (list, tuple)) else [mats]:
        me.materials.append(m)
    me.shade_smooth()
    if not subdiv:
        me.set_sharp_from_angle(angle=math.radians(smooth))
    o = bpy.data.objects.new(name, me)
    COL.objects.link(o)
    if bevel:
        b = o.modifiers.new("Bevel", "BEVEL")
        b.width, b.segments, b.limit_method = bevel, 2, "ANGLE"
    if subdiv:
        s = o.modifiers.new("Subdivision", "SUBSURF")
        s.levels = s.render_levels = subdiv
    return o


def rod(name, p, q, r, mat, r2=None, seg=12, bevel=0.0):
    p, q = Vector(p), Vector(q)
    bm = bmesh.new()
    m = Matrix.Translation((p + q) / 2) @ (q - p).to_track_quat("Z", "Y").to_matrix().to_4x4()
    bmesh.ops.create_cone(bm, cap_ends=True, segments=seg, radius1=r, radius2=r if r2 is None else r2,
                          depth=(q - p).length, matrix=m)
    return add(name, bm, mat, bevel)


def ball(name, at, r, mat, scale=(1, 1, 1), seg=24):
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=seg, v_segments=seg // 2, radius=r,
                              matrix=Matrix.Translation(at) @ Matrix.Diagonal((*scale, 1)))
    return add(name, bm, mat, smooth=180)


def loft(name, sections, mat, subdiv=2):
    """Smooth skin through rounded rectangles: (y, half width, bottom z, top z)."""
    bm = bmesh.new()
    rings = []
    for y, w, lo, hi in sections:
        k, h = .55, hi - lo
        pts = [(-w * k, lo), (w * k, lo), (w, lo + h * .28), (w, hi - h * .25),
               (w * .72, hi), (-w * .72, hi), (-w, hi - h * .25), (-w, lo + h * .28)]
        rings.append([bm.verts.new((x, y, z)) for x, z in pts])
    for a, b in zip(rings, rings[1:]):
        for i in range(8):
            bm.faces.new((a[i], a[(i + 1) % 8], b[(i + 1) % 8], b[i]))
    bm.faces.new(rings[0])
    bm.faces.new(rings[-1])
    return add(name, bm, mat, subdiv=subdiv)


# --- Body ----------------------------------------------------------------------------------------
loft("Body", [(-.098, .030, -.012, .024), (-.088, .056, -.034, .038), (-.040, .076, -.048, .048),
              (.030, .080, -.050, .052), (.066, .074, -.044, .051), (.080, .066, -.034, .046),
              (.084, .060, -.027, .041)], WHITE)
# Raised rim with a dark recessed face inside it
rim = loft("FaceRim", [(.080, .064, -.026, .048), (.098, .064, -.026, .048), (.101, .060, -.022, .045),
                       (.099, .054, -.017, .040), (.090, .053, -.016, .039)], WHITE)
loft("Face", [(.086, .054, -.017, .040), (.0925, .054, -.017, .040), (.0935, .050, -.014, .037)], GREY)


def lens(name, x, z, r):
    y = .093
    rod(name + "Barrel", (x, y - .008, z), (x, y + .013, z), r, BLACK, seg=32, bevel=.0015)
    rod(name + "Ring", (x, y + .012, z), (x, y + .0145, z), r * .84, GREY, seg=32, bevel=.0006)
    ball(name + "Glass", (x, y + .0125, z), r * .74, GLASS, (1, .42, 1))
    ball(name + "Glint", (x - r * .26, y + .0125 + r * .285, z + r * .26), r * .1, WHITE, (1, .35, 1), 12)


lens("LensMain", 0, .0215, .0205)
lens("LensL", -.0235, -.003, .0135)
lens("LensR", .0235, -.003, .0135)

# Gimbal dome under the nose
ball("Dome", (0, .040, -.050), .034, WHITE)
rod("DomeSeat", (0, .040, -.048), (0, .040, -.038), .038, WHITE, .044, seg=32, bevel=.002)


# --- Arms, motors, rotors ------------------------------------------------------------------------
def rotor(name, hub, phase):
    bm = bmesh.new()
    # Chord profile of a wide, softly rounded blade: radius -> (leading, trailing) half angle in metres
    stations = [(.012, .006), (.030, .013), (.055, .020), (.078, .026), (.100, .030), (.117, .027), (BLADE, .014)]
    for k in range(3):
        rot = Matrix.Rotation(phase + k * 2 * math.pi / 3, 4, "Z")
        rows = []
        for r, w in stations:
            twist = .32 * (1 - r / BLADE * .6)
            sweep = -.10 * r
            rows.append([bm.verts.new(rot @ Vector((r, sweep + s * w, .004 + s * w * twist))) for s in (-1, -.35, .35, 1)])
        for i, (a, b) in enumerate(zip(rows, rows[1:])):
            for j in range(3):
                f = bm.faces.new((a[j], b[j], b[j + 1], a[j + 1]))
                f.material_index = 0 if i < 4 and j == 1 else 1
    o = add(name, bm, [BLADE_RED, BLADE_BLUE], smooth=180)
    o.location = hub
    return o


for tag, deg, spin in (("FR", 40, .3), ("FL", 140, 1.0), ("BL", 220, .6), ("BR", 320, 1.4)):
    t = math.radians(deg)
    out = Vector((math.cos(t), math.sin(t), 0))
    across = Vector((-out.y, out.x, 0))
    a, b = out * .070 + Vector((0, 0, .026)), out * (ARM - .018) + Vector((0, 0, .030))

    # Shoulder where the arm meets the body
    ball("Shoulder" + tag, a - out * .004, .021, WHITE, (1, 1, .8))
    # Open truss: two rails and zigzag bracing
    for s in (-1, 1):
        rod("Rail" + tag, a + across * s * .0095, b + across * s * .0075, .0034, WHITE, seg=10)
    bays = 9
    for i in range(bays):
        s = 1 if i % 2 else -1
        p, q = a.lerp(b, i / bays), a.lerp(b, (i + 1) / bays)
        rod("Brace" + tag, p + across * s * .0088, q - across * s * .0088, .0021, WHITE, seg=6)

    m = out * ARM
    up = lambda z: m + Vector((0, 0, z))
    rod("MotorDisc" + tag, up(.026), up(.040), .0275, RED, seg=32, bevel=.004)
    rod("MotorTop" + tag, up(.039), up(HUB_Z), .017, RED, .010, seg=32, bevel=.002)
    rod("MotorCan" + tag, up(-.002), up(.028), .0125, RED, .0165, seg=24, bevel=.002)
    ball("MotorCap" + tag, up(-.003), .0125, RED, (1, 1, .9), 20)
    rotor("Rotor_" + tag, up(HUB_Z), spin)


# --- Landing legs: two struts per side joined by a bent foot ---------------------------------------
for sx in (-1, 1):
    top1, top2 = Vector((sx * .050, .046, -.036)), Vector((sx * .050, -.030, -.036))
    low1, low2 = Vector((sx * .092, .044, -.122)), Vector((sx * .092, -.020, -.122))
    toe = Vector((sx * .090, .066, -.112))
    for p, q in ((top1, low1), (top2, low2), (low1, low2), (low1, toe)):
        rod("Leg", p, q, .0036, WHITE, seg=10)
    for p in (low1, low2, toe):
        ball("LegJoint", p, .0042, WHITE, seg=12)
    for p in (top1, top2):
        ball("LegSocket", p, .0095, WHITE, seg=16)

root = bpy.data.objects.new("Drone", None)
root.empty_display_size = .05
COL.objects.link(root)
for o in COL.objects:
    if o is not root:
        o.parent = root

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
    bpy.ops.wm.save_as_mainfile(filepath=f"{folder}/drone.blend")
    bpy.ops.object.select_all(action="DESELECT")
    solid = [o for o in COL.objects if o.type == "MESH" and not o.name.startswith("Rotor_")]
    for o in solid:
        o.select_set(True)
    bpy.context.view_layer.objects.active = solid[0]
    bpy.ops.object.convert(target="MESH")
    bpy.ops.object.join()
    bpy.context.view_layer.objects.active.name = "Frame"
    bpy.ops.wm.usd_export(filepath=f"{folder}/drone.usdz", export_animation=False, export_materials=True,
                          generate_preview_surface=True, convert_orientation=True,
                          export_global_forward_selection="NEGATIVE_Z", export_global_up_selection="Y",
                          export_uvmaps=False, export_lights=False, export_cameras=False)


def previews(folder):
    sc = bpy.context.scene
    ids = [e.identifier for e in sc.render.bl_rna.properties["engine"].enum_items]
    sc.render.engine = next(e for e in ids if "EEVEE" in e)
    sc.render.resolution_x, sc.render.resolution_y = 800, 700
    sc.view_settings.view_transform = "Standard"
    world = bpy.data.worlds.new("Preview")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs[0].default_value = (.38, .46, .60, 1)
    sc.world = world
    for loc, energy in (((.8, 1.2, 1.2), 16), ((-1.2, .9, -.5), 9)):
        lamp = bpy.data.lights.new("Key", "AREA")
        lamp.energy, lamp.size = energy, .9
        lo = bpy.data.objects.new("Key", lamp)
        lo.location = loc
        lo.rotation_euler = (-Vector(loc)).to_track_quat("-Z", "Y").to_euler()
        sc.collection.objects.link(lo)
    cam = bpy.data.cameras.new("Preview")
    co = bpy.data.objects.new("Preview", cam)
    sc.collection.objects.link(co)
    sc.camera = co
    for nm, at in {"drone_ref": (.22, 1.0, -.42), "drone_top": (-.55, .8, .55)}.items():
        cam.lens = 50
        co.location = at
        co.rotation_euler = (-Vector(at)).to_track_quat("-Z", "Y").to_euler()
        sc.render.filepath = f"{folder}/{nm}.png"
        bpy.ops.render.render(write_still=True)


if bpy.app.background and "--" in sys.argv:
    folder = sys.argv[sys.argv.index("--") + 1]
    export(folder)
    previews(folder)
    print("RESULT", result)
