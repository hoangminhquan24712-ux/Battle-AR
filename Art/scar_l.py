"""Builds the SCAR-L game prop in Blender (visual shell only, real-world scale, metres).

Barrel points along +Y, up is +Z, bore axis is x=0 z=0.
Works in an open Blender (rebuilds only its own "SCAR-L" collection) or headless:
    blender -b --factory-startup -P Art/scar_l.py -- <output folder>
"""
import math
import os
import sys

import bpy
from mathutils import Matrix, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gun_parts

NAME = "SCAR-L"
SIGHT_Z = 0.088   # centre of the optic window
MUZZLE_Y = 0.535


def fresh_collection():
    old = bpy.data.collections.get(NAME)
    if old:
        for o in list(old.objects):
            bpy.data.objects.remove(o, do_unlink=True)
        bpy.data.collections.remove(old)
    col = bpy.data.collections.new(NAME)
    bpy.context.scene.collection.children.link(col)
    return col


COL = fresh_collection()


def material(name, rgb, metallic, roughness):
    name = "SCAR_" + name
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    m.use_nodes = True
    m.diffuse_color = (*rgb, 1)
    b = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    b.inputs["Base Color"].default_value = (*rgb, 1)
    b.inputs["Metallic"].default_value = metallic
    b.inputs["Roughness"].default_value = roughness
    return m


TAN = material("TanMetal", (0.36, 0.25, 0.145), 0.25, 0.5)
POLY = material("TanPolymer", (0.30, 0.205, 0.115), 0.0, 0.68)
BLACK = material("BlackMetal", (0.018, 0.018, 0.02), 0.6, 0.42)
STEEL = material("Steel", (0.16, 0.16, 0.17), 0.9, 0.35)
RUBBER = material("Rubber", (0.012, 0.012, 0.012), 0.0, 0.9)


def finish(name, verts, faces, mat, bevel):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in verts], [], faces)
    me.materials.append(mat)
    o = bpy.data.objects.new(name, me)
    COL.objects.link(o)
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    me.shade_smooth()
    me.set_sharp_from_angle(angle=math.radians(35))
    if bevel:
        b = o.modifiers.new("Bevel", "BEVEL")
        b.width = bevel
        b.segments = 2
        b.limit_method = "ANGLE"
        b.angle_limit = math.radians(35)
        b.harden_normals = True
    return o


def prism(name, a, b, mat, bevel):
    """Solid between two matching outlines."""
    n = len(a)
    faces = [tuple(range(n))[::-1], tuple(range(n, 2 * n))]
    faces += [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)]
    return finish(name, a + b, faces, mat, bevel)


def side(name, yz, width, mat, bevel=0.0015, x=0.0):
    """Side silhouette (y, z) given thickness along x."""
    h = width / 2
    return prism(name, [(x - h, y, z) for y, z in yz], [(x + h, y, z) for y, z in yz], mat, bevel)


def front(name, xz, y0, y1, mat, bevel=0.0015):
    """Front silhouette (x, z) extruded along the barrel."""
    return prism(name, [(x, y0, z) for x, z in xz], [(x, y1, z) for x, z in xz], mat, bevel)


def box(name, x, y, z, mat, bevel=0.0008):
    return side(name, [(y[0], z[0]), (y[1], z[0]), (y[1], z[1]), (y[0], z[1])],
                x[1] - x[0], mat, bevel, (x[0] + x[1]) / 2)


def cyl(name, p, q, r, mat, r2=None, seg=24, bevel=0.0):
    p, q = Vector(p), Vector(q)
    rot = (q - p).to_track_quat("Z", "Y").to_matrix()
    ring = [Vector((math.cos(t), math.sin(t), 0)) for t in (2 * math.pi * i / seg for i in range(seg))]
    r2 = r if r2 is None else r2
    return prism(name, [p + rot @ (v * r) for v in ring], [q + rot @ (v * r2) for v in ring], mat, bevel)


