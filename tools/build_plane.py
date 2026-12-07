"""Turns FlightGear's Cessna 172P into the parts the game's plane is built from, and measures
what plane.gd flies it with: where the wing and the tail are, their chords and how much of
each is aileron, flap, elevator or rudder, the propeller's blades, the fuselage, the wheels
and the hinges. (The aerofoil and the angles the wing and tail are set at are Cessna's own,
in plane.gd: the model's wing is drawn about five degrees too steep, and its propeller
blades are twisted by eye.)

Source: "Cessna 172P (detailed)" by the c172p team for FlightGear, GNU GPL version 2
(credited in assets/CREDITS.txt; the licence is assets/vehicles/plane/LICENSE.txt)
  https://github.com/c172p-team/c172p

1. python tools/build_plane.py --fetch SOURCE_DIR      downloads what it needs into SOURCE_DIR
2. blender -b --factory-startup --python tools/build_plane.py -- SOURCE_DIR
   writes SOURCE_DIR/plane.glb and plane.json, and the textures into assets/vehicles/plane/.
   The plane faces -Z with x to its right and y up, standing on its wheels as the source
   has it, around the source's own origin (about 1.35 m above the ground).
3. godot --path . --script res://tools/build_plane.gd -- SOURCE_DIR      (not headless)
   writes scenes/props/plane.scn.
"""
import json
import math
import os
import re
import shlex
import shutil
import sys
import urllib.request

COMMIT = "66ae50bd092ab2487caea3f53fbee7640920cdb9"
BASE = "https://raw.githubusercontent.com/c172p-team/c172p/%s/" % COMMIT
EXTERIOR = "Models/c172-common.ac"
INTERIOR = "Models/Interior/Panel/c172p-panel/c172p-interior.ac"
MOVES = "Models/c172p.xml"
TEXTURES = {"fuselage": 2048, "panel": 2048, "wing": 1024, "tail": 1024, "interior": 1024, "panel_parts": 1024,
            "prop": 512, "fuel-selector": 512}  # the longest side each is kept at
FILES = ["LICENSE", EXTERIOR, INTERIOR, MOVES] + ["Models/%s.png" % name for name in TEXTURES]


def fetch(folder):
    for file in FILES:
        path = os.path.join(folder, *file.split("/"))
        if os.path.isfile(path):
            continue
        os.makedirs(os.path.dirname(path), exist_ok=True)
        print("downloading", BASE + file)
        with urllib.request.urlopen(urllib.request.Request(BASE + file, headers={"User-Agent": "asset-fetch/1.0"})) as reply:
            data = reply.read()
        with open(path, "wb") as out:
            out.write(data)


if "--fetch" in sys.argv:
    fetch(sys.argv[sys.argv.index("--fetch") + 1])
    sys.exit(0)

import bmesh  # noqa: E402
import bpy  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402

SOURCE = sys.argv[sys.argv.index("--") + 1]
PROJECT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(PROJECT, "assets", "vehicles", "plane")

# Which of the source's objects make which moving part; everything else is the Body.
PARTS = {
    "Propeller": ["Propeller"],  # (the spinner stays on the body: it looks the same turning or still)
    "Blur": ["Propeller.Fast"],
    "AileronL": ["leftaileron"], "AileronR": ["rightaileron"], "Flaps": ["flaps"],
    "ElevatorL": ["elevatorleft"], "ElevatorR": ["elevatorright", "elevatortrim"],
    "Rudder": ["rudder_1", "RearNavLight", "ruddercablelefthinge", "ruddercablerighthinge"],
    "NoseGear": ["fairing1", "NoseWheel", "NoseWheelStrut", "BottomLink", "Axle"],
    "GearL": ["fairing2", "LeftWheel", "LeftWheelStrut", "LeftWheelBrake"],
    "GearR": ["fairing3", "RightWheel", "RightWheelStrut", "RightWheelBrake"],
    "Glass": ["glas", "leftwindow", "rightwindow", "landinglightcover"],
}
PART_OF = {name: part for part, names in PARTS.items() for name in names}
# Click targets, light cones, covers and the second copy of the glass that FlightGear draws from inside.
DROPPED_GROUPS = ("hotspots", "tiedowns")
DROPPED = {"BeaconOffX", "landinglight", "taxilight", "PropellerCowlPlugs",
           "courtesyon-l", "courtesyon-r", "glass_panel", "leftwindow_interior", "rightwindow_interior", "gloveboxfull"}
