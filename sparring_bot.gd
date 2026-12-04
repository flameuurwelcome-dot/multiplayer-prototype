extends CharacterBody3D

signal defeated(where: Transform3D, kick: Vector3)

const MAX_HEALTH := 70
const SHELL := Color("#dc9e51")
const MANNEQUIN := preload("res://assets/mannequin.glb")
const REACH := preload("res://player_reach.gd")
const WALK := &"Walk"
const IDLE := &"Idle"
const ATTACK_RANGE := 1.55
const SWING_TIME := 0.46

var combat: Node3D
var simulate := false
var health := MAX_HEALTH
var _target: CharacterBody3D
var _sense_left := 0.0
var _swing := 0.0
var _recovery := 0.0
var _stagger := 0.0
var _kick := Vector3.ZERO
var _walk_speed := 0.0
var _goal := Transform3D.IDENTITY
var _has_pose := false
var _side := 1.0
var _model: Node3D
var _shell: StandardMaterial3D
var _animation: AnimationPlayer
var _reach: SkeletonModifier3D
var _tag: Label3D


func _ready() -> void:
	add_to_group(&"sparring_bots")
	floor_snap_length = 0.24
	var capsule := CapsuleShape3D.new()
	capsule.height = 1.8
	capsule.radius = 0.31
	var collider := CollisionShape3D.new()
	collider.shape = capsule
	collider.position.y = 0.9
	add_child(collider)

	_model = MANNEQUIN.instantiate()
	_model.rotation.y = PI
	add_child(_model)
	_shell = StandardMaterial3D.new()
	_shell.albedo_color = SHELL
	_shell.roughness = 0.64
	var joints := StandardMaterial3D.new()
	joints.albedo_color = Color("#2b2d2c")
	joints.roughness = 0.8
	for mesh: MeshInstance3D in _model.find_children("*", "MeshInstance3D", true, false):
		mesh.set_surface_override_material(0, _shell)
		if mesh.get_surface_override_material_count() > 1:
			mesh.set_surface_override_material(1, joints)
	_animation = _model.find_child("AnimationPlayer", true, false)
	for clip: StringName in [WALK, IDLE]:
		_animation.get_animation(clip).loop_mode = Animation.LOOP_LINEAR
	_animation.play(IDLE)
	var skeleton := _model.find_child("Skeleton3D", true, false)
	_reach = REACH.new()
	skeleton.add_child(_reach)

	_tag = Label3D.new()
	_tag.position.y = 2.04
	_tag.font_size = 46
	_tag.pixel_size = 0.0028
	_tag.outline_size = 12
	_tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_tag.visibility_range_end = 16.0
	add_child(_tag)
	_set_health(MAX_HEALTH)


func _physics_process(delta: float) -> void:
	if not simulate:
		if _has_pose:
			global_transform = global_transform.interpolate_with(_goal, 1.0 - exp(-22.0 * delta))
		_swing = maxf(_swing - delta, 0.0)
		return
	if health == 0:
		return
	_sense_left -= delta
	_recovery = maxf(_recovery - delta, 0.0)
	_stagger = maxf(_stagger - delta, 0.0)
	if _sense_left <= 0.0:
		_sense_left = 0.20
		_find_target()

	var movement := Vector3.ZERO
	if is_instance_valid(_target) and _target.health > 0:
		var offset := _target.global_position - global_position
		var flat := Vector3(offset.x, 0.0, offset.z)
		if flat.length_squared() > 0.01:
			rotation.y = lerp_angle(rotation.y, atan2(-flat.x, -flat.z), 1.0 - exp(-12.0 * delta))
		if _swing > 0.0:
			var before := _swing
			_swing = maxf(_swing - delta, 0.0)
			if before > 0.18 and _swing <= 0.18 and _can_reach_target(offset):
				combat.damage(_target, 12, -global_basis.z * 2.4)
		elif _stagger <= 0.0 and _can_reach_target(offset):
			if _recovery == 0.0:
				_swing = SWING_TIME
				_recovery = 1.25
		elif _stagger <= 0.0 and is_on_floor():
			var direction := flat.normalized()
			if _safe_step(direction):
				movement = direction * 2.55
			elif _safe_step(direction.rotated(Vector3.UP, _side * 0.92)):
				movement = direction.rotated(Vector3.UP, _side * 0.92) * 2.1
			else:
				_side *= -1.0
	else:
		_swing = 0.0

	velocity.x = move_toward(velocity.x, movement.x + _kick.x, 16.0 * delta)
	velocity.z = move_toward(velocity.z, movement.z + _kick.z, 16.0 * delta)
	velocity.y = maxf(velocity.y - 14.0 * delta, -36.0)
	_kick = _kick.move_toward(Vector3.ZERO, 12.0 * delta)
	move_and_slide()
	_walk_speed = Vector2(get_real_velocity().x, get_real_velocity().z).length()


