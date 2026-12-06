"""Turns two open car models into the parts the game's cars are built from.

Sources, both CC BY 4.0 (credited in assets/CREDITS.txt):
  sports_car   "Sports Car" by Yasutoshi Mori, McGuire Computer Graphics Archive
               https://casual-effects.com/data/ (one mesh of 300,000 triangles, no textures)
  concept_car  "Car Concept" from the Khronos glTF Sample Assets, made from Unity Fan's
               "Free Concept Car 004" (CC0)

1. python tools/build_cars.py --fetch SOURCE_DIR       downloads both into SOURCE_DIR
2. blender -b --factory-startup --python tools/build_cars.py -- SOURCE_DIR
   writes SOURCE_DIR/<name>.glb and <name>.json: the body, the glass, ONE wheel (the game
   mirrors and scales it for the other three), its brake and caliper, where the wheels sit,
   and the points of two collision hulls. The car faces -Z and stands on y = 0.
3. godot --path . --script res://tools/build_cars.gd -- SOURCE_DIR      (not headless)
   writes scenes/props/car.scn and drift_car.scn with the game's materials.
"""
import json
import math
import os
import sys
import urllib.request
import zipfile

SOURCES = {
    "sports_car": ("https://casual-effects.com/g3d/data10/research/model/sportsCar/sportsCar.zip", "sportsCar.zip"),
    "concept_car": ("https://raw.githubusercontent.com/KhronosGroup/glTF-Sample-Assets/main/Models/CarConcept/glTF-Binary/CarConcept.glb",
                    "CarConcept.glb"),
}
CLEARANCE = 0.17  # the collision hulls stay this far off the ground, so kerbs and ramp edges pass under


def fetch(folder):
    os.makedirs(folder, exist_ok=True)
    for name, (url, file) in SOURCES.items():
        path = os.path.join(folder, file)
        if not os.path.isfile(path):
            print("downloading", url)
            with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "asset-fetch/1.0"})) as reply:
                data = reply.read()
            with open(path, "wb") as out:
                out.write(data)
        if file.endswith(".zip"):
            with zipfile.ZipFile(path) as archive:
                for member in archive.namelist():
                    if member.endswith((".obj", ".mtl")) and "/" not in member and "\\" not in member:
                        archive.extract(member, folder)


if "--fetch" in sys.argv:
    fetch(sys.argv[sys.argv.index("--fetch") + 1])
    sys.exit(0)

import bmesh  # noqa: E402
import bpy  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402

SOURCE = sys.argv[sys.argv.index("--") + 1]
PARTS = ["Body", "Glass", "Wheel", "Rotor", "Caliper"]


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def meshes():
    return [o for o in bpy.context.scene.objects if o.type == 'MESH']


def bake_transform(obj):
    """Moves the object's place in the world into its mesh."""
    world = obj.matrix_world.copy()
    if obj.data.users > 1:
        obj.data = obj.data.copy()
    obj.parent = None
    obj.matrix_world = Matrix.Identity(4)
    obj.data.transform(world)
    if world.determinant() < 0.0:
        obj.data.flip_normals()


def move(obj, matrix):
    obj.data.transform(matrix)
    if matrix.determinant() < 0.0:
        obj.data.flip_normals()


def join(objects, name):
    objects = [o for o in objects if o]
    if not objects:
        return None
    with bpy.context.temp_override(active_object=objects[0], selected_editable_objects=objects, selected_objects=objects):
        if len(objects) > 1:
            bpy.ops.object.join()
    objects[0].name = name
    objects[0].data.name = name
    return objects[0]


