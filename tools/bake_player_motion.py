"""Prepare the game's in-place character animation clips from source mocap.

The source directory contains Neutral_{FW,BW,SW,FR,BR,SR,ID}.bvh and
Crouched_{FW,BW,SW,ID}.bvh from 100STYLE, and the KinemIQ archive unpacked as
kinemiq/GLB. The pose list below also names the other 100STYLE idles to download.
Source credits are in assets/player_motion_credits.txt.
Use NumPy and SciPy for the bake. Run the following from the project folder.

    tools/open-godot.sh --headless --script tools/pack_player_motion.gd -- rest /tmp/mannequin-rest.json
    python3 tools/bake_player_motion.py MOTION_SOURCE_DIR /tmp/sandbox-motion.json /tmp/mannequin-rest.json
    tools/open-godot.sh --headless --script tools/pack_player_motion.gd -- /tmp/sandbox-motion.json res://assets/player_motion.res
"""

from dataclasses import dataclass
from pathlib import Path
import json
import struct
import sys

import numpy as np
from scipy.spatial.transform import Rotation, Slerp
from scipy.ndimage import gaussian_filter1d


@dataclass
class Skeleton:
    names: list
    parent: list
    offsets: np.ndarray
    rotations: np.ndarray

    def i(self, name):
        return self.names.index(name)


def forward(skeleton, rotations, translations):
    world_rot = np.empty_like(rotations)
    world_pos = np.empty_like(translations)

    def visit(i):
        parent = skeleton.parent[i]
        if parent < 0:
            world_rot[..., i, :, :] = rotations[..., i, :, :]
            world_pos[..., i, :] = translations[..., i, :]
        else:
            if not done[parent]:
                visit(parent)
            world_rot[..., i, :, :] = (
                world_rot[..., parent, :, :] @ rotations[..., i, :, :]
            )
            world_pos[..., i, :] = (
                world_pos[..., parent, :]
                + (world_rot[..., parent, :, :] @ translations[..., i, :, None])[..., 0]
            )
        done[i] = True

    done = [False] * len(skeleton.names)
    for i in range(len(done)):
        if not done[i]:
            visit(i)
    return world_rot, world_pos


def bvh(path):
    header, motion = path.read_text().split("MOTION", 1)
    tokens = iter(header.replace("{", " { ").replace("}", " } ").split())
    names, parent, offsets, channels = [], [], [], []

    def joint(name, p):
        index = len(names)
        names.append(name)
        parent.append(p)
        offsets.append([])
        channels.append([])
        assert next(tokens) == "{"
        while (key := next(tokens)) != "}":
            if key == "OFFSET":
                offsets[index] = [float(next(tokens)) * 0.01 for _ in range(3)]
            elif key == "CHANNELS":
                channels[index] = [next(tokens) for _ in range(int(next(tokens)))]
            elif key == "JOINT":
                joint(next(tokens), index)
            else:
                assert key == "End" and next(tokens) == "Site"
                joint(name + "End", index)

    assert next(tokens) == "HIERARCHY" and next(tokens) == "ROOT"
    joint(next(tokens), -1)
    offsets = np.array(offsets)
    _, frame_line, time_line, raw = motion.split("\n", 3)
    rate = 1.0 / float(time_line.split(":")[1])
    values = np.fromstring(raw, sep=" ").reshape(int(frame_line.split(":")[1]), -1)
    matrices = np.tile(np.eye(3), (len(values), len(names), 1, 1))
    positions = np.tile(offsets, (len(values), 1, 1))
    column = 0
    for i, fields in enumerate(channels):
        angles = []
        axes = ""
        for field in fields:
            if field.endswith("rotation"):
                axes += field[0].upper()
                angles.append(values[:, column])
            else:
                positions[:, i, "XYZ".index(field[0])] = values[:, column] * 0.01
            column += 1
        if axes:
            matrices[:, i] = Rotation.from_euler(
                axes, np.array(angles).T, degrees=True
            ).as_matrix()
    return (
        Skeleton(names, parent, offsets, np.tile(np.eye(3), (len(names), 1, 1))),
        matrices,
        positions,
        rate,
    )


def glb(path):
    raw = path.read_bytes()
    size = struct.unpack_from("<I", raw, 12)[0]
    doc = json.loads(raw[20 : 20 + size])
    return doc, memoryview(raw)[28 + size :]


