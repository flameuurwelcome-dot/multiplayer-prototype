extends SceneTree

const Catalog := preload("res://scripts/props/prop_catalog.gd")
const AvatarModel := preload("res://scripts/avatars/avatar_model.gd")


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var game = load("res://main.tscn").instantiate()
	root.add_child(game)
	game.session_rules.map = "studio"
	game._start_offline_test_game()
	var player = game.players_root.get_node("1")
	player._set_first_person(true)
	player.settings.camera_first_person = true
	var guest = null
	for kind: String in Catalog.CHAIRS:
		var chair: Node3D = game.props._spawn_as_host(kind, Transform3D(Basis.IDENTITY, Vector3(0, 0.01, 4)), 1)
		game.props._set_frozen_as_host(chair.name, true)
		var body: RigidBody3D = game.props.get_prop_body(chair.name, 0)
		player.global_position = Vector3(0, 0.02, 2)
		player.cam_yaw.rotation.y = PI
		player.reset_physics_interpolation()
		await create_timer(0.2).timeout
		var aim: Vector3 = body.to_global(Vector3(0, 0, -0.08)) - player.camera.global_position
		player.cam_pitch.rotation.x = atan2(aim.y, Vector2(aim.x, aim.z).length())
		var hit: Dictionary = player._aim_ray(player.INTERACT_RANGE)
		assert(hit.get("collider") == body, "Aim ray missed " + kind)
		player._interact()
		await create_timer(0.25).timeout
		assert(player.seated_prop == str(chair.name) and player.capsule_node.disabled)
		var stride = player.avatar.stride if player.avatar else player.stride
		assert(await _check_pose(stride, body, Catalog.seat_pose(body).seat), "Seat fit failed for " + kind)
		if kind == "chair_lounge":
			game._spawn_player(2)
			guest = game.players_root.get_node("2")
			guest.position = player.position + Vector3.RIGHT
			game.props._enter_seat_as_host(2, chair.name)
			assert(game.props.seat_of_player(2).is_empty())
			var model := AvatarModel.parse(FileAccess.get_file_as_bytes("res://assets/mannequin.glb"))
			assert(not model.has("error"))
			player.set_avatar({"rig": model, "options": {"turn": 0}})
			assert(player.avatar and player.avatar.stride)
			assert(await _check_pose(player.avatar.stride, body, Catalog.seat_pose(body).seat), "Imported avatar seat fit failed.")
			body.position += Vector3.UP * 0.4
			body.rotate_y(0.6)
			await create_timer(0.15).timeout
			assert(player.position.is_equal_approx(body.to_global(-Catalog.CHAIR_BODY_CENTER)))
		if kind == "chair_office":
			game.props.request_remove(chair.name)
		else:
			player._interact()
		await create_timer(0.25).timeout
		assert(player.seated_prop.is_empty() and not player.capsule_node.disabled)
		if is_instance_valid(chair):
			assert(player.position.distance_to(body.global_position) > 0.8)
			game.props.request_remove(chair.name)
	if guest:
		guest.queue_free()
	game._leave_game("")
	await create_timer(0.35).timeout
	print("CHAIRS: E sit/stand, all four seat fits, avatar retarget, moving seat, exclusive occupancy and removal passed.")
	quit()


func _check_pose(stride, body: RigidBody3D, cushion: Vector3) -> bool:
	var sample := {}
	var skeleton: Skeleton3D = stride.get_skeleton()
	stride.modification_processed.connect(func() -> void:
		var world := skeleton.global_transform
		sample.pelvis = body.to_local(world * skeleton.get_bone_global_pose(stride._pelvis).origin) + Catalog.CHAIR_BODY_CENTER
		for foot in 2:
			var contact := body.to_local(stride.foot_contact(foot, world)) + Catalog.CHAIR_BODY_CENTER
			sample[foot] = contact.y
	, CONNECT_ONE_SHOT)
	for frame in 8:
		skeleton.set_bone_pose_position(stride._pelvis,
				skeleton.get_bone_pose_position(stride._pelvis) + Vector3.UP * 0.001)
		await process_frame
		if not sample.is_empty():
			break
	if sample.is_empty():
		return false
	var pelvis: Vector3 = sample.pelvis
	return (pelvis.is_finite() and absf(pelvis.z - cushion.z) < 0.025
			and pelvis.y > cushion.y + 0.065 and pelvis.y < cushion.y + 0.15
			and absf(sample[0]) < 0.095 and absf(sample[1]) < 0.095)
