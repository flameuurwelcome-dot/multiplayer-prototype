extends SkeletonModifier3D

const Limits := preload("res://scripts/player/player_joint_limits.gd")
const GunModel := preload("res://scripts/items/gun_model.gd")
const MIN_BEND := deg_to_rad(15.0)
const MAX_BEND := deg_to_rad(155.0)
# How far the elbow may swing from its stance, toward the body and away from it, to find
# the spot where the wrist is straightest and the forearm is not twisted past what an arm can do.
const ELBOW_IN := deg_to_rad(40.0)
const ELBOW_OUT := deg_to_rad(70.0)
const ELBOW_STEPS := 11
const FOREARM_TURN := deg_to_rad(65.0) # thumb up is zero; palm up or down is about 85 degrees
# A wrist bends back and toward the little finger easily, and hardly the other ways.
const WRIST_BACK := Vector2(deg_to_rad(-10.0), deg_to_rad(35.0))
const WRIST_SIDE := Vector2(deg_to_rad(-8.0), deg_to_rad(25.0))

var bone_map: Dictionary
var weapon: GunModel
var placement := Transform3D.IDENTITY
var move_weapon := false
var shoulder_anchored := false
var _arms: Array[Dictionary] = []


func _ready() -> void:
	var rig := get_skeleton()
	for side in [".R", ".L"]:
		var upper := _bone(rig, "DEF-upper_arm" + side)
		var lower := _bone(rig, "DEF-forearm" + side)
		var hand := _bone(rig, "DEF-hand" + side)
		var clavicle := _bone(rig, "DEF-shoulder" + side)
		if mini(upper, mini(lower, hand)) < 0 or not _descends_from(rig, hand, lower) or not _descends_from(rig, lower, upper):
			_arms.clear()
			return

		var rest := rig.get_bone_global_rest(hand)
		var index := _bone(rig, "DEF-f_index.01" + side)
		var pinky := _bone(rig, "DEF-f_pinky.01" + side)
		var wrist := rest.origin
		var length := wrist.distance_to(rig.get_bone_global_rest(lower).origin)
		var fingers := (wrist - rig.get_bone_global_rest(lower).origin).normalized()
		var back := (rig.global_basis.inverse() * Vector3.UP).slide(fingers).normalized()
		var palm := fingers * length * 0.3
		if index >= 0 and pinky >= 0:
			var index_point := rig.get_bone_global_rest(index).origin
			var pinky_point := rig.get_bone_global_rest(pinky).origin
			var knuckles := (index_point + pinky_point) * 0.5 - wrist
			var across := index_point - pinky_point
			if knuckles.length_squared() > 0.000001 and knuckles.cross(across).length_squared() > 0.000000001:
				fingers = knuckles.normalized()
				back = fingers.cross(across).normalized() * (1.0 if side == ".R" else -1.0)
				palm = knuckles * 0.67 - back * knuckles.length() * 0.20
		if back.is_zero_approx():
			back = Vector3.RIGHT.slide(fingers).normalized()

		var digit_bones: Array[Array] = []
		for digit in ["f_index", "f_middle", "f_ring", "f_pinky", "thumb"]:
			var joints := []
			var direction := fingers
			for joint in 3:
				var bone := _bone(rig, "DEF-%s.0%d%s" % [digit, joint + 1, side])
				if bone < 0:
					break
				var next := _bone(rig, "DEF-%s.0%d%s" % [digit, joint + 2, side])
				var joint_rest := rig.get_bone_global_rest(bone)
				if next >= 0:
					direction = (rig.get_bone_global_rest(next).origin - joint_rest.origin).normalized()
				var inward := -back
				if digit == "thumb" and index >= 0:
					inward += (wrist + palm - joint_rest.origin).normalized()
				var axis := joint_rest.basis.orthonormalized().transposed() * direction.cross(inward).normalized()
				if not axis.is_zero_approx():
					joints.append([bone, joint, axis, rig.get_bone_rest(bone).basis.get_rotation_quaternion()])
			digit_bones.append(joints)
		var hand_basis := rest.basis.orthonormalized().transposed()
		_arms.append({"upper": upper, "lower": lower, "hand": hand, "digits": digit_bones,
			"forearm": Basis(back, fingers, back.cross(fingers)).transposed() * (wrist - rig.get_bone_global_rest(lower).origin).normalized(),
			"clavicle": clavicle if clavicle >= 0 and _descends_from(rig, upper, clavicle) else -1,
			"palm": Transform3D(hand_basis * Basis(back, fingers, back.cross(fingers)), hand_basis * palm)})


