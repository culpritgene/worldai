"""Builds every 3D asset of the flat world procedurally with Blender (bpy) and exports .glb files.

Run with a Python that has the `bpy` module (pip install bpy) or with Blender itself:
    python flat/blender/build_assets.py            # all assets
    python flat/blender/build_assets.py sofa cat   # only some
    blender -b -P flat/blender/build_assets.py -- sofa

Conventions (Blender side): Z up, metres, objects face -Y. After glTF export that is
Y up, facing +Z in Godot. Pivots that Godot animates are empties with fixed names
(DoorL, SashR, Lid, Tap...). Empties named CatSpot* mark places where cats like to nap.

Characters (Denis, cats) are rigid-skinned: every body part is weighted 100% to one bone,
and every bone points straight up, so bone-local axes equal world axes at rest:
    local X = world X (character's left), local Y = up, local Z = forward.
    Rotation +X: a limb hanging down swings backward; torso/head bend forward.
    Rotation +Y: turn left.  Rotation +Z: a left limb moves outward (right limb: use -Z).
Poses are NLA tracks, exported as separate animations.
"""
import math
import os
import sys

import bpy  # must come before bmesh when bpy is a pip module
import bmesh
from mathutils import Euler, Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.normpath(os.path.join(HERE, "..", "godot", "assets"))
D = math.radians
FPS = 24

# --------------------------------------------------------------------------- helpers

MATS = {}


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    MATS.clear()
    bpy.context.scene.render.fps = FPS


def mat(name, color, rough=0.6, metal=0.0, emit=None, emit_strength=1.0, alpha=1.0):
    if name in MATS:
        return MATS[name]
    m = bpy.data.materials.new(name)
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*color, 1)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    if emit:
        b.inputs["Emission Color"].default_value = (*emit, 1)
        b.inputs["Emission Strength"].default_value = emit_strength
    if alpha < 1.0:
        b.inputs["Alpha"].default_value = alpha
        try:
            m.surface_render_method = "BLENDED"
        except Exception:
            m.blend_method = "BLEND"
    MATS[name] = m
    return m


def _geom(bm, kind, segs):
    if kind == "box":
        return bmesh.ops.create_cube(bm, size=1.0)["verts"], False
    if kind == "sphere":
        return bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=max(6, segs // 2), radius=0.5)["verts"], True
    if kind == "ico":
        return bmesh.ops.create_icosphere(bm, subdivisions=1, radius=0.5)["verts"], True
    if kind == "cyl":
        return bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=segs,
                                     radius1=0.5, radius2=0.5, depth=1.0)["verts"], True
    if kind == "cone":
        return bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=segs,
                                     radius1=0.5, radius2=0.0, depth=1.0)["verts"], True
    raise ValueError(kind)


def link(ob):
    bpy.context.scene.collection.objects.link(ob)
    return ob


def empty(name, loc=(0, 0, 0), rot=(0, 0, 0), parent=None):
    ob = link(bpy.data.objects.new(name, None))
    ob.location = loc
    ob.rotation_euler = rot
    ob.parent = parent
    return ob


def part(kind, name, size, loc=(0, 0, 0), rot=(0, 0, 0), material=None, parent=None,
         segs=16, bevel=0.0, smooth=None):
    """A primitive object. size = full extents; loc/rot are relative to parent."""
    me = bpy.data.meshes.new(name)
    bm = bmesh.new()
    verts, sm = _geom(bm, kind, segs)
    bmesh.ops.scale(bm, vec=size, verts=verts)
    if smooth is None:
        smooth = sm
    for f in bm.faces:
        f.smooth = smooth
    bm.to_mesh(me)
    bm.free()
    ob = link(bpy.data.objects.new(name, me))
    ob.location = loc
    ob.rotation_euler = rot
    ob.parent = parent
    if material:
        me.materials.append(material)
    if bevel > 0:
        mod = ob.modifiers.new("bevel", "BEVEL")
        mod.width = bevel
        mod.segments = 2
    return ob


def mesh_object(name, bm, material=None, parent=None, loc=(0, 0, 0)):
    """Wrap a hand-built bmesh in an object."""
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    ob = link(bpy.data.objects.new(name, me))
    ob.location = loc
    ob.parent = parent
    if material:
        me.materials.append(material)
    return ob


def inset_loop(pts, dist):
    """Offset a convex, counter-clockwise polygon inward by dist (mitred corners)."""
    out = []
    n = len(pts)
    for i in range(n):
        p0, p1, p2 = Vector(pts[i - 1]), Vector(pts[i]), Vector(pts[(i + 1) % n])
        e1, e2 = (p1 - p0).normalized(), (p2 - p1).normalized()
        n1, n2 = Vector((-e1.y, e1.x)), Vector((-e2.y, e2.x))
        b = n1 + n2
        if b.length < 1e-6:
            b = n1
        b.normalize()
        k = max(0.35, b.dot(n1))
        q = p1 + b * (dist / k)
        out.append((q.x, q.y))
    return out


def bar_between(name, a, b, thickness, material, parent=None, kind="cyl"):
    a, b = Vector(a), Vector(b)
    d = b - a
    ob = part(kind, name, (thickness, thickness, d.length), loc=(a + b) / 2, material=material,
              parent=parent, segs=8)
    ob.rotation_mode = "QUATERNION"
    ob.rotation_quaternion = Vector((0, 0, 1)).rotation_difference(d)
    return ob


def export(name, animations=False):
    os.makedirs(OUT, exist_ok=True)
    path = os.path.join(OUT, name + ".glb")
    kw = dict(filepath=path, export_format="GLB", export_apply=True, export_yup=True,
              export_animations=animations)
    if animations:
        kw["export_animation_mode"] = "NLA_TRACKS"
    bpy.ops.export_scene.gltf(**kw)
    print("exported", path)


# --------------------------------------------------------------------------- organic meshes

MB_K = 0.575  # an isolated metaball's surface sits at 0.575 x its radius (threshold 0.6)


def ball(c, r):
    return ("ball", tuple(c), r)


def ell(c, semi, rot=(0, 0, 0)):
    return ("ell", tuple(c), tuple(semi), rot)


def tube(points, radii, step=None):
    """Balls along a polyline with interpolated radii: a smooth tapered limb."""
    out = []
    for i in range(len(points) - 1):
        a, b = Vector(points[i]), Vector(points[i + 1])
        ra, rb = radii[i], radii[i + 1]
        n = max(1, int((b - a).length / (step or min(ra, rb) * 0.6)))
        for k in range(n):
            t = k / n
            out.append(ball(a.lerp(b, t), ra + (rb - ra) * t))
    out.append(ball(points[-1], radii[-1]))
    return out


def metaball_bmesh(elems, res, smooth=2):
    """Blend the elements into one smooth surface (Blender metaballs) and return it as a bmesh."""
    mb = bpy.data.metaballs.new("Blob")
    mb.resolution = res
    mb.threshold = 0.6
    ob = link(bpy.data.objects.new("Blob", mb))
    for e in elems:
        el = mb.elements.new()
        el.co = e[1]
        if e[0] == "ball":
            el.radius = e[2] / MB_K
        else:
            el.type = "ELLIPSOID"
            el.radius = 1.0
            el.size_x, el.size_y, el.size_z = (v / 0.56 for v in e[2])
            el.rotation = Euler(e[3]).to_quaternion()
    dg = bpy.context.evaluated_depsgraph_get()
    dg.update()
    ev = ob.evaluated_get(dg)
    bm = bmesh.new()
    bm.from_mesh(ev.to_mesh())
    ev.to_mesh_clear()
    bpy.data.objects.remove(ob)
    bpy.data.metaballs.remove(mb)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=res * 0.1)
    for _ in range(smooth):
        bmesh.ops.smooth_vert(bm, verts=bm.verts, factor=0.5, use_axis_x=True, use_axis_y=True, use_axis_z=True)
    return bm


def _seg_dist(p, a, b):
    ab = b - a
    t = max(0.0, min(1.0, (p - a).dot(ab) / max(ab.length_squared, 1e-9)))
    return (p - (a + ab * t)).length


# --------------------------------------------------------------------------- rigged characters


class Rig:
    """One skinned mesh + an armature whose bones all point up (see module docstring)."""

    def __init__(self, name, bones):
        # bones: list of (name, parent or None, head xyz)
        self.name = name
        self.bone_defs = bones
        self.bone_names = [b[0] for b in bones]
        self.bm = bmesh.new()
        self.dl = self.bm.verts.layers.deform.verify()
        self.mats = []

    def add(self, kind, bone, size, loc, rot=(0, 0, 0), material=None, segs=12, smooth=None):
        verts, sm = _geom(self.bm, kind, segs)
        M = Matrix.Translation(loc) @ Euler(rot).to_matrix().to_4x4() @ Matrix.Diagonal((*size, 1))
        bmesh.ops.transform(self.bm, matrix=M, verts=verts)
        gi = self.bone_names.index(bone)
        if material not in self.mats:
            self.mats.append(material)
        mi = self.mats.index(material)
        faces = {f for v in verts for f in v.link_faces}
        for v in verts:
            v[self.dl][gi] = 1.0
        for f in faces:
            f.material_index = mi
            f.smooth = sm if smooth is None else smooth

    def organic(self, elems, segments, material_fn, res=0.012, sigma=0.03, smooth=2):
        """One smooth skin from blended balls/ellipsoids. segments: {bone: (a, b)} line segments the
        skin follows; each vertex is weighted to the nearest ones, blending softly across joints.
        material_fn(point) -> material picks the surface material by position (clothes, markings)."""
        src = metaball_bmesh(elems, res, smooth)
        segs = [(self.bone_names.index(b), Vector(a), Vector(c)) for b, (a, c) in segments.items()]
        vmap = {}
        for v in src.verts:
            nv = self.bm.verts.new(v.co)
            ds = [(_seg_dist(v.co, a, c), gi) for gi, a, c in segs]
            dmin = min(d for d, _ in ds)
            ws = sorted(((math.exp(-(d - dmin) / sigma), gi) for d, gi in ds), reverse=True)[:3]
            ws = [(w, gi) for w, gi in ws if w > 0.03]
            tot = sum(w for w, _ in ws)
            for w, gi in ws:
                nv[self.dl][gi] = w / tot
            vmap[v] = nv
        for f in src.faces:
            try:
                nf = self.bm.faces.new([vmap[v] for v in f.verts])
            except ValueError:
                continue
            m = material_fn(f.calc_center_median())
            if m not in self.mats:
                self.mats.append(m)
            nf.material_index = self.mats.index(m)
            nf.smooth = True
        src.free()

    def chain(self, bone, points, radius, material):
        """Spheres along a polyline (tails, hair locks)."""
        for i in range(len(points) - 1):
            a, b = Vector(points[i]), Vector(points[i + 1])
            for t in (0.0, 0.5):
                p = a.lerp(b, t)
                self.add("sphere", bone, (radius,) * 3, p, material=material, segs=8)
        self.add("sphere", bone, (radius,) * 3, points[-1], material=material, segs=8)

    def build(self):
        arm_data = bpy.data.armatures.new(self.name + "Armature")
        arm = link(bpy.data.objects.new(self.name + "Rig", arm_data))
        bpy.context.view_layer.objects.active = arm
        bpy.ops.object.mode_set(mode="EDIT")
        for bname, parent, head in self.bone_defs:
            eb = arm_data.edit_bones.new(bname)
            eb.head = head
            eb.tail = Vector(head) + Vector((0, 0, 0.05))
            eb.roll = 0
            if parent:
                eb.parent = arm_data.edit_bones[parent]
                eb.use_connect = False
        bpy.ops.object.mode_set(mode="OBJECT")
        me = bpy.data.meshes.new(self.name + "Mesh")
        self.bm.to_mesh(me)
        self.bm.free()
        for m in self.mats:
            me.materials.append(m)
        ob = link(bpy.data.objects.new(self.name + "Body", me))
        for bname in self.bone_names:
            ob.vertex_groups.new(name=bname)
        ob.parent = arm
        mod = ob.modifiers.new("Armature", "ARMATURE")
        mod.object = arm
        self.arm = arm
        for pb in arm.pose.bones:
            pb.rotation_mode = "XYZ"
        arm.animation_data_create()
        return arm


def add_pose(arm, name, keys, length=None, loop=True):
    """keys: list of (frame, {bone: {"r": (x,y,z) degrees, "l": (x,y,z)}}).
    A single key makes a static pose (two identical frames)."""
    if len(keys) == 1:
        keys = [(1, keys[0][1]), (2, keys[0][1])]
    act = bpy.data.actions.new(name)
    arm.animation_data.action = act
    bones_used = set()
    for _, pose in keys:
        bones_used |= set(pose.keys())
    for frame, pose in keys:
        for pb in arm.pose.bones:
            pb.rotation_euler = (0, 0, 0)
            pb.location = (0, 0, 0)
        for bname, v in pose.items():
            pb = arm.pose.bones[bname]
            if "r" in v:
                pb.rotation_euler = tuple(D(a) for a in v["r"])
            if "l" in v:
                pb.location = v["l"]
        for pb in arm.pose.bones:
            # key every bone so poses fully override each other in Godot
            pb.keyframe_insert("rotation_euler", frame=frame)
            pb.keyframe_insert("location", frame=frame)
    track = arm.animation_data.nla_tracks.new()
    track.name = name
    start = int(act.frame_range[0])
    strip = track.strips.new(name, start, act)
    strip.name = name
    track.mute = True
    arm.animation_data.action = None
    return act


