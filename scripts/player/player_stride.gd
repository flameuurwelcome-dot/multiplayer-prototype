extends SkeletonModifier3D

const Motion := preload("res://scripts/player/player_motion.gd")
const Limits := preload("res://scripts/player/player_joint_limits.gd")
const SOLE_HEIGHT := 0.018
const MAX_FOOT_REACH := 0.31 # a foot can be put on a tread as tall as the player can climb
const STEP_AHEAD := 0.2 # a swinging foot lifts for a step this far in front of it
const MAX_PELVIS_DROP := 0.13
const MIN_KNEE_FLEXION := deg_to_rad(5.0)
const MAX_KNEE_FLEXION := deg_to_rad(140.0)
const MAX_HIP_CORRECTION := deg_to_rad(55.0)
const ANKLE_MIN := Vector3(-55.0, -25.0, -22.0) * PI / 180.0
const ANKLE_MAX := Vector3(24.0, 25.0, 22.0) * PI / 180.0

var motion: Motion
var body: CharacterBody3D
var avatar_bones := {}
var body_frame: Node3D
var _legs: Array[Vector4i] = []
var _pelvis := -1
var _spine := -1
var _upper_arms: PackedInt32Array
var _heel: Array[Vector3] = []
var _toe: Array[Vector3] = []
var _foot_length: Array[float] = []
var _anchors: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _anchor_span: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _locked: Array[bool] = [false, false]
var _correction: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _normal: Array[Vector3] = [Vector3.UP, Vector3.UP]
var _surface: Array[RID] = [RID(), RID()]
var _ankle_axes: Array[Basis] = []
var _ankle_rest: Array[Basis] = []
var _knee_right := Vector3.RIGHT
var _last_origin := Vector3.INF
var _pelvis_drop := 0.0


func _ready() -> void:
	var skeleton := get_skeleton()
	var foot_frame := body_frame.global_transform.affine_inverse() * skeleton.global_transform if body_frame else Transform3D.IDENTITY
	for side in [".L", ".R"]:
		var leg := Vector4i(_bone("DEF-thigh" + side), _bone("DEF-shin" + side),
			_bone("DEF-foot" + side), _bone("DEF-toe" + side))
		if mini(mini(leg.x, leg.y), leg.z) < 0:
			set_active(false)
			return
		var ankle := skeleton.get_bone_global_rest(leg.z)
		if not ankle.is_finite() or ankle.basis.determinant() == 0.0:
			set_active(false)
			return
		var heel := foot_frame * ankle.origin
		var tip := heel + Vector3.FORWARD * 0.13
		var has_toe := leg.w >= 0
		if has_toe:
			tip = foot_frame * skeleton.get_bone_global_rest(leg.w).origin
		else:
			leg.w = leg.z
		var back := (heel - tip).slide(Vector3.UP).normalized()
		heel.y = SOLE_HEIGHT
		heel += back * 0.045
		_heel.append((foot_frame * ankle).affine_inverse() * heel)
		if body_frame or not has_toe:
			tip.y = SOLE_HEIGHT
		var toe_rest := foot_frame * skeleton.get_bone_global_rest(leg.w)
		if not toe_rest.is_finite() or toe_rest.basis.determinant() == 0.0:
			set_active(false)
			return
		_toe.append(toe_rest.affine_inverse() * tip)
		_foot_length.append((tip - heel).slide(Vector3.UP).length())
		var forward := -back if not back.is_zero_approx() else Vector3.FORWARD
		var anatomy := Basis(forward.cross(Vector3.UP), Vector3.UP, -forward)
		_ankle_axes.append((foot_frame * ankle).basis.orthonormalized().transposed() * anatomy)
		var shin_rest := skeleton.get_bone_global_rest(leg.y).basis.orthonormalized()
		_ankle_rest.append(shin_rest.transposed() * ankle.basis.orthonormalized())
		_legs.append(leg)
	_pelvis = int(avatar_bones.get("DEF-hips", skeleton.get_bone_parent(_legs[0].x)))
	_spine = _bone("DEF-spine.001")
	_upper_arms = PackedInt32Array([_bone("DEF-upper_arm.L"), _bone("DEF-upper_arm.R")])
	_knee_right = (skeleton.get_bone_global_rest(_legs[1].x).origin - skeleton.get_bone_global_rest(_legs[0].x).origin).normalized()


