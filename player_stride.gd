extends SkeletonModifier3D

# These intervals are the toe-support portions of the mannequin's Walk clip.
const TOE_CONTACT := [Vector2(0.10, 0.60), Vector2(0.545, 0.025)]
const STANCE_END := 0.435
const SOLE_HEIGHT := 0.018

var animation: AnimationPlayer
var body: CharacterBody3D
var walking := false
var standing := false
var _walk_blend := 0.0

var _legs: Array[Vector4i] = []
var _pelvis := -1
var _anchors: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _locked: Array[bool] = [false, false]
var _weights := Vector2.ZERO
var _last_origin := Vector3.INF


func _ready() -> void:
	var skeleton := get_skeleton()
	for side in [".L", ".R"]:
		var leg := Vector4i(skeleton.find_bone("DEF-thigh" + side), skeleton.find_bone("DEF-shin" + side),
				skeleton.find_bone("DEF-foot" + side), skeleton.find_bone("DEF-toe" + side))
		if mini(mini(leg.x, leg.y), mini(leg.z, leg.w)) < 0:
			set_active(false)
			return
		_legs.append(leg)
	_pelvis = skeleton.get_bone_parent(_legs[0].x)


func reset() -> void:
	_locked.fill(false)
	_weights = Vector2.ZERO
	_walk_blend = 0.0
	_last_origin = Vector3.INF


func _process_modification_with_delta(delta: float) -> void:
	if _legs.size() != 2 or not animation:
		return
	var skeleton := get_skeleton()
	var world := skeleton.get_global_transform_interpolated()
	var previous := _last_origin
	if not previous.is_finite() or previous.distance_squared_to(world.origin) > 1.0:
		reset()
		previous = world.origin
	_last_origin = world.origin

	_walk_blend = move_toward(_walk_blend, 1.0 if walking else 0.0, delta * 7.0)
	if walking:
		var backwards := animation.get_playing_speed() < 0.0
		var motion := (world.origin - previous) / maxf(delta, 0.001)
		motion.y = 0.0
		var phase := animation.current_animation_position / animation.current_animation_length
		var contacts: Vector2 = TOE_CONTACT[int(backwards)]
		var time_sign := -1.0 if backwards else 1.0
		for foot in 2:
			var stance := fposmod((phase - contacts[foot]) * time_sign, 1.0)
			if stance >= STANCE_END:
				_locked[foot] = false
				_weights[foot] = move_toward(_weights[foot], 0.0, delta * 20.0)
				continue
			if not _locked[foot]:
				var toe := world * skeleton.get_bone_global_pose(_legs[foot].w).origin
				var lead := clampf((motion.length() - absf(animation.speed_scale) * 1.1) * 0.135, 0.0, 0.20)
				_anchors[foot] = _ground_contact(toe + motion.normalized() * lead)
				_locked[foot] = true
			var weight := smoothstep(0.0, 0.065, stance) * (1.0 - smoothstep(0.36, STANCE_END, stance))
			_weights[foot] = move_toward(_weights[foot], weight * _walk_blend, delta * 14.0)
	elif standing:
		_locked.fill(false)
		for foot in 2:
			var toe := world * skeleton.get_bone_global_pose(_legs[foot].w).origin
			var ground := _ground_contact(toe)
			_anchors[foot] = ground if _weights[foot] < 0.01 else _anchors[foot].lerp(ground, 1.0 - exp(-20.0 * delta))
			_weights[foot] = move_toward(_weights[foot], 1.0, delta * 8.0)
	else:
		_locked.fill(false)
		_weights = _weights.move_toward(Vector2.ZERO, delta * 10.0)

	if _weights == Vector2.ZERO:
		return
	var local := world.affine_inverse()
	var pelvis_drop := 0.0
	for foot in 2:
		if _weights[foot] <= 0.0:
			continue
		var leg := _legs[foot]
		var hip := skeleton.get_bone_global_pose(leg.x).origin
		var knee := skeleton.get_bone_global_pose(leg.y).origin
		var ankle := skeleton.get_bone_global_pose(leg.z).origin
		var toe := skeleton.get_bone_global_pose(leg.w).origin
		var displacement := hip - (ankle + (local * _anchors[foot] - toe) * _weights[foot])
		var reach := hip.distance_to(knee) + knee.distance_to(ankle) - 0.009
		var vertical_reach := sqrt(maxf(reach * reach - Vector2(displacement.x, displacement.z).length_squared(), 0.0))
		pelvis_drop = maxf(pelvis_drop, (displacement.y - vertical_reach) * _weights[foot])
	if _pelvis >= 0 and pelvis_drop > 0.0:
		var pelvis := skeleton.get_bone_global_pose(_pelvis)
		pelvis.origin.y -= minf(pelvis_drop, 0.13)
		skeleton.set_bone_global_pose(_pelvis, pelvis)

	for foot in 2:
		if _weights[foot] > 0.0:
			_solve_leg(skeleton, _legs[foot], local * _anchors[foot], _weights[foot])


func _ground_contact(point: Vector3) -> Vector3:
	var ray := PhysicsRayQueryParameters3D.create(point + Vector3.UP * 0.38, point - Vector3.UP * 0.32,
			body.collision_mask, [body.get_rid()])
	var floor_hit := get_world_3d().direct_space_state.intersect_ray(ray)
	if not floor_hit.is_empty() and floor_hit.normal.y >= cos(body.floor_max_angle):
		point.y = floor_hit.position.y + SOLE_HEIGHT
	return point


func _solve_leg(skeleton: Skeleton3D, leg: Vector4i, contact: Vector3, weight: float) -> void:
	var hip := skeleton.get_bone_global_pose(leg.x)
	var knee := skeleton.get_bone_global_pose(leg.y)
	var ankle := skeleton.get_bone_global_pose(leg.z)
	var toe := skeleton.get_bone_global_pose(leg.w).origin
	var target := ankle.origin + (contact - toe) * weight
	var upper := hip.origin.distance_to(knee.origin)
	var lower := knee.origin.distance_to(ankle.origin)
	var line := target - hip.origin
	if line.length_squared() < 0.0001:
		return
	var axis := line.normalized()
	var length := clampf(line.length(), absf(upper - lower) + 0.001, upper + lower - 0.001)
	var bend := (knee.origin - hip.origin).slide(axis).normalized()
	if bend.length_squared() < 0.1:
		bend = Vector3.BACK.slide(axis).normalized()
	var along := (upper * upper - lower * lower + length * length) / (2.0 * length)
	var target_knee := hip.origin + axis * along + bend * sqrt(maxf(upper * upper - along * along, 0.0))
	var thigh_turn := Quaternion((knee.origin - hip.origin).normalized(), (target_knee - hip.origin).normalized())
	hip.basis = Basis(thigh_turn) * hip.basis
	skeleton.set_bone_global_pose(leg.x, hip)
	knee = skeleton.get_bone_global_pose(leg.y)
	var lifted_ankle := skeleton.get_bone_global_pose(leg.z)
	var target_ankle := hip.origin + axis * length
	var shin_turn := Quaternion((lifted_ankle.origin - knee.origin).normalized(), (target_ankle - knee.origin).normalized())
	knee.basis = Basis(shin_turn) * knee.basis
	skeleton.set_bone_global_pose(leg.y, knee)
	# Keep the original heel and toe roll while the ankle follows the contact.
	ankle.origin = skeleton.get_bone_global_pose(leg.z).origin
	skeleton.set_bone_global_pose(leg.z, ankle)