def P(**bones):
    """Shorthand: P(thigh_L=(x,y,z), hips_l=(0,-0.4,0)) ; suffix _l means location."""
    out = {}
    for k, v in bones.items():
        if k.endswith("_loc"):
            out.setdefault(k[:-4], {})["l"] = v
        else:
            out.setdefault(k, {})["r"] = v
    return out


def merge(*dicts):
    out = {}
    for d in dicts:
        for k, v in d.items():
            out.setdefault(k, {}).update(v)
    return out


# --------------------------------------------------------------------------- Denis


def build_denis():
    reset()
    skin = mat("Skin", (0.86, 0.66, 0.55), 0.7)
    shirt = mat("Shirt", (0.29, 0.31, 0.18), 0.9)        # olive t-shirt
    pants = mat("Pants", (0.12, 0.12, 0.14), 0.9)
    shoes = mat("Shoes", (0.08, 0.08, 0.08), 0.6)
    hair = mat("Hair", (0.07, 0.045, 0.03), 0.8)         # dark brown curls
    eye = mat("Eye", (0.05, 0.04, 0.03), 0.2)

    sx = 0.25  # shoulder x
    bones = [
        ("root", None, (0, 0, 0)),
        ("hips", "root", (0, 0, 0.95)),
        ("spine", "hips", (0, 0, 1.02)),
        ("chest", "spine", (0, 0, 1.25)),
        ("neck", "chest", (0, 0, 1.47)),
        ("head", "neck", (0, 0, 1.53)),
    ]
    for s, x in (("L", 1), ("R", -1)):
        bones += [
            (f"upperarm_{s}", "chest", (sx * x, 0, 1.43)),
            (f"forearm_{s}", f"upperarm_{s}", (sx * x, 0, 1.15)),
            (f"hand_{s}", f"forearm_{s}", (sx * x, 0, 0.9)),
            (f"thigh_{s}", "hips", (0.1 * x, 0, 0.92)),
            (f"shin_{s}", f"thigh_{s}", (0.1 * x, 0, 0.5)),
            (f"foot_{s}", f"shin_{s}", (0.1 * x, 0, 0.08)),
        ]
    r = Rig("Denis", bones)
    lips = mat("Lips", (0.6, 0.35, 0.33), 0.6)
    white = mat("EyeWhite", (0.93, 0.93, 0.9), 0.3)
    # torso + neck + head: one skin
    r.organic(
        [ell((0, 0, 0.96), (0.175, 0.125, 0.11)), ell((0, -0.025, 1.12), (0.195, 0.16, 0.17)),
         ell((0, -0.005, 1.31), (0.195, 0.135, 0.15)), ell((0, 0.005, 1.41), (0.235, 0.1, 0.065)),
         *tube([(0, 0.005, 1.44), (0, -0.005, 1.55)], [0.056, 0.052]),
         ell((0, -0.005, 1.655), (0.085, 0.098, 0.115)), ell((0, -0.03, 1.59), (0.068, 0.072, 0.06)),
         ell((0, -0.075, 1.695), (0.062, 0.022, 0.016)),                      # brow ridge
         *tube([(0, -0.092, 1.672), (0, -0.112, 1.632)], [0.012, 0.019]),     # nose
         ball((0.088, 0.005, 1.648), 0.024), ball((-0.088, 0.005, 1.648), 0.024)],  # ears
        {"hips": ((0, 0, 0.9), (0, 0, 1.01)), "spine": ((0, 0, 1.04), (0, 0, 1.23)),
         "chest": ((0, 0, 1.27), (0, 0, 1.44)), "neck": ((0, 0, 1.48), (0, 0, 1.53)),
         "head": ((0, 0, 1.57), (0, 0, 1.76))},
        lambda p: skin if p.z > 1.47 else (shirt if p.z > 0.985 else pants), res=0.011, sigma=0.03)
    # curly hair: a lumpy mass of small blobs over the skull, falling to the shoulders
    import random
    rng = random.Random(7)
    c = Vector((0, 0.012, 1.67))
    curls = []
    while len(curls) < 230:
        d = Vector((rng.gauss(0, 1), rng.gauss(0, 1), rng.gauss(0, 1))).normalized()
        if d.y < -0.25 and d.z < 0.62:      # keep the face clear
            continue
        if d.z < -0.55:
            continue
        k = rng.uniform(0.98, 1.2)
        curls.append(ball(c + Vector((d.x * 0.1 * k, d.y * 0.112 * k, d.z * 0.125 * k)), rng.uniform(0.026, 0.038)))
    while len(curls) < 400:                 # locks around the neck, down to the shoulders
        th = rng.uniform(math.pi * 0.22, math.pi * 1.78)
        z = rng.uniform(1.45, 1.62)
        rad = rng.uniform(0.095, 0.14) * (1.0 + (1.62 - z) * 0.9)
        x, y = rad * math.sin(th), -rad * math.cos(th) + 0.02
        if y < -0.075:
            continue
        curls.append(ball((x, y, z), rng.uniform(0.024, 0.036)))
    r.organic(curls, {"head": ((0, 0, 1.57), (0, 0, 1.76))}, lambda p: hair, res=0.009, smooth=1)
    # individual curls sitting on that mass, spaced so they stay distinct bumps
    lumps = []
    for e in curls:
        p = Vector(e[1])
        if any((p - Vector(q[1])).length < 0.036 for q in lumps):
            continue
        out = (p - Vector((0, 0.012, min(p.z, 1.67)))).normalized()
        lumps.append(ball(p + out * 0.022, rng.uniform(0.017, 0.022)))
    r.organic(lumps, {"head": ((0, 0, 1.57), (0, 0, 1.76))}, lambda p: hair, res=0.006, smooth=0)
    # beard and moustache
    r.organic([ell((0, -0.045, 1.568), (0.072, 0.062, 0.05)), ell((0.055, -0.01, 1.6), (0.03, 0.05, 0.05)),
               ell((-0.055, -0.01, 1.6), (0.03, 0.05, 0.05)), ell((0, -0.07, 1.54), (0.04, 0.035, 0.03)),
               ell((0.022, -0.098, 1.612), (0.026, 0.012, 0.011), (0, D(-12), 0)),
               ell((-0.022, -0.098, 1.612), (0.026, 0.012, 0.011), (0, D(12), 0))],
              {"head": ((0, 0, 1.57), (0, 0, 1.76))}, lambda p: hair, res=0.007, smooth=1)
    r.add("sphere", "head", (0.04, 0.012, 0.01), (0, -0.118, 1.597), material=lips, segs=8)
    for x in (0.034, -0.034):
        r.add("sphere", "head", (0.032, 0.02, 0.021), (x, -0.106, 1.668), material=white, segs=10)
        r.add("sphere", "head", (0.015, 0.008, 0.015), (x, -0.114, 1.668), material=eye, segs=8)
        r.add("sphere", "head", (0.048, 0.014, 0.011), (x * 1.05, -0.113, 1.692), rot=(0, D(8 if x > 0 else -8), 0),
              material=hair, segs=8)
    for s, x in (("L", 1), ("R", -1)):
        X = sx * x
        r.organic(
            [*tube([(X * 0.96, 0, 1.42), (X, 0, 1.3), (X, 0, 1.16), (X, -0.005, 0.93)], [0.064, 0.056, 0.044, 0.032]),
             *tube([(X * 0.96, 0, 1.43), (X, 0, 1.25)], [0.07, 0.066]),          # t-shirt sleeve
             ell((X, -0.008, 0.845), (0.026, 0.042, 0.062))],
            {f"upperarm_{s}": ((X, 0, 1.43), (X, 0, 1.18)), f"forearm_{s}": ((X, 0, 1.12), (X, 0, 0.93)),
             f"hand_{s}": ((X, 0, 0.89), (X, 0, 0.78))},
            lambda p: shirt if p.z > 1.235 else skin, res=0.008, sigma=0.022)
        L = 0.1 * x
        r.organic(
            [*tube([(L, 0, 0.9), (L, 0, 0.52), (L, 0.005, 0.11)], [0.09, 0.064, 0.052]),
             ell((L, -0.055, 0.045), (0.05, 0.125, 0.043))],
            {f"thigh_{s}": ((L, 0, 0.92), (L, 0, 0.56)), f"shin_{s}": ((L, 0, 0.46), (L, 0, 0.12)),
             f"foot_{s}": ((L, 0, 0.05), (L, -0.16, 0.03))},
            lambda p: shoes if (p.z < 0.085 or (p.y < -0.07 and p.z < 0.1)) else pants, res=0.011, sigma=0.03)
    arm = r.build()
    arm.name = "Denis"

    rest_arms = P(upperarm_L=(0, 0, 6), upperarm_R=(0, 0, -6), forearm_L=(-8, 0, 0), forearm_R=(-8, 0, 0))
    add_pose(arm, "Idle", [
        (1, merge(rest_arms, P(chest=(0, 0, 0)))),
        (25, merge(rest_arms, P(chest=(-2, 0, 0), head=(2, 3, 0), upperarm_L=(0, 0, 8), upperarm_R=(0, 0, -8)))),
        (49, merge(rest_arms, P(chest=(0, 0, 0)))),
    ])

    def walk_key(ph, amp=1.0, arm_amp=1.0, bob=0.03):
        # ph: 0 = left leg forward
        s = math.cos(ph)
        return merge(rest_arms, P(
            thigh_L=(-28 * s * amp, 0, 0), thigh_R=(28 * s * amp, 0, 0),
            shin_L=(8 + 45 * amp * max(0, math.sin(ph)) ** 2, 0, 0),
            shin_R=(8 + 45 * amp * max(0, -math.sin(ph)) ** 2, 0, 0),
            foot_L=(-6 * s, 0, 0), foot_R=(6 * s, 0, 0),
            upperarm_L=(22 * s * arm_amp, 0, 6), upperarm_R=(-22 * s * arm_amp, 0, -6),
            forearm_L=(-15 - 10 * arm_amp, 0, 0), forearm_R=(-15 - 10 * arm_amp, 0, 0),
            spine=(3 * amp, 4 * s, 0), chest=(0, -6 * s, 0),
            hips_loc=(0, bob * abs(math.sin(ph)) - bob, 0),
        ))

    add_pose(arm, "Walk", [(1 + int(24 * k / 8), walk_key(2 * math.pi * k / 8)) for k in range(9)])
    add_pose(arm, "Run", [(1 + int(16 * k / 8), merge(walk_key(2 * math.pi * k / 8, 1.5, 2.0, 0.06),
                                                    P(spine=(12, 0, 0), forearm_L=(-80, 0, 0), forearm_R=(-80, 0, 0))))
                          for k in range(9)])

    sit = merge(P(hips_loc=(0, -0.40, 0.02), thigh_L=(-90, 0, 4), thigh_R=(-90, 0, -4),
                  shin_L=(90, 0, 0), shin_R=(90, 0, 0), spine=(-4, 0, 0),
                  upperarm_L=(-18, 0, 8), upperarm_R=(-18, 0, -8), forearm_L=(-55, 0, 0), forearm_R=(-55, 0, 0)))
    add_pose(arm, "Sit", [(1, sit), (40, merge(sit, P(head=(4, 8, 0)))), (80, sit)])
    add_pose(arm, "SitRelaxed", [(1, merge(sit, P(spine=(-18, 0, 0), head=(12, 0, 0), thigh_L=(-84, 0, 10),
                                                thigh_R=(-84, 0, -10), upperarm_L=(10, 0, 30), upperarm_R=(10, 0, -30),
                                                forearm_L=(-20, 0, 0), forearm_R=(-20, 0, 0))))])
    type_base = merge(sit, P(spine=(8, 0, 0), head=(12, 0, 0), upperarm_L=(-35, 0, 4), upperarm_R=(-35, 0, -4),
                             forearm_L=(-62, 0, -6), forearm_R=(-62, 0, 6)))
    add_pose(arm, "SitType", [
        (1, type_base),
        (6, merge(type_base, P(hand_L=(-15, 0, 0), hand_R=(5, 0, 0)))),
        (11, merge(type_base, P(hand_L=(5, 0, 0), hand_R=(-15, 0, 0)))),
        (16, type_base),
    ])
    lie = P(hips_loc=(0, -0.37, 0), hips=(-90, 0, 0), neck=(18, 0, 0), head=(10, 0, 0),
            upperarm_L=(-25, 0, 12), upperarm_R=(-25, 0, -12), forearm_L=(0, 0, -80), forearm_R=(0, 0, 80),
            thigh_L=(0, 0, 3), thigh_R=(8, 0, -3), shin_R=(14, 0, 0))
    add_pose(arm, "Lie", [(1, lie), (48, merge(lie, P(chest=(-3, 0, 0)))), (96, lie)])
    add_pose(arm, "LieSide", [(1, P(hips_loc=(0, -0.30, 0), hips=(-90, 0, 0), spine=(0, 0, 0),
                                     root=(0, 0, 0), chest=(0, 0, 0), neck=(10, 0, 0),
                                     thigh_L=(-35, 0, 0), shin_L=(60, 0, 0), thigh_R=(-25, 0, 0), shin_R=(50, 0, 0),
                                     upperarm_L=(-80, 0, 0), forearm_L=(-30, 0, 0), upperarm_R=(-60, 0, 0),
                                     forearm_R=(-60, 0, 0)))])
    mirror = merge(rest_arms, P(head=(-6, 10, 4), upperarm_R=(-125, 0, -35), forearm_R=(-105, 0, 0),
                                upperarm_L=(0, 0, 25), forearm_L=(-95, 0, 0), spine=(0, -6, 0)))
    add_pose(arm, "Mirror", [(1, mirror), (12, merge(mirror, P(upperarm_R=(-135, 0, -30), hand_R=(20, 0, 0)))),
                             (24, mirror), (36, merge(mirror, P(head=(-8, -12, -4)))), (48, mirror)])
    reach = merge(rest_arms, P(spine=(14, 0, 0), upperarm_R=(-62, 0, -4), forearm_R=(-22, 0, 0),
                               upperarm_L=(-10, 0, 6), head=(14, 0, 0)))
    add_pose(arm, "Reach", [(1, reach), (12, merge(reach, P(hand_R=(18, 0, 0), hand_L=(0, 0, 0)))), (24, reach)])
    wash = merge(rest_arms, P(spine=(18, 0, 0), head=(18, 0, 0), upperarm_L=(-45, 0, -8), upperarm_R=(-45, 0, 8),
                              forearm_L=(-40, 0, -30), forearm_R=(-40, 0, 30)))
    add_pose(arm, "Wash", [(1, wash), (6, merge(wash, P(forearm_L=(-50, 0, -20), forearm_R=(-30, 0, 20)))),
                           (12, merge(wash, P(forearm_L=(-30, 0, -40), forearm_R=(-50, 0, 40)))), (18, wash)])
    pet = P(hips_loc=(0, -0.48, -0.05), thigh_L=(-115, 0, 10), thigh_R=(-60, 0, -8), shin_L=(140, 0, 0),
            shin_R=(130, 0, 0), foot_R=(30, 0, 0), spine=(30, 0, 0), head=(20, 0, 0),
            upperarm_R=(-58, 0, -8), forearm_R=(-15, 0, 0), upperarm_L=(-30, 0, 20), forearm_L=(-60, 0, 0))
    add_pose(arm, "Pet", [(1, pet), (12, merge(pet, P(upperarm_R=(-74, 4, -6), hand_R=(15, 0, 0)))), (24, pet)])
    lean = merge(P(spine=(22, 0, 0), chest=(6, 0, 0), upperarm_L=(-55, 0, 10), upperarm_R=(-55, 0, -10),
                   forearm_L=(-45, 0, 0), forearm_R=(-45, 0, 0), thigh_R=(0, 0, -4), shin_R=(10, 0, 0)))
    add_pose(arm, "Lean", [(1, lean), (60, merge(lean, P(head=(-6, 14, 0)))), (120, merge(lean, P(head=(-6, -14, 0)))),
                           (180, lean)])
    open_pose = merge(rest_arms, P(upperarm_R=(-55, 0, -20), forearm_R=(-30, 0, 0), spine=(4, 0, 0), head=(6, 0, 0)))
    add_pose(arm, "Open", [(1, open_pose)])
    # free poses (number keys)
    wave = merge(rest_arms, P(upperarm_R=(0, 0, -155), forearm_R=(0, 0, -15), head=(0, -10, 0)))
    add_pose(arm, "Wave", [(1, wave), (7, merge(wave, P(forearm_R=(0, 0, 25)))), (13, wave)])
    stretch = P(upperarm_L=(0, 0, 172), upperarm_R=(0, 0, -172), forearm_L=(0, 0, 8), forearm_R=(0, 0, -8),
                spine=(-10, 0, 0), head=(-18, 0, 0))
    add_pose(arm, "Stretch", [(1, stretch), (30, merge(stretch, P(spine=(-14, 0, 8), chest=(0, 0, 6)))), (60, stretch)])
    floor = P(hips_loc=(0, -0.83, 0), thigh_L=(-85, 0, 42), thigh_R=(-85, 0, -42), shin_L=(150, -10, 0),
              shin_R=(150, 10, 0), spine=(6, 0, 0), upperarm_L=(-22, 0, 10), upperarm_R=(-22, 0, -10),
              forearm_L=(-50, 0, 0), forearm_R=(-50, 0, 0))
    add_pose(arm, "SitFloor", [(1, floor), (40, merge(floor, P(head=(6, 15, 0)))), (80, floor)])
    think = merge(rest_arms, P(upperarm_R=(-38, 0, 8), forearm_R=(-138, 0, 0), hand_R=(-20, 0, 0),
                               upperarm_L=(-25, 0, -18), forearm_L=(-95, 0, 0), head=(8, 10, 0)))
    add_pose(arm, "Think", [(1, think), (40, merge(think, P(head=(4, -6, 0)))), (80, think)])
    dance = []
    for k in range(9):
        ph = 2 * math.pi * k / 8
        s = math.sin(ph)
        dance.append((1 + 3 * k, P(hips_loc=(0, -0.04 * abs(s), 0), hips=(0, 10 * s, 6 * s), chest=(0, -14 * s, -6 * s),
                                   upperarm_L=(-40 - 50 * max(0, s), 0, 30), upperarm_R=(-40 - 50 * max(0, -s), 0, -30),
                                   forearm_L=(-70, 0, 0), forearm_R=(-70, 0, 0), head=(0, 0, 10 * s),
                                   thigh_L=(-15 * max(0, s), 0, 4), thigh_R=(-15 * max(0, -s), 0, -4),
                                   shin_L=(25 * max(0, s), 0, 0), shin_R=(25 * max(0, -s), 0, 0))))
    add_pose(arm, "Dance", dance)
    export("denis", animations=True)