func _process(delta: float) -> void:
	var clip := WALK if _walk_speed > 0.32 else IDLE
	if _animation.current_animation != clip:
		_animation.play(clip, 0.16)
	_animation.speed_scale = clampf(_walk_speed / 2.45, 0.65, 1.32) if clip == WALK else 1.0
	var strike := sin(clampf(_swing / SWING_TIME, 0.0, 1.0) * PI)
	_model.rotation.x = lerpf(_model.rotation.x, -0.23 * strike, 1.0 - exp(-20.0 * delta))
	_reach.update_pose(global_basis, strike > 0.18, delta)
	_shell.albedo_color = _shell.albedo_color.lerp(SHELL, 1.0 - exp(-10.0 * delta))


func _find_target() -> void:
	_target = null
	var nearest := 13.0 * 13.0
	for player: CharacterBody3D in combat.players.get_children():
		var distance := global_position.distance_squared_to(player.global_position)
		if distance >= nearest or player.health <= 0 or player.vclip:
			continue
		if not _has_line_to(player):
			continue
		nearest = distance
		_target = player


func _safe_step(direction: Vector3) -> bool:
	var foot := global_position + direction * 0.8
	var space := get_world_3d().direct_space_state
	var wall := PhysicsRayQueryParameters3D.create(global_position + Vector3.UP * 0.65, foot + Vector3.UP * 0.65, collision_mask, [get_rid()])
	if not space.intersect_ray(wall).is_empty():
		return false
	var ground := PhysicsRayQueryParameters3D.create(foot + Vector3.UP * 0.42, foot - Vector3.UP * 0.67, collision_mask, [get_rid()])
	return not space.intersect_ray(ground).is_empty()


func _can_reach_target(offset: Vector3) -> bool:
	return offset.length_squared() < ATTACK_RANGE * ATTACK_RANGE and _has_line_to(_target)


func _has_line_to(player: CharacterBody3D) -> bool:
	var ray := PhysicsRayQueryParameters3D.create(global_position + Vector3.UP * 1.15,
			player.global_position + Vector3.UP * (0.67 if player.crouched else 1.06), collision_mask, [get_rid()])
	return get_world_3d().direct_space_state.intersect_ray(ray).get("collider") == player


func take_hit(amount: int, kick: Vector3) -> bool:
	if not simulate or health <= 0:
		return false
	_set_health(maxi(health - amount, 0))
	stagger(kick)
	if health == 0:
		defeated.emit(global_transform, (get_real_velocity() + kick).limit_length(14.0))
	return true


func stagger(kick: Vector3) -> void:
	_kick = kick.limit_length(9.0)
	_stagger = 0.33
	_swing = 0.0


func _set_health(value: int) -> void:
	if value < health:
		_shell.albedo_color = Color("#fff0ba")
	health = value
	_tag.text = "SPARRING BOT · %d HP" % health
	_tag.modulate = Color("#ffd6a2") if health > 18 else Color("#ff8b70")


func capture_pose() -> Array:
	return [global_transform, _walk_speed, _swing, health]


func receive_pose(pose: Array) -> void:
	_goal = pose[0]
	if not _has_pose:
		global_transform = _goal
		reset_physics_interpolation()
		_has_pose = true
	_walk_speed = pose[1]
	_swing = pose[2]
	if health != pose[3]:
		_set_health(pose[3])
