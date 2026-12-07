"""Turns FlightGear's F-16 into the parts the game's jet is built from, and measures what
jet.gd flies it with: where the wing, the tailplanes, the fin and the ventral fins are, their
chords and how much of each is flaperon, leading-edge flap or rudder, the fuselage with its
strakes, the wheels, the hinges, and how every piece of the undercarriage moves as it folds
away. (The aerofoil, the weights, the engine and the springs are the real aeroplane's, in
jet.gd.)

Source: "General Dynamics F-16" for FlightGear by Erik Hofman, Nikolai V. Chr. and others
(authors.txt is kept beside the textures), GNU GPL version 2 or later
(credited in assets/CREDITS.txt; the licence is assets/vehicles/jet/LICENSE.txt)
  https://github.com/NikolaiVChr/f16

1. python tools/build_jet.py --fetch SOURCE_DIR      downloads what it needs into SOURCE_DIR
2. blender -b --factory-startup --python tools/build_jet.py -- SOURCE_DIR
   writes SOURCE_DIR/jet.glb and jet.json, and the textures into assets/vehicles/jet/.
   The jet faces -Z with x to its right and y up, around the source's own origin (on the
   engine's centre line, about 1.7 m above the ground when it stands on its wheels).
3. godot --path . --script res://tools/build_jet.gd -- SOURCE_DIR      (not headless)
   writes scenes/props/jet.scn.
"""
import json
import math
import os
import re
import shutil
import sys
import urllib.request

COMMIT = "2d96f2055501f593d5786d5c3df49b587d57f48c"
BASE = "https://raw.githubusercontent.com/NikolaiVChr/f16/%s/" % COMMIT
TEXTURES = {"f16": 2048, "nozzle-GE": 512, "nozzle-ring": 512}  # the longest side each is kept at
FILES = ["LICENSE", "authors.txt", "Models/f16.ac", "Models/F-16.xml", "Models/nozzle-GE.ac"] + ["Models/%s.png" % name for name in TEXTURES]

if "--fetch" in sys.argv:
    folder = sys.argv[sys.argv.index("--fetch") + 1]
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
    sys.exit(0)

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_plane as base  # noqa: E402  (the reader for FlightGear's models, the cuts and the hulls)
import bpy  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402

SOURCE = base.SOURCE
OUT = os.path.join(base.PROJECT, "assets", "vehicles", "jet")

# Which of the source's objects make which moving part; everything else is the Body. The
# undercarriage's parts are found from the source's own animations (see `undercarriage`).
PARTS = {
    "StabL": ["LeftUpperHorizonTail", "LeftLowerHorizonTail"], "StabR": ["RightUpperHorizonTail", "RightLowerHorizonTail"],
    "FlapL": ["LeftUpperFlap", "LeftLowerFlap"], "FlapR": ["RightUpperFlap", "RightLowerFlap"],
    "LefL": ["LeftUpperLef", "LeftLowerLef"], "LefR": ["RightUpperLef", "RightLowerLef"],
    "Rudder": ["Rudder.001", "Rudder.002", "Rudder.003", "Rudder.004", "Rudder.005", "Rudder.006"],
    "BrakeLU": ["LeftUpperSpeedbrake"], "BrakeLL": ["LeftLowerSpeedbrake"],
    "BrakeRU": ["RightUpperSpeedbrake"], "BrakeRL": ["RightLowerSpeedbrake"],
    "Glass": ["CanopyForwardOutside", "CanopyBackOutside"],
}
PART_OF = {name: part for part, names in PARTS.items() for name in names}
# Lights, squadron markings laid over the paint, the flame the source draws, the second copy
# of the glass, the spinning copies of the fan and the other air force's tail.
DROPPED_GROUPS = ("Lights", "Logos", "Afetrburner", "Afterburner")
DROPPED = {"CanopyForwardInside", "CanopyBackInside", "Chute", "FanRHighSpeed", "FanRHighSpeed.001", "FanSpinning",
           "RNLAF_Tailroot", "AftPosLight1", "FwdFormationLight", "ExternalFlame", "InternalFlame"}