# --------------------------------------------------------------------------- cat


def build_cat():
    reset()
    fur = mat("Fur", (0.03, 0.03, 0.035), 0.75)
    white = mat("FurWhite", (0.04, 0.04, 0.045), 0.75)   # recoloured per cat in Godot
    collar = mat("Collar", (0.2, 0.5, 0.9), 0.4)
    eye = mat("CatEye", (0.75, 0.75, 0.2), 0.1, emit=(0.35, 0.35, 0.05), emit_strength=0.6)
    pupil = mat("Pupil", (0.0, 0.0, 0.0), 0.1)
    nose = mat("CatNose", (0.25, 0.15, 0.15), 0.5)
    bones = [
        ("root", None, (0, 0, 0)),
        ("pelvis", "root", (0, 0.12, 0.2)),
        ("chest", "pelvis", (0, -0.08, 0.21)),
        ("neck", "chest", (0, -0.16, 0.25)),
        ("head", "neck", (0, -0.2, 0.3)),
        ("tail1", "pelvis", (0, 0.2, 0.22)),
        ("tail2", "tail1", (0, 0.29, 0.27)),
        ("tail3", "tail2", (0, 0.36, 0.34)),
    ]
    for s, x in (("L", 1), ("R", -1)):
        bones += [
            (f"front_{s}", "chest", (0.05 * x, -0.11, 0.17)),
            (f"frontlow_{s}", f"front_{s}", (0.05 * x, -0.11, 0.09)),
            (f"back_{s}", "pelvis", (0.055 * x, 0.13, 0.18)),
            (f"backlow_{s}", f"back_{s}", (0.055 * x, 0.15, 0.09)),
        ]
    r = Rig("Cat", bones)
    inner = mat("EarInner", (0.45, 0.3, 0.3), 0.8)
    whisk = mat("Whisker", (0.9, 0.9, 0.9), 0.5)

    def body_mat(p):
        if (p - Vector((0, -0.268, 0.288))).length < 0.034:            # muzzle
            return white
        if p.y < -0.105 and p.z < 0.235 and abs(p.x) < 0.05 and p.y > -0.2:   # bib
            return white
        if p.z < 0.15 and abs(p.x) < 0.05 and -0.12 < p.y < 0.12:     # belly
            return white
        return fur

    r.organic(
        [ell((0, 0.115, 0.2), (0.072, 0.1, 0.078)), ell((0, 0.01, 0.195), (0.076, 0.12, 0.08)),
         ell((0, -0.09, 0.205), (0.068, 0.09, 0.08)),
         *tube([(0, -0.14, 0.235), (0, -0.185, 0.285)], [0.052, 0.046]),
         ell((0, -0.215, 0.31), (0.058, 0.054, 0.05)),
         ball((0.03, -0.238, 0.296), 0.028), ball((-0.03, -0.238, 0.296), 0.028), ball((0, -0.263, 0.29), 0.024)],
        {"pelvis": ((0, 0.2, 0.2), (0, 0.03, 0.2)), "chest": ((0, -0.03, 0.2), (0, -0.13, 0.21)),
         "neck": ((0, -0.15, 0.24), (0, -0.18, 0.27)), "head": ((0, -0.2, 0.3), (0, -0.27, 0.3))},
        body_mat, res=0.005, sigma=0.025)
    for s, x in (("L", 1), ("R", -1)):
        fx, bx = 0.048 * x, 0.052 * x
        r.organic(
            [*tube([(fx, -0.11, 0.2), (fx, -0.11, 0.12), (fx, -0.113, 0.04)], [0.036, 0.027, 0.02]),
             ell((fx, -0.125, 0.017), (0.022, 0.032, 0.016))],
            {f"front_{s}": ((fx, -0.11, 0.2), (fx, -0.11, 0.1)), f"frontlow_{s}": ((fx, -0.11, 0.08), (fx, -0.12, 0.0))},
            lambda p: white if p.z < 0.045 else fur, res=0.004, sigma=0.012)
        r.organic(
            [ell((bx, 0.125, 0.17), (0.036, 0.062, 0.068)),
             *tube([(bx, 0.15, 0.12), (bx, 0.158, 0.045)], [0.028, 0.02]),
             ell((bx, 0.142, 0.017), (0.022, 0.036, 0.016))],
            {f"back_{s}": ((bx, 0.13, 0.2), (bx, 0.15, 0.1)), f"backlow_{s}": ((bx, 0.15, 0.08), (bx, 0.15, 0.0))},
            lambda p: white if p.z < 0.04 else fur, res=0.004, sigma=0.012)
    tail = [(0, 0.19, 0.215), (0, 0.29, 0.27), (0, 0.36, 0.34), (0, 0.40, 0.42), (0, 0.405, 0.47)]
    r.organic(tube(tail, [0.022, 0.02, 0.019, 0.018, 0.016]),
              {"tail1": (tail[0], tail[1]), "tail2": (tail[1], tail[2]), "tail3": (tail[2], tail[4])},
              lambda p: fur, res=0.004, sigma=0.015)
    # collar with a tag, ears, eyes, nose, whiskers
    r.add("cyl", "neck", (0.108, 0.108, 0.018), (0, -0.163, 0.26), rot=(D(-45), 0, 0), material=collar, segs=18)
    r.add("sphere", "neck", (0.024, 0.012, 0.026), (0, -0.2, 0.213), material=collar, segs=8)
    r.add("sphere", "head", (0.016, 0.011, 0.011), (0, -0.287, 0.298), material=nose, segs=8)
    for x in (1, -1):
        r.add("cone", "head", (0.058, 0.024, 0.058), (0.04 * x, -0.208, 0.368), rot=(D(-10), 0, D(-16 * x)),
              material=fur, segs=3)
        r.add("cone", "head", (0.038, 0.014, 0.04), (0.04 * x, -0.216, 0.364), rot=(D(-10), 0, D(-16 * x)),
              material=inner, segs=3)
        r.add("sphere", "head", (0.027, 0.014, 0.024), (0.027 * x, -0.262, 0.322), rot=(0, 0, D(18 * x)),
              material=eye, segs=10)
        r.add("sphere", "head", (0.007, 0.006, 0.02), (0.028 * x, -0.269, 0.322), material=pupil, segs=6)
        for k in (-1, 0, 1):
            r.add("box", "head", (0.07, 0.0015, 0.0015), (0.058 * x, -0.262, 0.29 + 0.006 * k),
                  rot=(0, D(-12 * k * x), D(-14 * x)), material=whisk)
    arm = r.build()
    arm.name = "Cat"

    add_pose(arm, "Idle", [
        (1, P(tail1=(0, 12, 0), head=(0, 0, 0))),
        (24, P(tail1=(0, -12, 0), tail2=(0, 10, 0), head=(4, 12, 0))),
        (48, P(tail1=(0, 12, 0), head=(0, 0, 0))),
    ])
    walk = []
    for k in range(9):
        ph = 2 * math.pi * k / 8
        s = math.sin(ph)
        c = math.cos(ph)
        walk.append((1 + 2 * k, P(front_L=(-28 * s, 0, 0), back_R=(-28 * s, 0, 0), front_R=(28 * s, 0, 0),
                                  back_L=(28 * s, 0, 0),
                                  frontlow_L=(25 * max(0, c), 0, 0), frontlow_R=(25 * max(0, -c), 0, 0),
                                  backlow_L=(-20 * max(0, -c), 0, 0), backlow_R=(-20 * max(0, c), 0, 0),
                                  pelvis_loc=(0, 0.008 * abs(s), 0), tail1=(-15, 8 * s, 0), head=(2 * s, 0, 0))))
    add_pose(arm, "Walk", walk)
    sit = P(pelvis_loc=(0, -0.07, 0.02), pelvis=(-42, 0, 0), front_L=(40, 0, 0), front_R=(40, 0, 0),
            back_L=(-55, 0, 6), back_R=(-55, 0, -6), backlow_L=(120, 0, 0), backlow_R=(120, 0, 0),
            neck=(28, 0, 0), head=(6, 0, 0), tail1=(70, 0, 0), tail2=(20, 40, 0), tail3=(0, 50, 0))
    add_pose(arm, "Sit", [(1, sit), (40, merge(sit, P(head=(6, 25, 0)))), (80, merge(sit, P(head=(0, -15, 0)))),
                          (120, sit)])
    loaf = P(pelvis_loc=(0, -0.115, 0), front_L=(-80, 0, 0), front_R=(-80, 0, 0), frontlow_L=(160, 0, 0),
             frontlow_R=(160, 0, 0), back_L=(-85, 0, 12), back_R=(-85, 0, -12), backlow_L=(150, 0, 0),
             backlow_R=(150, 0, 0), tail1=(75, 40, 0), tail2=(0, 60, 0), tail3=(0, 50, 0), neck=(-5, 0, 0))
    add_pose(arm, "Loaf", [(1, loaf), (48, merge(loaf, P(chest=(-2, 0, 0), head=(8, 0, 0)))), (96, loaf)])
    sleep = merge(loaf, P(pelvis_loc=(0, -0.12, 0), pelvis=(0, 0, 70), chest=(0, 25, 0), neck=(30, 40, 0),
                          head=(20, 20, 0), tail1=(60, -60, 0), tail2=(0, -60, 0), tail3=(0, -50, 0)))
    add_pose(arm, "Sleep", [(1, sleep), (60, merge(sleep, P(chest=(-3, 25, 0)))), (120, sleep)])
    sprawl = P(pelvis_loc=(0, -0.13, 0), pelvis=(0, 0, 82), front_L=(-60, 0, 0), front_R=(-45, 0, 0),
               back_L=(-30, 0, 0), back_R=(20, 0, 0), neck=(-20, 0, -30), head=(0, 0, -20), tail1=(90, 0, 0))
    add_pose(arm, "Sprawl", [(1, sprawl), (60, merge(sprawl, P(tail3=(0, 30, 0)))), (120, sprawl)])
    petted = merge(sit, P(neck=(10, 0, 0), head=(-25, 0, 18), tail1=(-30, 0, 0), tail2=(-30, 0, 0), tail3=(-20, 0, 0)))
    add_pose(arm, "Petted", [(1, petted), (12, merge(petted, P(head=(-30, 0, -12)))), (24, petted)])
    export("cat", animations=True)


