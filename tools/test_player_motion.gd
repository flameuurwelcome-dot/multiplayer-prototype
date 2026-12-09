extends SceneTree

const Motion := preload("res://scripts/player/player_motion.gd")
const AvatarModel := preload("res://scripts/avatars/avatar_model.gd")
const Viewmodel := preload("res://scripts/items/viewmodel.gd")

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


func _check_sprint_feet(player: CharacterBody3D) -> void:
	var skeleton: Skeleton3D = player.footstep_skeleton
	var contacts := Vector2i.ZERO
	for frame in 85:
		await physics_frame
		await process_frame
		for foot in 2:
			var leg: Vector4i = player.stride._legs[foot]
			var ankle := skeleton.get_bone_global_pose(leg.z)
			var toe := skeleton.get_bone_global_pose(leg.w).origin
			var shin := skeleton.get_bone_global_pose(leg.y)
			var ankle_rest := skeleton.get_bone_global_rest(leg.z)
			var shin_rest := skeleton.get_bone_global_rest(leg.y)
			var lateral := Vector3.UP.cross(skeleton.get_bone_global_rest(leg.w).origin - ankle_rest.origin).normalized()
			var toe_axis := (toe - ankle.origin).normalized()
			var foot_side := (ankle.basis * ankle_rest.basis.inverse() * lateral).slide(toe_axis).normalized()
			var shin_side := (shin.basis * shin_rest.basis.inverse() * lateral).slide(toe_axis).normalized()
			assert(foot_side.dot(shin_side) > cos(deg_to_rad(17.0)), "Sprint ankle twists away from the shin.")
			if player.motion.contacts[foot] > 0.85:
				assert(skeleton.to_global(toe).y - player.position.y < 0.075, "Sprint foot locked while still swinging.")
				contacts[foot] += 1
	assert(mini(contacts.x, contacts.y) >= 4, "Both sprint feet should take weight.")


func _check_walk_transitions(player: CharacterBody3D) -> void:
	_key(KEY_W, false)
	var stepped := false
	var braced := false
	var previous: float = player.motion.phase
	for frame in 40:
		await physics_frame
		await process_frame
		var advance := fposmod(player.motion.phase - previous, 1.0)
		assert(advance < 0.12, "Stopping jumped to an unrelated gait pose.")
		stepped = stepped or (player.motion.settling and advance > 0.001)
		braced = braced or player.motion.lean.y < -0.012
		previous = player.motion.phase
	assert(stepped and braced and player.motion.moving < 0.025)
	assert(fposmod(player.motion.phase, 0.5) < 0.12, "The stop ended before the foot plant.")

	_key(KEY_W, true)
	await _sample(player, 7)
	assert(player.motion.moving > 0.2 and player.motion.moving < 0.93)
	assert(player.motion.lean.y > 0.01)
	await _sample(player, 44)


func _check_moving_landing(player: CharacterBody3D) -> void:
	_key(KEY_W, true)
	await _sample(player, 24)
	_key(KEY_SPACE, true)
	await _sample(player, 3)
	_key(KEY_SPACE, false)
	var absorbed := false
	for frame in 72:
		await physics_frame
		await player.stride.modification_processed
		if player.current_anim == Motion.State.LAND:
			assert(player.motion_velocity.y > 1.1 and player.motion._state == Motion.State.GROUND,
				"A moving landing interrupted the stride.")
			absorbed = absorbed or player.motion.landing_drop > 0.015
	assert(absorbed and player.motion.moving > 0.9)
	_key(KEY_W, false)


