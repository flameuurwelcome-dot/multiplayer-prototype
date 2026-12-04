extends SkeletonModifier3D

var aim := Basis.IDENTITY
var target := Vector3.INF
var holding_tool := false
var _hand := -1
var _fingers: Array[int] = []
var _palm_frame := Basis.IDENTITY


func _ready() -> void:
	var skeleton := get_skeleton()
	_hand = skeleton.find_bone("DEF-hand.R")
	var index := skeleton.find_bone("DEF-f_index.01.R")
	var pinky := skeleton.find_bone("DEF-f_pinky.01.R")
	if _hand < 0 or index < 0 or pinky < 0:
		return
	var hand_inverse := skeleton.get_bone_global_rest(_hand).affine_inverse()
	var thumb_side := hand_inverse * skeleton.get_bone_global_rest(index).origin - hand_inverse * skeleton.get_bone_global_rest(pinky).origin
	thumb_side = thumb_side.slide(Vector3.UP).normalized()
	_palm_frame = Basis(thumb_side, Vector3.UP, thumb_side.cross(Vector3.UP))
	for bone in skeleton.get_bone_count():
		var name := skeleton.get_bone_name(bone)
		if name.ends_with(".R") and (name.begins_with("DEF-f_") or name.begins_with("DEF-thumb.")):
			_fingers.append(bone)
	influence = 0.0


func _process_modification_with_delta(_delta: float) -> void:
	if _hand < 0:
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
	wrist.basis = skeleton.global_basis.orthonormalized().inverse() * opened
	skeleton.set_bone_global_pose(_hand, wrist)
	if holding_tool:
		return
	for finger in _fingers:
		skeleton.set_bone_pose_rotation(finger, skeleton.get_bone_rest(finger).basis.get_rotation_quaternion())