# --------------------------------------------------------------------------- furniture


def build_sofa(name="sofa", w=1.95):
    reset()
    fab = mat("SofaFabric", (0.85, 0.82, 0.78), 0.95)
    frame = mat("SofaFrame", (0.05, 0.05, 0.05), 0.4, metal=0.5)
    root = empty("Sofa")
    d = 0.92
    part("box", "Base", (w - 0.1, d - 0.05, 0.28), (0, 0, 0.2), material=fab, parent=root, bevel=0.02)
    part("box", "Seat", (w - 0.12, d - 0.2, 0.14), (0, -0.07, 0.4), material=fab, parent=root, bevel=0.05)
    part("box", "Back", (w - 0.12, 0.22, 0.5), (0, d / 2 - 0.14, 0.62), rot=(D(-10), 0, 0), material=fab,
         parent=root, bevel=0.06)
    for x in (-1, 1):
        part("box", f"Arm{x}", (0.05, d, 0.06), (x * (w / 2 - 0.02), 0, 0.62), material=frame, parent=root, bevel=0.02)
        for y in (-1, 1):
            part("box", f"Leg{x}{y}", (0.05, 0.05, 0.62), (x * (w / 2 - 0.02), y * (d / 2 - 0.03), 0.31),
                 material=frame, parent=root)
    tag = "Sofa" if name == "sofa" else "ShortSofa"
    empty(f"CatSpot_{tag}L", (-w * 0.28, -0.05, 0.47), parent=root)
    empty(f"CatSpot_{tag}R", (w * 0.28, -0.05, 0.47), parent=root)
    empty(f"CatSpot_{tag}Back", (0.2, 0.3, 0.86), parent=root)
    export(name)


def build_sofa_short(w=1.7):
    # the shorter sofa by the desk: a blue upholstered shell with soft arms, kept under a blanket against scratches
    reset()
    fab = mat("SofaFabric", (0.3, 0.3, 0.32), 0.95)       # the blanket (re-shaded in Godot)
    blue = mat("SofaBlue", (0.07, 0.13, 0.3), 0.9)
    root = empty("Sofa")
    d = 0.92
    arm = 0.22
    part("box", "Base", (w, d, 0.3), (0, 0, 0.19), material=blue, parent=root, bevel=0.03)
    part("box", "BackShell", (w, 0.2, 0.62), (0, d / 2 - 0.1, 0.5), material=blue, parent=root, bevel=0.05)
    for x in (-1, 1):
        part("box", f"Arm{x}", (arm, d, 0.58), (x * (w / 2 - arm / 2), 0, 0.33), material=blue, parent=root, bevel=0.09)
        # blanket draped over the arm: covers the top and the inside, the blue shows below and outside
        part("box", f"ArmCover{x}", (arm + 0.03, d - 0.1, 0.3), (x * (w / 2 - arm / 2 - 0.012), -0.02, 0.49), material=fab,
             parent=root, bevel=0.1)
        for y in (-1, 1):
            part("box", f"Foot{x}{y}", (0.06, 0.06, 0.05), (x * (w / 2 - 0.1), y * (d / 2 - 0.08), 0.025),
                 material=mat("SofaFoot", (0.03, 0.03, 0.03), 0.5), parent=root)
    inner = w - 2 * arm
    part("box", "Seat", (inner + 0.04, d - 0.2, 0.16), (0, -0.07, 0.4), material=fab, parent=root, bevel=0.06)
    part("box", "Back", (inner + 0.04, 0.24, 0.52), (0, d / 2 - 0.16, 0.63), rot=(D(-10), 0, 0), material=fab,
         parent=root, bevel=0.07)
    part("box", "BackTop", (w - 0.06, 0.26, 0.1), (0, d / 2 - 0.11, 0.83), material=fab, parent=root, bevel=0.045)
    part("box", "Skirt", (inner + 0.02, 0.03, 0.16), (0, -d / 2 + 0.005, 0.37), material=fab, parent=root, bevel=0.012)
    empty("CatSpot_ShortSofaL", (-inner * 0.27, -0.05, 0.49), parent=root)
    empty("CatSpot_ShortSofaR", (inner * 0.27, -0.05, 0.49), parent=root)
    empty("CatSpot_ShortSofaBack", (0.2, 0.33, 0.89), parent=root)
    export("sofa_short")


def build_armchair():
    reset()
    wood = mat("BentWood", (0.72, 0.55, 0.35), 0.5)
    cush = mat("ArmchairCushion", (0.6, 0.15, 0.1), 0.9)
    root = empty("Armchair")
    part("box", "Seat", (0.56, 0.6, 0.1), (0, -0.02, 0.38), rot=(D(-8), 0, 0), material=cush, parent=root, bevel=0.03)
    part("box", "Back", (0.54, 0.1, 0.62), (0, 0.33, 0.68), rot=(D(-20), 0, 0), material=cush, parent=root, bevel=0.04)
    for x in (-1, 1):
        # bent plywood side loop approximated by bars
        pts = [(x * 0.31, -0.4, 0.0), (x * 0.31, -0.32, 0.6), (x * 0.31, 0.25, 0.62), (x * 0.31, 0.45, 0.02),
               (x * 0.31, -0.4, 0.0)]
        for i in range(len(pts) - 1):
            bar_between(f"Side{x}_{i}", pts[i], pts[i + 1], 0.045, wood, parent=root, kind="box")
    empty("CatSpot_Armchair", (0, 0, 0.45), parent=root)
    export("armchair")


def build_dining_table():
    reset()
    cloth = mat("TableCloth", (0.05, 0.06, 0.1), 0.95)
    metal = mat("BlackMetal", (0.04, 0.04, 0.04), 0.4, metal=0.6)
    root = empty("DiningTable")
    w, d, h = 2.2, 0.9, 0.76
    part("box", "Top", (w, d, 0.04), (0, 0, h - 0.02), material=cloth, parent=root)
    part("box", "ClothDrop", (w + 0.06, d + 0.06, 0.2), (0, 0, h - 0.12), material=cloth, parent=root)
    for x in (-1, 1):
        part("box", f"LegA{x}", (0.04, 0.04, h - 0.04), (x * (w / 2 - 0.12), -d / 2 + 0.08, (h - 0.04) / 2),
             material=metal, parent=root)
        part("box", f"LegB{x}", (0.04, 0.04, h - 0.04), (x * (w / 2 - 0.12), d / 2 - 0.08, (h - 0.04) / 2),
             material=metal, parent=root)
        part("box", f"Foot{x}", (0.04, d - 0.12, 0.03), (x * (w / 2 - 0.12), 0, 0.015), material=metal, parent=root)
    # clutter from the photo: book, candle, a pink notebook
    part("box", "Book", (0.22, 0.15, 0.04), (-0.4, -0.2, h + 0.02), material=mat("Book", (0.35, 0.25, 0.2)), parent=root)
    part("box", "Notebook", (0.2, 0.15, 0.01), (-0.1, -0.25, h + 0.005), material=mat("Pink", (0.9, 0.3, 0.5)),
         parent=root)
    part("cyl", "Candle", (0.07, 0.07, 0.09), (0.15, -0.1, h + 0.045), material=mat("Candle", (0.9, 0.9, 0.95)),
         parent=root)
    part("sphere", "Vase", (0.18, 0.18, 0.2), (0.45, 0.15, h + 0.1), material=mat("Vase", (0.45, 0.32, 0.22)),
         parent=root)
    for i in range(9):
        a = i * 2.3
        part("ico", f"Rose{i}", (0.11, 0.11, 0.1), (0.45 + 0.08 * math.cos(a), 0.15 + 0.08 * math.sin(a), h + 0.32 + 0.03 * (i % 3)),
             material=mat("Roses", (0.85, 0.45, 0.55), 0.8), parent=root)
    part("cone", "Wrap", (0.34, 0.34, 0.32), (0.45, 0.15, h + 0.3), rot=(D(180), 0, 0),
         material=mat("Wrap", (0.95, 0.6, 0.7), 0.9), parent=root)
    empty("CatSpot_Table", (-0.3, 0.15, h + 0.01), parent=root)
    export("dining_table")


def build_chair():
    reset()
    metal = mat("BlackMetal", (0.04, 0.04, 0.04), 0.4, metal=0.6)
    seat = mat("ChairSeat", (0.12, 0.12, 0.13), 0.8)
    root = empty("Chair")
    part("box", "Seat", (0.44, 0.44, 0.05), (0, 0, 0.46), material=seat, parent=root, bevel=0.01)
    part("box", "Back", (0.42, 0.03, 0.36), (0, 0.21, 0.72), rot=(D(-6), 0, 0), material=seat, parent=root, bevel=0.01)
    for x in (-1, 1):
        for y in (-1, 1):
            part("box", f"Leg{x}{y}", (0.025, 0.025, 0.45), (x * 0.2, y * 0.2, 0.225), material=metal, parent=root)
    export("chair")