NOZZLE = ["InNozzleR"] + ["NozzlePetal.%03d" % index for index in range(24, 36)]  # one of the two the file holds
NOZZLE_FROM = 4.52  # where its front edge sits, just inside the fuselage's last ring
WHEELS = {"nose": "FrontTire", "left": "LeftMainTire", "right": "RightMainTire"}
NAMED = {"FrontTire": "TyreN", "LeftMainTire": "TyreL", "RightMainTire": "TyreR", "FrontLowerStrut": "NoseLeg",
         "ExternalFrontGearDoor": "DoorN", "ExternalLeftMainDoor": "DoorL", "ExternalRightMainDoor": "DoorR"}
LEGS = {0: 0, 1: 2, 2: 1}  # the source counts the legs nose, right, left; the game nose, left, right
GEAR_KEYS = 13  # places between folded away and down that each piece's pose is kept at
SQUASH_KEYS = 5
EYE = [0.0, 0.749, -3.967]  # the pilot's eyes, as FlightGear's flight model has them


def game(x, y, z):
    """A point from the source's animations (x back, y right, z up) in the game's axes."""
    return Vector((y, z, x))


# ---- The source's own animations

def moves(text):
    """Its rotations, slides and spins, in the order it gives them."""
    found = []
    for body in re.findall(r"<animation>(.*?)</animation>", text, flags=re.S):
        kind = re.search(r"<type>\s*(\w+)\s*</type>", body)
        if not kind or kind.group(1) not in ("rotate", "translate", "spin"):
            continue
        plain = re.sub(r"<condition>.*?</condition>", "", body, flags=re.S)

        def number(tag, otherwise=None, within=plain):
            match = re.search(r"<%s>\s*([-+0-9.eE]+)\s*</%s>" % (tag, tag), within)
            return float(match.group(1)) if match else otherwise

        line = [number(tag) for tag in ("x1-m", "y1-m", "z1-m", "x2-m", "y2-m", "z2-m")]
        if line[0] is not None:
            centre = game(*line[:3])
            axis = game(*line[3:]) - centre
        else:
            given = re.search(r"<axis>(.*?)</axis>", plain, flags=re.S)
            if not given:
                continue
            axis = game(number("x", 0.0, given.group(1)), number("y", 0.0, given.group(1)), number("z", 0.0, given.group(1)))
            centre = game(number("x-m", 0.0), number("y-m", 0.0), number("z-m", 0.0))
        if axis.length < 1e-6:
            continue
        prop = re.search(r"<property>\s*(.*?)\s*</property>", plain)
        prop = prop.group(1) if prop else ""
        drive = ""
        leg = re.search(r"gear/gear(?:\[(\d)\])?/(position|compression)-norm", prop)
        if leg:
            drive = "gear" if leg.group(2) == "position" else "squash"
        found.append({"kind": kind.group(1), "names": set(re.findall(r"<object-name>\s*(.*?)\s*</object-name>", plain)), "drive": drive,
                      "leg": LEGS[int(leg.group(1) or 0)] if leg else -1,
                      "factor": number("factor", 1.0), "offset": number("offset-deg", number("offset-m", 0.0)),
                      "min": number("min-deg"), "max": number("max-deg"), "centre": centre, "axis": axis.normalized()})
    return found


def pose(chain, gear, squash):
    """Where a piece of the undercarriage is with the gear `gear` of the way down (1 is down)
    and its leg squashed by `squash`. The source applies the animations it lists later first."""
    matrix = Matrix.Identity(4)
    for move in chain:
        amount = move["factor"] * (gear if move["drive"] == "gear" else squash) + move["offset"]
        if move["min"] is not None:
            amount = max(amount, move["min"])
        if move["max"] is not None:
            amount = min(amount, move["max"])
        if move["kind"] == "rotate":
            matrix = matrix @ Matrix.Translation(move["centre"]) @ Matrix.Rotation(math.radians(amount), 4, move["axis"]) @ Matrix.Translation(-move["centre"])
        else:
            matrix = matrix @ Matrix.Translation(move["axis"] * amount)
    return matrix


def keys(chain, places):
    """The poses at `places` ([gear, squash] each) as [x, y, z, then a quaternion x, y, z, w]."""
    found = []
    before = None
    for gear, squash in places:
        matrix = pose(chain, gear, squash)
        turn = matrix.to_quaternion()
        if before is not None and turn.dot(before) < 0.0:
            turn.negate()
        before = turn
        found.append([round(v, 4) for v in matrix.translation] + [round(v, 5) for v in (turn.x, turn.y, turn.z, turn.w)])
    return found