THINNED = {"TrimWheel": 0.1, "SeatMounts.0": 0.35, "SeatMounts.1": 0.35, "SeatMounts.2": 0.35, "VHFAntenna": 0.4,
           "ruddercablelefthinge": 0.2, "ruddercablerighthinge": 0.2, "bolts": 0.5, "handle": 0.5}


class Piece:
    def __init__(self, name, group):
        self.name = name
        self.group = group
        self.texture = ""
        self.crease = 180.0
        self.points = []
        self.faces = []  # [corner indices, corner uvs, material name, smooth, seen from both sides]


def to_game(x, y, z):
    """The source (x back, y up, z left) to the game (x right, y up, z back)."""
    return Vector((-z, y, x))


COLOURS = {}  # what the source paints the faces that have no texture


def read_ac(path):
    with open(path, encoding="latin-1") as file:
        lines = file.read().split("\n")
    materials = []
    pieces = []
    at = 1
    while not lines[at].startswith("OBJECT"):
        if lines[at].startswith("MATERIAL"):
            words = shlex.split(lines[at])
            materials.append(words[1])
            COLOURS[words[1].split(".")[0]] = [float(word) for word in words[3:6]]
        at += 1

    def read(matrix, group):
        nonlocal at
        while not lines[at].startswith("OBJECT"):
            at += 1
        kind = lines[at].split()[1]
        at += 1
        piece = Piece("", group)
        local = Matrix.Identity(4)
        while True:
            words = lines[at].split()
            key = words[0] if words else ""
            if key == "name":
                piece.name = lines[at].split(" ", 1)[1].strip().strip('"')
                at += 1
            elif key == "data":
                left = int(words[1])
                at += 1
                while left > 0:
                    left -= len(lines[at]) + 1
                    at += 1
            elif key == "texture":
                piece.texture = lines[at].split(" ", 1)[1].strip().strip('"')
                at += 1
            elif key == "crease":
                piece.crease = float(words[1])
                at += 1
            elif key == "rot":
                r = [float(w) for w in words[1:10]]
                turn = Matrix(((r[0], r[3], r[6]), (r[1], r[4], r[7]), (r[2], r[5], r[8]))).to_4x4()
                local = Matrix.Translation(local.translation) @ turn
                at += 1
            elif key == "loc":
                local.translation = Vector([float(w) for w in words[1:4]])
                at += 1
            elif key == "numvert":
                world = matrix @ local
                count = int(words[1])
                for line in lines[at + 1:at + 1 + count]:
                    p = world @ Vector([float(w) for w in line.split()[:3]])
                    piece.points.append(to_game(p.x, p.y, p.z))
                at += 1 + count
            elif key == "numsurf":
                count = int(words[1])
                at += 1
                for _ in range(count):
                    flags = 0
                    material = 0
                    while not lines[at].startswith("refs"):
                        words = lines[at].split()
                        if words and words[0] == "SURF":
                            flags = int(words[1], 16)
                        elif words and words[0] == "mat":
                            material = int(words[1])
                        at += 1
                    corners = int(lines[at].split()[1])
                    used = []
                    uvs = []
                    for line in lines[at + 1:at + 1 + corners]:
                        words = line.split()
                        if int(words[0]) not in used:
                            used.append(int(words[0]))
                            uvs.append((float(words[1]), float(words[2])))
                    at += 1 + corners
                    if flags & 0xF == 0 and len(used) >= 3:
                        piece.faces.append([used, uvs, materials[material], bool(flags & 0x10), bool(flags & 0x20)])
            elif key == "kids":
                at += 1
                if kind == "poly" and piece.faces:
                    pieces.append(piece)
                for _ in range(int(words[1])):
                    read(matrix @ local, piece.name if kind == "group" else group)
                return
            else:
                at += 1

    read(Matrix.Identity(4), "")
    return pieces


def hinge(text, name, which=0):
    """Two points of the line the named object turns about, from the source's own animations."""
    found = 0
    for animation in re.findall(r"<animation>(.*?)</animation>", text, flags=re.S):
        if "<type>rotate</type>" not in animation or "<object-name>%s</object-name>" % name not in animation:
            continue
        axis = re.search(r"<x1-m>(.*?)</x1-m>\s*<y1-m>(.*?)</y1-m>\s*<z1-m>(.*?)</z1-m>\s*"
                         r"<x2-m>(.*?)</x2-m>\s*<y2-m>(.*?)</y2-m>\s*<z2-m>(.*?)</z2-m>", animation, flags=re.S)
        if not axis:
            continue
        if found == which:
            n = [float(v) for v in axis.groups()]
            # FlightGear's animations count x back, y right, z up.
            return [Vector((n[1], n[2], n[0])), Vector((n[4], n[5], n[3]))]
        found += 1
    raise RuntimeError("no hinge for " + name)