def glb_skeleton(doc):
    nodes = doc["nodes"]
    names = [n.get("name", str(i)) for i, n in enumerate(nodes)]
    parent = [-1] * len(names)
    for i, node in enumerate(nodes):
        for child in node.get("children", []):
            parent[child] = i
    offsets = np.array([n.get("translation", [0, 0, 0]) for n in nodes])
    rotations = Rotation.from_quat(
        [n.get("rotation", [0, 0, 0, 1]) for n in nodes]
    ).as_matrix()
    return Skeleton(names, parent, offsets, rotations)


def unit(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-9)


def measure(skeleton, world_pos, rate):
    hip = world_pos[:, 0]
    velocity = gaussian_filter1d(np.gradient(hip[:, [0, 2]], axis=0) * rate, 5, axis=0)
    lateral = unit(
        (world_pos[:, skeleton.i("LeftHip")] - world_pos[:, skeleton.i("RightHip")])[
            :, [0, 2]
        ]
    )
    ahead = np.column_stack((-lateral[:, 1], lateral[:, 0]))
    local = np.column_stack(
        (np.sum(lateral * velocity, axis=1), np.sum(ahead * velocity, axis=1))
    )
    toes = world_pos[:, [skeleton.i("LeftToe"), skeleton.i("RightToe")]]
    toe_speed = gaussian_filter1d(
        np.linalg.norm(np.gradient(toes[:, :, [0, 2]], axis=0) * rate, axis=-1),
        2,
        axis=0,
    )
    floor = np.percentile(toes[:, :, 1], 4)
    contact = (toes[:, :, 1] < floor + 0.045) & (toe_speed < 0.7)
    contact = gaussian_filter1d(contact.astype(float), 1.0, axis=0) > 0.45
    strikes = [
        np.array(
            [
                idx
                for idx in range(1, len(contact) - 4)
                if contact[idx, foot]
                and not contact[idx - 1, foot]
                and contact[idx : idx + 4, foot].all()
            ]
        )
        for foot in range(2)
    ]
    return hip, velocity, lateral, local, toes, contact, strikes


def choose_cycle(measures, rate, direction, pace):
    hip, velocity, lateral, local, toes, contact, strikes = measures
    candidates = []
    speeds = np.linalg.norm(velocity, axis=1)
    for left, end in zip(strikes[0][:-1], strikes[0][1:]):
        if not 0.46 <= (end - left) / rate <= 1.75:
            continue
        right_frames = strikes[1][
            (strikes[1] > left + (end - left) * 0.30)
            & (strikes[1] < left + (end - left) * 0.70)
        ]
        if len(right_frames) != 1:
            continue
        right = right_frames[0]
        segment = slice(left, end)
        speed = speeds[segment].mean()
        heading = unit(np.mean(local[segment], axis=0))
        distance = np.linalg.norm(hip[end, [0, 2]] - hip[left, [0, 2]])
        if (
            speed < 0.38
            or heading @ direction < 0.78
            or distance < speed * (end - left) / rate * 0.86
        ):
            continue
        root_error = abs(hip[left, 1] - hip[end, 1])
        yaw_error = 1.0 - lateral[left] @ lateral[end]
        feet_error = np.linalg.norm((toes[left] - hip[left]) - (toes[end] - hip[end]))
        score = (
            4 * root_error
            + 2 * yaw_error
            + 3 * feet_error
            + 0.5 * speeds[segment].std()
            + abs(speed - pace) * 0.85
            + (1 - heading @ direction)
        )
        candidates.append((score, int(left), int(right), int(end), speed))
    if not candidates:
        raise ValueError(f"No reliable contacts for {direction}")
    return min(candidates)


def glb_motion(path, count=121):
    doc, data = glb(path)
    skeleton = glb_skeleton(doc)
    anim = doc["animations"][0]

    def accessor(i):
        acc = doc["accessors"][i]
        view = doc["bufferViews"][acc["bufferView"]]
        assert acc["componentType"] == 5126
        width = {"SCALAR": 1, "VEC3": 3, "VEC4": 4}[acc["type"]]
        return np.frombuffer(
            data,
            dtype="<f4",
            count=acc["count"] * width,
            offset=view.get("byteOffset", 0) + acc.get("byteOffset", 0),
        ).reshape(-1, width)

    durations = [accessor(s["input"])[-1, 0] for s in anim["samplers"]]
    duration = float(max(durations))
    times = np.linspace(0, duration, count)
    local_rot = np.tile(skeleton.rotations, (count, 1, 1, 1))
    local_pos = np.tile(skeleton.offsets, (count, 1, 1))
    for channel in anim["channels"]:
        i = channel["target"]["node"]
        path_type = channel["target"]["path"]
        sampler = anim["samplers"][channel["sampler"]]
        a = accessor(sampler["input"])[:, 0]
        v = accessor(sampler["output"])
        if path_type == "rotation":
            local_rot[:, i] = (
                Slerp(a, Rotation.from_quat(v))(np.clip(times, a[0], a[-1])).as_matrix()
                if len(a) > 1
                else Rotation.from_quat(v[0]).as_matrix()
            )
        elif path_type == "translation":
            local_pos[:, i] = np.stack(
                [np.interp(times, a, v[:, axis]) for axis in range(3)], axis=-1
            )
    return skeleton, *forward(skeleton, local_rot, local_pos), duration


