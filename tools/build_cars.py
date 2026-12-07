"""Turns two open car models into the parts the game's cars are built from.

Both come as the open game Stunt Rally keeps them (models in
https://github.com/stuntrally/blendfiles, textures in https://github.com/stuntrally/stuntrally3)
and are credited in assets/CREDITS.txt:
  supercar  "Lamborghini Veneno" by hasapeta, CC BY
            https://www.blendswap.com/blends/view/74455 (prepared for Stunt Rally by CryHam)
  saloon    "Subaru Impreza WRX STI" by lubomircenovsky, CC BY-SA 3.0
            http://www.blendswap.com/blends/view/47523 (changes by Tapio and CryHam)

1. python tools/build_cars.py --fetch SOURCE_DIR
   downloads both into SOURCE_DIR and copies their textures to assets/vehicles/cars/.
2. blender -b --factory-startup --disable-autoexec --python tools/build_cars.py -- SOURCE_DIR
   writes SOURCE_DIR/<name>.glb and <name>.json: the body with its cabin, the glass, a front
   and a rear wheel (left ones: the game mirrors them for the right side), a brake, the
   steering wheel where the model has one of its own, where the wheels sit, and the points of
   two collision hulls. The car faces -Z and stands on y = 0.
3. godot --path . --script res://tools/build_cars.gd -- SOURCE_DIR
   writes scenes/props/car.scn and drift_car.scn with the game's materials.
Nothing in the models is changed but where they stand and which way they face.
"""
import json
import math
import os
import shutil
import sys
import urllib.request

MODELS = "https://raw.githubusercontent.com/stuntrally/blendfiles/master/cars/"
TEXTURES = "https://raw.githubusercontent.com/stuntrally/stuntrally3/main/data/cars/"
# folder -> [model files], {texture: its name in assets/vehicles/cars/}
SOURCES = {
    "Y7": (["veneno.blend", "wheel.blend", "about.txt"],
           {"Y7_body_red.png": "sports_body.png", "Y7_interior.png": "sports_cabin.png", "Y7_Tire.png": "sports_wheel.png"}),
    "S8": (["wrx_08.blend", "about.txt"],
           {"S8_body_white.png": "drift_body.png", "S8_interior.png": "drift_cabin.png", "S8_rear_lights.png": "drift_lamps.png"}),
}
CLEARANCE = 0.17  # the collision hulls stay this far off the ground, so kerbs and ramp edges pass under


def fetch(folder):
    game = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "vehicles", "cars")
    os.makedirs(game, exist_ok=True)
    for car, (models, textures) in SOURCES.items():
        os.makedirs(os.path.join(folder, car), exist_ok=True)
        for url, file in [(MODELS + car + "/" + f, f) for f in models] + [(TEXTURES + car + "/textures/" + f, f) for f in textures]:
            path = os.path.join(folder, car, file)
            if not os.path.isfile(path):
                print("downloading", url)
                with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "asset-fetch/1.0"})) as reply:
                    data = reply.read()
                with open(path, "wb") as out:
                    out.write(data)
        for file, name in textures.items():
            shutil.copyfile(os.path.join(folder, car, file), os.path.join(game, name))


if "--fetch" in sys.argv:
    fetch(sys.argv[sys.argv.index("--fetch") + 1])
    sys.exit(0)

import bmesh  # noqa: E402
import bpy  # noqa: E402
import numpy  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402

SOURCE = sys.argv[sys.argv.index("--") + 1]
PARTS = ["Body", "Glass", "Wheel", "WheelRear", "Caliper", "Steering"]


def open_file(car, file):
    bpy.ops.wm.open_mainfile(filepath=os.path.join(SOURCE, car, file), use_scripts=False)


def bring(car, file, names):
    """Objects out of another file of the same car."""
    with bpy.data.libraries.load(os.path.join(SOURCE, car, file), link=False) as (theirs, mine):
        mine.objects = [name for name in names if name in theirs.objects]
    for obj in mine.objects:
        bpy.context.scene.collection.objects.link(obj)
    return {obj.name: obj for obj in mine.objects}