def build_desk():
    reset()
    black = mat("DeskBlack", (0.03, 0.03, 0.03), 0.5)
    metal = mat("BlackMetal", (0.04, 0.04, 0.04), 0.4, metal=0.6)
    root = empty("Desk")
    w, d, h = 1.4, 0.7, 0.74
    part("box", "Top", (w, d, 0.03), (0, 0, h - 0.015), material=black, parent=root, bevel=0.005)
    for x in (-1, 1):
        part("box", f"Leg{x}", (0.06, 0.06, h - 0.03), (x * (w / 2 - 0.08), 0, (h - 0.03) / 2), material=metal,
             parent=root)
        part("box", f"Foot{x}", (0.06, d - 0.05, 0.03), (x * (w / 2 - 0.08), 0, 0.015), material=metal, parent=root)
    # monitor with a forest wallpaper (emissive, recoloured by Godot if wanted)
    screen = mat("MonitorScreen", (0.2, 0.35, 0.2), 0.3, emit=(0.35, 0.45, 0.25), emit_strength=0.8)
    part("box", "MonitorStand", (0.2, 0.18, 0.02), (0, 0.18, h + 0.01), material=metal, parent=root)
    part("box", "MonitorNeck", (0.05, 0.03, 0.3), (0, 0.22, h + 0.15), material=metal, parent=root)
    part("box", "Monitor", (0.72, 0.03, 0.42), (0, 0.2, h + 0.38), material=black, parent=root)
    part("box", "MonitorScreen", (0.69, 0.005, 0.39), (0, 0.183, h + 0.38), material=screen, parent=root)
    # second laptop, open, static (the interactive one is its own asset)
    part("box", "Laptop2Base", (0.34, 0.24, 0.015), (-0.48, -0.08, h + 0.008), rot=(0, 0, D(12)),
         material=mat("SpaceGrey", (0.25, 0.25, 0.27), 0.4, metal=0.7), parent=root)
    lid = empty("Laptop2Hinge", (-0.455, 0.035, h + 0.015), rot=(D(-15), 0, D(12)), parent=root)
    part("box", "Laptop2Lid", (0.34, 0.008, 0.23), (0, 0, 0.115), material=MATS["SpaceGrey"], parent=lid)
    part("box", "Laptop2Screen", (0.32, 0.002, 0.21), (0, -0.005, 0.115), material=screen, parent=lid)
    # rattan lamp
    lamp = mat("Rattan", (0.85, 0.6, 0.35), 0.8, emit=(1.0, 0.6, 0.3), emit_strength=1.5)
    part("cyl", "Lamp", (0.2, 0.2, 0.32), (0.58, 0.2, h + 0.16), material=lamp, parent=root, segs=20)
    empty("LampLight", (0.58, 0.2, h + 0.2), parent=root)
    empty("CatSpot_Desk", (0.3, -0.08, h + 0.01), parent=root)
    export("desk")


def build_office_chair():
    reset()
    grey = mat("ChairGrey", (0.45, 0.45, 0.47), 0.9)
    metal = mat("BlackMetal", (0.04, 0.04, 0.04), 0.4, metal=0.6)
    root = empty("OfficeChair")
    part("box", "Seat", (0.48, 0.46, 0.07), (0, 0, 0.46), material=grey, parent=root, bevel=0.03)
    part("box", "Back", (0.44, 0.05, 0.42), (0, 0.24, 0.78), rot=(D(-10), 0, 0), material=grey, parent=root, bevel=0.03)
    part("cyl", "Post", (0.05, 0.05, 0.35), (0, 0, 0.25), material=metal, parent=root)
    for i in range(5):
        a = 2 * math.pi * i / 5
        bar_between(f"Spoke{i}", (0, 0, 0.07), (0.28 * math.cos(a), 0.28 * math.sin(a), 0.04), 0.035, metal,
                    parent=root, kind="box")
    # the t-shirt hanging over the back, as in the photo
    part("box", "Tshirt", (0.46, 0.12, 0.38), (0, 0.27, 0.72), rot=(D(-10), 0, 0),
         material=mat("TshirtGrey", (0.45, 0.47, 0.43), 0.95), parent=root, bevel=0.04)
    export("office_chair")


def build_laptop():
    reset()
    alu = mat("SpaceGrey", (0.25, 0.25, 0.27), 0.4, metal=0.7)
    keys = mat("Keys", (0.05, 0.05, 0.05), 0.6)
    screen = mat("LaptopScreen", (0.02, 0.02, 0.03), 0.3)
    root = empty("Laptop")
    part("box", "Base", (0.36, 0.25, 0.016), (0, 0, 0.008), material=alu, parent=root, bevel=0.003)
    part("box", "Keyboard", (0.3, 0.11, 0.002), (0, -0.01, 0.017), material=keys, parent=root)
    hinge = empty("Lid", (0, 0.125, 0.016), parent=root)  # rotation.x animates it (closed = flat)
    part("box", "LidShell", (0.36, 0.25, 0.008), (0, -0.125, 0.004), material=alu, parent=hinge, bevel=0.003)
    part("box", "Screen", (0.33, 0.21, 0.002), (0, -0.125, -0.0005), material=screen, parent=hinge)
    export("laptop")


def build_fridge():
    reset()
    black = mat("FridgeBlack", (0.04, 0.045, 0.05), 0.25, metal=0.3)
    inner = mat("FridgeInner", (0.92, 0.94, 0.95), 0.4)
    root = empty("Fridge")
    w, d, h = 0.91, 0.68, 1.78
    t = 0.05
    part("box", "BackWall", (w, t, h - 0.05), (0, d / 2 - t / 2, h / 2 + 0.025), material=black, parent=root)
    part("box", "Top", (w, d - 0.06, t), (0, 0.03, h - t / 2), material=black, parent=root)
    part("box", "Bottom", (w, d - 0.06, 0.08), (0, 0.03, 0.06), material=black, parent=root)
    for x in (-1, 1):
        part("box", f"Side{x}", (t, d - 0.06, h - 0.05), (x * (w / 2 - t / 2), 0.03, h / 2 + 0.025), material=black,
             parent=root)
    part("box", "Divider", (0.03, d - 0.08, h - 0.15), (-0.05, 0.03, h / 2 + 0.02), material=inner, parent=root)
    part("box", "Liner", (w - 0.1, 0.01, h - 0.2), (0, d / 2 - t - 0.01, h / 2), material=inner, parent=root)
    for i, z in enumerate((0.45, 0.8, 1.15, 1.45)):
        part("box", f"ShelfR{i}", (0.42, d - 0.15, 0.01), (0.2, 0.0, z), material=mat("Glass", (0.8, 0.9, 0.95), 0.05,
                                                                                         alpha=0.4), parent=root)
        part("box", f"ShelfL{i}", (0.33, d - 0.15, 0.01), (-0.25, 0.0, z), material=MATS["Glass"], parent=root)
    food = [((0.85, 0.2, 0.15), (0.15, 0.0, 0.5), (0.08, 0.08, 0.1)), ((0.95, 0.95, 0.9), (0.28, 0.05, 0.9), (0.08, 0.08, 0.22)),
            ((0.3, 0.6, 0.2), (0.08, 0.0, 0.86), (0.14, 0.12, 0.08)), ((0.95, 0.8, 0.3), (0.25, -0.05, 1.2), (0.12, 0.1, 0.07)),
            ((0.9, 0.5, 0.2), (-0.25, 0.0, 0.5), (0.2, 0.2, 0.08))]
    for i, (c, p, s) in enumerate(food):
        part("box", f"Food{i}", s, (p[0], p[1], p[2] + s[2] / 2), material=mat(f"Food{i}", c), parent=root, bevel=0.01)
    empty("FridgeLight", (0.1, 0.0, h - 0.2), parent=root)
    # doors: pivots on the outer front edges, rotation.z animates them
    gap = 0.004
    dl = empty("DoorL", (-w / 2, -d / 2, 0), parent=root)
    part("box", "DoorLPanel", (w / 2 - 0.05 - gap, 0.05, h - 0.03), ((w / 2 - 0.05) / 2, -0.025, h / 2),
         material=black, parent=dl, bevel=0.006)
    part("box", "Display", (0.06, 0.004, 0.15), (0.3, -0.052, 1.3), material=mat("Display", (0.8, 0.8, 0.8), 0.3,
                                                                                emit=(0.6, 0.6, 0.6)), parent=dl)
    dr = empty("DoorR", (w / 2, -d / 2, 0), parent=root)
    rw = w / 2 + 0.05 - gap
    part("box", "DoorRPanel", (rw, 0.05, h - 0.03), (-rw / 2, -0.025, h / 2), material=black, parent=dr, bevel=0.006)
    colors = [(0.9, 0.8, 0.5), (0.6, 0.7, 0.9), (0.95, 0.6, 0.4), (0.9, 0.9, 0.9), (0.8, 0.4, 0.8)]
    for i, (x, z) in enumerate(((-0.25, 1.6), (-0.18, 1.48), (-0.33, 1.45), (-0.12, 1.38), (-0.14, 1.12))):
        part("box", f"Magnet{i}", (0.07, 0.008, 0.08), (x, -0.054, z), material=mat(f"Magnet{i}", colors[i]), parent=dr)
    # the little cat figurine on top
    fig = mat("Figurine", (0.35, 0.25, 0.2), 0.5)
    part("sphere", "FigBody", (0.06, 0.07, 0.1), (-0.25, 0.0, h + 0.05), material=fig, parent=root)
    part("sphere", "FigHead", (0.05, 0.05, 0.05), (-0.25, -0.01, h + 0.12), material=fig, parent=root)
    empty("CatSpot_FridgeTop", (0.1, 0.0, h + 0.005), parent=root)
    export("fridge")


def build_kitchen():
    reset()
    grey = mat("KitchenGrey", (0.17, 0.18, 0.19), 0.7)
    marble = mat("Marble", (0.9, 0.9, 0.88), 0.25)
    black = mat("BlackMetal", (0.04, 0.04, 0.04), 0.4, metal=0.6)
    sinkm = mat("SinkBlack", (0.06, 0.06, 0.06), 0.3)
    root = empty("Kitchen")
    L, d, h = 2.45, 0.6, 0.9
    part("box", "Base", (L, d - 0.04, h - 0.1), (0, 0.02, (h - 0.1) / 2 + 0.1), material=grey, parent=root)
    part("box", "Plinth", (L, d - 0.1, 0.1), (0, 0.05, 0.05), material=black, parent=root)
    part("box", "Counter", (L, d + 0.02, 0.04), (0, 0, h - 0.02), material=marble, parent=root)
    # front details: door seams and handles
    for i, x in enumerate((-1.0, -0.55, 0.45, 0.95)):
        part("box", f"Handle{i}", (0.18, 0.02, 0.015), (x, -d / 2 + 0.005, h - 0.12), material=black, parent=root)
    for i, z in enumerate((0.2, 0.37, 0.54)):
        part("box", f"DrawerSeam{i}", (0.4, 0.004, 0.004), (-0.42, -d / 2 + 0.02, z), material=black, parent=root)
    part("box", "Oven", (0.58, 0.01, 0.58), (0.15, -d / 2 + 0.015, 0.47), material=mat("OvenGlass", (0.02, 0.02, 0.02), 0.1),
         parent=root)
    part("box", "OvenHandle", (0.45, 0.03, 0.02), (0.15, -d / 2 - 0.01, 0.73), material=MATS["BlackMetal"], parent=root)
    part("box", "Towel", (0.12, 0.02, 0.3), (0.0, -d / 2 - 0.02, 0.6), material=mat("Towel", (0.95, 0.95, 0.92)), parent=root)
    # sink + tap
    part("box", "Sink", (0.45, 0.4, 0.02), (-0.85, -0.02, h + 0.002), material=sinkm, parent=root)
    tap = empty("Tap", (-0.85, 0.2, h), parent=root)
    part("cyl", "TapBase", (0.05, 0.05, 0.06), (0, 0, 0.03), material=black, parent=tap)
    bar_between("TapNeck", (0, 0, 0.05), (0, 0, 0.32), 0.022, black, parent=tap)
    bar_between("TapSpout", (0, 0, 0.32), (0, -0.2, 0.3), 0.02, black, parent=tap)
    bar_between("TapLever", (0, 0, 0.12), (0.06, 0.02, 0.17), 0.012, black, parent=tap)
    empty("WaterOrigin", (0, -0.2, 0.29), parent=tap)
    # hob
    part("box", "Hob", (0.58, 0.5, 0.01), (0.15, 0.0, h + 0.005), material=MATS["OvenGlass"], parent=root)
    for x in (-0.13, 0.13):
        for y in (-0.12, 0.12):
            part("cyl", f"Burner{x}{y}", (0.09, 0.09, 0.015), (0.15 + x, y, h + 0.015), material=black, parent=root)
    # backsplash + upper cabinets + hood
    part("box", "Backsplash", (L, 0.02, 0.6), (0, d / 2 - 0.01, h + 0.3), material=marble, parent=root)
    part("box", "UpperLeft", (1.15, 0.35, 0.82), (-0.65, d / 2 - 0.175, h + 0.6 + 0.41), material=grey, parent=root)
    part("box", "UpperRight", (0.65, 0.35, 0.82), (0.9, d / 2 - 0.175, h + 0.6 + 0.41), material=grey, parent=root)
    part("box", "UpperMid", (0.6, 0.35, 0.4), (0.15, d / 2 - 0.175, h + 0.6 + 0.62), material=grey, parent=root)
    part("box", "Hood", (0.58, 0.03, 0.3), (0.15, 0.05, h + 0.65), rot=(D(35), 0, 0), material=MATS["OvenGlass"],
         parent=root)
    for i, x in enumerate((-1.08, -0.5, 0.15, 0.9)):
        part("box", f"UpperSeam{i}", (0.004, 0.004, 0.8), (x + 0.28, -0.05, h + 1.01), material=black, parent=root)
    # microwave, kettle, mug
    part("box", "Microwave", (0.45, 0.33, 0.26), (0.85, 0.08, h + 0.13), material=black, parent=root)
    part("cyl", "Kettle", (0.15, 0.15, 0.22), (1.12, 0.15, h + 0.11), material=mat("Steel", (0.7, 0.7, 0.72), 0.2, metal=1.0),
         parent=root)
    part("cyl", "Mug", (0.08, 0.08, 0.1), (-0.35, 0.1, h + 0.05), material=mat("MugWhite", (0.95, 0.95, 0.95)), parent=root)
    empty("CatSpot_Counter", (-0.4, 0.05, h + 0.01), parent=root)
    export("kitchen")