# ---- Measuring

def cut(pieces, axis, value):
    """Where the plane <axis> = value cuts the pieces' skins: a list of line segments."""
    found = []
    for piece in pieces:
        for face in piece.faces:
            corners = [piece.points[i] for i in face[0]]
            crossings = []
            for index, a in enumerate(corners):
                b = corners[(index + 1) % len(corners)]
                da = a[axis] - value
                db = b[axis] - value
                if (da < 0.0) != (db < 0.0):
                    crossings.append(a.lerp(b, da / (da - db)))
            for index in range(0, len(crossings) - 1, 2):
                found.append((crossings[index], crossings[index + 1]))
    return found


def section(pieces, axis, value, along=2, ahead=-1e9):
    """The aerofoil the pieces show where they are cut: its leading edge, trailing edge and
    chord. Nothing further forward than `ahead` counts."""
    up = 3 - axis - along
    flat = [(max(p[along], ahead), p[up]) for segment in cut(pieces, axis, value) for p in segment]
    if not flat:
        return None
    front = min(u for u, _ in flat)
    back = max(u for u, _ in flat)
    nose = [p for p in flat if p[0] < front + 0.002]
    tail = [p for p in flat if p[0] > back - 0.004]
    le = (sum(p[0] for p in nose) / len(nose), sum(p[1] for p in nose) / len(nose))
    te = (sum(p[0] for p in tail) / len(tail), sum(p[1] for p in tail) / len(tail))
    return {"le": le, "te": te, "chord": math.hypot(te[0] - le[0], te[1] - le[1])}


def spot(axis, value, along, u, v):
    at = [0.0, 0.0, 0.0]
    at[axis] = value
    at[along] = u
    at[3 - axis - along] = v
    return at


def surface(name, pieces, axis, edges, controls, mirrored, inside=0.0, ahead=-1e9):
    """One lifting surface as strips between the `edges` (places along `axis`). Each strip gets
    the quarter-chord points of its two ends (where its bound vortex runs), its chord (the
    mean of three cuts) and how much of it is a control. controls: [name, pieces, from, to].
    inside: nearer the middle than this the surface is buried in the body, which carries its
    lift across, and the section there is taken to be the one at the body's side."""
    def cut_at(value):
        return section(pieces, axis, math.copysign(max(abs(value), inside), value if value != 0.0 else 1.0), 2, ahead)

    def quarter(value, towards):
        s = cut_at(value + math.copysign(0.012, towards - value))  # (a hair inside: a cut along a seam finds nothing)
        at = spot(axis, value, 2, s["le"][0] + 0.25 * (s["te"][0] - s["le"][0]), s["le"][1] + 0.25 * (s["te"][1] - s["le"][1]))
        return [round(v, 4) for v in at]

    strips = []
    for index in range(len(edges) - 1):
        a, b = edges[index], edges[index + 1]
        strip = {"a": quarter(a, b), "b": quarter(b, a), "control": "", "flap": 0.0, "cover": 0.0,
                 "chord": sum(cut_at(a + (b - a) * share)["chord"] for share in (1.0 / 6.0, 0.5, 5.0 / 6.0)) / 3.0}
        for control, control_pieces, start, end in controls:
            lo, hi = max(min(a, b), min(start, end)), min(max(a, b), max(start, end))
            if hi - lo < 0.05:
                continue
            middle = section(pieces, axis, 0.5 * (lo + hi), 2, ahead)
            moving = cut(control_pieces, axis, 0.5 * (lo + hi))
            if not moving:
                continue
            hinge_at = min(p[2] for segment in moving for p in segment)
            strip["control"] = control
            strip["flap"] = (middle["te"][0] - hinge_at) / (middle["te"][0] - middle["le"][0])
            strip["cover"] = (hi - lo) / abs(b - a)
        strips.append(strip)
    if mirrored:
        # The two halves of the source differ by a few millimetres. A real aeroplane's do not,
        # and it would fly in a slow circle if the game's did.
        count = len(strips) // 2
        for index in range(count):
            left, right = strips[count - 1 - index], strips[count + index]
            for key in ("chord", "flap", "cover"):
                left[key] = right[key] = 0.5 * (left[key] + right[key])
            for mine, theirs in (("a", "b"), ("b", "a")):
                for k in range(3):
                    sign = -1.0 if k == axis else 1.0
                    mean = round(0.5 * (left[mine][k] * sign + right[theirs][k]), 4)
                    left[mine][k] = mean * sign
                    right[theirs][k] = mean
    print("PLANE surface %s:" % name)
    for strip in strips:
        for key in ("chord", "flap", "cover"):
            strip[key] = round(strip[key], 4)
        print("PLANE   %6.2f..%6.2f chord %.3f quarter chord %s .. %s %s %.2f x%.2f" % (
            strip["a"][axis], strip["b"][axis], strip["chord"], strip["a"], strip["b"], strip["control"], strip["flap"], strip["cover"]))
    return {"name": name, "strips": strips}