def keep_faces(obj, wanted, name):
    """A copy of the object with only the faces whose "part" number is `wanted`."""
    copy = obj.copy()
    copy.data = obj.data.copy()
    bpy.context.scene.collection.objects.link(copy)
    bm = bmesh.new()
    bm.from_mesh(copy.data)
    layer = bm.faces.layers.int["part"]
    gone = [f for f in bm.faces if f[layer] != wanted]
    if len(gone) == len(bm.faces):
        bm.free()
        bpy.data.objects.remove(copy)
        return None
    bmesh.ops.delete(bm, geom=gone, context='FACES')
    bm.to_mesh(copy.data)
    bm.free()
    copy.name = name
    copy.data.name = name
    return copy


def thin(obj, ratio):
    modifier = obj.modifiers.new("thin", 'DECIMATE')
    modifier.ratio = ratio
    mesh = bpy.data.meshes.new_from_object(obj.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    obj.modifiers.clear()
    obj.data = mesh


def hull(points, faces):
    """About `faces` faces' worth of corner points of the convex shape around `points`."""
    bm = bmesh.new()
    for point in points:
        bm.verts.new(point)
    result = bmesh.ops.convex_hull(bm, input=bm.verts)
    used = {v for v in result["geom"] if isinstance(v, bmesh.types.BMVert)}
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if v not in used], context='VERTS')
    mesh = bpy.data.meshes.new("hull")
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new("hull", mesh)
    bpy.context.scene.collection.objects.link(obj)
    if len(mesh.polygons) > faces:
        thin(obj, faces / len(mesh.polygons))
    found = [tuple(v.co) for v in obj.data.vertices]
    bpy.data.objects.remove(obj)
    return found


def to_game(point):
    """Blender (z up, nose at +y) to Godot (y up, nose at -z)."""
    return [round(point[0], 4), round(point[2], 4), round(-point[1], 4)]


def finish(name, parts, wheels, radius, rear_scale, scale, half_width):
    """parts: Body and Glass in the source's own place, wheel parts centred on their axle.
    wheels: FL, FR, RL, RR axle centres in the source. Turns it all to face the game's way,
    puts the middle of the wheelbase over the origin and writes the files."""
    middle = (wheels["FL"].y + wheels["RL"].y) * 0.5
    turn = Matrix.Rotation(math.pi, 4, 'Z') @ Matrix.Scale(scale, 4)
    place = turn @ Matrix.Translation(Vector((0.0, -middle, 0.0)))
    for part in ("Body", "Glass"):
        if parts.get(part):
            move(parts[part], place)
    for part in ("Wheel", "Rotor", "Caliper"):
        if parts.get(part):
            move(parts[part], turn)
    body = parts["Body"]
    points = [v.co.copy() for v in body.data.vertices if abs(v.co.x) <= half_width * scale]
    top = max(p.z for p in points)
    belt = top * 0.62
    for p in points:
        p.z = max(p.z, CLEARANCE)
    lower = hull([p for p in points if p.z <= belt], 56)
    cabin = hull([p for p in points if p.z >= belt - 0.08], 40)
    lo = Vector((min(v.co.x for v in body.data.vertices), min(v.co.y for v in body.data.vertices), 0.0))
    hi = Vector((max(v.co.x for v in body.data.vertices), max(v.co.y for v in body.data.vertices), top))
    facts = {
        "wheels": {key: to_game(place @ at) for key, at in wheels.items()},
        "radius": [round(radius[0] * scale, 4), round(radius[1] * scale, 4)],
        "rear_scale": round(rear_scale, 4),
        "hulls": [[to_game(p) for p in lower], [to_game(p) for p in cabin]],
        "size": [round(hi.x - lo.x, 3), round(top, 3), round(hi.y - lo.y, 3)],
        "triangles": {},
    }
    kept = []
    for part in PARTS:
        obj = parts.get(part)
        if not obj:
            continue
        obj.name = part
        obj.data.name = part
        facts["triangles"][part] = sum(len(p.vertices) - 2 for p in obj.data.polygons)
        kept.append(obj)
    for obj in list(bpy.context.scene.objects):
        if obj not in kept:
            bpy.data.objects.remove(obj)
    for obj in kept:
        obj.select_set(True)
    bpy.ops.export_scene.gltf(
        filepath=os.path.join(SOURCE, name + ".glb"), export_format='GLB', use_selection=True, export_yup=True,
        export_texcoords=False, export_normals=True, export_tangents=False, export_materials='EXPORT',
        export_image_format='NONE', export_animations=False, export_skins=False, export_morph=False,
        export_cameras=False, export_lights=False, export_extras=False)
    with open(os.path.join(SOURCE, name + ".json"), "w") as out:
        json.dump(facts, out, indent=1)
    print("BUILT", name, facts["size"], facts["triangles"], facts["wheels"], facts["radius"], facts["rear_scale"],
          len(lower), len(cabin))


