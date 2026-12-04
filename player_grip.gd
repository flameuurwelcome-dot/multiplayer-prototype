extends SkeletonModifier3D

const Limits := preload("res://player_joint_limits.gd")
const WRIST_LIMIT := Vector3(55.0, 25.0, 30.0) * PI / 180.0
const WRIST_TURN_SPEED := deg_to_rad(540.0)

var aim := Basis.IDENTITY
var target := Vector3.INF
var holding_tool := false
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
	influence = 0.0


func _process_modification_with_delta(delta: float) -> void:
	if influence <= 0.0:
		_wrist_angles = Vector3.ZERO
		return
	var skeleton := get_skeleton()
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