TARGET_CORE = [
    "DEF-hips",
    "DEF-spine.001",
    "DEF-spine.002",
    "DEF-spine.003",
    "DEF-neck",
    "DEF-head",
]
TARGET_SIDE = [
    "shoulder",
    "upper_arm",
    "forearm",
    "hand",
    "thigh",
    "shin",
    "foot",
    "toe",
]
SIDE = [(".L", "Left", "l"), (".R", "Right", "r")]


def mapped_bones(flavor):
    core, limbs = {
        "100style": (
            ["Hips", "Chest", "Chest2", "Chest4", "Neck", "Head"],
            ["Collar", "Shoulder", "Elbow", "Wrist", "Hip", "Knee", "Ankle", "Toe"],
        ),
        "ual": (
            ["pelvis", "spine_01", "spine_02", "spine_03", "neck_01", "Head"],
            [
                "clavicle",
                "upperarm",
                "lowerarm",
                "hand",
                "thigh",
                "calf",
                "foot",
                "ball",
            ],
        ),
    }[flavor]
    mapping = dict(zip(TARGET_CORE, core))
    for suffix, full, abbr in SIDE:
        for name, source in zip(TARGET_SIDE, limbs):
            mapping["DEF-" + name + suffix] = (
                source + "_" + abbr if flavor == "ual" else full + source
            )
    return mapping


def bones_aim():
    result = dict(zip(TARGET_CORE, TARGET_CORE[1:]))
    for suffix, _, _ in SIDE:
        for a, b in (
            ("upper_arm", "forearm"),
            ("forearm", "hand"),
            ("thigh", "shin"),
            ("shin", "foot"),
            ("foot", "toe"),
        ):
            result["DEF-" + a + suffix] = "DEF-" + b + suffix
    return result


def align(source, target):
    source, target = unit(source), unit(target)
    cross = np.cross(source, target)
    dot = source @ target
    if dot < -0.9999:
        axis = np.cross(source, np.eye(3)[np.argmin(np.abs(source))])
        return Rotation.from_rotvec(unit(axis) * np.pi).as_matrix()
    return Rotation.from_quat([*cross, 1.0 + dot]).as_matrix()


def heading_yaw(points, skeleton, left, right):
    axis = np.mean(
        (points[:, skeleton.i(left)] - points[:, skeleton.i(right)])[:, [0, 2]], axis=0
    )
    return np.arctan2(axis[1], axis[0])


def world_yaw(angle):
    return Rotation.from_euler("y", angle).as_matrix()


def offset_hips(target, pos, offset):
    hip = target.i("DEF-hips")
    world_rest, _ = forward(target, target.rotations, target.offsets)
    pos[:, hip] += np.asarray(offset) @ world_rest[target.parent[hip]]