def build_shelf():
    reset()
    metal = mat("BlackMetal", (0.04, 0.04, 0.04), 0.4, metal=0.6)
    wood = mat("LightWood", (0.75, 0.55, 0.32), 0.6)
    root = empty("Shelf")
    w, d, h = 1.25, 0.4, 1.0
    for x in (-1, 1):
        for y in (-1, 1):
            part("box", f"Post{x}{y}", (0.025, 0.025, h), (x * (w / 2 - 0.0125), y * (d / 2 - 0.0125), h / 2),
                 material=metal, parent=root)
    for i, z in enumerate((0.15, 0.45, 0.72, h - 0.015)):
        part("box", f"Board{i}", (w, d, 0.025), (0, 0, z), material=wood, parent=root)
    steel = mat("Steel", (0.7, 0.7, 0.72), 0.2, metal=1.0)
    part("cyl", "Cooker", (0.3, 0.3, 0.28), (-0.15, 0.0, h + 0.14), material=steel, parent=root)
    part("cyl", "CookerLid", (0.3, 0.3, 0.06), (-0.15, 0.0, h + 0.3), material=metal, parent=root)
    part("box", "PinkBag", (0.28, 0.14, 0.32), (0.22, 0.0, h + 0.16), material=mat("PinkBag", (0.9, 0.2, 0.5), 0.9), parent=root)
    for i in range(2):
        part("cyl", f"Dumbbell{i}", (0.07, 0.07, 0.2), (-0.15 + 0.12 * i, -0.05, 0.2), rot=(0, D(90), 0),
             material=mat("Dumbbell", (0.6, 0.65, 0.65)), parent=root)
    export("shelf")


DARK_WOOD = (0.068, 0.033, 0.017)   # "#4a3324", shared by the chests, Sasha's desk and the tall cabinets


def _chest(root):
    """The rustic chest of drawers that stands in the hall and in the corridor: dark frame, two brown drawers over two black ones."""
    wood = mat("DresserWood", DARK_WOOD, 0.6)
    w, d, h = 1.0, 0.45, 0.88
    part("box", "Body", (w, d, h), (0, 0, h / 2), material=wood, parent=root, bevel=0.01)
    rustic = mat("DrawerRustic", (0.17, 0.09, 0.05), 0.7)
    black = mat("DrawerBlack", (0.025, 0.025, 0.03), 0.6)
    handle = mat("DrawerHandle", (0.02, 0.02, 0.02), 0.4, metal=0.5)
    dh = (h - 0.1) / 4
    for i in range(4):
        z = 0.06 + dh * (i + 0.5)
        part("box", f"Drawer{i}", (w - 0.06, 0.02, dh - 0.02), (0, -d / 2 - 0.005, z), material=black if i < 2 else rustic,
             parent=root, bevel=0.004)
        part("box", f"Handle{i}", (0.14, 0.02, 0.012), (0, -d / 2 - 0.025, z + 0.03), material=handle, parent=root)
    return w, d, h


def build_dresser_mirror():
    reset()
    root = empty("Dresser")
    _chest(root)
    part("box", "Toy", (0.14, 0.1, 0.16), (-0.3, 0, 0.88 + 0.08), material=mat("Toy", (0.45, 0.3, 0.22), 0.9), parent=root,
         bevel=0.03)
    part("box", "Lunchbox", (0.3, 0.18, 0.12), (0.25, 0, 0.88 + 0.06), material=mat("Bag", (0.08, 0.08, 0.08), 0.5),
         parent=root, bevel=0.03)
    empty("CatSpot_Chest", (-0.05, -0.05, 0.89), parent=root)
    export("dresser")

    reset()
    frame = mat("MirrorFrame", DARK_WOOD, 0.5)
    root = empty("Dresser")
    w, d, h = _chest(root)
    # mirror on the wall above. MirrorSurface faces -Y (into the room); Godot replaces its material.
    m = empty("Mirror", (0, d / 2 - 0.02, h + 0.2), parent=root)
    mw, mh = 0.95, 0.62
    part("box", "FrameTop", (mw + 0.08, 0.03, 0.04), (0, 0, mh + 0.02), material=frame, parent=m)
    part("box", "FrameBottom", (mw + 0.08, 0.03, 0.04), (0, 0, -0.02), material=frame, parent=m)
    for x in (-1, 1):
        part("box", f"FrameSide{x}", (0.04, 0.03, mh + 0.08), (x * (mw / 2 + 0.02), 0, mh / 2), material=frame, parent=m)
    part("box", "MirrorSurface", (mw, 0.004, mh), (0, -0.005, mh / 2), material=mat("MirrorGlass", (0.8, 0.85, 0.85),
                                                                                     0.05, metal=1.0), parent=m)
    # things on top, from the photo
    part("box", "Box1", (0.2, 0.12, 0.18), (0.2, 0, h + 0.09), material=mat("WhiteBox", (0.9, 0.9, 0.92)), parent=root)
    part("box", "Bag", (0.3, 0.15, 0.18), (-0.25, 0, h + 0.09), material=mat("Bag", (0.08, 0.08, 0.08), 0.5), parent=root)
    empty("CatSpot_Dresser", (0.25, -0.05, h + 0.01), parent=root)
    export("dresser_mirror")


def build_balcony_door():
    reset()
    wood = mat("WindowFrame", (0.25, 0.14, 0.08), 0.5)
    glass = mat("Glass", (0.75, 0.85, 0.9), 0.02, alpha=0.18)
    root = empty("BalconyDoor")
    W, H, fw = 1.56, 2.32, 0.07
    part("box", "FrameTop", (W, 0.1, fw), (0, 0, H - fw / 2), material=wood, parent=root)
    part("box", "FrameBottom", (W, 0.1, 0.04), (0, 0, 0.02), material=wood, parent=root)
    for x in (-1, 1):
        part("box", f"FrameSide{x}", (fw, 0.1, H), (x * (W / 2 - fw / 2), 0, H / 2), material=wood, parent=root)
    sw = (W - 2 * fw) / 2
    for side, x0, sgn in (("SashL", -W / 2 + fw, 1), ("SashR", W / 2 - fw, -1)):
        piv = empty(side, (x0, -0.02, 0.04), parent=root)  # rotation.z opens inward (into the room, -Y)
        cx = sgn * sw / 2
        sh = H - fw - 0.04
        part("box", side + "Top", (sw, 0.07, 0.09), (cx, 0, sh - 0.045), material=wood, parent=piv)
        part("box", side + "Bottom", (sw, 0.07, 0.12), (cx, 0, 0.06), material=wood, parent=piv)
        part("box", side + "Outer", (0.09, 0.07, sh), (sgn * 0.045, 0, sh / 2), material=wood, parent=piv)
        part("box", side + "Inner", (0.07, 0.07, sh), (sgn * (sw - 0.035), 0, sh / 2), material=wood, parent=piv)
        part("box", side + "Glass", (sw - 0.14, 0.01, sh - 0.2), (cx, 0, sh / 2 + 0.015), material=glass, parent=piv)
        if side == "SashR":
            part("box", "Handle", (0.025, 0.05, 0.16), (sgn * (sw - 0.04), -0.06, 1.05), material=wood, parent=piv)
    export("balcony_door")


def build_interior_door(tape=False):
    reset()
    white = mat("DoorWhite", (0.92, 0.92, 0.9), 0.5)
    black = mat("DoorFrame", (0.05, 0.05, 0.05), 0.5)
    root = empty("InteriorDoor")
    W, H = 0.8, 2.1
    part("box", "FrameTop", (W + 0.16, 0.14, 0.08), (0, 0, H + 0.04), material=black, parent=root)
    for x in (-1, 1):
        part("box", f"FrameSide{x}", (0.08, 0.14, H + 0.08), (x * (W / 2 + 0.04), 0, (H + 0.08) / 2), material=black,
             parent=root)
    leaf = empty("Leaf", (-W / 2, -0.03, 0), parent=root)
    part("box", "Panel", (W, 0.04, H), (W / 2, 0, H / 2), material=white, parent=leaf)
    part("box", "HandleBar", (0.13, 0.02, 0.02), (W - 0.12, -0.04, 1.0), material=black, parent=leaf)
    if tape:
        red = mat("WarningTape", (0.95, 0.25, 0.12), 0.6, emit=(0.2, 0.03, 0.0))
        part("box", "Tape1", (0.85, 0.005, 0.07), (W / 2, -0.025, 1.6), rot=(0, D(-22), 0), material=red, parent=leaf)
        part("box", "Tape2", (0.82, 0.005, 0.07), (W / 2, -0.025, 0.65), rot=(0, D(8), 0), material=red, parent=leaf)
    export("interior_door_tape" if tape else "interior_door")