def frame(name, outer, inner, y0, y1, mat, bevel=0.0012):
    """Hollow window: outer and inner (x, z) outlines need the same number of points."""
    n = len(outer)
    v = [(x, y, z) for y in (y0, y1) for ring in (outer, inner) for x, z in ring]
    f = []
    for i in range(n):
        j = (i + 1) % n
        f += [(i, j, n + j, n + i), (2 * n + i, 2 * n + j, 3 * n + j, 3 * n + i),
              (i, j, 2 * n + j, 2 * n + i), (n + i, n + j, 3 * n + j, 3 * n + i)]
    return finish(name, v, f, mat, bevel)


def rail(name, y0, y1, origin, up, mat, half=0.0106, pitch=0.010):
    """Accessory rail: continuous base with separate teeth. `up` is the outward direction."""
    up = Vector(up)
    across = up.cross(Vector((0, 1, 0)))
    o = Vector(origin)

    def bar(nm, a, b, pts, bv):
        ring = [o + across * s + up * h for s, h in pts]
        return prism(nm, [p + Vector((0, a, 0)) for p in ring], [p + Vector((0, b, 0)) for p in ring], mat, bv)

    bar(name, y0, y1, [(-half * .75, 0), (half * .75, 0), (half * .75, .004), (-half * .75, .004)], 0)
    count = int((y1 - y0) / pitch)
    tooth = [(-half * .75, .0035), (half * .75, .0035), (half, .0062), (half * .72, .009),
             (-half * .72, .009), (-half, .0062)]
    for i in range(count):
        a = y0 + i * pitch + (y1 - y0 - count * pitch) / 2
        bar(f"{name}_tooth{i}", a + .0022, a + pitch - .0022, tooth, .0004)


def screw(y, z, x, r=0.0032):
    s = 1 if x > 0 else -1
    cyl("Screw", (x - s * .001, y, z), (x + s * .0014, y, z), r, BLACK, seg=16, bevel=.0004)
    cyl("ScrewSocket", (x + s * .0013, y, z), (x + s * .0017, y, z), r * .5, RUBBER, seg=6)


# --- Upper receiver: one long extrusion running over the barrel ---------------------------------
upper = [(-.0215, -.024), (.0215, -.024), (.0225, -.006), (.0225, .012), (.0165, .032),
         (.0105, .038), (-.0105, .038), (-.0165, .032), (-.0225, .012), (-.0225, -.006)]
front("Upper", upper, -.108, .292, TAN, .0018)
rail("TopRail", -.106, .290, (0, 0, .037), (0, 0, 1), TAN)
for sx in (-1, 1):
    x = sx * .0225
    rail("SideRail" + ("L" if sx < 0 else "R"), .185, .288, (sx * .0215, 0, .002), (sx, 0, 0), TAN)
    box("ChargeSlot", sorted((sx * .0205, sx * .0231)), (.045, .172), (.0125, .0185), RUBBER, .0004)
    for y in (-.092, -.062, .118, .146, .174):
        screw(y, -.014, sx * .0222)
    # Raised rib along the lower edge
    box("Rib", sorted((sx * .0205, sx * .0238)), (-.104, .180), (-.0235, -.0205), TAN, .0006)
rail("BottomRail", .125, .288, (0, 0, -.023), (0, 0, -1), TAN)

# Ejection port, bolt and brass deflector (right side)
box("Port", (.0195, .0229), (-.008, .062), (-.009, .0095), RUBBER, .0006)
box("Bolt", (.0195, .0234), (-.004, .050), (-.006, .0065), STEEL, .001)
side("Deflector", [(-.024, -.011), (-.010, -.011), (-.010, .011), (-.018, .011)], .007, TAN, .001, .0245)

# Charging handle (left)
box("ChargeStem", (-.034, -.020), (.128, .139), (.0125, .0185), BLACK, .0008)
cyl("ChargeKnob", (-.033, .1335, .0155), (-.052, .1335, .0155), .0062, BLACK, .0074, bevel=.001)

# --- Barrel, gas block, muzzle device ------------------------------------------------------------
cyl("BarrelShank", (0, .285, 0), (0, .345, 0), .0118, BLACK, bevel=.0008)
cyl("Barrel", (0, .34, 0), (0, .478, 0), .0088, BLACK)
front("GasBlock", [(-.0125, -.013), (.0125, -.013), (.014, 0), (.012, .026), (.008, .034),
                   (-.008, .034), (-.012, .026), (-.014, 0)], .318, .356, BLACK, .0015)