func _bone(rig: Skeleton3D, bone_name: String) -> int:
	return int(bone_map.get(bone_name, -1)) if not bone_map.is_empty() else rig.find_bone(bone_name)


func _descends_from(rig: Skeleton3D, bone: int, ancestor: int) -> bool:
	bone = rig.get_bone_parent(bone)
	while bone >= 0 and bone != ancestor:
		bone = rig.get_bone_parent(bone)
	return bone == ancestor


func usable() -> bool:
	return _arms.size() == 2


func shoulder_center() -> Vector3:
	var rig := get_skeleton()
	return (rig.get_bone_global_pose(_arms[0].upper).origin + rig.get_bone_global_pose(_arms[1].upper).origin) * 0.5


# From the left shoulder to the right one, in skeleton space.
func shoulder_line() -> Vector3:
	var rig := get_skeleton()
	return rig.get_bone_global_pose(_arms[0].upper).origin - rig.get_bone_global_pose(_arms[1].upper).origin


func palm_contact(side: int) -> Transform3D:
	var slide := float(weapon.spec.get("support_slide", 0.0)) if shoulder_anchored else 0.0
	return weapon.palm_frame(side, slide)


func _process_modification() -> void:
	if not usable() or not is_instance_valid(weapon) or not weapon.visible:
		return
	hold()


func hold() -> void:
	var rig := get_skeleton()
	var to_rig := rig.global_transform.affine_inverse()
	var frame := to_rig * placement
	var elbow_frame := frame.basis.orthonormalized()
	if shoulder_anchored:
		var right := rig.get_bone_global_pose(_arms[0].upper).origin
		var left := rig.get_bone_global_pose(_arms[1].upper).origin
		var stock: Vector3 = weapon.spec.get("stock_contact", Vector3.ZERO)
		var anchor := right if weapon.spec.has("stock_contact") else (right + left) * 0.5
		frame.origin = anchor + to_rig.basis * placement.origin - frame.basis * stock
		# Body-relative elbows stay beside the ribs even when aiming up or down.
		var up := (to_rig.basis * Vector3.UP).normalized()
		var across := (right - left).slide(up).normalized()
		if not across.is_zero_approx():
			elbow_frame = Basis(across, up, across.cross(up))
	var wrists: Array[Transform3D] = []
	var shoulders := PackedVector3Array()
	var reach := PackedVector2Array()
	for side in 2:
		var arm := _arms[side]
		var palm: Transform3D = frame * palm_contact(side)
		var wrist_basis := palm.basis.orthonormalized() * (arm.palm as Transform3D).basis.transposed()
		wrists.append(Transform3D(wrist_basis, palm.origin - wrist_basis * arm.palm.origin))
		var shoulder := rig.get_bone_global_pose(arm.upper).origin
		var elbow := rig.get_bone_global_pose(arm.lower).origin
		var wrist := rig.get_bone_global_pose(arm.hand).origin
		var upper := shoulder.distance_to(elbow)
		var lower := elbow.distance_to(wrist)
		var max_bend := deg_to_rad(138.0) if shoulder_anchored else MAX_BEND
		var min_bend := deg_to_rad(25.0) if shoulder_anchored else MIN_BEND
		var maximum := Limits.hinge_reach(upper, lower, min_bend)
		if shoulder_anchored and side == 1 and arm.clavicle >= 0:
			var line := wrists[side].origin - shoulder
			# Let the support shoulder reach forward before pulling the stock back into the chest.
			var slide := line.normalized() * minf(maxf(line.length() - maximum, 0.0), upper * 0.22)
			var collar := rig.get_bone_global_pose(arm.clavicle)
			collar.origin += slide
			rig.set_bone_global_pose(arm.clavicle, collar)
			shoulder += slide
		shoulders.append(shoulder)
		reach.append(Vector2(Limits.hinge_reach(upper, lower, max_bend), maximum))

	# Slide the weapon as a unit whenever the animated shoulders can't reach both grips.
	var offset := Vector3.ZERO
	for _pass in 4:
		for side in [1, 0]:
			var line := wrists[side].origin + offset - shoulders[side]
			var distance := line.length()
			var fitted := clampf(distance, reach[side].x if shoulder_anchored else 0.0, reach[side].y)
			var direction := line / distance if distance > 0.00001 else -elbow_frame.z
			offset += direction * (fitted - distance)
	if move_weapon:
		frame.origin += offset
		weapon.global_transform = rig.global_transform * frame
	for side in 2:
		var wrist := wrists[side]
		wrist.origin += offset
		_solve(rig, side, wrist, elbow_frame, reach[side])
		_aim_thumb(rig, side, frame.basis.orthonormalized())


