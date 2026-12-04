extends SkeletonModifier3D

const Limits := preload("res://player_joint_limits.gd")
const WRIST_LIMIT := Vector3(55.0, 25.0, 30.0) * PI / 180.0
const WRIST_TURN_SPEED := deg_to_rad(540.0)

var aim := Basis.IDENTITY
var target := Vector3.INF
var holding_tool := false
var gun_hands: Array[Transform3D] = [] # wrists (world space), right then left, while holding a gun
var gun_curls: Array = [] # per hand: index, middle, ring, pinky, thumb bends (guns.gd HAND_CURLS)
var _gun_bones: Array[int] = [-1, -1]
var _digits: Array = [[], []] # per hand, per finger: its three bones
var _curl_axes := {} # finger bone -> axis that bends it toward the palm
var _hand := -1
var _forearm := -1
var _fingers: Array[int] = []
var _palm_frame := Basis.IDENTITY
var _wrist_rest := Basis.IDENTITY
var _wrist_angles := Vector3.ZERO


func _ready() -> void:
	var skeleton := get_skeleton()
	_hand = skeleton.find_bone("DEF-hand.R")
	_forearm = skeleton.find_bone("DEF-forearm.R")
	var index := skeleton.find_bone("DEF-f_index.01.R")
	var pinky := skeleton.find_bone("DEF-f_pinky.01.R")
	if mini(_hand, _forearm) < 0 or mini(index, pinky) < 0:
		active = false
		return
	var hand_rest := skeleton.get_bone_global_rest(_hand)
	var hand_inverse := hand_rest.affine_inverse()
	var thumb_joint := hand_inverse * skeleton.get_bone_global_rest(index).origin
	var pinky_joint := hand_inverse * skeleton.get_bone_global_rest(pinky).origin
	var fingers_forward := (thumb_joint + pinky_joint).normalized()
	var thumb_side := (thumb_joint - pinky_joint).slide(fingers_forward).normalized()
	if fingers_forward.is_zero_approx() or thumb_side.is_zero_approx():
		active = false
		return
	_palm_frame = Basis(thumb_side, fingers_forward.cross(thumb_side), fingers_forward)
	var forearm_rest := skeleton.get_bone_global_rest(_forearm).basis.orthonormalized()
	_wrist_rest = forearm_rest.transposed() * hand_rest.basis.orthonormalized()
	for bone in skeleton.get_bone_count():
		var name := skeleton.get_bone_name(bone)
		if name.ends_with(".R") and (name.begins_with("DEF-f_") or name.begins_with("DEF-thumb.")):
			_fingers.append(bone)
	# Holding a gun: both hands, each finger bent toward the palm (palms face down at rest).
	for side in 2:
		var suffix := ".R" if side == 0 else ".L"
		_gun_bones[side] = skeleton.find_bone("DEF-hand" + suffix)
		var across := skeleton.find_bone("DEF-f_ring.01" + suffix)
		for digit in ["f_index", "f_middle", "f_ring", "f_pinky", "thumb"]:
			var bones: Array[int] = []
			for joint in 3:
				var bone := skeleton.find_bone("DEF-%s.0%d%s" % [digit, joint + 1, suffix])
				if bone < 0:
					continue
				var rest := skeleton.get_bone_global_rest(bone)
				var toward := Vector3.DOWN
				if digit == "thumb" and across >= 0:
					toward = (skeleton.get_bone_global_rest(across).origin - rest.origin).normalized() + Vector3.DOWN * 0.6
				var axis := Vector3.UP.cross(rest.basis.orthonormalized().transposed() * toward)
				if axis.length_squared() > 0.0001:
					_curl_axes[bone] = axis.normalized()
					bones.append(bone)
			_digits[side].append(bones)
	influence = 0.0


func _process_modification_with_delta(delta: float) -> void:
	if influence <= 0.0:
		_wrist_angles = Vector3.ZERO
		return
	var skeleton := get_skeleton()
	if gun_hands.size() == 2:
		_hold_gun(skeleton)
		return
	var wrist := skeleton.get_bone_global_pose(_hand)
	var forward := -aim.z
	if target.is_finite():
		var direction := target - skeleton.to_global(wrist.origin)
		if direction.length_squared() > 0.01:
			forward = direction.normalized()
	var up := aim.y.slide(forward).normalized()
	if up.length_squared() < 0.01:
		up = aim.x.cross(forward).normalized()
	var thumb_side := -forward.cross(up).normalized()
	var opened := Basis(thumb_side, up, thumb_side.cross(up)) * _palm_frame.transposed()
	var desired := skeleton.global_basis.orthonormalized().transposed() * opened
	var neutral := skeleton.get_bone_global_pose(_forearm).basis * _wrist_rest
	var frame := neutral.orthonormalized() * _palm_frame
	var angles := Limits.clamp_angles(desired, frame, _palm_frame, -WRIST_LIMIT, WRIST_LIMIT)
	_wrist_angles = _wrist_angles.move_toward(angles, WRIST_TURN_SPEED * delta)
	wrist.basis = frame * Basis.from_euler(_wrist_angles) * _palm_frame.transposed()
	skeleton.set_bone_global_pose(_hand, wrist)
	if holding_tool:
		return
	for finger in _fingers:
		skeleton.set_bone_pose_rotation(finger, skeleton.get_bone_rest(finger).basis.get_rotation_quaternion())


# Turn each hand to its place on the gun and close the fingers around it. The arms
# already reach there (player_reach.gd), so only the wrists turn.
func _hold_gun(skeleton: Skeleton3D) -> void:
	var to_skeleton := skeleton.global_basis.orthonormalized().transposed()
	for side in 2:
		var hand := _gun_bones[side]
		if hand < 0:
			continue
		var pose := skeleton.get_bone_global_pose(hand)
		pose.basis = to_skeleton * gun_hands[side].basis
		skeleton.set_bone_global_pose(hand, pose)
		var bends: Array = gun_curls[side]
		for digit in mini(bends.size(), _digits[side].size()):
			var bones: Array = _digits[side][digit]
			var bend: Vector3 = bends[digit]
			for joint in bones.size():
				var bone: int = bones[joint]
				skeleton.set_bone_pose_rotation(bone, skeleton.get_bone_rest(bone).basis.get_rotation_quaternion() * Quaternion(_curl_axes[bone], bend[joint]))
