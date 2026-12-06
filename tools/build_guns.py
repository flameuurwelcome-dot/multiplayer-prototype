"""Build the game's guns in Blender: models, UVs and baked PBR textures.

Run from the project folder (Blender 4.2 or newer, tested with 5.3):
    blender -b --factory-startup --python tools/build_guns.py -- [preview folder] [gun,gun]

For every gun it writes assets/guns/<id>.glb (meshes and marker nodes, no materials)
and <id>_albedo.png, <id>_orm.png (occlusion, roughness, metal) and <id>_normal.png.
"admin" is a repaint of the pistol: it writes admin_albedo.png only, so build the pistol first.
guns.gd builds the materials from those textures. With a preview folder it also
renders <id>.png there so the result can be checked without starting the game.

Every gun is modelled in metres with the barrel along +Y and up along +Z (glTF turns
that into Godot's -Z forward). The origin is the middle of the shooting hand's grip.
Moving parts are separate nodes (Slide, Pump, Bolt, Magazine, Trigger) and empty nodes
mark the muzzle, the sight line, the support hand and the ejection port.
"""
import math
import os
import sys

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "assets", "guns")
ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
PREVIEW = ARGS[0] if ARGS and ARGS[0] != "-" else ""
ONLY = ARGS[1].split(",") if len(ARGS) > 1 else []

# ---------------------------------------------------------------------------
# Geometry helpers
# ---------------------------------------------------------------------------


def _point(axis, a, u, v):
    # A point on a plane across `axis` at position a, with in-plane coordinates (u, v).
    if axis == "x":
        return (a, u, v)  # side profile: u = forward (y), v = up (z)
    if axis == "y":
        return (u, a, v)  # cross-section: u = right (x), v = up (z)
    return (u, v, a)  # top view: u = right (x), v = forward (y)


def add_prism(bm, pts, axis, a0, a1):
    """A flat outline (list of (u, v)) pushed from a0 to a1 along axis."""
    low = [bm.verts.new(_point(axis, a0, u, v)) for u, v in pts]
    high = [bm.verts.new(_point(axis, a1, u, v)) for u, v in pts]
    bm.faces.new(low)
    bm.faces.new(list(reversed(high)))
    for i in range(len(pts)):
        j = (i + 1) % len(pts)
        bm.faces.new((low[i], low[j], high[j], high[i]))


def add_cylinder(bm, axis, center, a0, a1, r0, r1=None, segs=32, ru=None, rv=None):
    """A cylinder or cone along axis through center (u, v). ru/rv squash it into an oval."""
    r1 = r0 if r1 is None else r1
    rings = []
    for a, r in ((a0, r0), (a1, r1)):
        ring = []
        for i in range(segs):
            t = math.tau * i / segs
            su = (ru / r0 if ru else 1.0)
            sv = (rv / r0 if rv else 1.0)
            ring.append(bm.verts.new(_point(axis, a, center[0] + math.cos(t) * r * su, center[1] + math.sin(t) * r * sv)))
        rings.append(ring)
    bm.faces.new(rings[0])
    bm.faces.new(list(reversed(rings[1])))
    for i in range(segs):
        j = (i + 1) % segs
        bm.faces.new((rings[0][i], rings[0][j], rings[1][j], rings[1][i]))


def add_lathe(bm, axis, center, profile, segs=32):
    """One closed solid of revolution through (position along axis, radius) pairs."""
    rings = [[bm.verts.new(_point(axis, a, center[0] + math.cos(math.tau * i / segs) * r,
            center[1] + math.sin(math.tau * i / segs) * r)) for i in range(segs)] for a, r in profile]
    bm.faces.new(rings[0])
    bm.faces.new(list(reversed(rings[-1])))
    for low, high in zip(rings, rings[1:]):
        for i in range(segs):
            j = (i + 1) % segs
            bm.faces.new((low[i], low[j], high[j], high[i]))


def add_tube(bm, axis, center, a0, a1, r_out, r_in, segs=32):
    """A hollow pipe."""
    rings = []
    for a in (a0, a1):
        for r in (r_out, r_in):
            rings.append([bm.verts.new(_point(axis, a, center[0] + math.cos(math.tau * i / segs) * r,
                    center[1] + math.sin(math.tau * i / segs) * r)) for i in range(segs)])
    o0, i0, o1, i1 = rings
    for i in range(segs):
        j = (i + 1) % segs
        bm.faces.new((o0[i], o0[j], o1[j], o1[i]))  # outside
        bm.faces.new((i0[j], i0[i], i1[i], i1[j]))  # inside
        bm.faces.new((o0[j], o0[i], i0[i], i0[j]))  # back ring
        bm.faces.new((o1[i], o1[j], i1[j], i1[i]))  # front ring


def add_box(bm, lo, hi):
    add_prism(bm, [(lo[1], lo[2]), (hi[1], lo[2]), (hi[1], hi[2]), (lo[1], hi[2])], "x", lo[0], hi[0])


def add_sphere(bm, center, radius, segs=16):
    bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=segs // 2, radius=radius,
            matrix=Matrix.Translation(center))


def arc(cy, cz, r, a0, a1, steps):
    """Points on a circle in the (y, z) plane, angles in degrees."""
    return [(cy + r * math.cos(math.radians(a0 + (a1 - a0) * i / steps)),
            cz + r * math.sin(math.radians(a0 + (a1 - a0) * i / steps))) for i in range(steps + 1)]


class Gun:
    def __init__(self, gun_id, texture_size):
        self.id = gun_id
        self.size = texture_size
        self.parts = {}  # node name -> list of objects to join
        self.markers = {}  # empty name -> position
        self.pivots = {}  # node name -> pivot position (origin of that node)
        self.cutters = bpy.data.collections.new(gun_id + "_cutters")
        bpy.context.scene.collection.children.link(self.cutters)
        self.origin = Vector()
        self.albedo_only = False  # a repaint of another gun: same model, new colour map

    def shape(self, part, material, build, bevel=0.0006, segs=2, angle=32, cut=None, weighted=True):
        """Make one object from build(bm), cut by the cutter shapes from cut(bm), bevelled."""
        bm = bmesh.new()
        build(bm)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        mesh = bpy.data.meshes.new(part)
        bm.to_mesh(mesh)
        bm.free()
        for polygon in mesh.polygons:
            polygon.use_smooth = True
        obj = bpy.data.objects.new(part, mesh)
        bpy.context.scene.collection.objects.link(obj)
        mesh.materials.append(material)
        if cut:
            cbm = bmesh.new()
            cut(cbm)
            bmesh.ops.recalc_face_normals(cbm, faces=cbm.faces)
            cmesh = bpy.data.meshes.new(part + "_cut")
            cbm.to_mesh(cmesh)
            cbm.free()
            cmesh.materials.append(material)
            cutter = bpy.data.objects.new(part + "_cut", cmesh)
            self.cutters.objects.link(cutter)
            cutter.hide_render = True
            boolean = obj.modifiers.new("cut", "BOOLEAN")
            boolean.operation = "DIFFERENCE"
            boolean.solver = "EXACT"
            boolean.material_mode = "INDEX"
            boolean.object = cutter
        if bevel > 0.0:
            bev = obj.modifiers.new("bevel", "BEVEL")
            bev.width = bevel
            bev.segments = segs
            bev.limit_method = "ANGLE"
            bev.angle_limit = math.radians(angle)
            bev.use_clamp_overlap = True
        if weighted:
            wn = obj.modifiers.new("normals", "WEIGHTED_NORMAL")
            wn.mode = "FACE_AREA"
            wn.weight = 50
            wn.keep_sharp = True
        self.parts.setdefault(part, []).append(obj)
        return obj

    def finish(self):
        """Apply modifiers, join each part, unwrap, bake, recentre and export."""
        bpy.ops.object.select_all(action="DESELECT")
        objects = [o for objs in self.parts.values() for o in objs]
        for o in objects:
            o.select_set(True)
        bpy.context.view_layer.objects.active = objects[0]
        bpy.ops.object.convert(target="MESH")
        for cutter in list(self.cutters.objects):
            bpy.data.objects.remove(cutter)
        joined = {}
        for name, objs in self.parts.items():
            bpy.ops.object.select_all(action="DESELECT")
            for o in objs:
                o.select_set(True)
            bpy.context.view_layer.objects.active = objs[0]
            if len(objs) > 1:
                bpy.ops.object.join()
            obj = bpy.context.view_layer.objects.active
            obj.name = name
            obj.data.name = name
            joined[name] = obj
        self.objects = joined
        unwrap(list(joined.values()))
        textures = bake(self, list(joined.values()))
        # Recentre on the grip and give moving parts their pivots.
        for name, obj in joined.items():
            pivot = Vector(self.pivots.get(name, self.origin))
            obj.data.transform(Matrix.Translation(-pivot))
            obj.location = pivot - self.origin
        empties = []
        for name, where in self.markers.items():
            empty = bpy.data.objects.new(name, None)
            empty.location = Vector(where) - self.origin
            bpy.context.scene.collection.objects.link(empty)
            empties.append(empty)
        if PREVIEW:
            render_preview(self, list(joined.values()), textures)
        if self.albedo_only:
            print("GUN", self.id, "repaint of", self.albedo_only)
            return
        bpy.ops.object.select_all(action="DESELECT")
        for o in list(joined.values()) + empties:
            o.select_set(True)
        bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, self.id + ".glb"), export_format="GLB",
                use_selection=True, export_materials="PLACEHOLDER", export_texcoords=True,
                export_normals=True, export_yup=True, export_apply=False, export_animations=False,
                export_cameras=False, export_lights=False, export_extras=False)
        print("GUN", self.id, "parts", list(joined), "markers", list(self.markers))


# ---------------------------------------------------------------------------
# Materials: procedural shaders that get baked into the textures
# ---------------------------------------------------------------------------