def retarget(
    skeleton, world_rot, points, reference, target, flavor, yaw=0.0, reference_yaw=0.0
):
    """Transfer orientation through a common anatomical reference and source leg scale."""
    ref_rot, ref_points = reference
    s_mapping = mapped_bones(flavor)
    tips = bones_aim()
    dst_rot, dst_pos = forward(target, target.rotations, target.offsets)
    ref_basis = world_yaw(reference_yaw)
    source_basis = world_yaw(yaw)
    pose = np.tile(dst_rot, (len(points), 1, 1, 1))
    source_hip = skeleton.i(s_mapping["DEF-hips"])
    src_leg = sum(
        np.linalg.norm(skeleton.offsets[skeleton.i(s_mapping[name])])
        for name in ("DEF-shin.L", "DEF-foot.L")
    )
    dest_leg = sum(
        np.linalg.norm(target.offsets[target.i(name)])
        for name in ("DEF-shin.L", "DEF-foot.L")
    )
    scale = dest_leg / src_leg
    for name, src in s_mapping.items():
        index = target.i(name)
        source = skeleton.i(src)
        aligned = dst_rot[index]
        if name in tips:
            tip = tips[name]
            delta = ref_basis @ (
                ref_points[skeleton.i(s_mapping[tip])] - ref_points[source]
            )
            base = dst_pos[target.i(tip)] - dst_pos[index]
            if np.linalg.norm(delta) > 1e-6:
                aligned = align(base, delta) @ aligned
        # Match the natural wrist hang even on sources with no finger channels.
        elif name.startswith("DEF-hand"):
            suffix = name[-2:]
            source_tip = (
                "middle_01_" + suffix[-1].lower() if flavor == "ual" else src + "End"
            )
            if source_tip in skeleton.names:
                delta = ref_basis @ (
                    ref_points[skeleton.i(source_tip)] - ref_points[source]
                )
                base = dst_pos[target.i("DEF-f_middle.01" + suffix)] - dst_pos[index]
                aligned = align(base, delta) @ aligned
        pose[:, index] = (
            source_basis
            @ world_rot[:, source]
            @ ref_rot[source].T
            @ ref_basis.T
            @ aligned
        )
    # Finger rest on the driver is straight. Keep a small flex in unloaded hands.
    locals_ = np.tile(target.rotations, (len(points), 1, 1, 1))
    for i, name in enumerate(target.names):
        if name in s_mapping:
            locals_[:, i] = np.swapaxes(pose[:, target.parent[i]], -2, -1) @ pose[:, i]
        elif name.startswith(("DEF-f_", "DEF-thumb.")):
            side = name[-1]
            hand = target.i("DEF-hand." + side)
            index = target.i("DEF-f_index.01." + side)
            pinky = target.i("DEF-f_pinky.01." + side)
            axis = unit(dst_pos[index] - dst_pos[pinky])
            target_forward = unit(dst_pos[i] - dst_pos[hand])
            if (np.cross(axis, target_forward) @ np.array([0, 1, 0])) > 0:
                axis = -axis
            local_axis = dst_rot[i].T @ axis
            angle = 0.16 if ".01." in name else 0.26
            if name.startswith("DEF-thumb."):
                angle *= 0.38
            locals_[:, i] = (
                locals_[:, i] @ Rotation.from_rotvec(local_axis * angle).as_matrix()
            )
    pos = np.tile(target.offsets, (len(points), 1, 1))
    rise = np.zeros((len(points), 3))
    rise[:, 1] = (points[:, source_hip, 1] - ref_points[source_hip, 1]) * scale
    offset_hips(target, pos, rise)
    return locals_, pos, scale


def ground_height(target, local_rot, pos, contacts=None):
    """Calibrate the ankle height with the retargeted toe and heel, at support frames."""
    _, points = forward(target, local_rot, pos)
    toes = points[:, [target.i("DEF-toe.L"), target.i("DEF-toe.R")], 1] - 0.018
    ankles = points[:, [target.i("DEF-foot.L"), target.i("DEF-foot.R")], 1] - 0.091
    soles = np.minimum(toes, ankles)
    height = (
        np.median(soles[contacts])
        if contacts is not None and contacts.any()
        else np.median(np.min(soles, axis=1))
    )
    offset_hips(target, pos, [0, -height, 0])


def fit_crouch(target, rotations, positions):
    """Fit the captured crouch to the lower player capsule while preserving the feet."""
    world, points = forward(target, rotations, positions)
    original = points.copy()
    original_rotations = world.copy()

    spine = target.i("DEF-spine.001")
    spine_parent = target.parent[spine]
    left_right_axis = world[:, spine_parent, 0, :]
    rotations[:, spine] = (
        Rotation.from_rotvec(left_right_axis * 0.24).as_matrix() @ rotations[:, spine]
    )
    neck = target.i("DEF-neck")
    neck_axis = world[:, target.parent[neck], 0, :]
    rotations[:, neck] = (
        Rotation.from_rotvec(neck_axis * -0.15).as_matrix() @ rotations[:, neck]
    )

    _, points = forward(target, rotations, positions)
    drop = float(
        np.clip(np.median(points[:, target.i("DEF-head"), 1]) - 1.075, 0.1, 0.39)
    )
    offset_hips(target, positions, [0.0, -drop, 0.0])
    world, points = forward(target, rotations, positions)
    for side, _, _ in SIDE:
        thigh, shin, foot = (
            target.i("DEF-" + joint + side) for joint in ("thigh", "shin", "foot")
        )
        upper = np.linalg.norm(target.offsets[shin])
        lower = np.linalg.norm(target.offsets[foot])
        for frame in range(len(positions)):
            hip = points[frame, thigh]
            target_ankle = original[frame, foot]
            axis = unit(target_ankle - hip)
            distance = np.clip(
                np.linalg.norm(target_ankle - hip),
                abs(upper - lower) + 0.001,
                upper + lower - 0.001,
            )
            knee_hint = original[frame, shin] - original[frame, thigh]
            bend = unit(knee_hint - axis * (knee_hint @ axis))
            along = (upper * upper - lower * lower + distance * distance) / (
                2 * distance
            )
            knee = (
                hip
                + axis * along
                + bend * np.sqrt(max(0.0, upper * upper - along * along))
            )
            thigh_basis = (
                align(knee_hint, knee - hip) @ original_rotations[frame, thigh]
            )
            shin_basis = (
                align(
                    original[frame, foot] - original[frame, shin],
                    hip + axis * distance - knee,
                )
                @ original_rotations[frame, shin]
            )
            rotations[frame, thigh] = world[frame, target.parent[thigh]].T @ thigh_basis
            rotations[frame, shin] = thigh_basis.T @ shin_basis
            rotations[frame, foot] = shin_basis.T @ original_rotations[frame, foot]