def build_cat_trees():
    reset()
    ply = mat("Plywood", (0.45, 0.26, 0.12), 0.6)
    sisal = mat("Sisal", (0.78, 0.66, 0.48), 0.95)
    pillow = mat("CatPillow", (0.85, 0.55, 0.4), 0.9)
    carpet = mat("BrownCarpet", (0.35, 0.24, 0.17), 0.95)
    root = empty("CatTreeBoxes")

    def box_open(name, size, loc):
        w, d, h = size
        o = empty(name, loc, parent=root)
        part("box", name + "Top", (w, d, 0.02), (0, 0, h - 0.01), material=ply, parent=o)
        part("box", name + "Bot", (w, d, 0.02), (0, 0, 0.01), material=ply, parent=o)
        part("box", name + "Back", (w, 0.02, h), (0, d / 2 - 0.01, h / 2), material=ply, parent=o)
        for x in (-1, 1):
            part("box", name + f"Side{x}", (0.02, d, h), (x * (w / 2 - 0.01), 0, h / 2), material=ply, parent=o)
        for i in range(3):
            part("box", name + f"Slat{i}", (0.03, 0.02, h - 0.04), (-w / 2 + 0.1 + i * 0.07, -d / 2 + 0.01, h / 2),
                 material=ply, parent=o)
        part("box", name + "Pillow", (w - 0.06, d - 0.06, 0.06), (0, 0, 0.05), material=pillow, parent=o, bevel=0.02)
        return o

    part("box", "Plinth", (0.8, 0.45, 0.03), (0, 0, 0.015), material=ply, parent=root)
    box_open("Box1", (0.45, 0.4, 0.32), (0.12, 0, 0.03))
    box_open("Box2", (0.55, 0.4, 0.38), (-0.12, 0, 0.62))
    box_open("Box3", (0.5, 0.4, 0.38), (0.05, 0, 1.12))
    part("cyl", "Post1", (0.11, 0.11, 0.6), (-0.3, 0, 0.32), material=sisal, parent=root)
    part("cyl", "Post2", (0.09, 0.09, 0.78), (0.25, 0, 0.73), material=sisal, parent=root)
    part("box", "TopMat", (0.5, 0.4, 0.04), (0.05, 0, 1.52), material=mat("Fleece", (0.92, 0.9, 0.85), 0.95), parent=root,
         bevel=0.015)
    empty("CatSpot_TreeTop", (0.05, 0, 1.54), parent=root)
    empty("CatSpot_TreeBox", (-0.12, 0.0, 0.7), parent=root)
    export("cat_tree_boxes")

    reset()
    sisal = mat("Sisal", (0.78, 0.66, 0.48), 0.95)
    rattan = mat("Rattan", (0.78, 0.62, 0.4), 0.9)
    fleece = mat("Fleece", (0.92, 0.9, 0.85), 0.95)
    carpet = mat("BrownCarpet", (0.45, 0.3, 0.2), 0.95)
    root = empty("CatTreeBaskets")
    part("cyl", "Base", (0.6, 0.5, 0.03), (0, 0, 0.015), material=carpet, parent=root, segs=24)
    part("cyl", "PostA", (0.12, 0.12, 1.25), (-0.05, 0, 0.64), material=sisal, parent=root)
    part("cyl", "PostB", (0.1, 0.1, 0.62), (0.16, 0.05, 0.33), material=sisal, parent=root)
    part("cyl", "Platform", (0.42, 0.3, 0.04), (0.05, -0.03, 0.62), material=carpet, parent=root, segs=24)
    part("cyl", "Platform2", (0.36, 0.3, 0.04), (0.0, 0.0, 0.35), material=fleece, parent=root, segs=24)
    for name, loc, r in (("BasketTop", (-0.05, 0, 1.3), 0.5), ("BasketMid", (0.3, 0.0, 0.85), 0.4),
                         ("BasketLow", (0.35, -0.05, 0.32), 0.42)):
        part("cone", name, (r, r, 0.18), (loc[0], loc[1], loc[2] + 0.04), rot=(D(180), 0, 0), material=rattan, parent=root,
             segs=20)
        part("cyl", name + "Fleece", (r * 0.8, r * 0.8, 0.04), (loc[0], loc[1], loc[2] + 0.1), material=fleece, parent=root,
             segs=20)
        empty("CatSpot_" + name, (loc[0], loc[1], loc[2] + 0.12), parent=root)
    export("cat_tree_baskets")

    # the small one in the middle: a birch stool with a grey plush bed on top and sisal balls on rods
    reset()
    birch = mat("Birch", (0.82, 0.68, 0.46), 0.6)
    plush = mat("GreyPlush", (0.36, 0.33, 0.33), 1.0)
    sisal = mat("Sisal", (0.78, 0.66, 0.48), 0.95)
    rod = mat("WhiteRod", (0.9, 0.9, 0.9), 0.4)
    root = empty("CatStool")
    for x in (-1, 1):
        for y in (-1, 1):
            bar_between(f"Leg{x}{y}", (x * 0.23, y * 0.17, 0.0), (x * 0.17, y * 0.15, 0.5), 0.05, birch, parent=root,
                        kind="box")
        bar_between(f"Rail{x}", (x * 0.185, -0.16, 0.38), (x * 0.185, 0.16, 0.38), 0.04, birch, parent=root, kind="box")
    part("box", "Board", (0.44, 0.4, 0.03), (0, 0, 0.505), material=birch, parent=root)
    part("box", "Bed", (0.5, 0.46, 0.15), (0, 0, 0.59), material=plush, parent=root, bevel=0.06)
    part("box", "BedPad", (0.36, 0.32, 0.03), (0, 0, 0.66), material=mat("GreyPlushDark", (0.3, 0.27, 0.27), 1.0),
         parent=root, bevel=0.012)
    part("box", "LowShelf", (0.34, 0.3, 0.03), (0, 0, 0.13), material=plush, parent=root, bevel=0.01)
    for i, (bx, z) in enumerate(((-0.07, 0.31), (0.03, 0.09))):
        bar_between(f"Rod{i}", (-0.2, -0.15, z), (0.2, -0.15, z), 0.014, rod, parent=root)
        part("sphere", f"Ball{i}", (0.13, 0.13, 0.13), (bx, -0.15, z), material=sisal, parent=root)
    empty("CatSpot_Stool", (0, 0, 0.68), parent=root)
    export("cat_stool")


def build_chandelier():
    reset()
    gold = mat("Gold", (0.8, 0.6, 0.25), 0.3, metal=1.0)
    globe = mat("GlobeGlass", (1.0, 0.95, 0.85), 0.2, emit=(1.0, 0.9, 0.75), emit_strength=0.7)
    root = empty("Chandelier")
    bar_between("Rod", (0, 0, 0), (0, 0, -0.45), 0.02, gold, parent=root)
    part("cyl", "Hub", (0.1, 0.1, 0.08), (0, 0, -0.48), material=gold, parent=root)
    for i in range(8):
        a = 2 * math.pi * i / 8
        tip = (0.42 * math.cos(a), 0.42 * math.sin(a), -0.48 + (0.06 if i % 2 else -0.04))
        bar_between(f"Arm{i}", (0, 0, -0.48), tip, 0.025, gold, parent=root, kind="box")
        part("sphere", f"Globe{i}", (0.13, 0.13, 0.13), (tip[0], tip[1], tip[2] + 0.08), material=globe, parent=root)
    export("chandelier")

    reset()
    black = mat("BlackMetal", (0.04, 0.04, 0.04), 0.4, metal=0.6)
    bulb = mat("Bulb", (1, 1, 0.9), 0.2, emit=(1, 0.9, 0.7), emit_strength=3)
    root = empty("Pendant")
    bar_between("Cord", (0, 0, 0), (0, 0, -0.55), 0.01, black, parent=root)
    part("sphere", "Shade", (0.32, 0.32, 0.2), (0, 0, -0.62), material=black, parent=root)
    part("sphere", "Bulb", (0.08, 0.08, 0.08), (0, 0, -0.7), material=bulb, parent=root)
    export("pendant")


def build_misc():
    # treadmill
    reset()
    black = mat("TreadBlack", (0.05, 0.05, 0.05), 0.5)
    root = empty("Treadmill")
    part("box", "Deck", (0.6, 1.3, 0.1), (0, 0, 0.05), material=black, parent=root, bevel=0.02)
    part("box", "Belt", (0.48, 1.2, 0.005), (0, 0, 0.1), material=mat("Belt", (0.1, 0.1, 0.1), 0.9), parent=root)
    for x in (-1, 1):
        part("box", f"Upright{x}", (0.04, 0.04, 0.95), (x * 0.3, -0.6, 0.52), material=black, parent=root)
    part("box", "Bar", (0.64, 0.05, 0.05), (0, -0.6, 1.0), material=black, parent=root)
    # cat tunnel (bark print) lying on it
    bark = mat("Bark", (0.42, 0.37, 0.33), 0.9)
    part("cyl", "Tunnel1", (0.28, 0.28, 0.6), (0.02, 0.15, 0.25), rot=(D(90), 0, D(20)), material=bark, parent=root)
    part("cyl", "Tunnel2", (0.28, 0.28, 0.6), (0.0, -0.35, 0.25), rot=(D(90), 0, D(-25)), material=bark, parent=root)
    export("treadmill")

    reset()
    white = mat("RadiatorWhite", (0.95, 0.95, 0.95), 0.4)
    root = empty("Radiator")
    for i in range(10):
        part("box", f"Fin{i}", (0.07, 0.08, 0.55), (-0.33 + i * 0.075, 0, 0.35 + 0.275), material=white, parent=root,
             bevel=0.01)
    export("radiator")

    reset()
    root = empty("Rug")
    # the grey woolly blanket on the floor in front of the fridge
    part("box", "Rug", (1.8, 1.3, 0.03), (0, 0, 0.015), material=mat("Shag", (0.62, 0.64, 0.68), 1.0), parent=root,
         bevel=0.012)
    export("rug")

    reset()
    metal = mat("BlackMetal", (0.04, 0.04, 0.04), 0.4, metal=0.6)
    root = empty("ShoeRack")
    for i, z in enumerate((0.05, 0.3, 0.55, 0.8)):
        part("box", f"Rail{i}", (0.7, 0.3, 0.02), (0, 0, z), material=metal, parent=root)
        for j in range(4):
            c = [(0.1, 0.1, 0.1), (0.85, 0.85, 0.85), (0.5, 0.35, 0.25), (0.2, 0.2, 0.3)][(i + j) % 4]
            part("box", f"Shoe{i}{j}", (0.12, 0.26, 0.08), (-0.26 + j * 0.17, 0, z + 0.05), material=mat(f"Shoe{(i + j) % 4}", c),
                 parent=root, bevel=0.02)
    for x in (-1, 1):
        part("box", f"Side{x}", (0.02, 0.3, 0.85), (x * 0.35, 0, 0.425), material=metal, parent=root)
    export("shoe_rack")

    reset()
    white = mat("Molding", (0.97, 0.97, 0.95), 0.5)
    root = empty("MoldingFrame")
    w, h, t = 0.62, 0.95, 0.035
    part("box", "Top", (w, 0.025, t), (0, 0, h), material=white, parent=root)
    part("box", "Bottom", (w, 0.025, t), (0, 0, 0), material=white, parent=root)
    for x in (-1, 1):
        part("box", f"Side{x}", (t, 0.025, h), (x * w / 2, 0, h / 2), material=white, parent=root)
        for z in (0, h):
            part("sphere", f"Curl{x}{z}", (0.1, 0.03, 0.1), (x * w / 2, 0, z), material=white, parent=root)
    export("molding_frame")

    reset()
    root = empty("CatBowl")
    part("cyl", "Bowl", (0.18, 0.18, 0.05), (0, 0, 0.025), material=mat("Steel", (0.75, 0.75, 0.78), 0.2, metal=1.0),
         parent=root, segs=20)
    part("cyl", "Food", (0.14, 0.14, 0.02), (0, 0, 0.04), material=mat("Kibble", (0.45, 0.28, 0.15), 0.9), parent=root)
    export("cat_bowl")

    reset()
    root = empty("WaterBowl")
    part("cyl", "Bowl", (0.2, 0.2, 0.06), (0, 0, 0.03), material=mat("Steel", (0.75, 0.75, 0.78), 0.2, metal=1.0),
         parent=root, segs=20)
    part("cyl", "Water", (0.16, 0.16, 0.02), (0, 0, 0.05), material=mat("Water", (0.35, 0.55, 0.75), 0.05), parent=root,
         segs=20)
    export("water_bowl")

    # what stands on the long, thin radiator box next to the computer desk: bamboo in a vase, books, candles, a tiny bowl
    # (the box is 0.8 long and 0.22 deep; X runs along it, toward the desk)
    reset()
    root = empty("LedgeItems")
    glass = mat("VaseGlass", (0.55, 0.7, 0.62), 0.08, alpha=0.55)
    green = mat("Bamboo", (0.33, 0.55, 0.2), 0.6)
    leaf = mat("BambooLeaf", (0.2, 0.45, 0.15), 0.7)
    vx = -0.27
    part("cyl", "Vase", (0.11, 0.11, 0.3), (vx, 0.0, 0.15), material=glass, parent=root, segs=16)
    for i, (dx, dy, hgt) in enumerate(((0.0, 0.0, 0.85), (0.03, 0.02, 0.7), (-0.03, 0.01, 0.62), (0.01, -0.03, 0.75),
                                       (-0.01, 0.03, 0.55))):
        base = Vector((vx + dx * 0.6, dy * 0.6, 0.02))
        tip = Vector((vx + dx * 3.0, dy * 3.0, hgt))
        bar_between(f"Stalk{i}", base, tip, 0.016, green, parent=root)
        for k in range(3):
            c = base.lerp(tip, 0.55 + 0.2 * k)
            part("sphere", f"Leaf{i}{k}", (0.16, 0.035, 0.012), (c.x + 0.05 * (1 if k % 2 else -1), c.y, c.z),
                 rot=(0, D(35 if k % 2 else -35), D(40 * i)), material=leaf, parent=root, segs=8)
    for i, (col, wd) in enumerate((((0.5, 0.15, 0.12), 0.21), ((0.15, 0.25, 0.4), 0.19), ((0.85, 0.8, 0.7), 0.2),
                                   ((0.2, 0.2, 0.22), 0.17))):
        part("box", f"Book{i}", (wd, 0.14, 0.03), (-0.02, 0.01, 0.015 + i * 0.031), rot=(0, 0, D(-5 + 4 * i)),
             material=mat(f"LedgeBook{i}", col, 0.8), parent=root)
    wax = mat("Wax", (0.93, 0.9, 0.82), 0.6)
    flame = mat("Flame", (1.0, 0.8, 0.4), 0.3, emit=(1.0, 0.7, 0.3), emit_strength=2.0)
    for i, (cx, cy, ch, cr) in enumerate(((0.16, 0.03, 0.1, 0.05), (0.22, -0.04, 0.06, 0.06), (0.14, -0.05, 0.04, 0.04))):
        part("cyl", f"Candle{i}", (cr, cr, ch), (cx, cy, ch / 2), material=wax, parent=root, segs=12)
        part("sphere", f"Flame{i}", (0.012, 0.012, 0.022), (cx, cy, ch + 0.012), material=flame, parent=root, segs=8)
    part("cyl", "TinyBowl", (0.09, 0.09, 0.03), (0.33, 0.0, 0.015), material=mat("Steel", (0.75, 0.75, 0.78), 0.2, metal=1.0),
         parent=root, segs=16)
    part("cyl", "TinyWater", (0.07, 0.07, 0.01), (0.33, 0.0, 0.027), material=mat("Water", (0.35, 0.55, 0.75), 0.05),
         parent=root, segs=16)
    export("ledge_items")

    # robot vacuum on its dock (the dock's back is at +Y, against the wall)
    reset()
    root = empty("Roomba")
    dark = mat("RobotDark", (0.05, 0.05, 0.06), 0.4)
    part("box", "Dock", (0.16, 0.08, 0.12), (0, 0.0, 0.06), material=dark, parent=root, bevel=0.01)
    part("box", "DockPlate", (0.2, 0.14, 0.01), (0, -0.09, 0.005), material=dark, parent=root)
    part("cyl", "Robot", (0.34, 0.34, 0.085), (0, -0.22, 0.05), material=mat("RobotBody", (0.12, 0.12, 0.13), 0.35),
         parent=root, segs=28)
    part("cyl", "RobotTop", (0.24, 0.24, 0.01), (0, -0.22, 0.095), material=mat("RobotTop", (0.3, 0.3, 0.32), 0.25, metal=0.6),
         parent=root, segs=28)
    part("cyl", "Button", (0.05, 0.05, 0.012), (0, -0.22, 0.1), material=mat("RobotLed", (0.2, 0.9, 0.4), 0.3,
         emit=(0.1, 0.8, 0.3), emit_strength=1.5), parent=root, segs=12)
    export("roomba")

    # cushion shaped like a cat's face; fur, muzzle and stripes are recoloured per pillow in Godot
    reset()
    root = empty("CatPillow")
    tilt = empty("Tilt", (0, 0, 0), rot=(D(12), 0, 0), parent=root)   # leans back against the sofa
    fur = mat("PillowFur", (0.05, 0.05, 0.05), 0.95)
    muzzle = mat("PillowMuzzle", (0.9, 0.9, 0.88), 0.95)
    stripe = mat("PillowStripe", (0.02, 0.02, 0.02), 0.95)
    eye = mat("PillowEye", (0.85, 0.8, 0.3), 0.5)
    black = mat("PillowBlack", (0.01, 0.01, 0.01), 0.6)
    part("sphere", "Head", (0.52, 0.15, 0.44), (0, 0, 0.22), material=fur, parent=tilt, segs=20)
    for x in (-1, 1):
        part("cone", f"Ear{x}", (0.17, 0.07, 0.19), (x * 0.17, 0, 0.43), rot=(0, D(x * 14), 0), material=fur, parent=tilt,
             segs=10)
        part("sphere", f"Eye{x}", (0.09, 0.02, 0.07), (x * 0.105, -0.064, 0.27), material=eye, parent=tilt, segs=12)
        part("sphere", f"Pupil{x}", (0.022, 0.024, 0.06), (x * 0.105, -0.068, 0.27), material=black, parent=tilt, segs=8)
        for k in range(3):
            part("box", f"Whisker{x}{k}", (0.13, 0.004, 0.004), (x * 0.16, -0.066, 0.13 + 0.02 * k),
                 rot=(0, D(x * (-10 + 10 * k)), 0), material=muzzle, parent=tilt)
    part("sphere", "Muzzle", (0.24, 0.05, 0.17), (0, -0.052, 0.14), material=muzzle, parent=tilt, segs=14)
    part("sphere", "Nose", (0.045, 0.02, 0.03), (0, -0.078, 0.185), material=mat("PillowNose", (0.85, 0.5, 0.5), 0.6),
         parent=tilt, segs=8)
    for i, x in enumerate((-0.06, 0.0, 0.06)):
        part("box", f"Stripe{i}", (0.022, 0.012, 0.1), (x, -0.058 + abs(x) * 0.12, 0.375), material=stripe, parent=tilt)
    export("cat_pillow")