class Shader:
    """A node tree with known colour/roughness/metal/normal sockets for baking."""

    def __init__(self, name):
        self.mat = bpy.data.materials.new(name)
        self.mat.use_nodes = True
        self.tree = self.mat.node_tree
        self.tree.nodes.clear()
        self.output = self.node("ShaderNodeOutputMaterial")
        self.bsdf = self.node("ShaderNodeBsdfPrincipled")
        self.link(self.bsdf.outputs["BSDF"], self.output.inputs["Surface"])
        self.color = self.roughness = self.metal = None
        self.coords = self.node("ShaderNodeTexCoord").outputs["Object"]

    def node(self, kind, **settings):
        n = self.tree.nodes.new(kind)
        for key, value in settings.items():
            setattr(n, key, value)
        return n

    def link(self, a, b):
        self.tree.links.new(a, b)

    def value(self, v):
        n = self.node("ShaderNodeValue")
        n.outputs[0].default_value = v
        return n.outputs[0]

    def rgb(self, c):
        n = self.node("ShaderNodeRGB")
        n.outputs[0].default_value = (c[0], c[1], c[2], 1.0)
        return n.outputs[0]

    def _in(self, socket_or_value):
        if isinstance(socket_or_value, (int, float)):
            return self.value(float(socket_or_value))
        if isinstance(socket_or_value, tuple):
            return self.rgb(socket_or_value)
        return socket_or_value

    def math(self, op, a, b=0.0, clamp=False):
        n = self.node("ShaderNodeMath", operation=op, use_clamp=clamp)
        self.link(self._in(a), n.inputs[0])
        self.link(self._in(b), n.inputs[1])
        return n.outputs[0]

    def mix(self, factor, a, b, color=False):
        n = self.node("ShaderNodeMix", data_type="RGBA" if color else "FLOAT", clamp_factor=True)
        kind = "RGBA" if color else "VALUE"
        ins = [s for s in n.inputs if s.type == kind and s.name in ("A", "B")]
        self.link(self._in(factor), n.inputs["Factor"] if not color else [s for s in n.inputs if s.name == "Factor"][0])
        self.link(self._in(a), ins[0])
        self.link(self._in(b), ins[1])
        return [s for s in n.outputs if s.type == kind][0]

    def remap(self, v, lo, hi, out_lo=0.0, out_hi=1.0):
        n = self.node("ShaderNodeMapRange", clamp=True)
        self.link(self._in(v), n.inputs["Value"])
        n.inputs["From Min"].default_value = lo
        n.inputs["From Max"].default_value = hi
        n.inputs["To Min"].default_value = out_lo
        n.inputs["To Max"].default_value = out_hi
        return n.outputs["Result"]

    def scaled_coords(self, sx, sy, sz):
        n = self.node("ShaderNodeMapping")
        self.link(self.coords, n.inputs["Vector"])
        n.inputs["Scale"].default_value = (sx, sy, sz)
        return n.outputs["Vector"]

    def noise(self, scale, detail=4.0, roughness=0.55, vector=None, distortion=0.0):
        n = self.node("ShaderNodeTexNoise")
        self.link(vector if vector is not None else self.coords, n.inputs["Vector"])
        n.inputs["Scale"].default_value = scale
        n.inputs["Detail"].default_value = detail
        n.inputs["Roughness"].default_value = roughness
        n.inputs["Distortion"].default_value = distortion
        return n.outputs["Fac"]

    def voronoi(self, scale, feature="F1", output="Distance", vector=None):
        n = self.node("ShaderNodeTexVoronoi", feature=feature)
        self.link(vector if vector is not None else self.coords, n.inputs["Vector"])
        n.inputs["Scale"].default_value = scale
        return n.outputs[output]

    def edges(self, radius=0.0012, sharpness=14.0):
        """1 on worn outside corners, 0 on flat faces, broken up with noise."""
        bevel = self.node("ShaderNodeBevel", samples=16)
        bevel.inputs["Radius"].default_value = radius
        geometry = self.node("ShaderNodeNewGeometry")
        dot = self.node("ShaderNodeVectorMath", operation="DOT_PRODUCT")
        self.link(bevel.outputs["Normal"], dot.inputs[0])
        self.link(geometry.outputs["Normal"], dot.inputs[1])
        curvature = self.math("MULTIPLY", self.math("SUBTRACT", 1.0, dot.outputs["Value"]), sharpness, clamp=True)
        breakup = self.remap(self.noise(700.0, 6.0, 0.7), 0.35, 0.65)
        return self.math("SUBTRACT", curvature, self.math("MULTIPLY", breakup, 0.75), clamp=True)

    def cavity(self, distance=0.004):
        ao = self.node("ShaderNodeAmbientOcclusion", samples=16, only_local=True)
        ao.inputs["Distance"].default_value = distance
        return ao.outputs["AO"]

    def bump(self, height, strength=0.4, distance=0.0003):
        n = self.node("ShaderNodeBump")
        n.inputs["Strength"].default_value = strength
        n.inputs["Distance"].default_value = distance
        self.link(self._in(height), n.inputs["Height"])
        return n.outputs["Normal"]

    def done(self, color, roughness, metal, normal=None):
        self.color, self.roughness, self.metal = self._in(color), self._in(roughness), self._in(metal)
        self.link(self.color, self.bsdf.inputs["Base Color"])
        self.link(self.roughness, self.bsdf.inputs["Roughness"])
        self.link(self.metal, self.bsdf.inputs["Metallic"])
        if normal is not None:
            self.link(normal, self.bsdf.inputs["Normal"])
        SHADERS[self.mat.name] = self
        return self.mat


def scratches(s, scale=140.0):
    """Thin, sparse, straight scratch lines (0..1)."""
    cells = s.node("ShaderNodeTexVoronoi", feature="DISTANCE_TO_EDGE")
    s.link(s.coords, cells.inputs["Vector"])
    cells.inputs["Scale"].default_value = scale
    cells.inputs["Randomness"].default_value = 1.0
    thin = s.remap(cells.outputs["Distance"], 0.012, 0.0)
    patches = s.remap(s.noise(22.0, 3.0), 0.64, 0.72)
    return s.math("MULTIPLY", thin, patches)


def side_decal(s, image, low, high):
    """An image painted onto both sides of the gun: (colour, coverage). low/high are the
    (y, z) corners it covers, in metres."""
    split = s.node("ShaderNodeSeparateXYZ")
    s.link(s.coords, split.inputs[0])
    where = s.node("ShaderNodeCombineXYZ")
    s.link(s.remap(split.outputs["Y"], low[0], high[0]), where.inputs["X"])
    s.link(s.remap(split.outputs["Z"], low[1], high[1]), where.inputs["Y"])
    picture = s.node("ShaderNodeTexImage", extension="CLIP", interpolation="Cubic")
    picture.image = image
    s.link(where.outputs[0], picture.inputs["Vector"])
    facing = s.node("ShaderNodeSeparateXYZ")
    s.link(s.node("ShaderNodeNewGeometry").outputs["Normal"], facing.inputs[0])
    sideways = s.remap(s.math("ABSOLUTE", facing.outputs["X"]), 0.55, 0.8)
    return picture.outputs["Color"], s.math("MULTIPLY", picture.outputs["Alpha"], sideways)


def metal_finish(name, base, worn, metal=0.9, rough=0.38, wear=1.0, bare_rough=0.24, decal=None):
    s = Shader(name)
    blotch = s.noise(45.0, 5.0, 0.6)
    tint = s.remap(blotch, 0.3, 0.7)
    if decal:
        paint, cover = side_decal(s, *decal)
        base = s.mix(cover, base, paint, color=True)
    color = s.node("ShaderNodeMix", data_type="RGBA", blend_type="MULTIPLY")
    color.inputs["Factor"].default_value = 1.0
    s.link(s._in(base), [x for x in color.inputs if x.name == "A" and x.type == "RGBA"][0])
    s.link(s.mix(tint, (0.82, 0.82, 0.82), (1.15, 1.15, 1.15), color=True), [x for x in color.inputs if x.name == "B" and x.type == "RGBA"][0])
    color = [x for x in color.outputs if x.type == "RGBA"][0]
    edge = s.math("MULTIPLY", s.edges(), wear, clamp=True)
    scratch = scratches(s)
    bare = s.math("MAXIMUM", edge, s.math("MULTIPLY", scratch, 0.3))
    color = s.mix(bare, color, worn, color=True)
    cavity = s.remap(s.cavity(), 0.4, 1.0, 0.55, 1.0)
    color = s.mix(s.math("SUBTRACT", 1.0, cavity), color, (0.012, 0.011, 0.01), color=True)
    roughness = s.math("ADD", rough, s.remap(blotch, 0.3, 0.7, -0.07, 0.07))
    roughness = s.mix(bare, roughness, bare_rough)
    roughness = s.mix(s.math("SUBTRACT", 1.0, cavity), roughness, 0.75)
    metal_out = s.mix(bare, metal, 1.0)
    micro = s.noise(1600.0, 2.0, 0.5)
    normal = s.bump(s.math("SUBTRACT", s.math("MULTIPLY", micro, 0.35), s.math("MULTIPLY", scratch, 0.5)), 0.2, 0.00012)
    return s.done(color, roughness, metal_out, normal)


def polymer(name, base=(0.03, 0.03, 0.032), stipple=False, rough=0.58):
    s = Shader(name)
    blotch = s.noise(30.0, 4.0, 0.5)
    color = s.mix(s.remap(blotch, 0.3, 0.7), base, tuple(c * 1.25 for c in base), color=True)
    edge = s.math("MULTIPLY", s.edges(0.0015, 10.0), 0.7)
    color = s.mix(edge, color, tuple(c * 2.2 + 0.02 for c in base), color=True)
    cavity = s.remap(s.cavity(0.005), 0.4, 1.0, 0.6, 1.0)
    color = s.mix(s.math("SUBTRACT", 1.0, cavity), color, (0.008, 0.008, 0.008), color=True)
    roughness = s.mix(edge, rough, rough - 0.2)
    if stipple:
        dots = s.voronoi(900.0, "F1", "Distance")
        height = s.math("ADD", s.math("MULTIPLY", dots, 1.0), s.math("MULTIPLY", s.noise(2500.0, 2.0), 0.3))
        normal = s.bump(height, 0.85, 0.0005)
        roughness = s.math("ADD", roughness, 0.12)
    else:
        normal = s.bump(s.noise(2200.0, 3.0, 0.6), 0.18, 0.0002)
    return s.done(color, roughness, 0.0, normal)


