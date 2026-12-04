"""Generate the game pines with Blender Sapling Tree Gen.

Run Blender in background mode with this script, followed by -- and the path to
the installed add_curve_sapling package. Tested with Blender 4.3.2 and Sapling
from Blender Add-ons commit e08c38b02564f07eb9f0f01258b513eb0e511e05.
"""
import ast
from pathlib import Path
import sys

import bpy


addon_dir = Path(sys.argv[sys.argv.index("--") + 1]).resolve()
sys.path.insert(0, str(addon_dir.parent))
import add_curve_sapling

add_curve_sapling.register()
preset = ast.literal_eval((addon_dir / "presets" / "douglas_fir.py").read_text())
accepted = {prop.identifier for prop in bpy.ops.curve.tree_add.get_rna_type().properties}
output = Path(__file__).resolve().parent.parent / "assets" / "trees"
output.mkdir(parents=True, exist_ok=True)

for variant, (seed, height, branches, length) in enumerate([
    (37, 8.8, 27, (1.0, 0.22, 0.62, 0.41)),
    (96, 10.4, 30, (1.0, 0.16, 0.58, 0.41)),
    (53, 7.5, 23, (1.0, 0.25, 0.65, 0.41)),
], 1):
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete()
    settings = dict(
        preset, seed=seed, scale=height, scaleV=0.0, levels=3, branches=(0, branches, 7, 0),
        length=length, bevelRes=0, resU=2, showLeaves=True, leafShape="rect",
        leafScale=0.92, leafScaleV=0.30, leafScaleX=0.78, leaves=8, useArm=False,
    )
    bpy.ops.curve.tree_add(**{key: value for key, value in settings.items() if key in accepted})
    bark = bpy.data.objects["tree"]
    leaves = bpy.data.objects["leaves"]
    leaves.parent = None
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
    bark.data.calc_loop_triangles()
    modifier = bark.modifiers.new("Game triangle budget", "DECIMATE")
    modifier.ratio = min(1.0, 780.0 / len(bark.data.loop_triangles))
    bpy.ops.object.modifier_apply(modifier=modifier.name)
    for part in [bark, leaves]:
        part.data.calc_loop_triangles()
        print(part.name, len(part.data.loop_triangles), "triangles")
        material = bpy.data.materials.get(part.name) or bpy.data.materials.new(part.name)
        part.data.materials.clear()
        part.data.materials.append(material)
        part.select_set(True)
    bpy.ops.object.join()
    bark.name = "Pine"
    bpy.ops.export_scene.gltf(
        filepath=str(output / f"douglas_fir_{variant}.glb"),
        export_format="GLB",
        export_animations=False,
        export_draco_mesh_compression_enable=False,
    )