def build_bedroom():
    # bed: low platform, wood headboard with a grey upholstered panel, teddy blanket over a blue sheet
    reset()
    wood = mat("BedWood", (0.3, 0.2, 0.13), 0.6)
    root = empty("Bed")
    w, L = 1.7, 2.1
    part("box", "Platform", (w + 0.04, L + 0.04, 0.22), (0, 0, 0.13), material=wood, parent=root, bevel=0.01)
    part("box", "Mattress", (w - 0.04, L - 0.1, 0.2), (0, 0, 0.34), material=mat("Sheet", (0.92, 0.92, 0.9), 0.9),
         parent=root, bevel=0.04)
    part("box", "BlueSheet", (w + 0.02, 1.95, 0.05), (0, -0.04, 0.435), material=mat("BlueSheet", (0.25, 0.37, 0.5), 0.95),
         parent=root, bevel=0.02)
    part("box", "Blanket", (w + 0.06, 1.5, 0.06), (0, -0.3, 0.46), material=mat("TeddyBlanket", (0.72, 0.68, 0.6), 1.0),
         parent=root, bevel=0.025)
    for x in (-0.42, 0.42):
        part("box", f"Pillow{x}", (0.66, 0.4, 0.12), (x, 0.78, 0.5), rot=(D(8), 0, 0),
             material=mat("Pillow", (0.78, 0.66, 0.78), 0.9), parent=root, bevel=0.05)
    part("box", "Headboard", (w + 0.2, 0.06, 1.05), (0, L / 2 + 0.05, 0.525), material=wood, parent=root, bevel=0.01)
    for i in range(4):
        part("box", f"Pad{i}", (0.39, 0.05, 0.42), (-0.6 + i * 0.4, L / 2 + 0.01, 0.76),
             material=mat("HeadboardPad", (0.22, 0.23, 0.26), 0.95), parent=root, bevel=0.02)
    empty("CatSpot_BedFoot", (-0.45, -0.6, 0.5), parent=root)
    empty("CatSpot_BedMiddle", (0.4, 0.0, 0.5), parent=root)
    export("bed")

    # corner bathtub: two straight sides against the walls (the corner is at back-left), a bowed front, hollow basin
    reset()
    acrylic = mat("Acrylic", (0.96, 0.96, 0.97), 0.12)
    root = empty("Bathtub")
    S, H = 0.75, 0.6
    pts = [(-S, -S), (-S + 0.5, -S)]
    for i in range(1, 16):                       # the bowed front, centre (-0.25, 0.25), radius 1
        a = math.radians(-90 + 90 * i / 16)
        pts.append((-0.25 + math.cos(a), 0.25 + math.sin(a)))
    pts += [(S, S - 0.5), (S, S), (-S, S)]
    rim = inset_loop(pts, 0.09)
    floor = inset_loop(pts, 0.27)
    bm = bmesh.new()
    n = len(pts)
    rings = []
    for loop, z in ((pts, 0.0), (pts, H), (rim, H), (floor, 0.17)):
        rings.append([bm.verts.new((x, y, z)) for x, y in loop])
    for r in range(3):
        for i in range(n):
            j = (i + 1) % n
            f = bm.faces.new((rings[r][i], rings[r][j], rings[r + 1][j], rings[r + 1][i]))
            f.smooth = r != 1                      # flat rim, smooth walls
    bm.faces.new(rings[3])
    bm.edges.ensure_lookup_table()
    sharp = [e for e in bm.edges if all(v in rings[1] for v in e.verts) or all(v in rings[2] for v in e.verts)
             or all(v in rings[3] for v in e.verts)]
    bmesh.ops.split_edges(bm, edges=sharp)
    mesh_object("Tub", bm, acrylic, root)
    chrome = mat("Chrome", (0.8, 0.8, 0.82), 0.15, metal=1.0)
    bar_between("TapNeck", (-0.1, S - 0.05, H), (-0.1, S - 0.05, H + 0.07), 0.035, chrome, parent=root)
    bar_between("Spout", (-0.1, S - 0.05, H + 0.06), (-0.1, S - 0.17, H + 0.05), 0.03, chrome, parent=root)
    for x in (-0.22, 0.02):
        part("cyl", f"Knob{x}", (0.045, 0.045, 0.03), (x, S - 0.05, H + 0.015), material=chrome, parent=root, segs=12)
    part("sphere", "ShowerHead", (0.1, 0.1, 0.03), (-0.45, S - 0.05, H + 0.02), material=acrylic, parent=root)
    bar_between("ShowerHandle", (-0.45, S - 0.05, H + 0.015), (-0.62, S - 0.04, H + 0.015), 0.025, acrylic, parent=root)
    empty("CatSpot_Bathtub", (0.0, 0.05, 0.19), parent=root)
    export("bathtub")

    # vanity with sink, tap and a mirror
    reset()
    cab = mat("VanityWhite", (0.86, 0.86, 0.84), 0.5)
    chrome = mat("Chrome", (0.8, 0.8, 0.82), 0.15, metal=1.0)
    root = empty("Vanity")
    part("box", "Cabinet", (0.9, 0.46, 0.78), (0, 0, 0.42), material=cab, parent=root, bevel=0.01)
    part("box", "Top", (0.94, 0.5, 0.06), (0, 0, 0.84), material=mat("Ceramic", (0.97, 0.97, 0.97), 0.1), parent=root,
         bevel=0.01)
    part("box", "Basin", (0.6, 0.32, 0.01), (0, -0.03, 0.873), material=mat("TubInside", (0.8, 0.84, 0.88), 0.1), parent=root)
    part("box", "Seam", (0.005, 0.005, 0.7), (0, -0.232, 0.42), material=mat("Line", (0.5, 0.5, 0.5)), parent=root)
    bar_between("TapNeck", (0, 0.18, 0.87), (0, 0.18, 1.0), 0.03, chrome, parent=root)
    bar_between("TapSpout", (0, 0.18, 0.99), (0, 0.06, 0.97), 0.025, chrome, parent=root)
    part("box", "Mirror", (0.9, 0.01, 0.8), (0, 0.24, 1.55), material=mat("MirrorGlass", (0.8, 0.85, 0.85), 0.03, metal=1.0),
         parent=root)
    part("cyl", "Soap", (0.08, 0.08, 0.12), (0.33, 0.12, 0.93), material=mat("Soap", (0.9, 0.9, 0.95)), parent=root)
    export("vanity")

    # the kittens' enclosure: an eight-sided fabric playpen with mesh sides
    reset()
    root = empty("Playpen")
    trim = mat("PenTrim", (0.5, 0.51, 0.55), 0.9)
    mesh = mat("PenMesh", (0.06, 0.06, 0.07), 0.9, alpha=0.45)
    for i in range(8):  # thin side panels, so the pen is hollow and its top is open
        a = math.radians(i * 45 + 22.5)
        part("box", "Mesh%d" % i, (0.375, 0.008, 0.42), (0.452 * math.cos(a), 0.452 * math.sin(a), 0.31),
             rot=(0, 0, a + math.pi / 2), material=mesh, parent=root)
    part("cyl", "Bottom", (1.0, 1.0, 0.1), (0, 0, 0.05), material=trim, parent=root, segs=8, smooth=False)
    for i in range(8):
        a = math.radians(i * 45 + 22.5)
        part("box", "TopBand%d" % i, (0.4, 0.035, 0.07), (0.455 * math.cos(a), 0.455 * math.sin(a), 0.555),
             rot=(0, 0, a + math.pi / 2), material=trim, parent=root)
    part("box", "FrontPanel", (0.37, 0.012, 0.3), (0, -0.458, 0.25), material=mat("PenLight", (0.8, 0.81, 0.84), 0.9),
         parent=root)
    part("box", "Pocket", (0.26, 0.02, 0.14), (0.04, -0.468, 0.17), material=mat("PenBlue", (0.3, 0.42, 0.6), 0.9), parent=root)
    part("box", "Tray", (0.3, 0.22, 0.06), (0.15, 0.15, 0.13), material=mat("TrayRed", (0.75, 0.15, 0.2), 0.6), parent=root)
    part("box", "Mat", (0.6, 0.5, 0.02), (-0.1, -0.05, 0.11), material=mat("PenMat", (0.85, 0.8, 0.7), 1.0), parent=root)
    export("playpen")


BUILDERS = {
    "denis": build_denis,
    "cat": build_cat,
    "sofa": lambda: (build_sofa(), build_sofa_short()),
    "armchair": build_armchair,
    "dining_table": build_dining_table,
    "chair": build_chair,
    "desk": build_desk,
    "office_chair": build_office_chair,
    "laptop": build_laptop,
    "fridge": build_fridge,
    "kitchen": build_kitchen,
    "shelf": build_shelf,
    "dresser_mirror": build_dresser_mirror,
    "balcony_door": build_balcony_door,
    "interior_door": lambda: (build_interior_door(False), build_interior_door(True)),
    "cat_trees": build_cat_trees,
    "lights": build_chandelier,
    "misc": build_misc,
    "bedroom": build_bedroom,
}

if __name__ == "__main__":
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    names = argv or list(BUILDERS)
    for n in names:
        print("==", n)
        BUILDERS[n]()