cyl("GasTube", (0, .288, .022), (0, .372, .022), .0072, BLACK, bevel=.0008)
cyl("GasRegulator", (0, .370, .022), (0, .380, .022), .0092, STEEL, seg=12, bevel=.0008)
side("FrontSightFolded", [(.322, .033), (.354, .033), (.354, .039), (.348, .042), (.322, .042)], .013, BLACK, .001)
cyl("MuzzleCollar", (0, .470, 0), (0, .482, 0), .0112, BLACK, bevel=.0008)
cyl("MuzzleCore", (0, .480, 0), (0, .530, 0), .0066, RUBBER)
cyl("MuzzleBase", (0, .481, 0), (0, .495, 0), .0108, BLACK, bevel=.0008)
for i in range(6):   # open prongs
    t = 2 * math.pi * i / 6
    c, s = math.cos(t) * .0088, math.sin(t) * .0088
    prong = box("Prong", (-.0032, .0032), (.492, MUZZLE_Y), (-.002, .002), BLACK, .0006)
    prong.data.transform(Matrix.Translation((c, 0, s)) @ Matrix.Rotation(math.pi / 2 - t, 4, "Y"))

# --- Lower receiver ------------------------------------------------------------------------------
side("Lower", [(-.108, -.0235), (.108, -.0235), (.108, -.040), (.100, -.052), (.030, -.056),
               (-.036, -.056), (-.070, -.056), (-.098, -.048), (-.108, -.038)], .037, POLY, .0025)
side("MagWell", [(.026, -.040), (.108, -.040), (.112, -.086), (.106, -.091), (.030, -.087), (.024, -.080)],
     .035, POLY, .003)
side("MagWellLip", [(.021, -.079), (.115, -.084), (.114, -.093), (.022, -.089)], .040, POLY, .002)
for sx in (-1, 1):
    for i in range(4):   # moulded grip lines on the magazine well
        box("WellGroove", sorted((sx * .0168, sx * .0186)), (.044 + i * .013, .050 + i * .013),
            (-.076, -.050), POLY, .0008)
    cyl("SelectorHub", (sx * .017, -.052, -.036), (sx * .0215, -.052, -.036), .0066, BLACK, bevel=.0006)
    side("SelectorLever", [(-.056, -.040), (-.050, -.032), (-.028, -.031), (-.027, -.036)], .004, BLACK, .0008,
         sx * .0215)
    cyl("Pin", (sx * .0175, .012, -.040), (sx * .0194, .012, -.040), .0036, BLACK, seg=16, bevel=.0004)
    cyl("Pin", (sx * .0175, -.092, -.034), (sx * .0194, -.092, -.034), .0036, BLACK, seg=16, bevel=.0004)
box("MagRelease", (.017, .0218), (.016, .026), (-.058, -.047), BLACK, .001)
side("BoltCatch", [(.012, -.050), (.022, -.050), (.024, -.030), (.010, -.030)], .004, BLACK, .0008, -.0205)

# Trigger and guard
side("Trigger", [(-.021, -.054), (-.011, -.054), (-.010, -.066), (-.004, -.079), (-.008, -.080),
                 (-.015, -.071), (-.018, -.063)], .007, BLACK, .001)
side("TriggerGuard", [(-.050, -.054), (-.045, -.054), (-.041, -.083), (-.036, -.087), (.020, -.087), (.026, -.080),
                      (.026, -.085), (.022, -.0915), (-.039, -.0915), (-.046, -.086)], .013, POLY, .0012)

# Pistol grip
side("Grip", [(-.047, -.052), (-.050, -.078), (-.058, -.104), (-.060, -.112), (-.068, -.150), (-.073, -.156),
              (-.106, -.150), (-.108, -.144), (-.098, -.104), (-.090, -.076), (-.092, -.066), (-.100, -.056)],
     .029, POLY, .006)
for sx in (-1, 1):
    for i in range(6):
        d = i * .0105
        side("GripRib", [(-.063 - d * .2, -.084 - d), (-.088 - d * .26, -.080 - d),
                         (-.089 - d * .26, -.0845 - d), (-.064 - d * .2, -.0885 - d)],
             .003, POLY, .0008, sx * .0145)