func _check_model_profiles(player: CharacterBody3D) -> void:
	var rig := AvatarModel.parse(FileAccess.get_file_as_bytes("res://assets/mannequin.glb"))
	assert(not rig.has("error"))
	# An extended tail can make the mesh AABB much wider than the character's stance.
	var wide := rig.duplicate()
	var bounds: AABB = rig.bounds
	wide.bounds = bounds.expand(bounds.end + Vector3(2, 0, 3))
	var mounted := AvatarModel.instantiate(wide, AvatarModel.DEFAULT_HEIGHT, PI * 0.5)
	assert((mounted.transform * (rig.ground_pivot as Vector3)).is_zero_approx())
	mounted.free()
	var asset := {"rig": rig, "options": {"turn": 0}}
	player.set_avatar(asset)
	assert(player.avatar and player.avatar.stride and not player.stride.active)
	var normal: float = player.motion._profiles.walk_forward.distance
	var short := rig.scene.instantiate() as Node3D
	var skeleton := short.find_child("Skeleton3D", true, false) as Skeleton3D
	for name in ["DEF-shin.L", "DEF-shin.R", "DEF-foot.L", "DEF-foot.R"]:
		var bone: int = rig.bones[name]
		var rest := skeleton.get_bone_rest(bone)
		rest.origin *= 0.64
		skeleton.set_bone_rest(bone, rest)
	skeleton.reset_bone_poses()
	var packed := PackedScene.new()
	assert(packed.pack(short) == OK)
	short.free()
	var short_rig := rig.duplicate()
	short_rig.erase("gait_profiles")
	short_rig.scene = packed
	player.set_avatar({"rig": short_rig, "options": asset.options})
	assert(player.avatar and player.avatar.stride and not player.stride.active)
	var shorter: float = player.motion._profiles.walk_forward.distance
	assert(shorter > 0.25 and shorter < normal * 0.85, "Different models used the same forward stride.")
	player.set_avatar({"rig": rig, "options": {"turn": 1}})
	assert(absf(player.motion._profiles.walk_forward.distance - normal) < 0.03,
		"Rotating the model changed its measured stride.")
	player.set_avatar(asset)
	assert(is_equal_approx(player.motion._profiles.walk_forward.distance, normal))
	player.set_avatar({})
	assert(player.stride.active and player.motion._profiles == Motion.CLIPS.get_meta("profiles"))


func _check_stair_knees(player: CharacterBody3D) -> void:
	var rig: Skeleton3D = player.footstep_skeleton
	for frame in 56:
		await physics_frame
		await player.stride.modification_processed
		for leg: Vector4i in player.stride._legs:
			var hip := rig.get_bone_global_pose(leg.x).origin
			var knee := rig.get_bone_global_pose(leg.y).origin
			var ankle := rig.get_bone_global_pose(leg.z).origin
			var axis := (ankle - hip).normalized()
			var flex := (knee - hip).angle_to(ankle - knee)
			assert(flex <= deg_to_rad(141.0), "The knee exceeded its flexion range.")
			if flex > deg_to_rad(8.0):
				var pole: Vector3 = player.stride._knee_right.cross(axis)
				assert((knee - hip).slide(axis).dot(pole) > 0.0, "The knee bent backward on a stair.")


func _check_grab_wrist(game: Node, player: CharacterBody3D) -> void:
	game.settings.camera_first_person = true
	player.position = Vector3(30.0, 40.5, 0.0)
	player.reset_physics_interpolation()
	await _sample(player, 24)
	var where := Transform3D(Basis.IDENTITY, player.camera.global_position - player.camera.global_basis.z * 2.7)
	var crate: Node3D = game.props._spawn_as_host("crate", where, 1)
	var body: RigidBody3D = crate.get_meta("bodies")[0]
	body.gravity_scale = 0.0
	await _sample(player, 3)
	player._try_grab("gravity", 12.0)
	assert(player.grabbing)
	var rig: Skeleton3D = player.footstep_skeleton
	for pitch in [0.0, -1.35, 1.35]:
		player.cam_pitch.rotation.x = pitch
		await _sample(player, 32)
		await player.grab_pose.modification_processed
		var hand := rig.get_bone_global_pose(player.grab_pose._hand).basis.orthonormalized()
		var forearm := rig.get_bone_global_pose(player.grab_pose._forearm).basis.orthonormalized()
		var neutral: Basis = forearm * player.grab_pose._wrist_rest
		var turn := (neutral.transposed() * hand).get_rotation_quaternion()
		assert(turn.angle_to(Quaternion.IDENTITY) < deg_to_rad(76.0), "The held wrist twisted past its range.")
	player._release_grab()


