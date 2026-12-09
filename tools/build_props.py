"""Turns Poly Haven scans (polyhaven.com, CC0) into the game's spawnable props.

1. python tools/build_props.py --fetch SOURCE_DIR      downloads each model's 1k glTF pack
2. blender -b --factory-startup --python tools/build_props.py -- SOURCE_DIR
   writes assets/props/<kind>.glb (mesh only, centred on its bounding box) plus
   <kind>_albedo.jpg, <kind>_orm.jpg and <kind>_normal.jpg, with import settings (Godot
   shrinks the small props' textures to 512 px when it imports them).
Weights and collision shapes are in scripts/props/prop_catalog.gd.
"""
import json
import os
import shutil
import sys
import urllib.request

PROJECT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(PROJECT, "assets", "props")
# kind: Poly Haven id, objects to keep (None = all), texture name, color texture size in the game,
# most triangles, degrees to turn around X (so it lies the way it is spawned)
PROPS = {
    "wooden_crate": ("wooden_crate_02", None, "wooden_crate_02", 1024, 0, 0),
    "cardboard_box": ("cardboard_box_01", None, "cardboard_box_01", 512, 2500, 0),
    "barrel": ("Barrel_01", None, "Barrel_01_explosive", 1024, 0, 0),
    "propane_tank": ("propane_tank", None, "propane_tank", 512, 3000, 0),
    "trash_can": ("metal_trash_can", ["metal_trash_can", "metal_trash_can_handle_left", "metal_trash_can_handle_right"],
                  "metal_trash_can", 1024, 0, 0),
    "tyre": ("old_tyre", None, "old_tyre", 512, 0, 90),
    "football": ("football", ["football_inflated"], "football", 512, 0, 0),
    "table": ("WoodenTable_01", None, "WoodenTable_01", 1024, 0, 0),
    "sofa": ("Sofa_01", None, "Sofa_01", 1024, 0, 0),
    "road_barrier": ("concrete_road_barrier_02", None, "concrete_road_barrier_02", 1024, 4000, 0),
    "floor_sign": ("WetFloorSign_01", None, "WetFloorSign_01", 512, 0, 0),
}
TEXTURES = {"albedo": "diff", "orm": "arm", "normal": "nor_gl"}
IMPORT = """[remap]

importer="texture"
type="CompressedTexture2D"

[params]

compress/mode=2
compress/high_quality=false
compress/lossy_quality=0.7
compress/normal_map=%d
compress/channel_pack=0
mipmaps/generate=true
mipmaps/limit=-1
roughness/mode=0
process/fix_alpha_border=true
process/premult_alpha=false
process/normal_map_invert_y=false
process/size_limit=%d
detect_3d/compress_to=0
"""


def fetch(folder):
    def get(url, path=None):
        request = urllib.request.Request(url, headers={"User-Agent": "asset-fetch/1.0"})
        with urllib.request.urlopen(request, timeout=120) as reply:
            data = reply.read()
        if path:
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "wb") as out:
                out.write(data)
        return data

    for asset in sorted({entry[0] for entry in PROPS.values()}):
        target = os.path.join(folder, asset)
        if os.path.isdir(target):
            continue
        pack = json.loads(get("https://api.polyhaven.com/files/" + asset))["gltf"]["1k"]["gltf"]
        get(pack["url"], os.path.join(target, pack["url"].split("/")[-1]))
        for name, info in pack.get("include", {}).items():
            if ".." in name or name.startswith("/"):
                raise SystemExit("Unexpected path " + name)
            get(info["url"], os.path.join(target, name))
        print("Downloaded", asset)


def build(folder):
    import bpy

    os.makedirs(OUT, exist_ok=True)
    for kind, (asset, keep, texture, size, triangles, turn) in PROPS.items():
        source = os.path.join(folder, asset)
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.import_scene.gltf(filepath=os.path.join(source, asset + "_1k.gltf"))
        meshes = [o for o in bpy.data.objects if o.type == "MESH" and (keep is None or o.name in keep)]
        for other in [o for o in bpy.data.objects if o not in meshes]:
            bpy.data.objects.remove(other)
        bpy.ops.object.select_all(action="DESELECT")
        for mesh in meshes:
            mesh.select_set(True)
        bpy.context.view_layer.objects.active = meshes[0]
        if len(meshes) > 1:
            bpy.ops.object.join()
        model = bpy.context.view_layer.objects.active
        model.name = kind
        model.rotation_euler[0] += turn * 3.14159265 / 180.0
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
        model.data.calc_loop_triangles()
        count = len(model.data.loop_triangles)
        if triangles and count > triangles:
            modifier = model.modifiers.new("Decimate", "DECIMATE")
            modifier.ratio = triangles / count
            bpy.ops.object.modifier_apply(modifier=modifier.name)
        bpy.ops.object.origin_set(type="ORIGIN_GEOMETRY", center="BOUNDS")
        model.location = (0, 0, 0)
        model.data.materials.clear()
        bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, kind + ".glb"), export_format="GLB",
                use_selection=True, export_materials="NONE", export_animations=False, export_yup=True)
        for name, suffix in TEXTURES.items():
            target = os.path.join(OUT, "%s_%s.jpg" % (kind, name))
            original = os.path.join(source, "textures", "%s_%s_1k.jpg" % (texture, suffix))
            shutil.copyfile(original, target)
            if not os.path.exists(target + ".import"):
                with open(target + ".import", "w", newline="\n") as settings:
                    limit = size if name == "albedo" else min(size, 512) # detail maps at half size keep downloads small
                    settings.write(IMPORT % (1 if name == "normal" else 2, limit if limit < 1024 else 0))
        model.data.calc_loop_triangles()
        print("PROP", kind, len(model.data.loop_triangles), "triangles", [round(d, 3) for d in model.dimensions])


if __name__ == "__main__":
    if "--fetch" in sys.argv:
        fetch(sys.argv[sys.argv.index("--fetch") + 1])
    else:
        build(sys.argv[sys.argv.index("--") + 1])