def chain_of(piece, folding):
    """Which of the moves a piece makes, outermost first: the ones given to the group it is in
    (the source turns the whole group), then the ones given to the piece itself."""
    return tuple([index for index, move in enumerate(folding) if piece.group in move["names"]]
                 + [index for index, move in enumerate(folding) if piece.name in move["names"]])


def undercarriage(pieces, all_moves):
    """Which pieces fold away, grouped into parts that move as one, and each part's poses."""
    folding = [move for move in all_moves if move["drive"] and move["kind"] != "spin"]
    part_of = {}
    chains = {}
    for piece in pieces:
        chain = chain_of(piece, folding)
        if not chain:
            continue
        part = NAMED.get(piece.name)
        if part is None:
            # (A wheel turns and the nose leg steers besides: nothing else is one part with them.)
            same = [name for name, other in chains.items() if other == chain and not name.startswith(("Tyre", "NoseLeg"))]
            part = same[0] if same else "Gear%d" % len([name for name in chains if name.startswith("Gear")])
        chains[part] = chain
        part_of[piece.name] = part
    gear = {}
    for part, chain in chains.items():
        moving = [folding[index] for index in chain]
        gear[part] = {"leg": moving[0]["leg"],
                      "fold": keys(moving, [(index / (GEAR_KEYS - 1.0), 0.0) for index in range(GEAR_KEYS)]),
                      "squash": keys(moving, [(1.0, index / (SQUASH_KEYS - 1.0)) for index in range(SQUASH_KEYS)])}
    return part_of, gear


def hinge_of(all_moves, name, upward=False):
    """Two points of the line the named object turns about: to its right along it, or upwards."""
    for move in all_moves:
        if move["kind"] == "rotate" and not move["drive"] and name in move["names"]:
            axis = move["axis"].copy()
            if (axis.y if upward else axis.x) < 0.0:
                axis.negate()
            return [[round(v, 4) for v in move["centre"]], [round(v, 4) for v in move["centre"] + axis]]
    raise RuntimeError("no hinge for " + name)


# ---- Measuring

def edges_at(pieces, axis, value, lo, hi):
    """The leading and the trailing edge of what the pieces show where they are cut at
    `axis` = value, each as (z, where it is across the cut), looking only between z = lo and hi."""
    other = 1 if axis == 0 else 0
    flat = [(p.z, p[other]) for segment in base.cut(pieces, axis, value) for p in segment if lo <= p.z <= hi]
    if len(flat) < 2:
        return None
    front = min(u for u, _ in flat)
    back = max(u for u, _ in flat)
    nose = [p for p in flat if p[0] < front + 0.004]
    tail = [p for p in flat if p[0] > back - 0.004]
    return ((front, sum(p[1] for p in nose) / len(nose)), (back, sum(p[1] for p in tail) / len(tail)))


def line(points):
    """The straight line through (place, value) pairs, as a function of the place."""
    count = len(points)
    mean_u = sum(u for u, _ in points) / count
    mean_v = sum(v for _, v in points) / count
    spread = sum((u - mean_u) ** 2 for u, _ in points)
    slope = sum((u - mean_u) * (v - mean_v) for u, v in points) / spread if spread > 0.0 else 0.0
    return lambda u: mean_v + slope * (u - mean_u)