func _bone(name: String) -> int:
	return int(avatar_bones.get(name, -1)) if body_frame else get_skeleton().find_bone(name)


func foot_contact(foot: int, space: Transform3D) -> Vector3:
	var leg := _legs[foot]
	var skeleton := get_skeleton()
	var heel := space * (skeleton.get_bone_global_pose(leg.z) * _heel[foot])
	var tip := space * (skeleton.get_bone_global_pose(leg.w) * _toe[foot])
	return heel.lerp(tip, smoothstep(-0.055, 0.055, heel.y - tip.y))


func reset() -> void:
	_locked.fill(false)
	_surface.fill(RID())
	_correction.fill(Vector3.ZERO)
	_normal.fill(Vector3.UP)
	_pelvis_drop = 0.0
	_last_origin = Vector3.INF


func _process_modification_with_delta(delta: float) -> void:
	if _legs.size() != 2 or not motion:
		return
	var skeleton := get_skeleton()
	if not motion.chair.is_empty():
		_fit_seated_pose(skeleton)
		return
	var world := skeleton.get_global_transform_interpolated()
	if not _last_origin.is_finite() or _last_origin.distance_squared_to(world.origin) > 1.0:
		reset()
	_last_origin = world.origin
	var local := world.affine_inverse()
	var smooth := 1.0 - exp(-22.0 * delta)
	var drop := 0.0
	var walk := motion.forward_walk
	var direction: Vector2 = motion.direction.normalized()
	var facing := body_frame.get_global_transform_interpolated().basis.orthonormalized() if body_frame else world.basis.orthonormalized() * Basis(Vector3.UP, PI)
	var gait_forward := facing * Vector3(direction.x, 0.0, -direction.y)
	var up := local.basis * Vector3.UP
	var up_direction := up.normalized()
	var forward := (local.basis * -facing.z).normalized()
	for foot in 2:
		var leg := _legs[foot]
		var ankle := skeleton.get_bone_global_pose(leg.z)
		var heel := world * (ankle * _heel[foot])
		var toe := world * (skeleton.get_bone_global_pose(leg.w) * _toe[foot])
		var warp := gait_forward * float(motion.stride_offset[foot])
		var toe_roll := smoothstep(-0.055, 0.055, heel.y - toe.y)
		var sole := heel.lerp(toe, toe_roll) + warp
		var weight: float = motion.contacts[foot]
		var goal := warp
		var normal := Vector3.UP
		var lock_wanted: bool = motion.planted[foot] and (motion.moving > 0.25 or (motion.settling and _locked[foot]))
		if not lock_wanted:
			_locked[foot] = false
		if motion.grounded:
			var hit := _ground_contact(sole)
			if _locked[foot] and (hit.is_empty() or hit.rid != _surface[foot]):
				_locked[foot] = false
			if not lock_wanted and motion.moving > 0.25:
				# Swinging toward a step: lift over its edge before the foot gets there.
				var next := _ground_contact(sole + gait_forward * STEP_AHEAD)
				if not next.is_empty() and (hit.is_empty() or next.position.y > hit.position.y + 0.04):
					next.position = Vector3(sole.x, next.position.y, sole.z)
					hit = next
			if not hit.is_empty():
				var support: Vector3 = hit.position + Vector3.UP * SOLE_HEIGHT
				# Clear the floor on a low swing without pinning a swinging foot.
				if support.y > sole.y + 0.012:
					weight = maxf(weight, 0.88)
				if lock_wanted and hit.collider is StaticBody3D:
					if not _locked[foot]:
						_anchor_span[foot] = (toe - heel).slide(Vector3.UP).normalized() * _foot_length[foot]
						_anchors[foot] = support - _anchor_span[foot] * toe_roll * walk
						_locked[foot] = true
						_surface[foot] = hit.rid
					# Keep the footprint still as support moves from heel to toe.
					var anchor := _anchors[foot] + _anchor_span[foot] * toe_roll * walk
					# A step or reversal can pull the body away before the authored toe-off.
					var reach := Vector2(anchor.x - sole.x, anchor.z - sole.z)
					var horizontal := reach.limit_length(0.135) * (1.0 - smoothstep(0.16, 0.32, reach.length()))
					support.x = sole.x + horizontal.x
					support.z = sole.z + horizontal.y
				goal += (support - sole).limit_length(MAX_FOOT_REACH) * weight
				normal = Vector3.UP.lerp(hit.normal, weight * 0.55).normalized()
		var desired := local.basis * goal
		var correction := _correction[foot].lerp(desired, smooth)
		if _locked[foot]:
			var lock_smoothing := lerpf(1.0 - exp(-54.0 * delta), 1.0, walk * weight)
			correction.x = lerpf(_correction[foot].x, desired.x, lock_smoothing)
			correction.z = lerpf(_correction[foot].z, desired.z, lock_smoothing)
		_correction[foot] = correction
		_normal[foot] = _normal[foot].lerp(normal, smooth).normalized()
		if _correction[foot].length_squared() > 0.000001:
			var hip := skeleton.get_bone_global_pose(leg.x).origin
			var knee := skeleton.get_bone_global_pose(leg.y).origin
			var reach := Limits.hinge_reach(hip.distance_to(knee), knee.distance_to(ankle.origin), MIN_KNEE_FLEXION)
			var down := hip - ankle.origin - _correction[foot]
			var height := down.dot(up_direction)
			var vertical := sqrt(maxf(reach * reach - (down.length_squared() - height * height), 0.0))
			drop = maxf(drop, (height - vertical) / up.length() * weight)

	var settle := minf(maxf(drop, motion.landing_drop), MAX_PELVIS_DROP)
	if motion.grounded and motion.landing_drop == 0.0:
		# A shared rise at both feet should lift the standing pose instead of bending both knees.
		var rise := minf(_correction[0].dot(up_direction), _correction[1].dot(up_direction)) / up.length()
		settle -= clampf(rise, 0.0, 0.035) * (1.0 - smoothstep(0.0, 0.25, motion.moving))
	_pelvis_drop = lerpf(_pelvis_drop, settle, smooth)
	var pelvis_offset := up * _pelvis_drop if absf(_pelvis_drop) > 0.001 else Vector3.ZERO
	if not pelvis_offset.is_zero_approx():
		var pelvis := skeleton.get_bone_global_pose(_pelvis)
		pelvis.origin -= pelvis_offset
		skeleton.set_bone_global_pose(_pelvis, pelvis)

	for foot in 2:
		if _correction[foot].length_squared() < 0.000001 and pelvis_offset.is_zero_approx():
			continue
		var world_rotation := Basis(Quaternion(Vector3.UP, _normal[foot]))
		var basis := world.basis.orthonormalized()
		_solve_leg(skeleton, foot, _correction[foot] + pelvis_offset,
			basis.inverse() * world_rotation * basis, forward)