def sports_car():
    """One mesh: its loose pieces are sorted by where they are and what they are made of."""
    reset()
    bpy.ops.wm.obj_import(filepath=os.path.join(SOURCE, "sportsCar.obj"))
    car = meshes()[0]
    bake_transform(car)
    mesh = car.data
    # Its own normals are smoothed around every panel's folded edge, which shows up under a
    # clear coat as a bright outline. Smooth only across gentle bends instead.
    if "custom_normal" in mesh.attributes:
        mesh.attributes.remove(mesh.attributes["custom_normal"])
    mesh.polygons.foreach_set("use_smooth", [True] * len(mesh.polygons))
    mesh.set_sharp_from_angle(angle=math.radians(38.0))
    count = len(mesh.vertices)
    group = list(range(count))

    def find(a):
        while group[a] != a:
            group[a] = group[group[a]]
            a = group[a]
        return a

    for edge in mesh.edges:
        a, b = find(edge.vertices[0]), find(edge.vertices[1])
        if a != b:
            group[a] = b
    pieces = {}
    names = [m.name for m in mesh.materials]
    for polygon in mesh.polygons:
        piece = pieces.setdefault(find(polygon.vertices[0]), {"faces": [], "triangles": 0, "materials": {},
                                                            "lo": [1e9] * 3, "hi": [-1e9] * 3})
        piece["faces"].append(polygon.index)
        triangles = len(polygon.vertices) - 2
        piece["triangles"] += triangles
        material = names[polygon.material_index]
        piece["materials"][material] = piece["materials"].get(material, 0) + triangles
        for index in polygon.vertices:
            at = mesh.vertices[index].co
            for axis in range(3):
                piece["lo"][axis] = min(piece["lo"][axis], at[axis])
                piece["hi"][axis] = max(piece["hi"][axis], at[axis])
    for piece in pieces.values():
        piece["material"] = max(piece["materials"], key=piece["materials"].get)

    # The four brake discs say where the axles are.
    wheels = {}
    tyres = {}
    for piece in pieces.values():
        lo, hi = piece["lo"], piece["hi"]
        key = ("F" if lo[1] < 0.0 else "R") + ("L" if lo[0] > 0.0 else "R")
        if piece["material"] == "BrakeRotarySilver" and piece["triangles"] > 5000:
            wheels[key] = Vector(((lo[0] + hi[0]) * 0.5, (lo[1] + hi[1]) * 0.5, (lo[2] + hi[2]) * 0.5))
        if piece["material"] == "TireMat" and piece["triangles"] > 5000:
            tyres[key] = (lo, hi)
    radius = [(tyres[key][1][2] - tyres[key][0][2]) * 0.5 for key in ("FL", "RL")]
    for key, (lo, hi) in tyres.items():
        wheels[key].x = (lo[0] + hi[0]) * 0.5  # the hub is the middle of the tyre

    part = [1] * len(mesh.polygons)  # 0 thrown away, then PARTS in order: 1 Body, 2 Glass, 3 Wheel, 4 Rotor, 5 Caliper
    for piece in pieces.values():
        lo, hi = piece["lo"], piece["hi"]
        material = piece["material"]
        to = 2 if material in ("GlassMat", "WindowGlassMat") else 1
        if material == "BoltSilver" and piece["triangles"] < 200:
            to = 0  # hundreds of bolt heads nobody will ever see
        for key, at in wheels.items():
            side = 1.0 if at.x > 0.0 else -1.0
            reach = max(abs(lo[1] - at.y), abs(hi[1] - at.y), abs(lo[2] - at.z), abs(hi[2] - at.z))
            if reach > 0.37 or min(lo[0] * side, hi[0] * side) < 0.685:
                continue
            off = math.hypot((lo[1] + hi[1]) * 0.5 - at.y, (lo[2] + hi[2]) * 0.5 - at.z)
            round_ = off < 0.008 and abs((hi[1] - lo[1]) - (hi[2] - lo[2])) < 0.01
            found = 0
            if round_ and material in ("TireMat", "EngineSilver2") and piece["triangles"] > 1000:
                found = 3  # tyre and rim
            elif round_ or material == "WheelHubColor":
                found = 4  # disc, hub, nuts
            elif material == "Suspention_Red" or (material == "SusArm_Silver2" and piece["triangles"] > 700):
                found = 5  # caliper and upright
            if found:
                to = found if key == "FL" else 0  # the front left wheel stands in for all four
        for face in piece["faces"]:
            part[face] = to
    layer = mesh.attributes.new("part", 'INT', 'FACE')
    layer.data.foreach_set("value", part)
    parts = {name: keep_faces(car, index + 1, name) for index, name in enumerate(PARTS)}
    bpy.data.objects.remove(car)
    for name in ("Wheel", "Rotor", "Caliper"):
        move(parts[name], Matrix.Translation(-wheels["FL"]))
    finish("sports_car", parts, wheels, radius, radius[1] / radius[0], 1.0, 1.06)