def propeller(piece, disc, hub):
    """How wide the blade is at stations along it (as shares of its length), and the radius of
    the disc the source draws for the propeller at speed, which is the real one's."""
    reach = max(abs(p.y - hub.y) for p in piece.points)
    radius = max(math.hypot(p.x - hub.x, p.y - hub.y) for p in disc.points)
    stations = []
    for share in (0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 0.97):
        widths = []
        for side in (1.0, -1.0):
            flat = [(p.x, p.z) for segment in cut([piece], 1, hub.y + side * share * reach) for p in segment]
            if len(flat) >= 2:
                widths.append(max(math.hypot(a[0] - b[0], a[1] - b[1]) for a in flat for b in flat))
        stations.append([share, round(sum(widths) / len(widths) / reach, 4)])
    print("PLANE propeller radius %.3f (the blades as drawn: %.3f), [share of the radius, chord as a share of it]: %s" % (radius, reach, stations))
    return {"hub": [round(v, 4) for v in hub], "radius": round(radius, 4), "blades": 2, "stations": stations}


def fuselage(pieces, start, end, count):
    """The body's width, height and middle at stations along it."""
    stations = []
    for index in range(count + 1):
        z = start + (end - start) * index / count
        points = [p for segment in cut(pieces, 2, z) for p in segment if abs(p.x) < 0.62 and p.y < 0.53]
        if len(points) < 2:
            stations.append([round(z, 3), 0.0, 0.0, 0.0])
            continue
        width = max(p.x for p in points) - min(p.x for p in points)
        top = max(p.y for p in points)
        bottom = min(p.y for p in points)
        stations.append([round(z, 3), round(width, 3), round(top - bottom, 3), round(0.5 * (top + bottom), 3)])
    print("PLANE fuselage [z, width, height, middle]:", stations)
    return stations


# ---- Building

def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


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
    found = [[round(c, 4) for c in v.co] for v in obj.data.vertices]
    bpy.data.objects.remove(obj)
    return found


def look(piece, face, part):
    """The name of the material a face gets: its texture, or what the source calls its colour."""
    if part == "Glass":
        return "glass"
    name = piece.texture[:-4].replace("-", "_") if piece.texture and piece.texture != "glass-alpha.png" else face[2].split(".")[0]
    return name + ("|2" if face[4] else "")