def close_loop(rot, pos):
    """Ease the small difference between the last and first mocap samples."""
    weight = np.clip((np.linspace(0, 1, len(pos)) - 0.83) / 0.17, 0, 1)
    weight = weight * weight * (3 - 2 * weight)
    end_delta = Rotation.from_matrix(rot[0] @ np.swapaxes(rot[-1], -2, -1)).as_rotvec()
    rot[:] = (
        Rotation.from_rotvec(
            (weight[:, None, None] * end_delta[None, :, :]).reshape(-1, 3)
        )
        .as_matrix()
        .reshape(rot.shape)
        @ rot
    )
    pos[:] += (pos[0] - pos[-1])[None, :, :] * weight[:, None, None]
    return rot, pos


def cycle_at(record, target, direction, pace):
    skeleton, rot, pos, rate = record
    world, points = forward(skeleton, rot, pos)
    measures = measure(skeleton, points, rate)
    _, left, right, end, speed = choose_cycle(measures, rate, np.array(direction), pace)
    phase = np.linspace(0, 1, 49)
    samples = np.interp(phase, [0, 0.5, 1], [left, right, end])
    lo = np.rint(samples).astype(int)
    heading = points[end, 0] - points[left, 0]
    yaw = np.arctan2(direction[0], direction[1]) - np.arctan2(heading[0], heading[2])
    reference = forward(skeleton, skeleton.rotations, skeleton.offsets)
    local, base, scale = retarget(
        skeleton, world[lo], points[lo], reference, target, "100style", yaw
    )
    contact = measures[-2][lo]
    ground_height(target, local, base, contact)
    # Preserve the side-to-side weight shift while removing travel.
    drift = (world_yaw(yaw) @ points[lo, 0, :, None])[..., 0]
    sway = drift - np.linspace(drift[0], drift[-1], len(drift))
    sway[:, 1] = 0
    offset_hips(target, base, sway * scale)
    close_loop(local, base)
    stride = np.linalg.norm(heading[[0, 2]]) * scale
    # Some takes have several brief toe movements. The first sustained support interval
    # gives the runtime a useful release phase.
    stance = []
    for leg, offset in enumerate((0, 24)):
        frames = np.roll(contact[:-1, leg], -offset)
        duration = next(
            (i for i in range(7, 33) if not frames[i : min(i + 3, len(frames))].any()),
            30,
        )
        stance.append(round(duration / 48, 3))
    print(
        "stride",
        direction,
        left,
        right,
        end,
        round(speed, 2),
        round(stride, 2),
        stance,
        flush=True,
    )
    return local, base, 1.0, stride, stance


def still_at(record, target):
    skeleton, rot, pos, rate = record
    world, points = forward(skeleton, rot, pos)
    measures = measure(skeleton, points, rate)
    hip = points[:, 0]
    window = int(2.6 * rate)
    candidates = []
    for i in range(0, len(hip) - window, int(rate / 4)):
        section = slice(i, i + window)
        vel = np.mean(np.linalg.norm(measures[1][section], axis=1))
        yaw = 1 - measures[2][i] @ measures[2][i + window]
        feet = np.linalg.norm(measures[4][i] - measures[4][i + window])
        candidates.append((vel + yaw + feet, i))
    start = min(candidates)[1]
    samples = np.rint(np.linspace(start, start + window, 79)).astype(int)
    yaw = heading_yaw(points[samples], skeleton, "LeftHip", "RightHip")
    reference = forward(skeleton, skeleton.rotations, skeleton.offsets)
    local, base, scale = retarget(
        skeleton, world[samples], points[samples], reference, target, "100style", yaw
    )
    ground_height(target, local, base)
    drift = (world_yaw(yaw) @ points[samples, 0, :, None])[..., 0]
    drift[:, 1] = 0
    offset_hips(target, base, (drift - drift[0]) * scale)
    close_loop(local, base)
    print("idle", start, start + window, flush=True)
    return local, base, 2.6, 0.0, [1.0, 1.0]