# Swing the thumb from its root so it lies along the weapon (the curls alone only bend it toward the palm).
func _aim_thumb(rig: Skeleton3D, side: int, weapon_basis: Basis) -> void:
	var aim: Vector3 = weapon.thumb_aim(side)
	var thumb: Array = _arms[side].digits[4]
	if aim.is_zero_approx() or thumb.size() < 3:
		return
	var root := rig.get_bone_global_pose(thumb[0][0])
	var along := rig.get_bone_global_pose(thumb[2][0]).origin - root.origin
	if along.is_zero_approx():
		return
	var turn := Quaternion(along.normalized(), (weapon_basis * aim).normalized())
	root.basis = Basis(Quaternion.IDENTITY.slerp(turn, minf(aim.length(), 1.0))) * root.basis
	rig.set_bone_global_pose(thumb[0][0], root)


# How far a forearm is turned from thumb-up, toward palm up (positive) or palm down.
# `palm` has the back of the hand, the fingers and their cross product as its axes.
static func forearm_turn(to_shoulder: Vector3, forearm: Vector3, palm: Basis, side: int) -> float:
	var thumb := to_shoulder.slide(forearm).normalized()
	if thumb.is_zero_approx():
		return 0.0
	var back := forearm.cross(thumb) if side == 0 else thumb.cross(forearm)
	var turn := (palm * Basis(back, forearm, back.cross(forearm)).transposed()).get_rotation_quaternion()
	return wrapf(2.0 * atan2(Vector3(turn.x, turn.y, turn.z).dot(forearm), turn.w), -PI, PI) * (1.0 if side == 0 else -1.0)


# How far the wrist is bent back (x) and toward the little finger (y) for a forearm
# arriving along `forearm`.
func wrist_bend(side: int, forearm: Vector3, palm: Basis) -> Vector2:
	var straight: Vector3 = _arms[side].forearm
	var now := palm.transposed() * forearm
	return Vector2(atan2(straight.x, straight.y) - atan2(now.x, now.y),
		(atan2(now.z, now.y) - atan2(straight.z, straight.y)) * (1.0 if side == 0 else -1.0))


# Zero inside the comfortable range of the wrist, growing with the square of the excess.
func wrist_strain(side: int, forearm: Vector3, palm: Basis) -> float:
	var bend := wrist_bend(side, forearm, palm)
	var back := maxf(maxf(bend.x - WRIST_BACK.y, WRIST_BACK.x - bend.x), 0.0)
	var aside := maxf(maxf(bend.y - WRIST_SIDE.y, WRIST_SIDE.x - bend.y), 0.0)
	return back * back + aside * aside + 0.05 * bend.length_squared()


# How far to swing the elbow round the line from shoulder to wrist. A real arm holds a
# grip with the forearm nearly straight behind the hand and turned no further than palm
# up or palm down, so try the swings the stance allows and keep the most comfortable one.
func _elbow_swing(side: int, axis: Vector3, stance: Vector3, along: float, out: float, length: float, hand: Basis) -> float:
	var arm := _arms[side]
	var away := 1.0 if side == 1 else -1.0 # which way round the axis is away from the body
	var palm := hand * (arm.palm as Transform3D).basis
	var costs := PackedFloat32Array()
	var best := 0
	for step in ELBOW_STEPS:
		var swing := lerpf(-ELBOW_IN, ELBOW_OUT, step / float(ELBOW_STEPS - 1))
		var elbow := axis * along + stance.rotated(axis, swing * away) * out
		var forearm := (axis * length - elbow).normalized()
		var over := maxf(absf(forearm_turn(-elbow, forearm, palm, side)) - FOREARM_TURN, 0.0)
		costs.append(wrist_strain(side, forearm, palm) + 1.5 * over * over + 0.08 * swing * swing)
		if costs[step] < costs[best]:
			best = step
	# Between samples, the bottom of the curve through the best one and its neighbours.
	var shift := 0.0
	if best > 0 and best < ELBOW_STEPS - 1:
		var curve := costs[best - 1] - 2.0 * costs[best] + costs[best + 1]
		if curve > 0.000001:
			shift = clampf(0.5 * (costs[best - 1] - costs[best + 1]) / curve, -0.5, 0.5)
	return lerpf(-ELBOW_IN, ELBOW_OUT, (best + shift) / float(ELBOW_STEPS - 1)) * away