def make(piece, part, materials):
    mesh = bpy.data.meshes.new(piece.name)
    mesh.from_pydata([tuple(p) for p in piece.points], [], [face[0] for face in piece.faces])
    names = []
    indices = []
    for face in piece.faces:
        name = look(piece, face, part)
        if name not in names:
            names.append(name)
            if name not in materials:
                materials[name] = bpy.data.materials.new(name)
            mesh.materials.append(materials[name])
        indices.append(names.index(name))
    layer = mesh.uv_layers.new(name="UVMap")
    layer.data.foreach_set("uv", [value for face in piece.faces for uv in face[1] for value in uv])
    mesh.polygons.foreach_set("material_index", indices)
    mesh.polygons.foreach_set("use_smooth", [face[3] for face in piece.faces])
    mesh.validate()
    mesh.update()
    if piece.crease < 179.0:
        mesh.set_sharp_from_angle(angle=math.radians(piece.crease))
    obj = bpy.data.objects.new(piece.name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    if piece.name in THINNED:
        thin(obj, THINNED[piece.name])
    return obj


def join(objects, name):
    with bpy.context.temp_override(active_object=objects[0], selected_editable_objects=objects, selected_objects=objects):
        if len(objects) > 1:
            bpy.ops.object.join()
    objects[0].name = name
    objects[0].data.name = name
    return objects[0]


def textures():
    os.makedirs(OUT, exist_ok=True)
    for name, longest in TEXTURES.items():
        source = os.path.join(SOURCE, "Models", name + ".png")
        to = os.path.join(OUT, name.replace("-", "_") + ".png")
        image = bpy.data.images.load(source)
        width, height = image.size
        scale = min(1.0, longest / max(width, height))
        if scale < 1.0:
            image.scale(int(width * scale), int(height * scale))
            image.filepath_raw = to
            image.file_format = 'PNG'
            image.save()
        else:
            shutil.copyfile(source, to)
        print("PLANE texture %s %dx%d -> %dx%d" % (name, width, height, image.size[0], image.size[1]))
        if not os.path.isfile(to + ".import"):
            # Kept as lossy WebP: the updates have to stay small. Godot fills in the rest of this file.
            with open(to + ".import", "w", newline="\n") as out:
                out.write('[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n\n[params]\n\n'
                          'compress/mode=1\ncompress/lossy_quality=0.85\nmipmaps/generate=true\ndetect_3d/compress_to=0\n')
    shutil.copyfile(os.path.join(SOURCE, "LICENSE"), os.path.join(OUT, "LICENSE.txt"))


def build():
    reset()
    outside = read_ac(os.path.join(SOURCE, *EXTERIOR.split("/")))
    inside = read_ac(os.path.join(SOURCE, *INTERIOR.split("/")))
    with open(os.path.join(SOURCE, *MOVES.split("/")), encoding="utf-8") as file:
        moves = re.sub(r"<!--.*?-->", "", file.read(), flags=re.S)
    named = {piece.name: piece for piece in outside}

    def skins(*names):
        return [named[name] for name in names]

    # ---- What the air meets.
    wing = skins("wing_center", "wing_left", "wing_right", "wing_leading_edge_center", "wing_leading_edge_left",
                 "wing_leading_edge_right", "flaps", "leftaileron", "rightaileron")
    tip = max(p.x for piece in wing for p in piece.points)
    flap_from = 0.52  # the side of the cabin
    flap_to = max(p.x for p in named["flaps"].points)
    aileron_to = max(p.x for p in named["rightaileron"].points)
    half = [0.0, flap_from, 0.5 * (flap_from + flap_to), flap_to, flap_to + (tip - flap_to) / 3.0, flap_to + (tip - flap_to) * 2.0 / 3.0, tip]
    edges = [-v for v in reversed(half[1:])] + half
    facts = {"surfaces": []}
    facts["surfaces"].append(surface("wing", wing, 0, edges, [
        ["flap", skins("flaps"), -flap_to, -flap_from], ["flap", skins("flaps"), flap_from, flap_to],
        ["aileron_l", skins("leftaileron"), -aileron_to, -flap_to], ["aileron_r", skins("rightaileron"), flap_to, aileron_to]],
        True, flap_from + 0.03))
    tail = skins("hstab", "elevatorleft", "elevatorright", "elevatortrim")
    tail_tip = max(p.x for piece in tail for p in piece.points)
    half = [0.0, tail_tip / 3.0, tail_tip * 2.0 / 3.0, tail_tip]
    edges = [-v for v in reversed(half[1:])] + half
    facts["surfaces"].append(surface("stabiliser", tail, 0, edges, [
        ["elevator", skins("elevatorleft"), -tail_tip, -0.06], ["elevator", skins("elevatorright", "elevatortrim"), 0.06, tail_tip]], True))
    fin = skins("vstab.001", "rudder_1")
    fin_top = max(p.y for piece in fin for p in piece.points)
    fin_root = -0.3  # the top of the tail cone under it
    fin_front = 4.15  # the long fillet ahead of that is no wing
    edges = [fin_root + (fin_top - fin_root) * index / 3.0 for index in range(4)]
    facts["surfaces"].append(surface("fin", fin, 1, edges, [["rudder", skins("rudder_1"), fin_root, fin_top]], False, 0.0, fin_front))

    spin = re.search(r"<type>spin</type>\s*<object-name>Propeller</object-name>.*?<x-m>(.*?)</x-m>\s*<y-m>(.*?)</y-m>\s*<z-m>(.*?)</z-m>",
                     moves, flags=re.S)
    hub = Vector((float(spin.group(2)), float(spin.group(3)), float(spin.group(1))))
    blades = named["Propeller"]
    hub.z = 0.5 * (min(p.z for p in blades.points) + max(p.z for p in blades.points))
    facts["propeller"] = propeller(blades, named["Propeller.Fast"], hub)
    facts["fuselage"] = fuselage(skins("fuselage", "fuselage_cowling", "fuselage_cowling_top", "leftdoor", "rightdoor", "glas"), -1.72, 4.95, 12)

    wheels = {}
    for key, name in (("nose", "NoseWheel"), ("left", "LeftWheel"), ("right", "RightWheel")):
        points = named[name].points
        lo = [min(p[k] for p in points) for k in range(3)]
        hi = [max(p[k] for p in points) for k in range(3)]
        wheels[key] = {"at": [round(0.5 * (lo[k] + hi[k]), 4) for k in range(3)], "radius": round(0.25 * (hi[1] - lo[1] + hi[2] - lo[2]), 4)}
    wheels["left"]["at"][0] = -wheels["right"]["at"][0]
    wheels["nose"]["at"][0] = 0.0
    facts["wheels"] = wheels
    print("PLANE wheels", wheels)

    # ---- What turns about what.
    hinges = {}
    for part, name in (("AileronL", "leftaileron"), ("AileronR", "rightaileron"), ("ElevatorL", "elevatorleft"),
                       ("ElevatorR", "elevatorright"), ("Rudder", "rudder_1"), ("NoseGear", "NoseWheel")):
        a, b = hinge(moves, name)
        hinges[part] = [[round(v, 4) for v in a], [round(v, 4) for v in b]]
    facts["hinges"] = hinges
    # (Also from the source's animations: the flaps slide back and down as they turn, the nose
    # leg telescopes up and back, and each sprung-steel main leg bends about where it is bolted on.)
    facts["moves"] = {"flap_pivot": [0.0, 0.32, 1.152], "flap_slide": [0.0, -0.10, 0.08], "flap_angle": 30.0,
                      "nose_slide": [0.0, 0.9578, 0.2873], "main_pivot": [0.4518, -0.70, 0.711]}
    print("PLANE hinges", hinges)

    # ---- What it hits things with.
    def cloud(names, keep=lambda p: True):
        return [tuple(p) for name in names for p in named[name].points if keep(p)]

    body = ["fuselage", "fuselage_cowling", "fuselage_cowling_top", "leftdoor", "rightdoor", "glas", "Spinner"]
    facts["hulls"] = {
        "Cabin": hull(cloud(body, lambda p: abs(p.x) < 0.62 and p.z < 2.1), 44),
        "Tail": hull(cloud(body, lambda p: abs(p.x) < 0.62 and p.z > 1.9), 28),
        "Wing": hull(cloud([piece.name for piece in wing]), 40),
        "Stabiliser": hull(cloud([piece.name for piece in tail]), 24),
        "Fin": hull(cloud([piece.name for piece in fin]), 20),
    }
    print("PLANE hulls", {name: len(points) for name, points in facts["hulls"].items()})

    # ---- The model.
    materials = {}
    made = {}
    triangles = {}
    for piece in outside + inside:
        if piece.name in DROPPED or piece.group in DROPPED_GROUPS or piece.name.startswith("glas_"):
            continue
        part = PART_OF.get(piece.name, "Body") if piece in outside else "Body"
        made.setdefault(part, []).append(make(piece, part, materials))
    kept = []
    for part, objects in made.items():
        obj = join(objects, part)
        triangles[part] = sum(len(p.vertices) - 2 for p in obj.data.polygons)
        kept.append(obj)
    for obj in kept:
        obj.select_set(True)
    bpy.ops.export_scene.gltf(
        filepath=os.path.join(SOURCE, "plane.glb"), export_format='GLB', use_selection=True, export_yup=False,
        export_texcoords=True, export_normals=True, export_tangents=False, export_materials='EXPORT',
        export_image_format='NONE', export_animations=False, export_skins=False, export_morph=False,
        export_cameras=False, export_lights=False, export_extras=False)
    facts["triangles"] = triangles
    facts["colours"] = {name: COLOURS[name] for name in sorted({m.split("|")[0] for m in materials}) if name in COLOURS}
    with open(os.path.join(SOURCE, "plane.json"), "w") as out:
        json.dump(facts, out, indent=1)
    textures()
    print("PLANE built", triangles, sorted(materials))


if __name__ == "__main__":
    build()