# --- Curved 30-round magazine --------------------------------------------------------------------
def magazine():
    steps = 10
    left, right = [], []
    for i in range(steps + 1):
        t = i / steps
        lean = .034 * max(0, t - .25) ** 1.35     # straight at the top, curving forward
        left.append((.034 + lean, -.070 - .148 * t - .003 * t))
        right.append((.099 + lean, -.070 - .148 * t + .013 * t))
    side("Magazine", left + right[::-1], .0225, BLACK, .002)
    for sx in (-1, 1):
        for a in (.30, .62):
            strip = []
            for i in range(2, steps + 1):
                strip.append((left[i][0] * (1 - a) + right[i][0] * a, left[i][1] * (1 - a) + right[i][1] * a))
            w = .0045
            side("MagRib", [(y - w, z) for y, z in strip] + [(y + w, z) for y, z in strip[::-1]],
                 .0016, BLACK, .0005, sx * .0116)
    (a, b), (c, d) = left[-1], right[-1]
    side("MagFloor", [(a - .003, b + .003), (c + .004, d + .003), (c + .004, d - .005), (a - .003, b - .005)],
         .0265, BLACK, .0015)


magazine()

# --- Folding stock -------------------------------------------------------------------------------
side("HingeBlock", [(-.124, -.046), (-.104, -.046), (-.104, .032), (-.124, .030)], .040, POLY, .002)
cyl("HingePin", (-.0205, -.116, -.046), (-.0205, -.116, .029), .0058, BLACK, bevel=.0006)
side("StockTube", [(-.250, -.040), (-.120, -.042), (-.120, .024), (-.250, .024)], .032, POLY, .004)
side("StockBody", [(-.340, -.108), (-.330, -.112), (-.312, -.104), (-.262, -.058), (-.205, -.047), (-.160, -.044),
                   (-.160, .018), (-.340, .018)], .037, POLY, .005)
side("CheekRest", [(-.300, .010), (-.150, .010), (-.150, .030), (-.162, .038), (-.292, .038), (-.300, .032)],
     .034, POLY, .005)
side("ButtPad", [(-.356, -.108), (-.339, -.112), (-.339, .021), (-.350, .021), (-.357, .010)], .038, RUBBER, .003)
for sx in (-1, 1):
    side("StockPanel", [(-.322, -.082), (-.274, -.046), (-.215, -.034), (-.215, -.004), (-.322, -.004)],
         .003, TAN, .001, sx * .0185)
    for i in range(3):
        cyl("LengthHole", (sx * .0155, -.140 - i * .0, -.026 + i * .016), (sx * .0166, -.140, -.026 + i * .016),
            .0035, RUBBER, seg=16)
    cyl("SlingLoop", (sx * .018, -.326, -.094), (sx * .0205, -.326, -.094), .006, BLACK, seg=16, bevel=.0006)

# Rear sight, folded flat
side("RearSightFolded", [(-.100, .044), (-.066, .044), (-.066, .050), (-.072, .054), (-.100, .054)], .020, BLACK, .0012)

# --- Generic reflex optic. The window is empty: the game draws the dot. --------------------------
z = SIGHT_Z
box("OpticMount", (-.0145, .0145), (.012, .082), (.0445, .055), BLACK, .0015)
box("OpticBase", (-.0175, .0175), (.004, .090), (.054, .068), TAN, .003)
outer = [(-.0215, .062), (.0215, .062), (.0225, z + .012), (.0165, z + .0215), (-.0165, z + .0215), (-.0225, z + .012)]
inner = [(-.0172, .0695), (.0172, .0695), (.018, z + .010), (.0135, z + .0175), (-.0135, z + .0175), (-.018, z + .010)]
frame("OpticHood", outer, inner, .046, .082, TAN, .0012)
cyl("OpticKnob", (.017, .024, .061), (.0235, .024, .061), .0062, BLACK, seg=16, bevel=.0008)
cyl("MountLever", (-.0145, .030, .0495), (-.0195, .030, .0495), .0055, BLACK, seg=16, bevel=.0008)