def ual_at(root, name, target, start, end, duration, ground=False, impact=None):
    skeleton, world, points, seconds = glb_motion(root / (name + ".glb"))
    ref, ref_rot, ref_points, _ = glb_motion(root / "Idle_relaxed.glb", count=2)
    ids = [ref.i(bone) if bone in ref.names else 0 for bone in skeleton.names]
    clock = np.linspace(0, 1, max(8, round(duration * 30) + 1))
    times = (
        np.interp(clock, [0, 0.60, 1], [start, impact, end])
        if impact is not None
        else start + (end - start) * clock
    )
    slice_ = np.rint(times * 120).astype(int)
    heading = heading_yaw(points[slice_], skeleton, "thigh_l", "thigh_r")
    ref_heading = heading_yaw(ref_points, skeleton, "thigh_l", "thigh_r")
    local, base, scale = retarget(
        skeleton,
        world[slice_],
        points[slice_],
        (ref_rot[0, ids], ref_points[0, ids]),
        target,
        "ual",
        heading,
        ref_heading,
    )
    if ground:
        ground_height(target, local, base)
    return local, base, duration, 0.0, [0.0, 0.0]


def limit_sprint_ankle_twist(target, local, positions):
    world, points = forward(target, local, positions)
    rest, bind = forward(target, target.rotations, target.offsets)
    limit = np.deg2rad(12)
    for side, _, _ in SIDE:
        shin, foot, toe = (
            target.i("DEF-" + bone + side) for bone in ("shin", "foot", "toe")
        )
        axis = unit(points[:, toe] - points[:, foot])
        lateral = unit(np.cross([0, 1, 0], bind[toe] - bind[foot]))
        foot_side = (world[:, foot] @ rest[foot].T) @ lateral
        shin_side = (world[:, shin] @ rest[shin].T) @ lateral
        aligned = unit(shin_side - np.sum(shin_side * axis, axis=1)[:, None] * axis)
        twist = np.arctan2(
            np.sum(axis * np.cross(foot_side, aligned), axis=1),
            np.sum(foot_side * aligned, axis=1),
        )
        # Correct rotation around the foot's length so the sprint keeps its toe-off.
        excess = twist - np.clip(twist, -limit, limit)
        correction = gaussian_filter1d(excess[:-1], 1.25, mode="wrap")
        correction = np.r_[correction, correction[0]]
        turn = Rotation.from_rotvec(axis * correction[:, None]).as_matrix()
        local[:, foot] = world[:, target.parent[foot]].transpose(0, 2, 1) @ turn @ world[:, foot]


def sprint_at(root, target):
    skeleton, world, points, _ = glb_motion(root / "Run_sprint.glb", count=121)
    ref, ref_rot, ref_points, _ = glb_motion(root / "Idle_relaxed.glb", count=2)
    ids = [ref.i(bone) if bone in ref.names else 0 for bone in skeleton.names]
    ref_heading = heading_yaw(ref_points, ref, "thigh_l", "thigh_r")
    pelvis = skeleton.i("pelvis")
    travel = points[-1, pelvis] - points[0, pelvis]
    yaw = -np.arctan2(travel[0], travel[2])
    # Begin each half-cycle where the advancing foot slows into ground contact.
    left, right, left_off, right_off = 7, 77, 26, 90
    cycle = len(points) - 1
    samples = (
        np.rint(np.interp(np.linspace(0, 1, 49), [0, 0.5, 1], [left, right, left + cycle]))
        .astype(int) % cycle
    )
    local, base, scale = retarget(
        skeleton,
        world,
        points,
        (ref_rot[0, ids], ref_points[0, ids]),
        target,
        "ual",
        yaw,
        ref_heading,
    )
    close_loop(local, base)
    limit_sprint_ankle_twist(target, local, base)
    local, base = local[samples], base[samples]
    phase = np.linspace(0, 1, len(base))
    stance = [
        0.5 * (left_off - left) / (right - left),
        0.5 * (right_off - right) / (left + cycle - right),
    ]
    contact = np.column_stack(
        (phase < stance[0], (phase >= 0.5) & (phase < 0.5 + stance[1]))
    )
    ground_height(target, local, base, contact)
    return local, base, 1.0, np.linalg.norm(travel[[0, 2]]) * scale, stance