func _fit_seated_pose(skeleton: Skeleton3D) -> void:
	var pivot: Node3D = body.body_pivot
	var frame := pivot.global_transform.affine_inverse() * skeleton.global_transform
	var local := frame.affine_inverse()
	var pelvis := skeleton.get_bone_global_pose(_pelvis)
	var hip_width := (frame.basis * (skeleton.get_bone_global_rest(_legs[1].x).origin
			- skeleton.get_bone_global_rest(_legs[0].x).origin)).length()
	# Place the pelvis joint above the cushion by the model's approximate hip radius.
	var seat: Vector3 = motion.chair.seat + Vector3.UP * clampf(hip_width * 0.56, 0.075, 0.14)
	pelvis.origin = local * seat
	skeleton.set_bone_global_pose(_pelvis, pelvis)
	if _spine >= 0:
		var axis := local.basis.x.normalized()
		var lean := deg_to_rad(motion.chair.recline)
		var torso := skeleton.get_bone_global_pose(_spine)
		torso.basis = Basis(axis, lean) * torso.basis
		skeleton.set_bone_global_pose(_spine, torso)
		# Counter the torso's tilt so the hands stay close to the lap.
		for bone in _upper_arms:
			if bone >= 0:
				var arm := skeleton.get_bone_global_pose(bone)
				arm.basis = Basis(axis, -lean * 0.75) * arm.basis
				skeleton.set_bone_global_pose(bone, arm)
	for foot in 2:
		var leg := _legs[foot]
		var heel := frame * (skeleton.get_bone_global_pose(leg.z) * _heel[foot])
		var toe := frame * (skeleton.get_bone_global_pose(leg.w) * _toe[foot])
		var offset := clampf(SOLE_HEIGHT - minf(heel.y, toe.y), -0.22, 0.22)
		_solve_leg(skeleton, foot, local.basis.y * offset, Basis.IDENTITY, local.basis * Vector3.FORWARD)