def planform(name, pieces, axis, measured, edges, lo, hi, controls, side=1.0):
    """One lifting surface as strips between the `edges` (distances along `axis`, from the
    middle outwards). Its leading and trailing edges are the straight lines through cuts at
    the `measured` places, carried on to the edges the body hides, where the body carries the
    lift across. Each strip gets the quarter-chord points of its ends (where its bound vortex
    runs), its chord and how much of it is a control. controls: [name, pieces, from, to,
    "te" or "le"]: a trailing-edge control's share of the chord goes in "flap", a leading-edge
    one's in "lef". side -1 measures the left half."""
    cuts = [(value, edges_at(pieces, axis, side * value, lo, hi)) for value in measured]
    cuts = [(value, cut) for value, cut in cuts if cut]
    le = line([(value, cut[0][0]) for value, cut in cuts])
    te = line([(value, cut[1][0]) for value, cut in cuts])
    across = line([(value, 0.5 * (cut[0][1] + cut[1][1])) for value, cut in cuts])

    def quarter(value):
        z = le(value) + 0.25 * (te(value) - le(value))
        at = [side * value, across(value), z] if axis == 0 else [across(value), value, z]
        return [round(v, 4) for v in at]

    strips = []
    for index in range(len(edges) - 1):
        a, b = edges[index], edges[index + 1]
        strip = {"a": quarter(a), "b": quarter(b), "control": "", "flap": 0.0, "cover": 0.0, "lef": 0.0, "lef_cover": 0.0,
                 "chord": sum(te(a + (b - a) * share) - le(a + (b - a) * share) for share in (1.0 / 6.0, 0.5, 5.0 / 6.0)) / 3.0}
        for control, control_pieces, start, end, edge in controls:
            low, high = max(a, start), min(b, end)
            if high - low < 0.05:
                continue
            middle = 0.5 * (low + high)
            chord = te(middle) - le(middle)
            if control_pieces is None:  # the whole surface turns
                share = 1.0
            else:
                moving = [p.z for segment in base.cut(control_pieces, axis, side * middle) for p in segment if lo <= p.z <= hi]
                if not moving:
                    continue
                share = (te(middle) - min(moving)) / chord if edge == "te" else (max(moving) - le(middle)) / chord
            if edge == "te":
                strip["control"] = control
                strip["flap"] = share
                strip["cover"] = (high - low) / (b - a)
            else:
                strip["lef"] = share
                strip["lef_cover"] = (high - low) / (b - a)
        strips.append(strip)
    area = sum(strip["chord"] * (edges[index + 1] - edges[index]) for index, strip in enumerate(strips))
    print("JET surface %s: %.2f m2 a side; leading edge swept %.1f deg, trailing edge %.1f" % (
        name, area, math.degrees(math.atan(le(1.0) - le(0.0))), math.degrees(math.atan(te(1.0) - te(0.0)))))
    for index, strip in enumerate(strips):
        for key in ("chord", "flap", "cover", "lef", "lef_cover"):
            strip[key] = round(strip[key], 4)
        print("JET   %5.2f..%5.2f chord %.3f quarter chord %s .. %s %s %.2f x%.2f, leading-edge flap %.2f x%.2f" % (
            edges[index], edges[index + 1], strip["chord"], strip["a"], strip["b"], strip["control"], strip["flap"], strip["cover"],
            strip["lef"], strip["lef_cover"]))
    return strips


def mirrored(strips):
    """The other half: the same strips on the left, from the tip inwards."""
    left = []
    for strip in reversed(strips):
        twin = dict(strip)
        twin["a"] = [-strip["b"][0], strip["b"][1], strip["b"][2]]
        twin["b"] = [-strip["a"][0], strip["a"][1], strip["a"][2]]
        twin["control"] = strip["control"].replace("_r", "_l")
        left.append(twin)
    return left


def ventral(piece, side):
    """One of the two little fins under the tail, as a single strip from its root to its tip."""
    points = [p for p in piece.points if p.x * side > 0.0]
    top = max(p.y for p in points)
    bottom = min(p.y for p in points)
    ends = []
    for near in (top, bottom):
        here = [p for p in points if abs(p.y - near) < 0.12]
        front = min(p.z for p in here)
        back = max(p.z for p in here)
        ends.append(([sum(p.x for p in here) / len(here), near, front + 0.25 * (back - front)], back - front))
    return [{"a": [round(v, 4) for v in ends[0][0]], "b": [round(v, 4) for v in ends[1][0]], "control": "", "flap": 0.0, "cover": 0.0,
             "lef": 0.0, "lef_cover": 0.0, "chord": round(0.5 * (ends[0][1] + ends[1][1]), 4)}]