def solid(obj):
    """The object as it is drawn (its modifiers worked out, but not smoothed any finer), in the
    world's own space."""
    for modifier in obj.modifiers:
        if modifier.type == 'SUBSURF':
            modifier.levels = 0
            modifier.show_viewport = False
    mesh = bpy.data.meshes.new_from_object(obj.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    copy = bpy.data.objects.new(obj.name + " solid", mesh)
    bpy.context.scene.collection.objects.link(copy)
    move(copy, obj.matrix_world.copy())
    return copy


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


def paint(obj, name):
    """Gives an object that came without a material one by this name (the game picks its
    surface by the name)."""
    material = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    obj.data.materials.clear()
    obj.data.materials.append(material)


def thin(obj, ratio):
    modifier = obj.modifiers.new("thin", 'DECIMATE')
    modifier.ratio = ratio
    mesh = bpy.data.meshes.new_from_object(obj.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    obj.modifiers.clear()
    obj.data = mesh


def boxed(lo, hi):
    """Is a loose piece wholly inside this box?"""
    return lambda island: all(lo[axis] <= v.co[axis] <= hi[axis] for v in island for axis in range(3))


def off_axle(least):
    """Is the middle of a loose piece of a wheel (its axle along x) this far from the axle?"""
    def test(island):
        ys = [v.co.y for v in island]
        zs = [v.co.z for v in island]
        return math.hypot((min(ys) + max(ys)) * 0.5, (min(zs) + max(zs)) * 0.5) > least
    return test


def cut_out(obj, wanted, name):
    """Takes the loose pieces of the object that `wanted` says yes to out of it, as an object
    of their own."""
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bm.verts.ensure_lookup_table()
    seen = set()
    taken = []
    for start in bm.verts:
        if start in seen:
            continue
        island = [start]
        seen.add(start)
        for vert in island:
            for edge in vert.link_edges:
                other = edge.other_vert(vert)
                if other not in seen:
                    seen.add(other)
                    island.append(other)
        if wanted(island):
            taken += island
    if not taken:
        bm.free()
        return None
    faces = {f for v in taken for f in v.link_faces}
    piece = bmesh.new()
    piece.from_mesh(obj.data)
    piece.faces.ensure_lookup_table()
    keep = {f.index for f in faces}
    bmesh.ops.delete(piece, geom=[f for f in piece.faces if f.index not in keep], context='FACES')
    bmesh.ops.delete(piece, geom=[v for v in piece.verts if not v.link_faces], context='VERTS')  # stray points
    mesh = obj.data.copy()
    piece.to_mesh(mesh)
    piece.free()
    bmesh.ops.delete(bm, geom=list(faces), context='FACES')
    bm.to_mesh(obj.data)
    bm.free()
    found = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(found)
    return found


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


def finish(name, parts, stand, axles, track, radius, half_width, clearance):
    """parts: Body and Glass as the model has them, the wheel parts centred on their axle.
    stand: turns the model to z up with its nose at +y. axles: where the front and the rear
    axle are along the car after that; track: half the distance between the wheels of each;
    radius: the tyres'; clearance: how far the model's lowest point is off the ground. The car
    is put down on its tyres with the middle of the wheelbase over the origin, and the files
    are written."""
    for part in ("Body", "Glass", "Steering"):
        if parts.get(part):
            move(parts[part], stand)
    floor = min(v.co.z for v in parts["Body"].data.vertices) - clearance
    middle = (axles[0] + axles[1]) * 0.5
    place = Matrix.Translation(Vector((0.0, -middle, -floor)))
    for part in ("Body", "Glass", "Steering"):
        if parts.get(part):
            move(parts[part], place)
    wheels = {}
    for key, axle, side in (("FL", 0, -1.0), ("FR", 0, 1.0), ("RL", 1, -1.0), ("RR", 1, 1.0)):
        wheels[key] = Vector((side * track[axle], axles[axle] - middle, radius[axle]))
    body = parts["Body"]
    points = [v.co.copy() for v in body.data.vertices if abs(v.co.x) <= half_width]
    top = max(p.z for p in points)
    belt = top * 0.62
    for p in points:
        p.z = max(p.z, CLEARANCE)
    lower = hull([p for p in points if p.z <= belt], 56)
    cabin = hull([p for p in points if p.z >= belt - 0.08], 40)
    lo = Vector((min(v.co.x for v in body.data.vertices), min(v.co.y for v in body.data.vertices), 0.0))
    hi = Vector((max(v.co.x for v in body.data.vertices), max(v.co.y for v in body.data.vertices), top))
    facts = {
        "wheels": {key: to_game(at) for key, at in wheels.items()},
        "radius": [round(radius[0], 4), round(radius[1], 4)],
        "hulls": [[to_game(p) for p in lower], [to_game(p) for p in cabin]],
        "size": [round(hi.x - lo.x, 3), round(top, 3), round(hi.y - lo.y, 3)],
        "triangles": {},
    }
    steering = parts.get("Steering")
    if steering:
        # The steering wheel turns about the middle of its rim, and the column is square to the
        # rim: the direction the rim's points are spread least in.
        spots = numpy.array([tuple(v.co) for v in steering.data.vertices])
        middle_of_all = spots.mean(axis=0)
        reach = numpy.linalg.norm(spots - middle_of_all, axis=1)
        rim = spots[reach > reach.max() * 0.8]
        hub = Vector(rim.mean(axis=0))
        column = Vector(numpy.linalg.eigh(numpy.cov((rim - rim.mean(axis=0)).T))[1][:, 0])
        if column.y < 0.0:
            column = -column
        facts["steering"] = {"hub": to_game(hub), "column": to_game(column)}
        move(steering, Matrix.Translation(-hub))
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
        export_texcoords=True, export_normals=True, export_tangents=False, export_materials='EXPORT',
        export_image_format='NONE', export_animations=False, export_skins=False, export_morph=False,
        export_cameras=False, export_lights=False, export_extras=False, export_apply=False)
    with open(os.path.join(SOURCE, name + ".json"), "w") as out:
        json.dump(facts, out, indent=1)
    print("BUILT", name, facts["size"], facts["triangles"], facts["wheels"], facts["radius"], facts.get("steering"),
          len(lower), len(cabin))


def supercar():
    """Already z up, with its nose at -y. Its wheels are in a file of their own."""
    open_file("Y7", "veneno.blend")
    scene = {o.name: o for o in bpy.context.scene.objects}
    interior = solid(scene["Y7_interior"])
    steering = cut_out(interior, boxed((0.2, -1.3, -0.3), (0.64, -0.95, 0.1)), "Steering")
    body = join([solid(scene["Y7_body"]), interior], "Body")
    glass = solid(scene["Y7_glass"])
    wheel = bring("Y7", "wheel.blend", ["Y7_wheel_front", "Y7_wheel_rear", "Y7_brake"])
    parts = {"Body": body, "Glass": glass, "Steering": steering}
    for part, source in (("Wheel", "Y7_wheel_front"), ("WheelRear", "Y7_wheel_rear"), ("Caliper", "Y7_brake")):
        parts[part] = solid(wheel[source])
    finish("supercar", parts, Matrix.Rotation(math.pi, 4, 'Z'), [1.485, -1.215], [0.86, 0.835], [0.33, 0.355], 1.03, 0.1)


def saloon():
    """Lies on its roof with its nose at -x, as it was sent to the game it was prepared for.
    Its wheels are the model's first ones, which are still in the file."""
    open_file("S8", "wrx_08.blend")
    scene = {o.name: o for o in bpy.context.scene.objects}
    interior = solid(scene["S8_interior"])
    steering = cut_out(interior, boxed((-0.53, 0.2, -0.2), (-0.35, 0.59, 0.15)), "Steering")
    body = join([solid(scene["S8_body"]), interior], "Body")
    glass = solid(scene["S8_glass"])
    rim = solid(scene["subaru_wheel.F.L.001"])
    paint(rim, "S8_rim")
    caliper = cut_out(rim, off_axle(0.07), "Caliper")  # the brake's caliper does not turn with the wheel
    paint(caliper, "S8_caliper")
    tyre = solid(scene["subaru_wheel_tire.004"])
    paint(tyre, "S8_tyre")
    thin(tyre, 0.5)
    wheel = join([rim, tyre], "Wheel")
    mirror = Matrix.Scale(-1.0, 4, Vector((1.0, 0.0, 0.0)))  # it is a right-hand wheel
    move(wheel, mirror)
    move(caliper, mirror)
    stand = Matrix(((0.0, -1.0, 0.0, 0.0), (-1.0, 0.0, 0.0, 0.0), (0.0, 0.0, -1.0, 0.0), (0.0, 0.0, 0.0, 1.0)))
    finish("saloon", {"Body": body, "Glass": glass, "Wheel": wheel, "Caliper": caliper, "Steering": steering}, stand,
           [1.267, -1.336], [0.775, 0.775], [0.34, 0.34], 0.91, 0.17)


supercar()
saloon()