func _ground_contact(point: Vector3) -> Dictionary:
	var ray := PhysicsRayQueryParameters3D.create(point + Vector3.UP * 0.36, point - Vector3.UP * 0.31,
		body.collision_mask, [body.get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(ray)
	return hit if not hit.is_empty() and hit.normal.y >= cos(body.floor_max_angle) else {}


func _solve_leg(skeleton: Skeleton3D, foot: int, offset: Vector3, slope: Basis, forward: Vector3) -> void:
	var leg := _legs[foot]
	var hip := skeleton.get_bone_global_pose(leg.x)
	var knee := skeleton.get_bone_global_pose(leg.y)
	var ankle := skeleton.get_bone_global_pose(leg.z)
	var target := ankle.origin + offset
	var upper := hip.origin.distance_to(knee.origin)
	var lower := knee.origin.distance_to(ankle.origin)
	var line := target - hip.origin
	if line.is_zero_approx() or minf(upper, lower) < 0.00001:
		return
	var axis := line.normalized()
	var length := clampf(line.length(), Limits.hinge_reach(upper, lower, MAX_KNEE_FLEXION),
		Limits.hinge_reach(upper, lower, MIN_KNEE_FLEXION))
	var pole := _knee_right.cross(axis).normalized()
	if pole.is_zero_approx():
		pole = forward.slide(axis).normalized()
	if pole.is_zero_approx():
		return
	# Carry the animated bend plane along with the ankle target, with a forward knee pole as it straightens.
	var authored_axis := (ankle.origin - hip.origin).normalized()
	var authored_bend := Basis(Quaternion(authored_axis, axis)) * (knee.origin - hip.origin).slide(authored_axis)
	var bend_direction := authored_bend.normalized()
	var confidence := smoothstep(0.025, 0.12, authored_bend.length() / (upper + lower))
	var bend := pole.lerp(bend_direction, confidence * smoothstep(0.0, 0.45, pole.dot(bend_direction))).normalized()
	var along := (upper * upper - lower * lower + length * length) / (2.0 * length)
	var target_knee := hip.origin + axis * along + bend * sqrt(maxf(upper * upper - along * along, 0.0))
	var thigh_turn := Quaternion((knee.origin - hip.origin).normalized(), (target_knee - hip.origin).normalized())
	var hip_turn := Quaternion.IDENTITY.slerp(thigh_turn,
		minf(1.0, MAX_HIP_CORRECTION / maxf(0.0001, thigh_turn.get_angle())))
	hip.basis = Basis(hip_turn) * hip.basis
	skeleton.set_bone_global_pose(leg.x, hip)
	knee = skeleton.get_bone_global_pose(leg.y)
	var lifted_ankle := skeleton.get_bone_global_pose(leg.z)
	var target_ankle := hip.origin + axis * length
	var shin_direction := (hip_turn * thigh_turn.inverse()) * (target_ankle - target_knee).normalized()
	var shin_turn := Quaternion((lifted_ankle.origin - knee.origin).normalized(), shin_direction)
	knee.basis = Basis(shin_turn) * knee.basis
	skeleton.set_bone_global_pose(leg.y, knee)
	ankle.origin = skeleton.get_bone_global_pose(leg.z).origin
	ankle.basis = Limits.limit_rotation(slope * ankle.basis, knee.basis * _ankle_rest[foot],
		_ankle_axes[foot], ANKLE_MIN, ANKLE_MAX)
	skeleton.set_bone_global_pose(leg.z, ankle)