def fuselage(pieces, start, end, count, strake_end, side):
    """The body at stations along it: [z, how wide it lifts as, height, middle, its own width].
    Ahead of `strake_end` the strakes are part of it. Behind, the wing has the air, so the width
    it lifts as stays what the strakes made it, and only the body between the wing roots
    (`side` from the middle) is in the way of air crossing it."""
    stations = []
    widest = 0.0
    for index in range(count + 1):
        z = start + (end - start) * index / count
        limit = 1.5 if z <= strake_end else side
        points = [p for segment in base.cut(pieces, 2, z) for p in segment if abs(p.x) < limit and -1.0 < p.y < 1.2]
        if len(points) < 2:
            stations.append([round(z, 3), round(widest, 3), 0.0, 0.0, 0.0])
            continue
        width = 2.0 * max(abs(p.x) for p in points)
        top = max(p.y for p in points)
        bottom = min(p.y for p in points)
        widest = max(widest, width)
        stations.append([round(z, 3), round(widest, 3), round(top - bottom, 3), round(0.5 * (top + bottom), 3), round(width, 3)])
    print("JET fuselage [z, width it lifts as, height, middle, own width]:", stations)
    return stations


# ---- Building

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
        print("JET texture %s %dx%d -> %dx%d" % (name, width, height, image.size[0], image.size[1]))
        if not os.path.isfile(to + ".import"):
            # Kept as lossy WebP: the updates have to stay small. Godot fills in the rest of this file.
            with open(to + ".import", "w", newline="\n") as out:
                out.write('[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n\n[params]\n\n'
                          'compress/mode=1\ncompress/lossy_quality=0.85\nmipmaps/generate=true\ndetect_3d/compress_to=0\n')
    shutil.copyfile(os.path.join(SOURCE, "LICENSE"), os.path.join(OUT, "LICENSE.txt"))
    shutil.copyfile(os.path.join(SOURCE, "authors.txt"), os.path.join(OUT, "AUTHORS.txt"))