def write_animation(target, motions, path):
    clips, profiles = {}, {}
    for name, (rot, pos, duration, stride, stance) in motions.items():
        tracks = {}
        for i, bone in enumerate(target.names):
            quat = Rotation.from_matrix(rot[:, i]).as_quat()
            for frame in range(1, len(quat)):
                if quat[frame] @ quat[frame - 1] < 0:
                    quat[frame] *= -1
            if np.max(np.abs(quat - quat[0])) < 1e-5:
                quat = quat[:1]
            tracks[bone] = quat.round(7).tolist()
        clips[name] = {
            "rotations": tracks,
            "hips": pos[:, target.i("DEF-hips")].round(7).tolist(),
        }
        profiles[name] = {
            "distance": round(stride, 4),
            "stance": stance,
            "duration": duration,
        }
    path.write_text(
        json.dumps({"clips": clips, "profiles": profiles}, separators=(",", ":")) + "\n"
    )


def soften_pose(target, rotations, idle, groups):
    for prefixes, strength in groups:
        for i, name in enumerate(target.names):
            if name.startswith(prefixes):
                rest = idle[i]
                delta = Rotation.from_matrix(rest.T @ rotations[:, i]).as_rotvec()
                rotations[:, i] = rest @ Rotation.from_rotvec(delta * strength).as_matrix()


def soften_sprint_lean(target, rotations, positions, idle_rot, idle_pos):
    spine = target.i("DEF-spine.001")
    neck = target.i("DEF-neck")
    world, points = forward(target, rotations, positions)
    _, idle = forward(target, idle_rot, idle_pos)
    torso = points[:, neck] - points[:, spine]
    rest = idle[neck] - idle[spine]
    pitch = np.arctan2(torso[:, 2], torso[:, 1])
    rest_pitch = np.arctan2(rest[2], rest[1])
    turn = Rotation.from_euler("x", (rest_pitch - pitch) * 0.32).as_matrix()
    parent = world[:, target.parent[spine]]
    rotations[:, spine] = np.swapaxes(parent, -1, -2) @ turn @ world[:, spine]


def relax_standing_pose(target, rotations, positions):
    """Centre the standing posture over planted feet and leave room for sleeves."""
    original, _ = forward(target, rotations, positions)
    rest, _ = forward(target, target.rotations, target.offsets)
    for name, neutral_pitch in (
        ("DEF-spine.001", -4.0),
        ("DEF-spine.002", 0.0),
        ("DEF-spine.003", 1.5),
        ("DEF-neck", 2.0),
        ("DEF-head", 2.5),
    ):
        bone = target.i(name)
        pitch = Rotation.from_matrix(original[:, bone] @ rest[bone].T).as_euler(
            "xyz", degrees=True
        )[:, 0]
        level = Rotation.from_euler("x", neutral_pitch - np.median(pitch), degrees=True)
        current, _ = forward(target, rotations, positions)
        parent = current[:, target.parent[bone]]
        rotations[:, bone] = np.swapaxes(parent, -2, -1) @ level.as_matrix() @ original[:, bone]

    for side, sign in ((".L", 1.0), (".R", -1.0)):
        for name, axis, angle in (("shoulder", "y", -5.0), ("upper_arm", "z", 6.5)):
            bone = target.i("DEF-" + name + side)
            current, _ = forward(target, rotations, positions)
            parent = current[:, target.parent[bone]]
            turn = Rotation.from_euler(axis, sign * angle, degrees=True).as_matrix()
            rotations[:, bone] = np.swapaxes(parent, -2, -1) @ turn @ current[:, bone]