func _check_imported_materials() -> void:
	var shoe := StandardMaterial3D.new()
	shoe.roughness = 0.012
	var metal := StandardMaterial3D.new()
	metal.roughness = 0.045
	metal.metallic = 1.0
	var state := GLTFState.new()
	var pixels := ImageTexture.create_from_image(Image.create_empty(64, 64, false, Image.FORMAT_RGBA8))
	var skin := StandardMaterial3D.new()
	skin.albedo_texture = pixels
	skin.emission = Color.WHITE
	skin.emission_enabled = true
	skin.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
	skin.emission_texture = pixels
	var masked := skin.duplicate() as StandardMaterial3D
	var glow_mask := ImageTexture.create_from_image(Image.create_empty(64, 64, false, Image.FORMAT_RGBA8))
	masked.emission_texture = glow_mask
	var materials: Array[Material] = [shoe, metal, skin, masked]
	state.set_materials(materials)
	var specular := {"extensions": {"KHR_materials_specular": {"specularFactor": 0.09}}}
	state.json = {"materials": [specular, specular, {}, {}]}
	AvatarModel._apply_material_response(state, true)
	assert(is_equal_approx(shoe.roughness, 0.28) and is_equal_approx(shoe.metallic_specular, 0.15))
	assert(is_equal_approx(metal.roughness, 0.045) and is_equal_approx(metal.metallic, 1.0))
	assert(skin.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS)
	assert(not skin.emission_enabled and masked.emission_enabled)
	var muted_view := Viewmodel.material(skin) as ShaderMaterial
	assert(is_zero_approx(muted_view.get_shader_parameter("emission_energy")))
	var view := Viewmodel.material(masked) as ShaderMaterial
	assert(view.get_shader_parameter("emission_texture") == glow_mask and view.get_shader_parameter("emission_multiply"))
	assert(view.shader.code.contains("filter_nearest_mipmap, hint_default_white"))


func run() -> void:
	var game = load("res://main.tscn").instantiate()
	root.add_child(game)
	game._start_offline_test_game()
	var player: CharacterBody3D = game.players_root.get_node("1")
	player.set_avatar({})
	_platform(game, Vector3(0.0, 40.0, 0.0), Vector3(120.0, 0.4, 120.0))
	player.position = Vector3(0.0, 40.6, 0.0)
	player.reset_physics_interpolation()
	await _sample(player, 55)
	await player.stride.modification_processed
	var standing: Skeleton3D = player.footstep_skeleton
	for foot in 2:
		var leg: Vector4i = player.stride._legs[foot]
		var thigh := standing.get_bone_global_pose(leg.y).origin - standing.get_bone_global_pose(leg.x).origin
		var shin := standing.get_bone_global_pose(leg.z).origin - standing.get_bone_global_pose(leg.y).origin
		assert(thigh.angle_to(shin) < deg_to_rad(11.0), "Waiting on level ground bent the standing knees.")
		var sole: Vector3 = player.stride.foot_contact(foot, standing.global_transform)
		assert(absf(sole.y - 40.218) < 0.01, "The standing foot drifted from level ground.")
	player.set_static_pose(&"pose_folded")
	await _sample(player, 28)
	assert(player.motion._inputs[player.motion._state] == &"pose_folded")
	var hand := standing.find_bone("DEF-hand.L")
	var held_pose := standing.get_bone_global_pose(hand)
	await _sample(player, 10)
	var later := standing.get_bone_global_pose(hand)
	assert(held_pose.origin.distance_to(later.origin) < 0.002)
	assert(held_pose.basis.get_rotation_quaternion().angle_to(later.basis.get_rotation_quaternion()) < 0.012)

	_key(KEY_W, true)
	await _sample(player, 60)
	assert(player.motion.static_pose.is_empty(), "Moving did not clear the selected pose.")
	assert(absf(player.motion_velocity.y - Motion.WALK_FORWARD_SPEED) < 0.04)
	assert(player.motion.moving > 0.9 and player.motion._jog < 0.01)
	await _check_forward_plant(player)
	await _check_walk_transitions(player)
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
	await _check_sprint_feet(player)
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
	await _check_moving_landing(player)

	for i in 3:
		_platform(game, Vector3(20.0, 40.2, -1.2 - i * 1.15),
			Vector3(4.0, 0.28 * (i + 1), 1.16))
	player.position = Vector3(20.0, 40.35, 0.0)
	player.reset_physics_interpolation()
	await _sample(player, 20)
	_key(KEY_W, true)
	await _check_stair_knees(player)
	_key(KEY_W, false)
	assert(player.position.y > 40.43, "The player missed the stair treads.")

	_check_model_profiles(player)
	_check_imported_materials()
	await _check_grab_wrist(game, player)
	await create_timer(0.45).timeout
	game.queue_free()
	await process_frame
	print("Locomotion, avatar materials, stair knee and grab wrist checks passed.")
	quit()
