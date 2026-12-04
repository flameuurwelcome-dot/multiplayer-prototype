"""Generate the game pines with Blender Sapling Tree Gen.

Run Blender in background mode with this script, followed by -- and the path to
the installed add_curve_sapling package. Tested with Blender 4.3.2 and Sapling
from Blender Add-ons commit e08c38b02564f07eb9f0f01258b513eb0e511e05.
"""
import ast
from math import atan2, cos, pi, sin
from pathlib import Path
import sys

import bmesh
import bpy


addon_dir = Path(sys.argv[sys.argv.index("--") + 1]).resolve()
sys.path.insert(0, str(addon_dir.parent))
import add_curve_sapling

add_curve_sapling.register()
preset = ast.literal_eval((addon_dir / "presets" / "douglas_fir.py").read_text())
accepted = {prop.identifier for prop in bpy.ops.curve.tree_add.get_rna_type().properties}
output = Path(__file__).resolve().parent.parent / "assets" / "trees"
output.mkdir(parents=True, exist_ok=True)

def decimate(obj, budget):
    bpy.context.view_layer.objects.active = obj
    obj.data.calc_loop_triangles()
    modifier = obj.modifiers.new("Triangle budget", "DECIMATE")
    modifier.ratio = min(1.0, budget / len(obj.data.loop_triangles))
    bpy.ops.object.modifier_apply(modifier=modifier.name)


def proxy_trunk(points, material):
    vertices = []
    faces = []
    sides = 6
    for center, radius in points:
        for side in range(sides):
            yaw = side * 2 * pi / sides
            vertices.append((center.x + cos(yaw) * radius, center.y + sin(yaw) * radius, center.z))
    for ring in range(len(points) - 1):
        for side in range(sides):
            a = ring * sides + side
            b = ring * sides + (side + 1) % sides
            faces.append((a, b, b + sides, a + sides))
    mesh = bpy.data.meshes.new("TrunkProxy")
    mesh.from_pydata(vertices, [], faces)
    mesh.materials.append(material)
    mesh.uv_layers.new(name="UVMap")
    for face in mesh.polygons:
        face.use_smooth = True
    obj = bpy.data.objects.new("TrunkProxy", mesh)
    bpy.context.collection.objects.link(obj)
    return obj


def join_tree(bark, leaves, name):
    bpy.ops.object.select_all(action="DESELECT")
    for part in (bark, leaves):
        part.select_set(True)
    bpy.context.view_layer.objects.active = bark
    bpy.ops.object.join()
    bark.name = name
    bark.data.calc_loop_triangles()
    print(name, len(bark.data.loop_triangles), "triangles")


for variant, (seed, height, branches, length) in enumerate([
    (37, 9.4, 31, (1.0, 0.23, 0.62, 0.40)),
    (96, 11.3, 33, (1.0, 0.18, 0.60, 0.42)),
    (53, 7.8, 27, (1.0, 0.27, 0.64, 0.43)),
], 1):
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete()
    settings = dict(
        preset, seed=seed, scale=height, scaleV=0.0, levels=3, branches=(0, branches, 7, 0),
        length=length, bevelRes=0, resU=2, showLeaves=True, leafShape="rect",
        leafScale=0.96, leafScaleV=0.31, leafScaleX=0.74, leaves=10, useArm=False,
    )
    bpy.ops.curve.tree_add(**{key: value for key, value in settings.items() if key in accepted})
    bark = bpy.data.objects["tree"]
    leaves = bpy.data.objects["leaves"]
    leaves.parent = None
    trunk = bark.data.splines[0].bezier_points
    rings = []
    for index in range(7):
        point = trunk[round(index * (len(trunk) - 1) / 6)]
        center = point.co.copy()
        center.x *= 0.88
        center.y *= 0.88
        rings.append((center, max(0.018, bark.data.bevel_depth * point.radius)))
    # Needle cards carry the finest branches. Keep only the limbs that affect the silhouette.
    for spline in list(bark.data.splines):
        points = spline.bezier_points
        if points and max(point.radius for point in points) * bark.data.bevel_depth < 0.012:
            bark.data.splines.remove(spline)
    bpy.ops.object.select_all(action="DESELECT")
    bark.select_set(True)
    bpy.context.view_layer.objects.active = bark
    bpy.ops.object.convert(target="MESH")
    bark = bpy.context.object
    bark.name = "Bark"
    leaves.name = "Needles"
    # Joining meshes pairs UV layers by name. Export the needle cards in the same UV set as the bark.
    leaf_uv = leaves.data.uv_layers.active
    leaf_uv.name = bark.data.uv_layers.active.name
    for face in leaves.data.polygons:
        for loop, uv in zip(face.loop_indices, ((1, 0), (1, 1), (0, 1), (0, 0))):
            leaf_uv.data[loop].uv = uv
    for part in (bark, leaves):
        for vertex in part.data.vertices:
            taper = 0.94 - 0.19 * min(vertex.co.z / height, 1.0)
            vertex.co.x *= taper
            vertex.co.y *= taper
        material = bpy.data.materials.get(part.name) or bpy.data.materials.new(part.name)
        part.data.materials.clear()
        part.data.materials.append(material)
    decimate(bark, 570)
    middle_bark = proxy_trunk(rings, bark.data.materials[0])
    middle_leaves = leaves.copy()
    middle_leaves.data = middle_leaves.data.copy()
    bpy.context.collection.objects.link(middle_leaves)
    # Keep complete needle cards on the outer crown so the middle mesh has the same silhouette.
    cards = bmesh.new()
    cards.from_mesh(middle_leaves.data)
    silhouette = {}
    for face in cards.faces:
        center = face.calc_center_median()
        angle = atan2(center.y, center.x)
        bin_key = (int(center.z / 0.49), int((angle + pi) * (10 / (2 * pi))))
        if bin_key not in silhouette or center.xy.length_squared > silhouette[bin_key][0]:
            silhouette[bin_key] = (center.xy.length_squared, face)
    kept = {face for _, face in silhouette.values()}
    bmesh.ops.delete(cards, geom=[face for face in cards.faces if face not in kept], context="FACES")
    for face in kept:
        center = face.calc_center_median()
        for vertex in face.verts:
            vertex.co = center + (vertex.co - center) * 1.37
    cards.to_mesh(middle_leaves.data)
    cards.free()
    join_tree(middle_bark, middle_leaves, "PineLOD1")
    join_tree(bark, leaves, "Pine")
    bpy.ops.export_scene.gltf(
        filepath=str(output / f"douglas_fir_{variant}.glb"),
        export_format="GLB",
        export_animations=False,
        export_draco_mesh_compression_enable=False,
    )