func _solve(rig: Skeleton3D, side: int, wrist: Transform3D, facing: Basis, reach: Vector2) -> void:
	var arm := _arms[side]
	var upper := rig.get_bone_global_pose(arm.upper)
	var lower := rig.get_bone_global_pose(arm.lower)
	var hand := rig.get_bone_global_pose(arm.hand)
	var line := wrist.origin - upper.origin
	var axis := line.normalized() if not line.is_zero_approx() else -facing.z
	var length := clampf(line.length(), reach.x, reach.y)
	var a := lower.origin - upper.origin
	var b := hand.origin - lower.origin
	if a.is_zero_approx() or b.is_zero_approx() or length <= 0.00001:
		return
	var spread := 0.6 if side == 0 else -0.55
	var pole := facing * (Vector3(spread, -0.92, 0.08) if shoulder_anchored else Vector3(spread, -0.85, 0.28))
	var bend := pole.slide(axis).normalized()
	if bend.is_zero_approx():
		bend = (facing.x * signf(spread)).slide(axis).normalized()
	var along := (a.length_squared() - b.length_squared() + length * length) / (2.0 * length)
	var out := sqrt(maxf(a.length_squared() - along * along, 0.0))
	bend = bend.rotated(axis, _elbow_swing(side, axis, bend, along, out, length, wrist.basis))
	var elbow := axis * along + bend * out
	var upper_aim := elbow.normalized()
	var lower_aim := (axis * length - elbow).normalized()
	var lift := Quaternion(a.normalized(), upper_aim)
	if shoulder_anchored:
		# Use the animated elbow's bend plane to share axial rotation across the upper arm and forearm.
		var from := (lift * b).slide(upper_aim)
		var to := lower_aim.slide(upper_aim)
		var weight := smoothstep(0.02, 0.14, from.length() / b.length())
		var roll := from.normalized().cross(to.normalized()).dot(upper_aim) * 0.85 * weight
		lift = Quaternion(upper_aim, roll) * lift
	upper.basis = Basis(lift) * upper.basis
	rig.set_bone_global_pose(arm.upper, upper)
	lower = rig.get_bone_global_pose(arm.lower)
	lower.basis = Basis(Quaternion((lift * b).normalized(), lower_aim)) * lower.basis
	rig.set_bone_global_pose(arm.lower, lower)
	hand = rig.get_bone_global_pose(arm.hand)
	# Let the forearm turn with the grip so the sleeve doesn't twist at the wrist alone.
	var turn := (wrist.basis * hand.basis.orthonormalized().transposed()).get_rotation_quaternion()
	var twist := wrapf(2.0 * atan2(Vector3(turn.x, turn.y, turn.z).dot(lower_aim), turn.w), -PI, PI)
	var roll := sin(twist) * 0.85 if shoulder_anchored else clampf(twist * 0.65, -1.05, 1.05)
	lower.basis = Basis(lower_aim, roll) * lower.basis
	rig.set_bone_global_pose(arm.lower, lower)
	hand = rig.get_bone_global_pose(arm.hand)
	hand.basis = wrist.basis * Basis.from_scale(hand.basis.get_scale())
	rig.set_bone_global_pose(arm.hand, hand)
	var bends := weapon.curls(side)
	for digit in arm.digits.size():
		var curl: Vector3 = bends[digit]
		for joint: Array in arm.digits[digit]:
			rig.set_bone_pose_rotation(joint[0], joint[3] * Quaternion(joint[2], curl[joint[1]]))
