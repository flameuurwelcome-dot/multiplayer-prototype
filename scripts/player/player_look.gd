extends SkeletonModifier3D

const Motion := preload("res://scripts/player/player_motion.gd")

var yaw := 0.0
var pitch := 0.0
var twist := 0.0 # chest turned right (radians), the head keeps looking ahead: shouldering a long gun
var facing := Basis.IDENTITY
var motion: Motion
var _spine := -1
var _chest := -1
var _neck := -1
var _head := -1


func _ready() -> void:
	var skeleton := get_skeleton()
	_spine = skeleton.find_bone("DEF-spine.001")
	_chest = skeleton.find_bone("DEF-spine.003")
	_neck = skeleton.find_bone("DEF-neck")
	_head = skeleton.find_bone("DEF-head")


func _process_modification_with_delta(_delta: float) -> void:
	var skeleton := get_skeleton()
	if _head < 0:
		return
	var body_to_skeleton := skeleton.global_basis.orthonormalized().inverse() * facing
	if _spine >= 0 and motion:
		var lean: Vector2 = motion.lean
		var weight_shift := Basis(Vector3.RIGHT, -lean.y) * Basis(Vector3.FORWARD, lean.x)
		_rotate_bone(skeleton, _spine, body_to_skeleton * weight_shift * body_to_skeleton.inverse())
		if _chest >= 0 and motion.armed_sprint > 0.0:
			# The sprint clip tilts the pelvis too. Keep the chest balanced over it while carrying.
			var torso := skeleton.get_bone_global_pose(_chest).origin - skeleton.get_bone_global_pose(_spine).origin
			var upright := body_to_skeleton * Vector3(0.0, 1.0, -0.15).normalized()
			var correction := Quaternion(torso.normalized(), upright)
			_rotate_bone(skeleton, _spine, Basis(Quaternion.IDENTITY.slerp(correction, motion.armed_sprint * 0.82)))
	var chest_yaw := clampf(yaw - clampf(yaw, -0.65, 0.65), -0.75, 0.75) - twist
	var armed := motion and motion.holding_weapon
	var chest_pitch := clampf(pitch * 0.16, -0.14, 0.14) if armed else 0.0
	var head_pitch := clampf(pitch - chest_pitch, -0.63 if armed else -0.85, 0.63 if armed else 0.85)
	if _chest >= 0:
		var chest_turn := Basis(Vector3.UP, chest_yaw) * Basis(Vector3.RIGHT, chest_pitch)
		_rotate_bone(skeleton, _chest, body_to_skeleton * chest_turn * body_to_skeleton.inverse())
	if armed and _neck >= 0:
		var neck_pitch := head_pitch * 0.32
		_rotate_bone(skeleton, _neck, body_to_skeleton * Basis(Vector3.RIGHT, neck_pitch) * body_to_skeleton.inverse())
		head_pitch -= neck_pitch
	var head_yaw := clampf(yaw - chest_yaw, -0.98, 0.98)
	var head_turn := Basis(Vector3.UP, head_yaw) * Basis(Vector3.RIGHT, head_pitch)
	_rotate_bone(skeleton, _head, body_to_skeleton * head_turn * body_to_skeleton.inverse())


func _rotate_bone(skeleton: Skeleton3D, bone: int, turn: Basis) -> void:
	var pose := skeleton.get_bone_global_pose(bone)
	pose.basis = turn * pose.basis
	skeleton.set_bone_global_pose(bone, pose)
