extends SkeletonModifier3D

var yaw := 0.0
var pitch := 0.0
var facing := Basis.IDENTITY
var jump_tuck := 0.0
var _jump_bones: Array[int] = []
const TUCK_BONES := ["DEF-thigh.R", "DEF-shin.R", "DEF-thigh.L", "DEF-shin.L", "DEF-upper_arm.R", "DEF-forearm.R", "DEF-upper_arm.L", "DEF-forearm.L"]
const TUCK_ANGLES := [0.62, -0.85, 0.38, -0.62, 0.46, 0.21, 0.33, 0.28]
var _chest := -1
var _head := -1


func _ready() -> void:
	var skeleton := get_skeleton()
	_chest = skeleton.find_bone("DEF-spine.003")
	_head = skeleton.find_bone("DEF-head")
	for bone_name in TUCK_BONES:
		_jump_bones.append(skeleton.find_bone(bone_name))


func _process_modification_with_delta(_delta: float) -> void:
	var skeleton := get_skeleton()
	if _head < 0:
		return
	var body_to_skeleton := skeleton.global_basis.orthonormalized().inverse() * facing
	if jump_tuck > 0.0:
		var pitch_axis := body_to_skeleton.x
		for i in _jump_bones.size():
			var bone := _jump_bones[i]
			if bone >= 0:
				_rotate_bone(skeleton, bone, Basis(pitch_axis, TUCK_ANGLES[i] * jump_tuck))
	var chest_yaw := clampf(yaw - clampf(yaw, -0.65, 0.65), -0.75, 0.75)
	if _chest >= 0:
		_rotate_bone(skeleton, _chest, body_to_skeleton * Basis(Vector3.UP, chest_yaw) * body_to_skeleton.inverse())
	var head_yaw := clampf(yaw - chest_yaw, -0.98, 0.98)
	var head_turn := Basis(Vector3.UP, head_yaw) * Basis(Vector3.RIGHT, clampf(pitch, -0.85, 0.85))
	_rotate_bone(skeleton, _head, body_to_skeleton * head_turn * body_to_skeleton.inverse())


func _rotate_bone(skeleton: Skeleton3D, bone: int, turn: Basis) -> void:
	var pose := skeleton.get_bone_global_pose(bone)
	pose.basis = turn * pose.basis
	skeleton.set_bone_global_pose(bone, pose)