def bake(root, out, rest):
    asset = json.loads(rest.read_text())
    target = Skeleton(
        [b["name"] for b in asset],
        [b["parent"] for b in asset],
        np.array([b["offset"] for b in asset]),
        Rotation.from_quat([b["rotation"] for b in asset]).as_matrix(),
    )
    motions = {}
    for gait, source, pace in [
        ("walk", "Neutral", 1.02),
        ("jog", "Neutral", 1.75),
        ("crouch", "Crouched", 0.78),
    ]:
        cardinal = [
            ("forward", (0, 1), "FR" if gait == "jog" else "FW"),
            ("back", (0, -1), "BR" if gait == "jog" else "BW"),
            ("left", (1, 0), "SR" if gait == "jog" else "SW"),
            ("right", (-1, 0), "SR" if gait == "jog" else "SW"),
        ]
        for direction, vec, file in cardinal:
            print(gait, direction, flush=True)
            motions[gait + "_" + direction] = cycle_at(
                bvh(root / (source + "_" + file + ".bvh")), target, vec, pace
            )
    motions["idle"] = still_at(bvh(root / "Neutral_ID.bvh"), target)
    motions["crouch_idle"] = still_at(bvh(root / "Crouched_ID.bvh"), target)
    for name, clip in motions.items():
        if name.startswith("crouch_"):
            fit_crouch(target, clip[0], clip[1])
    ual = root / "kinemiq/GLB"
    motions["takeoff"] = ual_at(ual, "Jump_take_off", target, 0, 0.48, 0.19)
    motions["air"] = ual_at(ual, "Jump_in_the_air", target, 0, 0.87, 0.48)
    motions["land"] = ual_at(ual, "Jump_landing", target, 0, 0.72, 0.25)
    idle_rot, idle_pos = motions["idle"][0][0], motions["idle"][1][0]
    arms = ("DEF-shoulder.", "DEF-upper_arm.", "DEF-forearm.", "DEF-hand.")
    legs = ("DEF-thigh.", "DEF-shin.", "DEF-foot.", "DEF-toe.")
    spine = ("DEF-spine.",)
    hips = target.i("DEF-hips")
    for state in ("takeoff", "air", "land"):
        rotations, positions = motions[state][:2]
        soften_pose(target, rotations, idle_rot, ((arms, 0.56), (legs, 0.70), (spine, 0.75)))
        positions[:, hips] = idle_pos[hips] + (positions[:, hips] - idle_pos[hips]) * 0.72
    ground_height(target, *motions["land"][:2])
    # Use an airborne stance for the hover and keep it moving with a restrained idle sway.
    hover_rot, hover_pos, *_ = ual_at(ual, "Jump_in_the_air", target, 0.34, 0.34, 2.4)
    sway = 2 * np.pi * np.linspace(0, 1, len(hover_pos))
    offset_hips(
        target,
        hover_pos,
        np.column_stack(
            (0.012 * np.sin(sway), 0.018 * np.sin(sway), np.zeros(len(sway)))
        ),
    )
    for name, weight in (
        ("DEF-spine.003", 0.055),
        ("DEF-upper_arm.L", 0.045),
        ("DEF-upper_arm.R", -0.045),
    ):
        i = target.i(name)
        hover_rot[:, i] = (
            hover_rot[:, i]
            @ Rotation.from_euler("z", weight * np.sin(sway)).as_matrix()
        )
    seated = ual_at(ual, "Idle_sitting", target, 0.17, 0.68, 2.6)
    motions["seated"] = (*close_loop(seated[0], seated[1]), *seated[2:])
    motions["fly"] = (hover_rot, hover_pos, 2.4, 0.0, [0.0, 0.0])
    motions["sprint"] = sprint_at(ual, target)
    soften_pose(target, motions["sprint"][0], idle_rot, ((arms, 0.67), (spine, 0.78)))
    soften_sprint_lean(target, *motions["sprint"][:2], idle_rot, idle_pos)
    motions["strike"] = ual_at(
        ual, "Punch_cross_right_2", target, 0, 1, 0.46, True, 0.25
    )
    relax_standing_pose(target, *motions["idle"][:2])
    poses = {
        "relaxed": motions["idle"],
        "crouch": motions["crouch_idle"],
    }
    for name, style in (
        ("hips", "Akimbo"), ("pockets", "HandsInPockets"),
        ("at_ease", "ArmsBehindBack"), ("raised_hand", "RaisedRightArm"),
        ("celebrate", "ArmsAboveHead"),
    ):
        poses[name] = still_at(bvh(root / (style + "_ID.bvh")), target)
    for name, source, frame in (
        ("folded", "Idle_arms_folded_waiting", 0.43),
        ("reach", "Action_interact", 0.46),
        ("dance", "Action_dance", 0.38),
        ("guard", "Block_with_the_sword", 0.48),
        ("sitting", "Idle_sitting", 0.41),
        ("punch", "Punch_cross_right_2", 0.25),
    ):
        poses[name] = ual_at(ual, source, target, frame, frame, 1.0)
    for name, (rotations, positions, *_profile) in poses.items():
        middle = len(positions) // 2
        pose_rot = rotations[middle : middle + 1].copy()
        pose_pos = positions[middle : middle + 1].copy()
        ground_height(target, pose_rot, pose_pos)
        motions["pose_" + name] = (pose_rot, pose_pos, 1.0, 0.0, [0.0, 0.0])
    write_animation(target, motions, out)


if __name__ == "__main__":
    bake(*(Path(arg) for arg in sys.argv[1:]))