def build():
    base.reset()
    outside = base.read_ac(os.path.join(SOURCE, "Models", "f16.ac"))
    nozzle = [piece for piece in base.read_ac(os.path.join(SOURCE, "Models", "nozzle-GE.ac")) if piece.name in NOZZLE]
    with open(os.path.join(SOURCE, "Models", "F-16.xml"), encoding="utf-8") as file:
        all_moves = moves(re.sub(r"<!--.*?-->", "", file.read(), flags=re.S))
    outside = [piece for piece in outside if piece.name not in DROPPED and not piece.group.startswith(DROPPED_GROUPS)]
    named = {piece.name: piece for piece in outside}

    def skins(*names):
        return [named[name] for name in names]

    # The nozzle is drawn somewhere of its own: put its middle on the engine's centre line.
    ring = named["NozzleRing"].points
    middle = Vector((0.5 * (min(p.x for p in ring) + max(p.x for p in ring)), 0.5 * (min(p.y for p in ring) + max(p.y for p in ring)), 0.0))
    inner = [p for piece in nozzle if piece.name == "InNozzleR" for p in piece.points]
    move = Vector((middle.x - 0.5 * (min(p.x for p in inner) + max(p.x for p in inner)), middle.y - 0.5 * (min(p.y for p in inner) + max(p.y for p in inner)),
                   NOZZLE_FROM - min(p.z for piece in nozzle for p in piece.points)))
    for piece in nozzle:
        piece.points = [p + move for p in piece.points]
    nozzle_end = max(p.z for piece in nozzle for p in piece.points)
    nozzle_radius = 0.25 * (max(p.x for p in inner) - min(p.x for p in inner) + max(p.y for p in inner) - min(p.y for p in inner))

    facts = {"surfaces": [], "eye": EYE}
    # ---- What the air meets.
    flap_l, flap_r = skins(*PARTS["FlapL"]), skins(*PARTS["FlapR"])
    lef_r = skins(*PARTS["LefR"])
    wing = skins("RadarDomeTop", "LeftUpperAileron", "LeftLowerAileron", "RightUpperAileron", "RightLowerAileron") + flap_l + flap_r + skins(*PARTS["LefL"]) + lef_r
    tip = max(p.x for p in named["RightUpperAileron"].points)
    flap_from = min(p.x for piece in flap_r for p in piece.points)
    flap_to = max(p.x for piece in flap_r for p in piece.points)
    lef_from = min(p.x for piece in lef_r for p in piece.points)
    root = 0.95  # the fuselage's side: inside it the wing is buried
    edges = [0.0, root, lef_from + 0.05, flap_from + (flap_to - flap_from) * 0.43, flap_from + (flap_to - flap_from) * 0.72, flap_to, 0.5 * (flap_to + tip), tip]
    right = planform("wing", wing, 0, [lef_from + 0.1 + (tip - lef_from - 0.2) * index / 7.0 for index in range(8)], edges, -1.7, 2.6, [
        ["flaperon_r", flap_r, flap_from, flap_to, "te"], ["lef", lef_r, lef_from, tip, "le"]])
    facts["surfaces"].append({"name": "wing", "strips": mirrored(right) + right})

    stab_r = skins(*PARTS["StabR"])
    stab_from = min(p.x for piece in stab_r for p in piece.points)
    stab_to = max(p.x for piece in stab_r for p in piece.points)
    edges = [0.5, stab_from, stab_from + (stab_to - stab_from) / 3.0, stab_from + (stab_to - stab_from) * 2.0 / 3.0, stab_to]
    right = planform("tailplane", stab_r, 0, [stab_from + 0.08 + (stab_to - stab_from - 0.16) * index / 5.0 for index in range(6)], edges, 2.9, 6.0, [
        ["stab_r", None, stab_from, stab_to, "te"]])
    facts["surfaces"].append({"name": "stab_l", "strips": mirrored(right)})
    facts["surfaces"].append({"name": "stab_r", "strips": right})

    rudder = skins(*PARTS["Rudder"])
    fin = skins("Tail") + rudder
    fin_from = min(p.y for p in named["Tail"].points)
    fin_to = max(p.y for p in named["Tail"].points)
    rudder_to = max(p.y for piece in rudder for p in piece.points)
    edges = [0.55, fin_from, fin_from + (rudder_to - fin_from) / 3.0, fin_from + (rudder_to - fin_from) * 2.0 / 3.0, rudder_to, fin_to]
    strips = planform("fin", fin, 1, [fin_from + 0.1 + (rudder_to - fin_from - 0.2) * index / 5.0 for index in range(6)], edges, 2.5, 6.2, [
        ["rudder", rudder, fin_from, rudder_to, "te"]])
    facts["surfaces"].append({"name": "fin", "strips": strips})
    facts["surfaces"].append({"name": "ventral_l", "strips": ventral(named["VentralFins"], -1.0)})
    facts["surfaces"].append({"name": "ventral_r", "strips": ventral(named["VentralFins"], 1.0)})
    print("JET ventral fins", facts["surfaces"][-2]["strips"], facts["surfaces"][-1]["strips"])

    body = skins("RadarDomeTop", "AirIntake", "CanopyFrame", "CanopyForwardOutside", "CanopyBackOutside", "NozzleRing", "USAF_Tailroot")
    nose = min(p.z for p in named["RadarDomeTop"].points)
    facts["fuselage"] = fuselage(body, nose + 0.02, max(p.z for p in ring) - 0.02, 16, min(p.z for piece in lef_r for p in piece.points), root)
    facts["nozzle"] = {"at": [round(middle.x, 4), round(middle.y, 4), round(nozzle_end, 4)], "radius": round(nozzle_radius, 4)}
    intake = named["AirIntake"].points
    facts["intake"] = [0.0, round(0.5 * (min(p.y for p in intake) + max(p.y for p in intake)) - 0.2, 4), round(min(p.z for p in intake), 4)]

    part_of, gear = undercarriage(outside, all_moves)
    folding = [move for move in all_moves if move["drive"] and move["kind"] != "spin"]
    wheels = {}
    for key, name in WHEELS.items():
        points = named[name].points
        lo = [min(p[k] for p in points) for k in range(3)]
        hi = [max(p[k] for p in points) for k in range(3)]
        wheels[key] = {"at": [round(0.5 * (lo[k] + hi[k]), 4) for k in range(3)], "radius": round(0.25 * (hi[1] - lo[1] + hi[2] - lo[2]), 4)}
        # How far up the source's fully squashed leg carries the wheel.
        chain = [folding[index] for index in chain_of(named[name], folding)]
        middle = Vector(wheels[key]["at"])
        wheels[key]["travel"] = round((pose(chain, 1.0, 1.0) @ middle - middle).y, 4)
        for spin in all_moves:
            if spin["kind"] == "spin" and name in spin["names"]:
                axis = spin["axis"] if spin["axis"].x > 0.0 else -spin["axis"]
                wheels[key]["axle"] = [[round(v, 4) for v in spin["centre"]], [round(v, 4) for v in axis]]
    wheels["left"]["at"] = [-wheels["right"]["at"][0], wheels["right"]["at"][1], wheels["right"]["at"][2]]
    wheels["nose"]["at"][0] = 0.0
    facts["wheels"] = wheels
    for steer in all_moves:
        if steer["kind"] == "rotate" and not steer["drive"] and "FrontTire" in steer["names"]:
            facts["steer"] = [[round(v, 4) for v in steer["centre"]], [round(v, 4) for v in (steer["axis"] if steer["axis"].y > 0.0 else -steer["axis"])]]
    facts["gear"] = gear
    print("JET wheels", wheels, "steered about", facts.get("steer"))
    print("JET undercarriage parts:", {part: sorted(name for name, of in part_of.items() if of == part) for part in gear})

    # ---- What turns about what.
    hinges = {}
    for part, names in PARTS.items():
        if part != "Glass":
            hinges[part] = hinge_of(all_moves, names[0], part == "Rudder")
    facts["hinges"] = hinges
    print("JET hinges", hinges)

    # ---- What it hits things with.
    def cloud(pieces, keep=lambda p: True):
        return [tuple(p) for piece in pieces for p in piece.points if keep(p)]

    shell = skins("RadarDomeTop", "AirIntake", "CanopyFrame", "CanopyForwardOutside", "CanopyBackOutside", "NozzleRing", "USAF_Tailroot")
    wing_skin = skins("RadarDomeTop", "LeftUpperAileron", "RightUpperAileron", "WingTips") + flap_l + flap_r + skins(*PARTS["LefL"]) + lef_r
    facts["hulls"] = {
        "Nose": base.hull(cloud(shell, lambda p: abs(p.x) < 1.0 and p.z < -2.4), 36),
        "Middle": base.hull(cloud(shell, lambda p: abs(p.x) < 1.0 and -2.6 < p.z < 1.4 and p.y < 1.2), 40),
        "Rear": base.hull(cloud(shell, lambda p: abs(p.x) < 1.1 and p.z > 1.2 and p.y < 1.2) + cloud(nozzle), 36),
        "WingL": base.hull(cloud(wing_skin, lambda p: p.x < -0.9 and -3.8 < p.z < 2.6 and abs(p.y) < 0.3), 28),
        "WingR": base.hull(cloud(wing_skin, lambda p: p.x > 0.9 and -3.8 < p.z < 2.6 and abs(p.y) < 0.3), 28),
        "Tailplane": base.hull(cloud(skins(*PARTS["StabL"]) + stab_r), 24),
        "Fin": base.hull(cloud(fin), 20),
    }
    print("JET hulls", {name: len(points) for name, points in facts["hulls"].items()})

    # ---- The model.
    materials = {}
    made = {}
    triangles = {}
    for piece in outside:
        part = part_of.get(piece.name) or PART_OF.get(piece.name, "Body")
        made.setdefault(part, []).append(base.make(piece, part, materials))
    for piece in nozzle:
        made.setdefault("Nozzle", []).append(base.make(piece, "Nozzle", materials))
    kept = []
    for part, objects in made.items():
        obj = base.join(objects, part)
        triangles[part] = sum(len(p.vertices) - 2 for p in obj.data.polygons)
        kept.append(obj)
    for obj in kept:
        obj.select_set(True)
    bpy.ops.export_scene.gltf(
        filepath=os.path.join(SOURCE, "jet.glb"), export_format='GLB', use_selection=True, export_yup=False,
        export_texcoords=True, export_normals=True, export_tangents=False, export_materials='EXPORT',
        export_image_format='NONE', export_animations=False, export_skins=False, export_morph=False,
        export_cameras=False, export_lights=False, export_extras=False)
    facts["parts"] = sorted(made)
    facts["triangles"] = triangles
    facts["colours"] = {name: base.COLOURS[name] for name in sorted({m.split("|")[0] for m in materials}) if name in base.COLOURS}
    with open(os.path.join(SOURCE, "jet.json"), "w") as out:
        json.dump(facts, out, indent=1)
    textures()
    print("JET built", triangles, sorted(materials))


if __name__ == "__main__":
    build()