# Red dot: glows, and sits exactly on the sight line so it lands on the screen centre when aiming.
def red_dot():
    red = material("RedDot", (1.0, 0.0, 0.0), 0.0, 1.0)
    bsdf = next(n for n in red.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Emission Color"].default_value = (1, 0, 0, 1)
    bsdf.inputs["Emission Strength"].default_value = 1.0
    return cyl("RedDot", (0, .0638, SIGHT_Z), (0, .0642, SIGHT_Z), .0014, red, seg=16)


red_dot()

root = bpy.data.objects.new("SCAR_L", None)
root.empty_display_size = .05
COL.objects.link(root)
parts = gun_parts.split(COL, root, magazine=("Magazine", "MagRib", "MagFloor"), slide=("ChargeStem", "ChargeKnob"),
                        drop=(0, .02, -.26), travel=.070)

deps = bpy.context.evaluated_depsgraph_get()
tris = 0
for o in COL.objects:
    if o.type == "MESH":
        m = o.evaluated_get(deps).to_mesh()
        tris += sum(len(p.vertices) - 2 for p in m.polygons)
result = {"objects": len(COL.objects), "triangles": tris}


# --- Headless only: join, export and render previews ---------------------------------------------
def export(folder):
    for o in list(bpy.context.scene.objects):
        if o.name not in COL.objects:
            bpy.data.objects.remove(o, do_unlink=True)
    bpy.ops.wm.save_as_mainfile(filepath=f"{folder}/scar_l.blend")

    gun_parts.join(parts)
    bpy.ops.wm.usd_export(filepath=f"{folder}/scar_l.usdz", export_animation=False, export_materials=True,
                          generate_preview_surface=True, convert_orientation=True,
                          export_global_forward_selection="NEGATIVE_Z", export_global_up_selection="Y",
                          export_uvmaps=False, export_lights=False, export_cameras=False)


def previews(folder):
    sc = bpy.context.scene
    ids = [e.identifier for e in sc.render.bl_rna.properties["engine"].enum_items]
    sc.render.engine = next(e for e in ids if "EEVEE" in e) if any("EEVEE" in e for e in ids) else "BLENDER_WORKBENCH"
    sc.render.resolution_x, sc.render.resolution_y = 1200, 640
    world = bpy.data.worlds.new("Preview")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs[0].default_value = (.55, .6, .68, 1)
    sc.world = world
    for loc, e in (((1.2, .6, 1.6), 30), ((-1.4, -.6, 1.0), 18)):
        lamp = bpy.data.lights.new("Key", "AREA")
        lamp.energy, lamp.size = e, .8
        lo = bpy.data.objects.new("Key", lamp)
        lo.location = loc
        lo.rotation_euler = (-Vector(loc)).to_track_quat("-Z", "Y").to_euler()
        sc.collection.objects.link(lo)
    cam = bpy.data.cameras.new("Preview")
    cam.clip_start = .005
    co = bpy.data.objects.new("Preview", cam)
    sc.collection.objects.link(co)
    sc.camera = co
    shots = {
        "right": ((1.6, .09, -.03), (0, .09, -.05), 60),
        "left34": ((-.75, .85, .35), (0, .08, -.04), 45),
        # Same relation the game uses while aiming: eye behind the optic, looking down the barrel.
        "aim": ((0, -.42, SIGHT_Z), (0, 1, SIGHT_Z), 38),
        "hip": ((-.155, -.50, .165), (-.155, 1, .165), 38),
    }
    shots["reload"] = ((-1.15, .9, .25), (0, .08, -.12), 45)
    for nm, (at, to, lens) in shots.items():
        sc.frame_set(45 + 20 if nm == "reload" else 1)
        cam.lens = lens
        co.location = at
        co.rotation_euler = (Vector(to) - Vector(at)).to_track_quat("-Z", "Y").to_euler()
        sc.render.filepath = f"{folder}/{nm}.png"
        bpy.ops.render.render(write_still=True)


if bpy.app.background and "--" in sys.argv:
    out = sys.argv[sys.argv.index("--") + 1]
    export(out)
    previews(out)
    print("RESULT", result)