def concept_car():
    reset()
    bpy.ops.import_scene.gltf(filepath=os.path.join(SOURCE, "CarConcept.glb"))
    wheels = {}
    for key, name in (("FL", "WheelFrontL"), ("FR", "WheelFrontR"), ("RL", "WheelRearL"), ("RR", "WheelRearR")):
        hub = bpy.data.objects[name]
        # The model comes with its wheels turned and steered.
        hub.matrix_world = Matrix.Translation(hub.matrix_world.translation)
        wheels[key] = hub.matrix_world.translation.copy()
    bpy.context.view_layer.update()
    body, wheel, caliper = [], [], []
    for obj in meshes():
        parent = obj.parent.name if obj.parent else ""
        if obj.name == "License Plate" or parent in ("WheelFrontR", "WheelRearL", "WheelRearR"):
            continue
        (caliper if "BrakePad" in obj.name else wheel if parent == "WheelFrontL" else body).append(obj)
    for obj in body + wheel + caliper:
        bake_transform(obj)
    for obj in body:
        if "Wipers" in obj.name and len(obj.data.polygons) > 5000:
            thin(obj, 0.2)
    tyre = max(wheel, key=lambda o: max(v.co.z for v in o.data.vertices))
    radius = (max(v.co.z for v in tyre.data.vertices) - min(v.co.z for v in tyre.data.vertices)) * 0.5
    whole = join(body, "Whole")
    names = [m.name if m else "" for m in whole.data.materials]
    layer = whole.data.attributes.new("part", 'INT', 'FACE')
    layer.data.foreach_set("value", [2 if names[p.material_index] == "Glass" else 1 for p in whole.data.polygons])
    parts = {"Body": keep_faces(whole, 1, "Body"), "Glass": keep_faces(whole, 2, "Glass"),
             "Wheel": join(wheel, "Wheel"), "Caliper": join(caliper, "Caliper")}
    bpy.data.objects.remove(whole)
    for name in ("Wheel", "Caliper"):
        move(parts[name], Matrix.Translation(-wheels["FL"]))
    finish("concept_car", parts, wheels, [radius, radius], 1.0, 0.94, 1.115)


sports_car()
concept_car()