def wood(name):
    s = Shader(name)
    rings = s.node("ShaderNodeTexWave", wave_type="RINGS", rings_direction="Y")
    s.link(s.coords, rings.inputs["Vector"])
    rings.inputs["Scale"].default_value = 34.0
    rings.inputs["Distortion"].default_value = 3.2
    rings.inputs["Detail"].default_value = 2.0
    rings.inputs["Detail Scale"].default_value = 1.5
    grain = s.remap(rings.outputs["Fac"], 0.0, 1.0)
    pores = s.remap(s.noise(1.0, 3.0, 0.5, vector=s.scaled_coords(900.0, 25.0, 900.0)), 0.55, 0.75)
    figure = s.remap(s.noise(14.0, 4.0, 0.6), 0.3, 0.7)
    ramp = s.node("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].color = (0.075, 0.028, 0.011, 1.0)
    ramp.color_ramp.elements[1].color = (0.20, 0.085, 0.032, 1.0)
    mid = ramp.color_ramp.elements.new(0.55)
    mid.color = (0.13, 0.052, 0.020, 1.0)
    s.link(s.math("ADD", s.math("MULTIPLY", grain, 0.65), s.math("MULTIPLY", figure, 0.35)), ramp.inputs["Fac"])
    color = s.mix(s.math("MULTIPLY", pores, 0.5), ramp.outputs["Color"], (0.03, 0.012, 0.005), color=True)
    edge = s.math("MULTIPLY", s.edges(0.002, 9.0), 0.6)
    color = s.mix(edge, color, (0.30, 0.17, 0.08), color=True)
    cavity = s.remap(s.cavity(0.006), 0.4, 1.0, 0.6, 1.0)
    color = s.mix(s.math("SUBTRACT", 1.0, cavity), color, (0.02, 0.01, 0.004), color=True)
    roughness = s.math("ADD", 0.34, s.math("MULTIPLY", pores, 0.25))
    roughness = s.mix(edge, roughness, 0.55)
    normal = s.bump(s.math("SUBTRACT", 1.0, pores), 0.3, 0.0003)
    return s.done(color, roughness, 0.0, normal)


def plain(name, color, rough, metal=0.0, bumpy=0.0):
    s = Shader(name)
    normal = s.bump(s.noise(1800.0, 2.0), bumpy, 0.0003) if bumpy else None
    cavity = s.remap(s.cavity(0.004), 0.4, 1.0, 0.65, 1.0)
    out = s.mix(s.math("SUBTRACT", 1.0, cavity), color, tuple(c * 0.3 for c in color), color=True)
    return s.done(out, rough, metal, normal)


def materials():
    return {
        "steel": metal_finish("steel", (0.020, 0.021, 0.023), (0.40, 0.40, 0.41)),
        "steel_dark": metal_finish("steel_dark", (0.014, 0.014, 0.015), (0.33, 0.33, 0.34), rough=0.45),
        "bright": metal_finish("bright", (0.30, 0.30, 0.31), (0.55, 0.55, 0.56), metal=1.0, rough=0.3, bare_rough=0.2),
        "bronze": metal_finish("bronze", (0.42, 0.30, 0.15), (0.62, 0.48, 0.28), metal=1.0, rough=0.33),
        "alu": metal_finish("alu", (0.026, 0.026, 0.028), (0.58, 0.58, 0.60), metal=0.5, rough=0.5, wear=0.8, bare_rough=0.32),
        "polymer": polymer("polymer"),
        "stipple": polymer("stipple", stipple=True),
        "tan": polymer("tan", base=(0.32, 0.25, 0.16), rough=0.62),
        "rubber": plain("rubber", (0.016, 0.016, 0.016), 0.86, bumpy=0.35),
        "wood": wood("wood"),
        "brass": metal_finish("brass", (0.78, 0.55, 0.24), (0.9, 0.75, 0.45), metal=1.0, rough=0.26, wear=0.4, bare_rough=0.18),
        "white": plain("white", (0.82, 0.82, 0.78), 0.45),
        "red": plain("red", (0.6, 0.04, 0.03), 0.5),
        "glass": plain("glass", (0.02, 0.05, 0.06), 0.05),
        "orange": polymer("orange", base=(0.75, 0.22, 0.03), rough=0.5),
        "grey": polymer("grey", base=(0.105, 0.108, 0.112), rough=0.5),
        "sand": polymer("sand", base=(0.36, 0.30, 0.21), rough=0.6),
    }


def admin_materials(M):
    """The Admin Gun's paint: the pistol's parts in red and gold, with the dragon on the slide."""
    red = (0.50, 0.012, 0.010)
    paint = dict(M)
    paint["steel"] = metal_finish("steel", red, (0.62, 0.42, 0.40), wear=0.45, decal=(dragon_image(),) + DRAGON_AREA)
    paint["steel_dark"] = metal_finish("steel_dark", (0.80, 0.52, 0.10), (0.9, 0.75, 0.45), wear=0.4)
    paint["bronze"] = metal_finish("bronze", (0.85, 0.58, 0.12), (0.95, 0.8, 0.5), metal=1.0, rough=0.3, wear=0.4)
    paint["polymer"] = polymer("polymer", base=(0.16, 0.006, 0.006))
    paint["stipple"] = polymer("stipple", base=(0.022, 0.012, 0.012), stipple=True)
    return paint


# ---------------------------------------------------------------------------
# The Admin Gun's dragon: drawn here from distance fields, no picture file needed
# ---------------------------------------------------------------------------

DRAGON_AREA = ((0.004, -0.0112), (0.180, 0.0090))  # (y, z) corners on the slide's side, metres


def _capsule(px, py, ax, ay, bx, by, ra, rb):
    """Distance to a line from a to b whose thickness goes from ra to rb."""
    dx, dy = bx - ax, by - ay
    t = np.clip(((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy + 1e-9), 0.0, 1.0)
    return np.hypot(px - (ax + dx * t), py - (ay + dy * t)) - (ra + (rb - ra) * t)


def dragon_image():
    """A long eastern dragon breathing fire toward the muzzle, in gold with a dark outline."""
    (y0, z0), (y1, z1) = DRAGON_AREA
    scale = 14000.0  # pixels per metre
    width, height = int((y1 - y0) * scale), int((z1 - z0) * scale)
    px, py = np.meshgrid((np.arange(width) + 0.5) / scale * 1000.0, (np.arange(height) + 0.5) / scale * 1000.0)
    mid = (z1 - z0) * 500.0  # millimetres from here on

    def spine(x):
        swing = 4.3 * np.clip((x - 4.0) / 30.0, 0.25, 1.0)
        return mid - 0.3 + swing * math.sin(x / 40.0 * math.tau + 0.6)

    def girth(x):
        return 0.35 + 2.35 * min((x - 5.0) / 50.0, 1.0) ** 0.8

    body = np.full(px.shape, 1e9)
    spikes = np.full(px.shape, 1e9)
    xs = np.arange(5.0, 124.01, 1.0)
    for a, b in zip(xs[:-1], xs[1:]):
        body = np.minimum(body, _capsule(px, py, a, spine(a), b, spine(b), girth(a), girth(b)))
    for i, x in enumerate(np.arange(12.0, 118.0, 4.6)):  # the ridge along the back, leaning toward the tail
        slope = math.atan2(spine(x + 0.5) - spine(x - 0.5), 1.0)
        nx, ny = -math.sin(slope), math.cos(slope)
        root = (x + nx * girth(x) * 0.8, spine(x) + ny * girth(x) * 0.8)
        tip = (root[0] + nx * 2.3 - math.cos(slope) * 1.5, root[1] + ny * 2.3 - math.sin(slope) * 1.5)
        spikes = np.minimum(spikes, _capsule(px, py, root[0], root[1], tip[0], tip[1], 0.75 * min(girth(x) / 2.0, 1.0), 0.05))
    for dx, dy in ((-4.5, 1.6), (-5.2, -0.2), (-4.2, -1.9)):
        spikes = np.minimum(spikes, _capsule(px, py, 6.0, spine(6.0), 6.0 + dx, spine(6.0) + dy, 0.55, 0.05))
    legs = np.full(px.shape, 1e9)
    for x, reach in ((34.0, 1.0), (56.0, -1.0), (86.0, 1.0), (108.0, -1.0)):
        hip = (x, spine(x) - girth(x) * 0.5)
        knee = (x + 2.6 * reach, hip[1] - 3.0)
        foot = (knee[0] + 2.4, knee[1] - 1.5)
        legs = np.minimum(legs, _capsule(px, py, hip[0], hip[1], knee[0], knee[1], 1.15, 0.8))
        legs = np.minimum(legs, _capsule(px, py, knee[0], knee[1], foot[0], foot[1], 0.8, 0.55))
        for claw in (-0.9, 0.0, 0.9):
            legs = np.minimum(legs, _capsule(px, py, foot[0], foot[1], foot[0] + 1.7, foot[1] - 0.5 + claw, 0.4, 0.04))

    # Head: skull, long snout, open lower jaw, two swept-back horns, mane and whiskers.
    hx, hy = 127.0, spine(124.0) + 0.4
    head = _capsule(px, py, hx - 3.0, hy, hx + 2.0, hy + 0.5, 2.6, 3.2)
    head = np.minimum(head, _capsule(px, py, hx + 2.0, hy + 0.9, hx + 15.5, hy + 0.5, 2.5, 1.35))
    head = np.minimum(head, _capsule(px, py, hx + 14.5, hy + 1.3, hx + 16.0, hy + 1.9, 0.9, 0.5))  # nostril bump
    jaw = _capsule(px, py, hx + 1.0, hy - 1.8, hx + 13.0, hy - 4.6, 1.5, 0.6)
    horns = np.full(px.shape, 1e9)
    for (dx, dy), length in (((-0.80, 0.60), 13.0), ((-0.92, 0.38), 9.5)):
        horns = np.minimum(horns, _capsule(px, py, hx - 0.5, hy + 2.4, hx - 0.5 + dx * length, hy + 2.4 + dy * length, 1.05, 0.05))
    for k in range(4):  # mane behind the jaw
        horns = np.minimum(horns, _capsule(px, py, hx - 2.0 - k * 0.3, hy - 1.5 - k * 0.5, hx - 7.5 - k, hy - 3.0 - k * 1.1, 0.8, 0.05))
    whisk = np.full(px.shape, 1e9)
    for sign in (1.0, -0.55):
        points = [(hx + 14.0 + t * 9.0, hy - 0.5 + sign * (3.2 * math.sin(t * 2.6) + 1.5 * t)) for t in np.linspace(0.0, 1.0, 9)]
        for (ax, ay), (bx, by) in zip(points[:-1], points[1:]):
            whisk = np.minimum(whisk, _capsule(px, py, ax, ay, bx, by, 0.34, 0.2))
    teeth = np.full(px.shape, 1e9)
    for k in range(5):
        tx = hx + 5.0 + k * 2.0
        teeth = np.minimum(teeth, _capsule(px, py, tx, hy - 1.2, tx + 0.3, hy - 2.5, 0.42, 0.03))
    eye = np.hypot(px - (hx + 3.2), py - (hy + 1.5)) - 0.85

    shape = np.minimum.reduce([body, spikes, legs, head, jaw, horns, whisk, teeth])
    # Fire from the open mouth: a few overlapping tongues, yellow inside and orange outside.
    fire = np.full(px.shape, 1e9)
    core = np.full(px.shape, 1e9)
    mx, my = hx + 14.5, hy - 2.0
    for dy, length, r in ((0.0, 26.0, 2.3), (2.6, 19.0, 1.6), (-2.3, 21.0, 1.7), (1.2, 29.0, 1.2), (-1.0, 16.0, 2.0)):
        fire = np.minimum(fire, _capsule(px, py, mx, my, mx + length, my + dy - 1.4, 0.8, r * 0.05) - r * np.clip(1.0 - np.abs(px - mx - length * 0.45) / (length * 0.62), 0.0, 1.0))
        core = np.minimum(core, _capsule(px, py, mx, my, mx + length * 0.6, my + dy * 0.6 - 0.9, 0.5, 0.02) - r * 0.45 * np.clip(1.0 - np.abs(px - mx - length * 0.27) / (length * 0.4), 0.0, 1.0))

    def cover(distance, soft=0.07):
        return np.clip(0.5 - distance / soft, 0.0, 1.0)

    gold = np.array([0.96, 0.66, 0.10])
    shade = np.clip((py - mid) / 9.0 + 0.5, 0.0, 1.0)[..., None]  # lighter toward the top
    rgb = np.zeros(px.shape + (3,))
    alpha = np.zeros(px.shape)
    for distance, color in ((fire - 0.0, np.array([0.95, 0.30, 0.03])), (core, np.array([1.0, 0.82, 0.25]))):
        c = cover(distance)
        rgb = rgb * (1.0 - c[..., None]) + color * c[..., None]
        alpha = np.maximum(alpha, c)
    outline = cover(shape - 0.42)
    rgb = rgb * (1.0 - outline[..., None]) + np.array([0.035, 0.02, 0.015]) * outline[..., None]
    alpha = np.maximum(alpha, outline)
    fill = cover(shape)
    belly = cover(body + 1.0) * cover(py - np.interp(px[0], xs, [spine(x) for x in xs])[None, :] + 0.2)  # lighter underside
    scales = 0.5 + 0.5 * np.sin(px * 4.2) * np.sin(py * 4.2 + px * 2.1)
    body_color = gold * (0.72 + 0.28 * shade) * (0.86 + 0.14 * scales[..., None])
    body_color = body_color * (1.0 - 0.3 * belly[..., None]) + np.array([1.0, 0.86, 0.45]) * 0.3 * belly[..., None]
    rgb = rgb * (1.0 - fill[..., None]) + body_color * fill[..., None]
    pupil = cover(eye)
    rgb = rgb * (1.0 - pupil[..., None]) + np.array([0.9, 0.05, 0.03]) * pupil[..., None]
    image = bpy.data.images.new("dragon", width, height, alpha=True, float_buffer=True)
    image.colorspace_settings.name = "Linear Rec.709"
    image.alpha_mode = "STRAIGHT"
    image.pixels.foreach_set(np.concatenate([rgb, alpha[..., None]], -1).astype(np.float32).ravel())
    if PREVIEW:
        image.filepath_raw = os.path.join(PREVIEW, "dragon.png")
        image.file_format = "PNG"
        image.save()
    return image


# ---------------------------------------------------------------------------
# UVs, baking and previews
# ---------------------------------------------------------------------------


def unwrap(objects):
    bpy.ops.object.select_all(action="DESELECT")
    for o in objects:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objects[0]
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(58), island_margin=0.0015, correct_aspect=True, scale_to_bounds=False)
    bpy.ops.uv.pack_islands(rotate=True, margin=0.0025)
    bpy.ops.object.mode_set(mode="OBJECT")


def _pixels(image):
    data = np.empty(image.size[0] * image.size[1] * 4, dtype=np.float32)
    image.pixels.foreach_get(data)
    return data.reshape(image.size[1], image.size[0], 4)


def _save(name, pixels, size, non_color):
    image = bpy.data.images.new(name, size, size, alpha=False)
    image.colorspace_settings.name = "Non-Color" if non_color else "sRGB"
    image.pixels.foreach_set(np.clip(pixels, 0.0, 1.0).astype(np.float32).ravel())
    image.filepath_raw = os.path.join(OUT, name + ".png")
    image.file_format = "PNG"
    image.save()
    return image


def bake(gun, objects):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.render.bake.margin = 10
    scene.render.bake.margin_type = "EXTEND"
    if scene.world is None:
        scene.world = bpy.data.worlds.new("world")
    scene.world.light_settings.distance = 0.035
    size = gun.size
    shaders = {}
    for o in objects:
        for m in o.data.materials:
            if m is None:
                print("EMPTY MATERIAL SLOT on", o.name)
                continue
            shaders[m.name] = m
    targets = {}
    for name, m in shaders.items():
        node = m.node_tree.nodes.new("ShaderNodeTexImage")
        node.name = "bake_target"
        m.node_tree.nodes.active = node
        targets[name] = node
    # Move the parts that sit inside others out of the way so they don't shadow each other.
    hidden_parts = [o for o in objects if o.name in ("Magazine", "Bolt")]
    for o in hidden_parts:
        o.location.x += 2.0
    bpy.ops.object.select_all(action="DESELECT")
    for o in objects:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objects[0]

    results = {}
    for key in ("albedo", "ao") if gun.albedo_only else ("albedo", "rough", "metal", "ao", "normal"):
        image = bpy.data.images.new(gun.id + "_" + key, size, size, alpha=False, float_buffer=True)
        image.colorspace_settings.name = "Non-Color" if key != "albedo" else "Linear Rec.709"
        emissions = []
        for name, m in shaders.items():
            targets[name].image = image
            if key in ("albedo", "rough", "metal"):
                emit = m.node_tree.nodes.new("ShaderNodeEmission")
                source = {"albedo": SHADERS[name].color, "rough": SHADERS[name].roughness, "metal": SHADERS[name].metal}[key]
                m.node_tree.links.new(source, emit.inputs["Color"])
                out = [n for n in m.node_tree.nodes if n.type == "OUTPUT_MATERIAL"][0]
                m.node_tree.links.new(emit.outputs[0], out.inputs["Surface"])
                emissions.append((m, emit))
            m.node_tree.nodes.active = targets[name]
        if key == "ao":
            scene.cycles.samples = 96
            bpy.ops.object.bake(type="AO", margin=10, use_clear=True)
        elif key == "normal":
            scene.cycles.samples = 8
            bpy.ops.object.bake(type="NORMAL", normal_space="TANGENT", margin=10, use_clear=True)
        else:
            scene.cycles.samples = 24
            bpy.ops.object.bake(type="EMIT", margin=10, use_clear=True)
        for m, emit in emissions:
            out = [n for n in m.node_tree.nodes if n.type == "OUTPUT_MATERIAL"][0]
            m.node_tree.links.new(SHADERS[m.name].bsdf.outputs["BSDF"], out.inputs["Surface"])
            m.node_tree.nodes.remove(emit)
        results[key] = _pixels(image)
        print("BAKED", gun.id, key)
    for o in hidden_parts:
        o.location.x -= 2.0

    ao = results["ao"][..., 0:1]
    albedo = results["albedo"][..., :3] * (0.62 + 0.38 * ao)
    # Linear to sRGB for the colour map.
    albedo = np.where(albedo <= 0.0031308, albedo * 12.92, 1.055 * np.power(np.clip(albedo, 0, None), 1 / 2.4) - 0.055)
    alpha = np.ones(albedo.shape[:2] + (1,), dtype=np.float32)
    if gun.albedo_only:
        source = gun.albedo_only
        return {"albedo": _save(gun.id + "_albedo", np.concatenate([albedo, alpha], -1), size, False),
                "orm": bpy.data.images.load(os.path.join(OUT, source + "_orm.png")),
                "normal": bpy.data.images.load(os.path.join(OUT, source + "_normal.png"))}
    rough = np.clip(results["rough"][..., 0] + (1.0 - ao[..., 0]) * 0.15, 0.05, 1.0)
    orm = np.stack([ao[..., 0], rough, results["metal"][..., 0]], axis=-1)
    textures = {
        "albedo": _save(gun.id + "_albedo", np.concatenate([albedo, alpha], -1), size, False),
        "orm": _save(gun.id + "_orm", np.concatenate([orm, alpha], -1), size, True),
        "normal": _save(gun.id + "_normal", np.concatenate([results["normal"][..., :3], alpha], -1), size, True),
    }
    return textures


def render_preview(gun, objects, textures):
    scene = bpy.context.scene
    preview = bpy.data.materials.new(gun.id + "_preview")
    preview.use_nodes = True
    nodes, links = preview.node_tree.nodes, preview.node_tree.links
    bsdf = nodes["Principled BSDF"]
    albedo = nodes.new("ShaderNodeTexImage")
    albedo.image = textures["albedo"]
    orm = nodes.new("ShaderNodeTexImage")
    orm.image = textures["orm"]
    normal = nodes.new("ShaderNodeTexImage")
    normal.image = textures["normal"]
    split = nodes.new("ShaderNodeSeparateColor")
    normal_map = nodes.new("ShaderNodeNormalMap")
    links.new(albedo.outputs["Color"], bsdf.inputs["Base Color"])
    links.new(orm.outputs["Color"], split.inputs["Color"])
    links.new(split.outputs[1], bsdf.inputs["Roughness"])
    links.new(split.outputs[2], bsdf.inputs["Metallic"])
    links.new(normal.outputs["Color"], normal_map.inputs["Color"])
    links.new(normal_map.outputs["Normal"], bsdf.inputs["Normal"])
    saved = {}
    for o in objects:
        saved[o] = list(o.data.materials)
        o.data.materials.clear()
        o.data.materials.append(preview)
    scene.world.use_nodes = True
    background = scene.world.node_tree.nodes["Background"]
    background.inputs["Color"].default_value = (0.35, 0.37, 0.40, 1.0)
    background.inputs["Strength"].default_value = 0.6
    lights = []
    for where, energy, size in (((1.2, -0.6, 1.4), 45.0, 0.8), ((-1.4, 0.8, 0.6), 18.0, 1.2), ((0.3, 1.5, -0.8), 14.0, 1.0)):
        light = bpy.data.lights.new("key", "AREA")
        light.energy = energy
        light.size = size
        obj = bpy.data.objects.new("key", light)
        obj.location = where
        obj.rotation_euler = (Vector((0, 0, 0)) - Vector(where)).to_track_quat("-Z", "Y").to_euler()
        scene.collection.objects.link(obj)
        lights.append(obj)
    bpy.context.view_layer.update()
    corners = [o.matrix_world @ Vector(c) for o in objects for c in o.bound_box]
    low = Vector([min(c[i] for c in corners) for i in range(3)])
    high = Vector([max(c[i] for c in corners) for i in range(3)])
    center = (low + high) / 2.0
    span = (high - low).length
    cam_data = bpy.data.cameras.new("cam")
    cam_data.lens = 50
    cam = bpy.data.objects.new("cam", cam_data)
    scene.collection.objects.link(cam)
    scene.camera = cam
    scene.render.resolution_x = 1100
    scene.render.resolution_y = 620
    scene.cycles.samples = 64
    scene.render.film_transparent = False
    shots = [(Vector((1.0, -0.25, 0.25)), "side"), (Vector((0.55, 0.75, 0.35)), "front"), (Vector((-0.75, -0.55, 0.3)), "back")]
    for direction, label in shots:
        cam.location = center + direction.normalized() * span * 1.55
        cam.rotation_euler = (center - cam.location).to_track_quat("-Z", "Y").to_euler()
        scene.render.filepath = os.path.join(PREVIEW, "%s_%s.png" % (gun.id, label))
        bpy.ops.render.render(write_still=True)
    for o in lights + [cam]:
        bpy.data.objects.remove(o)
    for o, mats in saved.items():
        o.data.materials.clear()
        for m in mats:
            o.data.materials.append(m)


# ---------------------------------------------------------------------------
# The guns
# ---------------------------------------------------------------------------


def build_admin(M):
    """The Admin Gun: the pistol in a red livery with a gold dragon along the slide."""
    return build_pistol(admin_materials(M), "admin")


def build_pistol(M, repaint=""):
    """A modern polymer-frame 9 mm service pistol (generic design)."""
    g = Gun(repaint or "pistol", 1024)
    g.albedo_only = "pistol" if repaint else False
    W = 0.01275  # half the slide width
    slide_section = [(-W, -0.012), (W, -0.012), (W, 0.0095), (W - 0.0022, 0.0145), (-W + 0.0022, 0.0145), (-W, 0.0095)]

    def slide_cuts(bm):
        add_prism(bm, [(0.177, 0.0146), (0.2, 0.0034), (0.2, 0.03), (0.177, 0.03)], "x", -0.02, 0.02)  # nose taper
        add_prism(bm, [(0.181, -0.0121), (0.2, -0.0121), (0.2, -0.0065)], "x", -0.02, 0.02)  # lower nose
        for i in range(8):  # rear grip grooves
            y = 0.011 + i * 0.0043
            for side in (-1, 1):
                add_box(bm, (side * W - 0.0008, y, -0.0085), (side * W + 0.0008, y + 0.0019, 0.0098))
        for i in range(5):  # front grip grooves
            y = 0.128 + i * 0.0043
            for side in (-1, 1):
                add_box(bm, (side * W - 0.0007, y, -0.006), (side * W + 0.0007, y + 0.0017, 0.0098))
        add_box(bm, (0.0035, 0.054, 0.0015), (0.02, 0.099, 0.03))  # ejection port
        add_cylinder(bm, "y", (0.0, 0.0), 0.172, 0.2, 0.0068)  # muzzle opening
        add_box(bm, (-0.0055, -0.002, -0.0075), (0.0055, 0.0012, 0.0055))  # rear plate recess

    g.shape("Slide", M["steel"], lambda bm: add_prism(bm, slide_section, "y", 0.0, 0.186), 0.0007, cut=slide_cuts)
    g.shape("Slide", M["steel"], lambda bm: add_box(bm, (-0.0052, -0.0016, -0.007), (0.0052, 0.0006, 0.005)), 0.0003)
    # Sights: front post and a notched rear sight with white dots.
    g.shape("Slide", M["steel_dark"], lambda bm: add_box(bm, (-0.00175, 0.161, 0.0135), (0.00175, 0.168, 0.0205)), 0.0004)
    g.shape("Slide", M["steel_dark"], lambda bm: add_prism(bm, [(0.006, 0.0135), (0.015, 0.0135), (0.0135, 0.0205), (0.0075, 0.0205)], "x", -0.0082, 0.0082),
            0.0005, cut=lambda bm: add_box(bm, (-0.0019, 0.0, 0.0172), (0.0019, 0.02, 0.03)))
    g.shape("Slide", M["white"], lambda bm: add_cylinder(bm, "y", (0.0, 0.0185), 0.1605, 0.1612, 0.0009, segs=12), 0.0)
    for side in (-1, 1):
        g.shape("Slide", M["white"], lambda bm, s=side: add_cylinder(bm, "y", (s * 0.0048, 0.0182), 0.0054, 0.0061, 0.0009, segs=12), 0.0)
    # Extractor on the right side of the port.
    g.shape("Slide", M["steel_dark"], lambda bm: add_box(bm, (W - 0.0004, 0.04, 0.003), (W + 0.0006, 0.054, 0.0068)), 0.0003)

    # Barrel: the chamber block shows in the ejection port, the muzzle at the front.
    def barrel(bm):
        add_cylinder(bm, "y", (0.0, 0.0), 0.06, 0.1855, 0.0064)
        add_box(bm, (-0.0072, 0.052, -0.0068), (0.0072, 0.098, 0.0112))
    g.shape("Barrel", M["bronze"], barrel, 0.0005,
            cut=lambda bm: add_cylinder(bm, "y", (0.0, 0.0), 0.15, 0.2, 0.0046, segs=24))

    frame = [(-0.006, -0.0115), (0.183, -0.0115), (0.183, -0.0275), (0.101, -0.0275), (0.0975, -0.036),
             (0.092, -0.056), (0.085, -0.0645), (0.075, -0.0675), (0.047, -0.0675), (0.040, -0.062),
             (0.0296, -0.096), (0.0145, -0.130), (-0.040, -0.130), (-0.022, -0.080), (-0.0075, -0.036),
             (-0.016, -0.028), (-0.017, -0.022), (-0.0105, -0.0165)]
    guard_hole = [(0.052, -0.030), (0.093, -0.030), (0.087, -0.053), (0.080, -0.0595), (0.072, -0.062),
                  (0.0475, -0.062), (0.0445, -0.056)]

    def frame_cuts(bm):
        add_prism(bm, guard_hole, "x", -0.03, 0.03)
        for y in (0.133, 0.146, 0.159):  # accessory rail slots
            add_box(bm, (-0.03, y, -0.031), (0.03, y + 0.0045, -0.0255))
        for side in (-1, 1):  # rail grooves along both sides
            add_box(bm, (side * 0.0113 - 0.0015, 0.104, -0.0245), (side * 0.0113 + 0.0015, 0.19, -0.0215))

    g.shape("Frame", M["polymer"], lambda bm: add_prism(bm, frame, "x", -0.01125, 0.01125), 0.0012, 3, cut=frame_cuts)
    grip = [(0.0505, -0.026), (0.040, -0.062), (0.0296, -0.096), (0.0145, -0.1285), (-0.039, -0.1285),
            (-0.022, -0.080), (-0.0075, -0.036), (-0.0145, -0.028), (-0.009, -0.0215), (0.04, -0.0215)]
    g.shape("Frame", M["stipple"], lambda bm: add_prism(bm, grip, "x", -0.0152, 0.0152), 0.0055, 4,
            cut=lambda bm: add_prism(bm, guard_hole, "x", -0.03, 0.03))
    # Slide stop and takedown levers (metal), magazine release button.
    g.shape("Frame", M["steel_dark"], lambda bm: add_box(bm, (-0.0124, 0.076, -0.0145), (-0.0110, 0.097, -0.0115)), 0.0004)
    for side in (-1, 1):
        g.shape("Frame", M["steel_dark"], lambda bm, s=side: add_box(bm, (s * 0.0118 - 0.0006, 0.103, -0.021), (s * 0.0118 + 0.0006, 0.1085, -0.0145)), 0.0003)
    g.shape("Frame", M["polymer"], lambda bm: add_box(bm, (-0.0158, 0.043, -0.0405), (-0.0145, 0.052, -0.032)), 0.0004)

    g.shape("Trigger", M["polymer"], lambda bm: add_prism(bm, [(0.0715, -0.030), (0.0775, -0.030), (0.0785, -0.040), (0.0765, -0.050),
            (0.0715, -0.0575), (0.069, -0.0555), (0.0722, -0.048), (0.0732, -0.040)], "x", -0.003, 0.003), 0.0006)
    g.shape("Trigger", M["steel_dark"], lambda bm: add_box(bm, (-0.0009, 0.0715, -0.046), (0.0009, 0.0745, -0.036)), 0.0002)
    g.pivots["Trigger"] = (0.0, 0.074, -0.030)

    # Magazine: steel body that runs up inside the grip, polymer base plate, a round on top.
    tilt = -0.364
    mag_body = [(0.0095, -0.1285), (0.0095 + 0.11 * -tilt, -0.0185), (0.0095 + 0.11 * -tilt - 0.0385, -0.0185), (-0.029, -0.1285)]
    g.shape("Magazine", M["steel_dark"], lambda bm: add_prism(bm, mag_body, "x", -0.0108, 0.0108), 0.001)
    g.shape("Magazine", M["polymer"], lambda bm: add_prism(bm, [(0.0155, -0.1285), (0.0165, -0.1345), (0.013, -0.1375), (-0.038, -0.1375),
            (-0.0415, -0.1345), (-0.0395, -0.1285)], "x", -0.0153, 0.0153), 0.0015, 3)
    g.shape("Magazine", M["brass"], lambda bm: add_cylinder(bm, "y", (0.0, -0.0225), 0.026, 0.0435, 0.0047, 0.0047, 20), 0.0004)
    g.shape("Magazine", M["bronze"], lambda bm: add_cylinder(bm, "y", (0.0, -0.0225), 0.0435, 0.049, 0.0047, 0.0025, 20), 0.0003)

    g.pivots["Magazine"] = (0.0, 0.005, -0.078)
    g.markers = {"Muzzle": (0, 0.1865, 0), "Sight": (0, 0.006, 0.0205), "Eject": (0.012, 0.076, 0.006),
                 "Support": (-0.012, 0.012, -0.085)}
    g.origin = Vector((0.0, 0.006, -0.080))
    return g


def build_shotgun(M):
    """A 12-gauge pump-action shotgun with walnut furniture (generic design)."""
    g = Gun("shotgun", 1024)
    HW = 0.0148  # half the receiver width
    receiver = [(0.0, 0.009), (0.008, 0.0165), (0.205, 0.0165), (0.215, 0.012), (0.215, -0.036),
                (0.120, -0.038), (0.020, -0.038), (0.0, -0.032)]

    def receiver_cuts(bm):
        add_box(bm, (0.007, 0.098, -0.009), (0.03, 0.168, 0.0105))  # ejection port
        add_box(bm, (-0.0105, 0.105, -0.05), (0.0105, 0.19, -0.032))  # loading port
        for side in (-1, 1):  # milled flats
            add_box(bm, (side * HW - 0.0006, 0.02, -0.026), (side * HW + 0.0006, 0.2, -0.024))

    g.shape("Receiver", M["alu"], lambda bm: add_prism(bm, receiver, "x", -HW, HW), 0.0009, 3, cut=receiver_cuts)
    g.shape("Receiver", M["bright"], lambda bm: add_box(bm, (-0.0095, 0.104, -0.0085), (0.0072, 0.164, 0.0085)), 0.0006)  # bolt in the port
    g.shape("Receiver", M["polymer"], lambda bm: add_cylinder(bm, "z", (0.0, 0.016), 0.0158, 0.0192, 0.0045, segs=20), 0.0006)  # safety
    g.shape("Receiver", M["steel"], lambda bm: add_cylinder(bm, "x", (0.03, -0.03), -HW - 0.0008, HW + 0.0008, 0.0022, segs=16), 0.0003)
    g.shape("Receiver", M["steel"], lambda bm: add_cylinder(bm, "x", (0.19, -0.03), -HW - 0.0008, HW + 0.0008, 0.0022, segs=16), 0.0003)
    # Barrel and magazine tube.
    g.shape("Receiver", M["steel"], lambda bm: add_cylinder(bm, "y", (0.0, 0.0), 0.2, 0.685, 0.0113, segs=40), 0.0008,
            cut=lambda bm: add_cylinder(bm, "y", (0.0, 0.0), 0.62, 0.7, 0.0093, segs=32))
    g.shape("Receiver", M["steel"], lambda bm: add_cylinder(bm, "y", (0.0, -0.0245), 0.2, 0.598, 0.0112, segs=32), 0.0008)
    g.shape("Receiver", M["steel_dark"], lambda bm: add_cylinder(bm, "y", (0.0, -0.0245), 0.596, 0.618, 0.0123, segs=32), 0.0012)
    g.shape("Receiver", M["steel"], lambda bm: add_prism(bm, [(-0.0118, -0.026), (0.0118, -0.026), (0.0126, -0.001), (-0.0126, -0.001)], "y", 0.578, 0.596), 0.0012)
    g.shape("Receiver", M["white"], lambda bm: add_sphere(bm, (0.0, 0.676, 0.0128), 0.0021, 12), 0.0)
    g.shape("Receiver", M["steel"], lambda bm: add_cylinder(bm, "z", (0.0, 0.676), 0.0095, 0.0112, 0.0012, segs=12), 0.0002)

    # Trigger guard and trigger.
    guard = [(0.020, -0.037), (0.100, -0.037), (0.098, -0.046), (0.090, -0.061), (0.078, -0.069),
             (0.052, -0.071), (0.034, -0.066), (0.024, -0.052)]
    hole = [(0.033, -0.040), (0.090, -0.040), (0.085, -0.055), (0.076, -0.0625), (0.054, -0.064), (0.040, -0.060), (0.034, -0.051)]
    g.shape("Receiver", M["alu"], lambda bm: add_prism(bm, guard, "x", -0.0068, 0.0068), 0.001, 3,
            cut=lambda bm: add_prism(bm, hole, "x", -0.02, 0.02))
    g.shape("Trigger", M["steel"], lambda bm: add_prism(bm, [(0.057, -0.040), (0.063, -0.040), (0.0645, -0.049), (0.062, -0.058),
            (0.0575, -0.0605), (0.0565, -0.058), (0.0595, -0.049)], "x", -0.0032, 0.0032), 0.0005)
    g.pivots["Trigger"] = (0.0, 0.06, -0.040)

    # Walnut stock with a black recoil pad.
    stock = [(0.002, 0.0125), (-0.030, 0.0085), (-0.065, -0.001), (-0.100, -0.009), (-0.200, -0.017),
             (-0.280, -0.023), (-0.290, -0.026), (-0.292, -0.150), (-0.283, -0.155), (-0.210, -0.125),
             (-0.140, -0.090), (-0.100, -0.068), (-0.065, -0.052), (-0.035, -0.048), (-0.012, -0.046), (0.002, -0.0375)]

    def stock_shape(bm):
        add_prism(bm, stock, "x", -0.0195, 0.0195)
        for v in bm.verts:  # slimmer through the wrist
            v.co.x *= 0.8 + 0.2 * min(max((-v.co.y - 0.06) / 0.1, 0.0), 1.0)

    g.shape("Receiver", M["wood"], stock_shape, 0.0085, 5)
    g.shape("Receiver", M["rubber"], lambda bm: add_prism(bm, [(-0.287, -0.026), (-0.311, -0.028), (-0.313, -0.157), (-0.287, -0.155)],
            "x", -0.0205, 0.0205), 0.006, 4,
            cut=lambda bm: [add_box(bm, (-0.03, -0.32, z), (0.03, -0.3065, z + 0.0035)) for z in np.arange(-0.142, -0.035, 0.012)])
    g.shape("Receiver", M["steel"], lambda bm: add_cylinder(bm, "y", (0.0, -0.002), -0.006, 0.002, 0.0062, segs=24), 0.0005)

    # Pump: walnut forend with grooves, riding on the magazine tube, with its action bars.
    def pump(bm):
        add_cylinder(bm, "y", (0.0, -0.0225), 0.282, 0.476, 0.021, segs=40, ru=0.021, rv=0.0195)

    def pump_cuts(bm):
        for i in range(9):
            y = 0.305 + i * 0.0175
            add_tube(bm, "y", (0.0, -0.0225), y, y + 0.0042, 0.04, 0.0192, segs=40)
        add_cylinder(bm, "y", (0.0, -0.0245), 0.27, 0.49, 0.0118, segs=32)

    g.shape("Pump", M["wood"], pump, 0.0025, 3, cut=pump_cuts)
    for side in (-1, 1):
        g.shape("Pump", M["steel"], lambda bm, s=side: add_box(bm, (s * 0.0128 - 0.0011, 0.17, -0.0205), (s * 0.0128 + 0.0011, 0.29, -0.0165)), 0.0003)

    g.markers = {"Muzzle": (0, 0.687, 0), "Sight": (0, 0.02, 0.0175), "Eject": (0.016, 0.134, 0.002),
                 "Support": (0, 0.38, -0.028)}
    g.origin = Vector((0.0, -0.052, -0.030))
    return g


def build_rifle(M):
    """A 5.56 mm carbine with a free-float handguard and a red dot sight (generic design)."""
    g = Gun("rifle", 1024)
    upper = [(-0.004, -0.0115), (-0.004, 0.0085), (0.0, 0.012), (0.178, 0.012), (0.178, -0.0115)]

    def upper_cuts(bm):
        add_box(bm, (0.0065, 0.062, -0.0075), (0.03, 0.118, 0.0065))  # ejection port
        add_box(bm, (-0.03, 0.0, -0.013), (0.03, 0.178, -0.0115))

    g.shape("Upper", M["alu"], lambda bm: add_prism(bm, upper, "x", -0.0122, 0.0122), 0.0009, 3, cut=upper_cuts)
    rail = [(-0.008, 0.0118), (0.008, 0.0118), (0.0106, 0.0145), (0.0106, 0.0162), (0.0082, 0.0187), (-0.0082, 0.0187), (-0.0106, 0.0162), (-0.0106, 0.0145)]

    def rail_slots(bm, y0, y1):
        y = y0 + 0.003
        while y + 0.0053 < y1:
            add_box(bm, (-0.03, y, 0.0158), (0.03, y + 0.0053, 0.03))
            y += 0.01

    g.shape("Upper", M["alu"], lambda bm: add_prism(bm, rail, "y", 0.001, 0.177), 0.0005, cut=lambda bm: rail_slots(bm, 0.001, 0.177))
    # Forward assist, brass deflector, charging handle.
    g.shape("Upper", M["alu"], lambda bm: add_prism(bm, [(0.034, -0.004), (0.06, -0.004), (0.06, 0.012), (0.042, 0.012)], "x", 0.011, 0.0175), 0.0012, 3)
    g.shape("Upper", M["steel"], lambda bm: add_cylinder(bm, "y", (0.0175, 0.003), 0.012, 0.046, 0.0058, segs=24), 0.0008)
    g.shape("Upper", M["alu"], lambda bm: add_prism(bm, [(0.050, 0.004), (0.062, 0.004), (0.062, 0.012), (0.054, 0.012)], "x", 0.011, 0.0158), 0.0008)
    g.shape("Upper", M["steel_dark"], lambda bm: add_prism(bm, [(-0.024, -0.004), (-0.004, -0.004), (-0.004, 0.009), (-0.024, 0.009)], "x", -0.0045, 0.0045), 0.0008)
    g.shape("Upper", M["steel_dark"], lambda bm: add_prism(bm, [(-0.029, 0.0), (-0.022, 0.0), (-0.022, 0.009), (-0.029, 0.007)], "x", -0.018, 0.018), 0.0012, 3)
    g.shape("Bolt", M["bright"], lambda bm: add_box(bm, (-0.007, 0.058, -0.0068), (0.0095, 0.124, 0.0065)), 0.0007,
            cut=lambda bm: add_box(bm, (0.002, 0.075, -0.003), (0.02, 0.088, 0.003)))
    g.pivots["Bolt"] = (0.0, 0.09, 0.0)

    # Lower receiver with mag well and trigger guard.
    lower = [(-0.008, -0.0115), (0.172, -0.0115), (0.172, -0.024), (0.181, -0.029), (0.181, -0.074), (0.173, -0.0775),
             (0.119, -0.0775), (0.1165, -0.050), (0.112, -0.0525), (0.108, -0.059), (0.060, -0.059), (0.050, -0.040),
             (0.020, -0.040), (0.0, -0.040), (-0.010, -0.034), (-0.012, -0.020)]
    lower_hole = [(0.062, -0.0425), (0.107, -0.0425), (0.105, -0.0545), (0.065, -0.0545)]

    def lower_cuts(bm):
        add_prism(bm, lower_hole, "x", -0.03, 0.03)
        add_box(bm, (-0.0115, 0.121, -0.09), (0.0115, 0.179, -0.03))  # magazine well opening

    g.shape("Lower", M["alu"], lambda bm: add_prism(bm, lower, "x", -0.0112, 0.0112), 0.0009, 3, cut=lower_cuts)
    g.shape("Lower", M["alu"], lambda bm: add_prism(bm, [(0.119, -0.024), (0.181, -0.024), (0.181, -0.074), (0.173, -0.0775), (0.119, -0.0775)], "x", -0.0142, 0.0142),
            0.0012, 3, cut=lambda bm: add_box(bm, (-0.0112, 0.1215, -0.09), (0.0112, 0.1785, -0.03)))
    g.shape("Lower", M["steel"], lambda bm: add_cylinder(bm, "x", (0.075, -0.026), -0.0125, 0.0125, 0.0022, segs=16), 0.0003)
    g.shape("Lower", M["steel"], lambda bm: add_cylinder(bm, "x", (0.10, -0.026), -0.0125, 0.0125, 0.0022, segs=16), 0.0003)
    g.shape("Lower", M["steel_dark"], lambda bm: add_prism(bm, [(0.028, -0.022), (0.042, -0.019), (0.044, -0.024), (0.03, -0.027)], "x", -0.0135, -0.0105), 0.0005)  # safety
    g.shape("Lower", M["steel_dark"], lambda bm: add_cylinder(bm, "x", (0.112, -0.032), 0.0105, 0.0135, 0.0036, segs=20), 0.0005)  # mag release
    g.shape("Lower", M["stipple"], lambda bm: add_prism(bm, [(0.058, -0.036), (0.054, -0.048), (0.042, -0.072), (0.040, -0.082),
            (0.026, -0.108), (0.024, -0.1135), (0.018, -0.1165), (-0.008, -0.1145), (-0.010, -0.110), (0.006, -0.072),
            (0.024, -0.038), (0.0185, -0.035)], "x", -0.0138, 0.0138), 0.0055, 4)
    g.shape("Trigger", M["steel"], lambda bm: add_prism(bm, [(0.078, -0.040), (0.084, -0.040), (0.0855, -0.047), (0.0835, -0.053),
            (0.079, -0.0555), (0.078, -0.053), (0.0808, -0.047)], "x", -0.0028, 0.0028), 0.0005)
    g.pivots["Trigger"] = (0.0, 0.081, -0.040)

    # Buffer tube and collapsible stock.
    g.shape("Lower", M["alu"], lambda bm: add_cylinder(bm, "y", (0.0, -0.002), -0.19, -0.004, 0.0146, segs=32), 0.001)
    g.shape("Lower", M["steel_dark"], lambda bm: add_cylinder(bm, "y", (0.0, -0.002), -0.016, -0.005, 0.0172, segs=12), 0.0008)
    stock = [(-0.100, 0.0165), (-0.245, 0.0195), (-0.256, 0.016), (-0.258, -0.085), (-0.246, -0.092),
             (-0.205, -0.068), (-0.150, -0.034), (-0.120, -0.024), (-0.100, -0.022)]
    def stock_shape(bm):
        add_prism(bm, stock, "x", -0.0185, 0.0185)
        for v in bm.verts:  # full width around the buffer tube, a slim leg below it
            v.co.x *= 1.0 - 0.38 * min(max((-0.012 - v.co.z) / 0.05, 0.0), 1.0)

    def stock_cuts(bm):
        add_box(bm, (-0.03, -0.238, -0.074), (0.03, -0.214, -0.066))  # sling slot
        for side in (-1, 1):  # lightening pockets on both sides of the leg
            add_prism(bm, [(-0.236, -0.026), (-0.19, -0.026), (-0.236, -0.06)], "x", *sorted((side * 0.0088, side * 0.03)))
        add_cylinder(bm, "y", (0.0, -0.002), -0.15, -0.098, 0.0152, segs=24)  # open front around the tube

    g.shape("Lower", M["polymer"], stock_shape, 0.0045, 3, cut=stock_cuts)
    g.shape("Lower", M["steel_dark"], lambda bm: add_box(bm, (-0.0045, -0.152, -0.03), (0.0045, -0.112, -0.024)), 0.0012)  # adjustment latch
    g.shape("Lower", M["polymer"], lambda bm: add_prism(bm, [(-0.215, 0.0195), (-0.13, 0.0175), (-0.125, 0.025), (-0.205, 0.028)],
            "x", -0.0125, 0.0125), 0.003, 3)  # cheek rest
    g.shape("Lower", M["rubber"], lambda bm: add_prism(bm, [(-0.255, 0.0185), (-0.267, 0.0185), (-0.269, -0.090), (-0.255, -0.088)], "x", -0.0188, 0.0188), 0.004, 3)

    # Handguard (free-float tube with slots and a top rail), barrel, gas block hidden inside, flash hider.
    hg_y0, hg_y1 = 0.179, 0.505
    oct_section = [(x, z) for x, z in [(0.0089, -0.0225), (0.0205, -0.011), (0.0205, 0.0055), (0.0105, 0.0118), (-0.0105, 0.0118),
                                             (-0.0205, 0.0055), (-0.0205, -0.011), (-0.0089, -0.0225)]]

    def handguard_cuts(bm):
        add_cylinder(bm, "y", (0.0, 0.0), hg_y1 - 0.02, hg_y1 + 0.02, 0.0155, segs=32)
        for i in range(5):
            y = hg_y0 + 0.03 + i * 0.058
            for side in (-1, 1):
                add_box(bm, (side * 0.0205 - 0.004, y, -0.0065), (side * 0.0205 + 0.004, y + 0.032, 0.0015))
            add_box(bm, (-0.0035, y, -0.03), (0.0035, y + 0.032, -0.0195))

    g.shape("Upper", M["alu"], lambda bm: add_prism(bm, oct_section, "y", hg_y0, hg_y1), 0.0011, 3, cut=handguard_cuts)
    g.shape("Upper", M["alu"], lambda bm: add_prism(bm, rail, "y", hg_y0 + 0.002, hg_y1 - 0.002), 0.0005,
            cut=lambda bm: rail_slots(bm, hg_y0 + 0.002, hg_y1 - 0.002))
    g.shape("Upper", M["steel_dark"], lambda bm: add_cylinder(bm, "y", (0.0, 0.0), 0.178, 0.192, 0.0172, segs=12), 0.0008)
    g.shape("Upper", M["steel"], lambda bm: add_cylinder(bm, "y", (0.0, 0.0), 0.18, 0.548, 0.0082, segs=32), 0.0006)
    g.shape("Upper", M["steel_dark"], lambda bm: add_cylinder(bm, "y", (0.0, 0.0), 0.547, 0.602, 0.0108, segs=32), 0.0009,
            cut=lambda bm: [add_cylinder(bm, "y", (0.0, 0.0), 0.58, 0.61, 0.0058, segs=24)] +
            [add_box(bm, (0.012 * math.cos(math.radians(a)) - 0.0016, 0.567, 0.012 * math.sin(math.radians(a)) - 0.0016),
                     (0.012 * math.cos(math.radians(a)) + 0.0016, 0.598, 0.012 * math.sin(math.radians(a)) + 0.0016))
             for a in (0, 60, 120, 180)])

    # Red dot sight on a riser mount.
    OZ = 0.058  # optic axis height above the bore

    def mount(bm):
        add_prism(bm, [(-0.012, 0.0187), (0.012, 0.0187), (0.0105, 0.04), (-0.0105, 0.04)], "y", 0.046, 0.094)

    g.shape("Upper", M["alu"], mount, 0.0012, 3, cut=lambda bm: add_box(bm, (-0.03, 0.058, 0.0187), (0.03, 0.082, 0.03)))
    g.shape("Upper", M["steel_dark"], lambda bm: [add_cylinder(bm, "x", (y, 0.024), 0.0115, 0.0145, 0.0028, segs=16) for y in (0.052, 0.088)], 0.0004)
    g.shape("Upper", M["alu"], lambda bm: add_tube(bm, "y", (0.0, OZ), 0.042, 0.098, 0.0185, 0.0152, segs=40), 0.0008)
    g.shape("Upper", M["alu"], lambda bm: add_prism(bm, [(-0.008, 0.0395), (0.008, 0.0395), (0.008, OZ - 0.012), (-0.008, OZ - 0.012)], "y", 0.05, 0.09), 0.001)
    g.shape("Upper", M["alu"], lambda bm: add_cylinder(bm, "x", (0.068, OZ), 0.016, 0.0255, 0.0075, segs=24), 0.0008)  # brightness knob
    g.shape("Upper", M["alu"], lambda bm: add_cylinder(bm, "z", (0.0, 0.07), OZ + 0.016, OZ + 0.023, 0.0062, segs=24), 0.0006)  # windage cap
    g.shape("Lens", M["glass"], lambda bm: add_cylinder(bm, "y", (0.0, OZ), 0.0905, 0.0915, 0.0153, segs=40), 0.0)

    # Curved 30-round magazine.
    mag = [(0.1215, -0.020), (0.1785, -0.020), (0.179, -0.077), (0.183, -0.120), (0.192, -0.160), (0.2015, -0.1955),
           (0.205, -0.2035), (0.151, -0.2135), (0.145, -0.206), (0.137, -0.168), (0.1295, -0.125), (0.1245, -0.080)]
    g.shape("Magazine", M["tan"], lambda bm: add_prism(bm, mag, "x", -0.0111, 0.0111), 0.0016, 3,
            cut=lambda bm: [add_box(bm, (s * 0.0111 - 0.0006, 0.135, -0.165), (s * 0.0111 + 0.0006, 0.178, -0.085)) for s in (-1, 1)])
    g.shape("Magazine", M["brass"], lambda bm: add_cylinder(bm, "y", (0.0028, -0.0155), 0.124, 0.16, 0.0048, 0.0048, 20), 0.0004)
    g.shape("Magazine", M["brass"], lambda bm: add_cylinder(bm, "y", (0.0028, -0.0155), 0.16, 0.176, 0.0048, 0.0018, 20), 0.0003)

    g.pivots["Magazine"] = (0.0, 0.165, -0.115)
    g.markers = {"Muzzle": (0, 0.603, 0), "Sight": (0, 0.07, OZ), "Eject": (0.014, 0.09, 0.0),
                 "Support": (0, 0.33, -0.026), "Dot": (0, 0.0905, OZ)}
    g.origin = Vector((0.0, 0.0226, -0.078))
    return g


def build_sniper(M):
    """A bolt-action precision rifle on a chassis, with a large scope (generic design).
    The grip, trigger and magazine well sit where the carbine's do, so it is held the same way."""
    g = Gun("sniper", 1024)
    OZ = 0.070  # scope axis above the bore

    # Action: a round receiver with a flat rail on top and the ejection port on the right.
    def receiver_cuts(bm):
        add_box(bm, (0.006, 0.070, -0.006), (0.03, 0.150, 0.011))  # ejection port
        add_cylinder(bm, "y", (0.0, 0.0), -0.06, 0.19, 0.0112, segs=24)  # bolt raceway
        add_box(bm, (0.009, -0.06, -0.0045), (0.03, 0.024, 0.0045))  # slot the bolt handle runs in

    g.shape("Upper", M["steel"], lambda bm: add_cylinder(bm, "y", (0.0, 0.0), -0.032, 0.196, 0.0172, segs=40), 0.0008, cut=receiver_cuts)
    g.shape("Upper", M["steel_dark"], lambda bm: add_cylinder(bm, "y", (0.0, 0.0), 0.188, 0.214, 0.0188, segs=12), 0.001)  # barrel nut
    rail = [(-0.008, 0.0165), (0.008, 0.0165), (0.0106, 0.0192), (0.0106, 0.0209), (0.0082, 0.0234), (-0.0082, 0.0234), (-0.0106, 0.0209), (-0.0106, 0.0192)]

    def rail_slots(bm):
        y = -0.024
        while y + 0.0053 < 0.208:
            add_box(bm, (-0.03, y, 0.0205), (0.03, y + 0.0053, 0.03))
            y += 0.01

    g.shape("Upper", M["alu"], lambda bm: add_prism(bm, rail, "y", -0.028, 0.210), 0.0005, cut=rail_slots)
    g.shape("Upper", M["alu"], lambda bm: add_box(bm, (-0.0075, -0.028, 0.012), (0.0075, 0.210, 0.0168)), 0.0006)

    # Bolt: the body, the shroud at the back and the handle with its ball knob.
    def bolt(bm):
        add_cylinder(bm, "y", (0.0, 0.0), -0.046, 0.150, 0.0106, segs=28)
        add_cylinder(bm, "y", (0.0, 0.0), -0.066, -0.040, 0.0128, 0.0118, segs=28)
        add_cylinder(bm, "x", (0.008, -0.001), 0.006, 0.040, 0.0042, 0.0036, segs=16)
        for v in bm.verts:  # the handle sweeps down and back
            if v.co.x > 0.014:
                v.co.z -= (v.co.x - 0.014) * 0.55
                v.co.y -= (v.co.x - 0.014) * 0.35
    g.shape("Bolt", M["bright"], bolt, 0.0006,
            cut=lambda bm: [add_cylinder(bm, "y", (0.0105 * math.cos(math.radians(a)), 0.0105 * math.sin(math.radians(a))), 0.02, 0.14, 0.0022, segs=10) for a in (20, 80, 140, 200, 260, 320)])
    g.shape("Bolt", M["polymer"], lambda bm: add_sphere(bm, (0.0445, -0.0027, -0.0178), 0.0098, segs=20), 0.0)
    g.pivots["Bolt"] = (0.0, 0.05, 0.0)

    # Heavy fluted barrel and a ported muzzle brake.
    g.shape("Upper", M["steel"], lambda bm: add_cylinder(bm, "y", (0.0, 0.0), 0.21, 0.80, 0.0128, 0.0102, segs=36), 0.0006,
            cut=lambda bm: [add_cylinder(bm, "y", (0.0135 * math.cos(math.radians(a)), 0.0135 * math.sin(math.radians(a))), 0.29, 0.74, 0.0036, segs=12)
                            for a in range(0, 360, 60)])
    brake = [(-0.0155, -0.0105), (0.0155, -0.0105), (0.0175, -0.004), (0.0175, 0.004), (0.0155, 0.0105), (-0.0155, 0.0105), (-0.0175, 0.004), (-0.0175, -0.004)]

    def brake_cuts(bm):
        add_cylinder(bm, "y", (0.0, 0.0), 0.79, 0.90, 0.0066, segs=24)
        for y in (0.815, 0.836, 0.857):
            add_box(bm, (-0.03, y, -0.0048), (0.03, y + 0.011, 0.0048))

    g.shape("Upper", M["steel_dark"], lambda bm: add_prism(bm, brake, "y", 0.798, 0.878), 0.0012, 3, cut=brake_cuts)

    # Chassis: forend, magazine well, trigger guard and the spine that carries the stock.
    lower = [(-0.030, -0.0100), (0.440, -0.0100), (0.440, -0.030), (0.425, -0.0405), (0.190, -0.0405), (0.181, -0.046),
             (0.181, -0.066), (0.173, -0.070), (0.119, -0.070), (0.1165, -0.050), (0.112, -0.0525), (0.108, -0.059),
             (0.060, -0.059), (0.050, -0.040), (0.0, -0.040), (-0.020, -0.036), (-0.030, -0.024)]
    lower_hole = [(0.062, -0.0425), (0.107, -0.0425), (0.105, -0.0545), (0.065, -0.0545)]

    def lower_cuts(bm):
        add_prism(bm, lower_hole, "x", -0.03, 0.03)
        add_box(bm, (-0.0118, 0.121, -0.09), (0.0118, 0.179, -0.02))  # magazine well
        add_box(bm, (-0.0128, 0.205, -0.02), (0.0128, 0.46, 0.01))  # barrel channel
        for i in range(5):  # slots along the forend
            y = 0.232 + i * 0.038
            add_box(bm, (-0.04, y, -0.031), (0.04, y + 0.024, -0.024))

    g.shape("Lower", M["alu"], lambda bm: add_prism(bm, lower, "x", -0.0200, 0.0200), 0.0014, 3, cut=lower_cuts)
    for side in (-1, 1):  # sand-coloured side panels on the forend
        g.shape("Lower", M["sand"], lambda bm, s=side: add_prism(bm, [(0.215, -0.0125), (0.432, -0.0125), (0.432, -0.021), (0.215, -0.021)], "x",
                *sorted((s * 0.0196, s * 0.0222))), 0.0009)
    g.shape("Lower", M["steel"], lambda bm: add_cylinder(bm, "x", (0.150, -0.022), -0.0212, 0.0212, 0.0026, segs=16), 0.0003)
    g.shape("Lower", M["steel_dark"], lambda bm: add_prism(bm, [(0.108, -0.058), (0.118, -0.058), (0.117, -0.072), (0.111, -0.074)], "x", -0.004, 0.004), 0.0008)  # mag release
    g.shape("Lower", M["stipple"], lambda bm: add_prism(bm, [(0.058, -0.036), (0.054, -0.048), (0.042, -0.072), (0.040, -0.082),
            (0.026, -0.108), (0.024, -0.1135), (0.018, -0.1165), (-0.008, -0.1145), (-0.010, -0.110), (0.006, -0.072),
            (0.024, -0.038), (0.0185, -0.035)], "x", -0.0138, 0.0138), 0.0055, 4)
    g.shape("Trigger", M["steel"], lambda bm: add_prism(bm, [(0.078, -0.040), (0.084, -0.040), (0.0855, -0.047), (0.0835, -0.053),
            (0.079, -0.0555), (0.078, -0.053), (0.0808, -0.047)], "x", -0.0028, 0.0028), 0.0005)
    g.pivots["Trigger"] = (0.0, 0.081, -0.040)

    # Skeleton stock: a beam below the bolt's path, a lower strut, a raised cheek rest and a butt pad.
    stock = [(-0.030, -0.012), (-0.296, -0.010), (-0.314, 0.018), (-0.338, 0.018), (-0.342, 0.012), (-0.342, -0.110),
             (-0.330, -0.118), (-0.290, -0.112), (-0.110, -0.060), (-0.060, -0.046), (-0.030, -0.040)]

    def stock_cuts(bm):
        add_prism(bm, [(-0.088, -0.026), (-0.290, -0.024), (-0.300, -0.092), (-0.120, -0.046)], "x", -0.04, 0.04)  # the open middle
        add_box(bm, (-0.04, -0.326, -0.104), (0.04, -0.308, -0.096))  # sling slot

    g.shape("Lower", M["alu"], lambda bm: add_prism(bm, stock, "x", -0.0165, 0.0165), 0.003, 3, cut=stock_cuts)
    g.shape("Lower", M["sand"], lambda bm: add_prism(bm, [(-0.166, 0.014), (-0.286, 0.016), (-0.292, 0.040), (-0.280, 0.047), (-0.176, 0.045), (-0.162, 0.034)],
            "x", -0.0175, 0.0175), 0.0055, 4)  # cheek rest
    for y in (-0.190, -0.262):  # cheek rest posts
        g.shape("Lower", M["steel"], lambda bm, y=y: add_cylinder(bm, "z", (0.0, y), -0.012, 0.018, 0.0042, segs=14), 0.0004)
    g.shape("Lower", M["steel_dark"], lambda bm: add_cylinder(bm, "x", (-0.226, -0.016), 0.016, 0.0235, 0.0068, segs=18), 0.0008)  # height knob
    g.shape("Lower", M["rubber"], lambda bm: add_prism(bm, [(-0.340, 0.020), (-0.357, 0.018), (-0.360, -0.118), (-0.342, -0.121)], "x", -0.0178, 0.0178), 0.004, 3)

    # Scope: main tube, objective bell, eyepiece, turrets, two rings.
    def scope(bm):
        add_lathe(bm, "y", (0.0, OZ), [(-0.092, 0.0232), (-0.022, 0.0232), (0.012, 0.0172), (0.250, 0.0172),
                (0.305, 0.0305), (0.372, 0.0305)], segs=40)

    def scope_cuts(bm):
        add_cylinder(bm, "y", (0.0, OZ), 0.352, 0.40, 0.0278, segs=40)
        add_cylinder(bm, "y", (0.0, OZ), -0.11, -0.082, 0.0204, segs=40)

    g.shape("Upper", M["alu"], scope, 0.001, 3, cut=scope_cuts)
    g.shape("Upper", M["rubber"], lambda bm: add_tube(bm, "y", (0.0, OZ), -0.078, -0.050, 0.0246, 0.0228, segs=40), 0.0008,
            cut=lambda bm: [add_tube(bm, "y", (0.0, OZ), y, y + 0.002, 0.03, 0.0238, segs=40) for y in np.arange(-0.074, -0.052, 0.0045)])  # zoom ring
    g.shape("Upper", M["alu"], lambda bm: add_box(bm, (-0.0195, 0.118, OZ - 0.0195), (0.0195, 0.158, OZ + 0.0195)), 0.004, 3)  # turret block
    g.shape("Upper", M["steel_dark"], lambda bm: add_cylinder(bm, "z", (0.0, 0.138), OZ + 0.018, OZ + 0.041, 0.0142, 0.0136, segs=28), 0.001,
            cut=lambda bm: [add_box(bm, (0.0138 * math.cos(math.radians(a)) - 0.0012, 0.138 + 0.0138 * math.sin(math.radians(a)) - 0.0012, OZ + 0.028),
                                    (0.0138 * math.cos(math.radians(a)) + 0.0012, 0.138 + 0.0138 * math.sin(math.radians(a)) + 0.0012, OZ + 0.05))
                            for a in range(0, 360, 30)])
    g.shape("Upper", M["steel_dark"], lambda bm: add_cylinder(bm, "x", (0.138, OZ), 0.018, 0.038, 0.0128, 0.0122, segs=28), 0.001)  # windage
    g.shape("Upper", M["steel_dark"], lambda bm: add_cylinder(bm, "x", (0.138, OZ), -0.034, -0.018, 0.0118, segs=28), 0.001)  # parallax
    for y in (0.050, 0.212):
        g.shape("Upper", M["steel_dark"], lambda bm, y=y: add_tube(bm, "y", (0.0, OZ), y, y + 0.022, 0.0218, 0.0170, segs=32), 0.0009)
        g.shape("Upper", M["steel_dark"], lambda bm, y=y: add_prism(bm, [(-0.0118, 0.0234), (0.0118, 0.0234), (0.0098, OZ - 0.016), (-0.0098, OZ - 0.016)],
                "y", y, y + 0.022), 0.0009)
        for side in (-1, 1):
            g.shape("Upper", M["steel"], lambda bm, y=y, s=side: add_cylinder(bm, "z", (s * 0.0255, y + 0.011), OZ - 0.004, OZ + 0.004, 0.0024, segs=10), 0.0003)
            g.shape("Upper", M["steel_dark"], lambda bm, y=y, s=side: add_box(bm, (s * 0.021, y + 0.003, OZ - 0.0045), (s * 0.029, y + 0.019, OZ + 0.0045)), 0.0008)
    g.shape("Glass", M["glass"], lambda bm: add_cylinder(bm, "y", (0.0, OZ), 0.3525, 0.3545, 0.0279, segs=40), 0.0)
    g.shape("Glass", M["glass"], lambda bm: add_cylinder(bm, "y", (0.0, OZ), -0.0845, -0.0825, 0.0205, segs=40), 0.0)

    # Folded bipod under the forend.
    g.shape("Lower", M["steel_dark"], lambda bm: add_box(bm, (-0.017, 0.398, -0.052), (0.017, 0.428, -0.0395)), 0.0015)
    for side in (-1, 1):
        g.shape("Lower", M["alu"], lambda bm, s=side: add_cylinder(bm, "y", (s * 0.0125, -0.0500), 0.205, 0.405, 0.0058, segs=16), 0.0008)
        g.shape("Lower", M["rubber"], lambda bm, s=side: add_cylinder(bm, "y", (s * 0.0125, -0.0500), 0.192, 0.212, 0.0074, 0.0068, segs=16), 0.0012)

    # Short box magazine.
    mag = [(0.1215, -0.020), (0.1785, -0.020), (0.1790, -0.094), (0.1760, -0.100), (0.1250, -0.100), (0.1215, -0.094)]
    g.shape("Magazine", M["steel_dark"], lambda bm: add_prism(bm, mag, "x", -0.0114, 0.0114), 0.0014, 3)
    g.shape("Magazine", M["polymer"], lambda bm: add_prism(bm, [(0.119, -0.098), (0.181, -0.098), (0.181, -0.106), (0.176, -0.110), (0.124, -0.110), (0.119, -0.106)],
            "x", -0.0132, 0.0132), 0.0018, 3)
    g.shape("Magazine", M["brass"], lambda bm: add_cylinder(bm, "y", (0.0, -0.0150), 0.124, 0.160, 0.0058, 0.0058, 20), 0.0004)
    g.shape("Magazine", M["brass"], lambda bm: add_cylinder(bm, "y", (0.0, -0.0150), 0.160, 0.177, 0.0058, 0.0020, 20), 0.0003)
    g.pivots["Magazine"] = (0.0, 0.150, -0.060)

    g.markers = {"Muzzle": (0, 0.880, 0), "Sight": (0, -0.084, OZ), "Eject": (0.016, 0.110, 0.003),
                 "Support": (0, 0.310, -0.0405)}
    g.origin = Vector((0.0, 0.0226, -0.078))
    return g


def build_toolgun(M):
    """The sandbox tools (Gravity Gun, Launcher, Remover, Resizer, Welder): one handheld
    field device with a pistol grip, a front grip and an emitter. The Glow part (light
    strips, status bar, emitter lens) is tinted per tool in the game."""
    g = Gun("toolgun", 1024)
    HW = 0.028  # half the body width
    body = [(-0.058, 0.004), (-0.058, 0.040), (-0.044, 0.056), (0.168, 0.056), (0.196, 0.036), (0.196, -0.002),
            (0.172, -0.014), (-0.040, -0.014)]

    def body_cuts(bm):
        for side in (-1, 1):  # recessed side panels with the light strips
            add_box(bm, (side * HW - 0.0016, 0.004, 0.012), (side * HW + 0.0016, 0.152, 0.042))
        for i in range(6):  # vents under the front
            y = 0.118 + i * 0.0085
            add_box(bm, (-0.02, y, -0.02), (0.02, y + 0.0042, -0.008))

    g.shape("Body", M["grey"], lambda bm: add_prism(bm, body, "x", -HW, HW), 0.004, 4, cut=body_cuts)
    for side in (-1, 1):
        g.shape("Body", M["polymer"], lambda bm, s=side: add_box(bm, (s * (HW - 0.0016) - 0.0011, 0.006, 0.014), (s * (HW - 0.0016) + 0.0011, 0.15, 0.040)), 0.0008)
        g.shape("Glow", M["white"], lambda bm, s=side: add_box(bm, (s * (HW - 0.0004) - 0.0006, 0.02, 0.024), (s * (HW - 0.0004) + 0.0006, 0.136, 0.030)), 0.0004)
        for x in (0.0, 0.03):  # bolts
            g.shape("Body", M["steel"], lambda bm, s=side, x=x: add_cylinder(bm, "x", (0.03 + x * 3.0, 0.0), s * HW - 0.0006, s * HW + s * 0.0012, 0.0024, segs=12), 0.0003)
    # Heat sink fins along the top.
    for i in range(9):
        y = 0.02 + i * 0.0155
        g.shape("Body", M["alu"], lambda bm, y=y: add_box(bm, (-0.021, y, 0.054), (0.021, y + 0.0042, 0.068)), 0.0006)
    g.shape("Body", M["alu"], lambda bm: add_box(bm, (-0.006, 0.012, 0.054), (0.006, 0.16, 0.070)), 0.0008)

    # Display hood behind the fins. The game draws the tool menu on its tilted rear face
    # (the Screen marker is the middle of that face).
    face0, along, out = Vector((0.0, -0.050, 0.056)), Vector((0.0, 0.4657, 0.8849)), Vector((0.0, -0.8849, 0.4657))

    def on_face(s, depth):
        point = face0 + along * s + out * depth
        return (point.y, point.z)

    hood = [(-0.050, 0.046), (-0.050, 0.056), (-0.030, 0.094), (-0.006, 0.094), (0.008, 0.068), (0.008, 0.046)]
    g.shape("Body", M["grey"], lambda bm: add_prism(bm, hood, "x", -0.0265, 0.0265), 0.0022, 3,
            cut=lambda bm: add_prism(bm, [on_face(0.0035, 0.004), on_face(0.0395, 0.004), on_face(0.0395, -0.0014), on_face(0.0035, -0.0014)], "x", -0.0232, 0.0232))
    g.shape("Body", M["glass"], lambda bm: add_prism(bm, [on_face(0.0038, -0.0014), on_face(0.0392, -0.0014), on_face(0.0392, -0.0008), on_face(0.0038, -0.0008)],
            "x", -0.0229, 0.0229), 0.0)
    for side in (-1, 1):  # two buttons beside the hood
        g.shape("Body", M["rubber"], lambda bm, s=side: add_cylinder(bm, "x", (-0.020, 0.062), s * 0.0262, s * 0.0281, 0.0032, segs=14), 0.0004)

    # Emitter: a collar, a lens and three prongs reaching forward.
    EZ = 0.022
    g.shape("Body", M["alu"], lambda bm: add_cylinder(bm, "y", (0.0, EZ), 0.188, 0.214, 0.031, 0.029, segs=40), 0.0012)
    g.shape("Body", M["steel_dark"], lambda bm: add_tube(bm, "y", (0.0, EZ), 0.212, 0.236, 0.026, 0.019, segs=40), 0.0008)
    g.shape("Glow", M["white"], lambda bm: add_cylinder(bm, "y", (0.0, EZ), 0.222, 0.226, 0.0188, segs=40), 0.0)
    g.shape("Glow", M["white"], lambda bm: add_tube(bm, "y", (0.0, EZ), 0.2145, 0.2175, 0.0298, 0.0268, segs=40), 0.0)
    for a in (90, 210, 330):
        def prong(bm, a=a):
            # Drawn on top of the emitter axis (v = distance from it), then turned to angle a.
            add_prism(bm, [(0.212, 0.020), (0.258, 0.026), (0.266, 0.021), (0.262, 0.016), (0.216, 0.012)], "x", -0.0032, 0.0032)
            c, s = math.cos(math.radians(a)), math.sin(math.radians(a))
            for v in bm.verts:
                side, r = v.co.x, v.co.z
                v.co.x = r * c - side * s
                v.co.z = EZ + r * s + side * c
        g.shape("Body", M["steel_dark"], prong, 0.0008)

    # Battery pack at the back with grip ribs and a charge bar on top.
    def battery_cuts(bm):
        for i in range(5):
            y = -0.104 + i * 0.0095
            for side in (-1, 1):
                add_box(bm, (side * 0.0262 - 0.0012, y, 0.0), (side * 0.0262 + 0.0012, y + 0.0045, 0.036))
    g.shape("Body", M["polymer"], lambda bm: add_prism(bm, [(-0.112, 0.004), (-0.112, 0.038), (-0.104, 0.046), (-0.056, 0.046), (-0.056, -0.006), (-0.104, -0.006)],
            "x", -0.0262, 0.0262), 0.0035, 3, cut=battery_cuts)
    g.shape("Glow", M["white"], lambda bm: add_box(bm, (-0.009, -0.1, 0.0455), (0.009, -0.066, 0.048)), 0.0004)

    # Pistol grip with a rubber overmold, trigger guard and trigger.
    grip = [(0.036, -0.012), (0.030, -0.040), (0.022, -0.075), (0.016, -0.106), (0.010, -0.116), (-0.020, -0.118),
            (-0.030, -0.110), (-0.022, -0.075), (-0.014, -0.040), (-0.016, -0.012)]
    g.shape("Body", M["stipple"], lambda bm: add_prism(bm, grip, "x", -0.0165, 0.0165), 0.006, 4)
    g.shape("Body", M["rubber"], lambda bm: add_prism(bm, [(0.012, -0.112), (-0.024, -0.114), (-0.031, -0.108), (-0.032, -0.122), (0.014, -0.124)],
            "x", -0.0172, 0.0172), 0.003, 3)
    guard = [(0.034, -0.014), (0.098, -0.014), (0.098, -0.022), (0.090, -0.052), (0.078, -0.060), (0.034, -0.060), (0.030, -0.050)]
    g.shape("Body", M["alu"], lambda bm: add_prism(bm, guard, "x", -0.006, 0.006), 0.0012, 3,
            cut=lambda bm: add_prism(bm, [(0.040, -0.018), (0.090, -0.018), (0.085, -0.048), (0.076, -0.054), (0.040, -0.054)], "x", -0.02, 0.02))
    g.shape("Trigger", M["polymer"], lambda bm: add_prism(bm, [(0.050, -0.016), (0.062, -0.016), (0.064, -0.030), (0.060, -0.044), (0.054, -0.046), (0.056, -0.030)],
            "x", -0.0035, 0.0035), 0.0008)
    g.pivots["Trigger"] = (0.0, 0.058, -0.016)

    # Front grip for the other hand.
    g.shape("Body", M["alu"], lambda bm: add_box(bm, (-0.012, 0.12, -0.022), (0.012, 0.158, -0.012)), 0.0015)
    g.shape("Body", M["rubber"], lambda bm: add_cylinder(bm, "z", (0.0, 0.139), -0.098, -0.02, 0.0155, 0.0168, segs=32), 0.003, 3,
            cut=lambda bm: [add_tube(bm, "z", (0.0, 0.139), z, z + 0.0025, 0.03, 0.0158, segs=32) for z in np.arange(-0.088, -0.03, 0.01)])
    g.shape("Body", M["alu"], lambda bm: add_cylinder(bm, "z", (0.0, 0.139), -0.106, -0.096, 0.0175, segs=32), 0.0015)

    screen = face0 + along * 0.0215 - out * 0.0004
    g.markers = {"Muzzle": (0, 0.268, EZ), "Sight": (0, 0.0, 0.075), "Eject": (0.03, 0.08, 0.03),
                 "Support": (0, 0.139, -0.058), "Screen": tuple(screen)}
    g.origin = Vector((0.0, 0.004, -0.064))
    return g


SHADERS = {}
BUILDERS = {"pistol": build_pistol, "admin": build_admin, "shotgun": build_shotgun, "rifle": build_rifle,
            "sniper": build_sniper, "toolgun": build_toolgun}


def main():
    os.makedirs(OUT, exist_ok=True)
    if PREVIEW:
        os.makedirs(PREVIEW, exist_ok=True)
    for gun_id, builder in BUILDERS.items():
        if ONLY and gun_id not in ONLY:
            continue
        bpy.ops.wm.read_factory_settings(use_empty=True)
        SHADERS.clear()
        builder(materials()).finish()


if __name__ == "__main__":
    main()
