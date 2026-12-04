extends SceneTree

const Motion := preload("res://player_motion.gd")

func _initialize() -> void:
	run.call_deferred()


func _key(code: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _platform(parent: Node3D, center: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	parent.add_child(body)
	body.position = center
	var collider := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	collider.shape = box
	body.add_child(collider)


func _sample(player: CharacterBody3D, ticks: int) -> Dictionary:
	var states := {}
	var skeleton: Skeleton3D = player.footstep_skeleton
	for i in ticks:
		await physics_frame
		await process_frame
		states[player.current_anim] = true
		for foot in 2:
			var toe: int = player.footstep_bones[foot]
			var point := skeleton.to_global(skeleton.get_bone_global_pose(toe).origin)
			assert(point.is_finite() and point.distance_to(player.position) < 2.0)
	return states


func _check_forward_plant(player: CharacterBody3D) -> void:
	var skeleton: Skeleton3D = player.footstep_skeleton
	var planted_toes: Array[Vector2] = [Vector2.INF, Vector2.INF]
	var locked_samples := Vector2i.ZERO
	var cycles := 0.0
	var previous: float = player.motion.phase
	for frame in 120:
		await physics_frame
		# Inspect the pose applied to the mesh before the modifier restores the animation.
		await player.stride.modification_processed
		cycles += fposmod(player.motion.phase - previous, 1.0)
		previous = player.motion.phase
		var world := skeleton.get_global_transform_interpolated()
		for foot in 2:
			if player.motion.contacts[foot] < 0.85:
				planted_toes[foot] = Vector2.INF
				continue
			var toe := world * skeleton.get_bone_global_pose(player.footstep_bones[foot]).origin
			var contact := Vector2(toe.x, toe.z)
			if not planted_toes[foot].is_finite():
				planted_toes[foot] = contact
			assert(contact.distance_to(planted_toes[foot]) < 0.045, "Forward walk drifted during foot support.")
			locked_samples[foot] += 1
	assert(mini(locked_samples.x, locked_samples.y) > 25)
	assert(cycles > 2.3 and cycles < 2.9, "Forward walking cadence drifted.")


func run() -> void:
	var game = load("res://main.tscn").instantiate()
	root.add_child(game)
	game._start_offline_test_game()
	var player: CharacterBody3D = game.players_root.get_node("1")
	_platform(game, Vector3(0.0, 40.0, 0.0), Vector3(120.0, 0.4, 120.0))
	player.position = Vector3(0.0, 40.6, 0.0)
	player.reset_physics_interpolation()
	await _sample(player, 55)

	_key(KEY_W, true)
	await _sample(player, 60)
	assert(absf(player.motion_velocity.y - Motion.WALK_FORWARD_SPEED) < 0.04)
	assert(player.motion.moving > 0.9 and player.motion._jog < 0.01)
	await _check_forward_plant(player)
	_key(KEY_SHIFT, true)
	var blended := false
	var previous_phase: float = player.motion.phase
	for frame in 30:
		await physics_frame
		await process_frame
		var phase: float = player.motion.phase
		assert(fposmod(phase - previous_phase, 1.0) < 0.14, "Changing pace reset the step cycle.")
		previous_phase = phase
		blended = blended or (player.motion._jog > 0.12 and player.motion._jog < 0.88)
	assert(blended and player.motion._sprint > 0.97)
	_key(KEY_SHIFT, false)
	await _sample(player, 55)
	assert(absf(player.motion_velocity.y - Motion.WALK_FORWARD_SPEED) < 0.04)
	assert(player.motion._jog < 0.01 and player.motion._sprint < 0.01)
	_key(KEY_W, false)
	_key(KEY_S, true)
	await _sample(player, 55)
	assert(absf(player.motion_velocity.y + Motion.WALK_BACK_SPEED) < 0.04)
	assert(player.motion.moving > 0.9 and player.motion._jog < 0.01)
	_key(KEY_SHIFT, true)
	await _sample(player, 36)
	assert(player.motion_velocity.y < -8.0 and player.motion._jog > 0.99)
	assert(player.motion._sprint < 0.01)
	_key(KEY_SHIFT, false)
	await _sample(player, 55)
	assert(absf(player.motion_velocity.y + Motion.WALK_BACK_SPEED) < 0.04)
	assert(player.motion._jog < 0.01)
	_key(KEY_S, false)
	_key(KEY_A, true)
	await _sample(player, 55)
	assert(player.motion_velocity.x < -1.2 and player.motion._jog < 0.01)
	_key(KEY_A, false)
	_key(KEY_D, true)
	await _sample(player, 55)
	assert(player.motion_velocity.x > 1.2 and player.motion._jog < 0.01)
	_key(KEY_D, false)

	_key(KEY_CTRL, true)
	_key(KEY_W, true)
	await _sample(player, 55)
	var rig: Skeleton3D = player.footstep_skeleton
	var head := rig.to_global(rig.get_bone_global_pose(rig.find_bone("DEF-head")).origin)
	assert(player.crouched and head.y - player.position.y < 1.23)
	_key(KEY_W, false)
	_key(KEY_CTRL, false)

	_key(KEY_SPACE, true)
	var air := await _sample(player, 20)
	_key(KEY_SPACE, false)
	var landing := await _sample(player, 75)
	assert(air.has(Motion.State.TAKEOFF) and air.has(Motion.State.AIR))
	assert(landing.has(Motion.State.LAND) and landing.has(Motion.State.GROUND))

	for i in 3:
		_platform(game, Vector3(20.0, 40.2, -1.2 - i * 1.15),
			Vector3(4.0, 0.28 * (i + 1), 1.16))
	player.position = Vector3(20.0, 40.35, 0.0)
	player.reset_physics_interpolation()
	await _sample(player, 20)
	_key(KEY_W, true)
	await _sample(player, 56)
	_key(KEY_W, false)
	assert(player.position.y > 40.43, "The player missed the stair treads.")

	await create_timer(0.45).timeout
	game.queue_free()
	await process_frame
	print("Directional motions, deep crouch, airborne transitions and stair contacts passed.")
	quit()
