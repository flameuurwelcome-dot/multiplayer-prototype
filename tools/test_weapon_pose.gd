extends SceneTree


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var game = load("res://main.tscn").instantiate()
	root.add_child(game)
	game.session_rules.map = "studio"
	game.settings.camera_first_person = true
	game._start_offline_test_game()
	var player = game.players_root.get_node("1")
	player.set_avatar({}) # the mannequin, whatever model is saved in the settings
	var world_errors: Array[Vector2] = []
	var stock_clearance: Array[float] = []
	player._body_weapon_pose.modification_processed.connect(func() -> void:
		var pose = player._body_weapon_pose
		if is_instance_valid(pose.weapon) and pose.move_weapon:
			world_errors.append(contact_error(pose))
			if pose.weapon.spec.has("stock_contact"):
				var rig: Skeleton3D = pose.get_skeleton()
				var shoulder: Vector3 = rig.to_global(rig.get_bone_global_pose(pose._arms[0].upper).origin)
				var stock: Vector3 = pose.weapon.to_global(pose.weapon.spec.stock_contact)
				stock_clearance.append((shoulder - stock).dot(player.cam_yaw.global_basis.z))
	)
	for id in ["pistol", "shotgun", "rifle", "gravity"]:
		player.set_gun(id)
		for pitch in [0.0, -1.0, 1.0]:
			player.cam_pitch.rotation.x = pitch
			await create_timer(0.18).timeout
			var view_error := contact_error(player._view_weapon_pose)
			assert(view_error.x < 0.02 and view_error.y < 0.03, "%s view grip slipped: %s" % [id, view_error])
		player.cam_pitch.rotation.x = 0.0
		if id == "shotgun":
			player._gun_model.load_shell()
			await create_timer(0.27).timeout
			var shell_error := contact_error(player._view_weapon_pose)
			assert(shell_error.x < 0.02 and shell_error.y < 0.03, "Shell hand slipped: %s" % shell_error)
			await create_timer(0.4).timeout
			player._gun_model.pump()
			await create_timer(0.2).timeout
			var pump_error := contact_error(player._view_weapon_pose)
			assert(pump_error.x < 0.02 and pump_error.y < 0.03, "Pump hand slipped: %s" % pump_error)
			await create_timer(0.4).timeout
		game.settings.camera_first_person = false
		for aiming in [false, true]:
			var aim := func() -> void: player._aim = float(aiming)
			process_frame.connect(aim)
			for pitch in [-1.1, 0.0, 1.1]:
				world_errors.clear()
				stock_clearance.clear()
				player.cam_pitch.rotation.x = pitch
				await create_timer(0.12).timeout
				assert(not world_errors.is_empty(), "%s world pose never ran" % id)
				var error: Vector2 = world_errors.back()
				assert(error.x < 0.02 and error.y < 0.03, "%s world grip slipped: %s" % [id, error])
				if not stock_clearance.is_empty():
					assert(stock_clearance.back() > 0.025, "%s stock moved into the shoulder looking %s: %s" % [id, pitch, stock_clearance.back()])
			process_frame.disconnect(aim)
		player.cam_pitch.rotation.x = 0.0
		game.settings.camera_first_person = true
		await process_frame
	for first_person in [true, false]:
		game.settings.camera_first_person = first_person
		player.set_gun("rifle" if first_person else "gravity")
		player.global_position = player.spawn_position
		player.velocity = Vector3.ZERO
		player.reset_physics_interpolation()
		await create_timer(0.3).timeout
		_key(KEY_W, true)
		_key(KEY_SHIFT, true)
		await create_timer(0.58).timeout
		_key(KEY_W, false)
		_key(KEY_SHIFT, false)
		assert(Vector2(player.velocity.x, player.velocity.z).length() > 8.0)
		assert(player.motion.armed_sprint > 0.85)
		assert(is_zero_approx(player._lowered), "Sprinting lowered the equipped tool.")
	await create_timer(0.5).timeout
	game._leave_game("")
	await process_frame
	print("WEAPON POSE: grips hold through both views, reloads, shotgun pumps and sprinting.")
	quit()


func contact_error(pose) -> Vector2:
	var rig: Skeleton3D = pose.get_skeleton()
	var error := Vector2.ZERO
	for side in 2:
		var arm: Dictionary = pose._arms[side]
		var palm: Vector3 = rig.to_global(rig.get_bone_global_pose(arm.hand) * arm.palm.origin)
		var contact: Vector3 = pose.weapon.to_global(pose.palm_contact(side).origin)
		error[side] = palm.distance_to(contact)
	return error


func _key(code: int, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = pressed
	Input.parse_input_event(event)
