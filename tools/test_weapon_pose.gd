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
	var world_errors: Array[Vector2] = []
	player._body_weapon_pose.modification_processed.connect(func() -> void:
		if is_instance_valid(player._body_weapon_pose.weapon) and player._body_weapon_pose.move_weapon:
			world_errors.append(contact_error(player._body_weapon_pose))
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
		world_errors.clear()
		await create_timer(0.3).timeout
		assert(not world_errors.is_empty(), "%s world pose never ran" % id)
		for error in world_errors:
			assert(error.x < 0.02 and error.y < 0.03, "%s world grip slipped: %s" % [id, error])
		game.settings.camera_first_person = true
		await process_frame
	print("WEAPON POSE: mannequin grips stay attached in first and third person, including while pumping and loading shells.")
	quit()


func contact_error(pose) -> Vector2:
	var rig: Skeleton3D = pose.get_skeleton()
	var error := Vector2.ZERO
	for side in 2:
		var arm: Dictionary = pose._arms[side]
		var palm: Vector3 = rig.to_global(rig.get_bone_global_pose(arm.hand) * arm.palm.origin)
		var contact: Vector3 = pose.weapon.to_global(pose.weapon.palm_frame(side).origin)
		error[side] = palm.distance_to(contact)
	return error
