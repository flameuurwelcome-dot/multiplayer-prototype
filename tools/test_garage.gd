extends SceneTree

const Garage := preload("res://scripts/world/garage.gd")
const Car := preload("res://scripts/vehicles/cars/car.gd")
const Rules := preload("res://scripts/network/session_rules.gd")
const Sfx := preload("res://scripts/audio/sfx.gd")


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var game = load("res://main.tscn").instantiate()
	root.add_child(game)
	game.settings.apply_preset("Max")
	game.session_rules.map = "garage"
	assert(Rules.validate(game.session_rules).map == "garage")
	var original_atlas := root.positional_shadow_atlas_size
	game._start_offline_test_game()
	await physics_frame
	var world: Node3D = game.world
	assert(world.scene_file_path == "res://scenes/maps/garage_compiled.scn")
	var reverb := AudioServer.get_bus_index(Sfx.GARAGE_BUS)
	assert(reverb >= 0 and AudioServer.is_bus_effect_enabled(reverb, 0))
	assert(AudioServer.get_bus_effect(reverb, 0) is AudioEffectReverb)
	assert(Sfx.positional_bus() == Sfx.GARAGE_BUS)
	var lightmap: LightmapGI = world.get_node("LightmapGI")
	assert(lightmap.light_data and not lightmap.light_data.lightmap_textures.is_empty())
	if DisplayServer.get_name() != "headless":
		assert(not lightmap.light_data.get("probe_data").get("points", PackedVector3Array()).is_empty())
	assert(not game.atmosphere.environment.sdfgi_enabled and not game.atmosphere.environment.ssil_enabled)
	var baked_meshes := {}
	var users: Array = lightmap.light_data.get("user_data")
	for index in range(0, users.size(), 4):
		baked_meshes[users[index]] = true
	var meshes := world.find_children("*", "MeshInstance3D")
	assert(meshes.size() < 90, "Garage meshes must be compiled by section.")
	assert(world.find_children("*", "StaticBody3D").size() < 40, "Garage collision must be compiled by section.")
	assert(world.find_children("*", "LightmapProbe").is_empty())
	for mesh: MeshInstance3D in meshes:
		assert(mesh.layers == Garage.STRUCTURE_LAYER)
		if mesh.gi_mode != GeometryInstance3D.GI_MODE_DISABLED:
			assert(baked_meshes.has(lightmap.get_path_to(mesh)), "Missing garage lightmap for %s." % mesh.name)
	for fixture: Light3D in world.find_children("*", "Light3D"):
		assert(fixture.light_bake_mode == Light3D.BAKE_STATIC)
		assert(fixture.visible or fixture.light_cull_mask != 0, "Bake-only fixture shipped in the garage.")
	var baked_concrete := false
	for visual: MeshInstance3D in meshes:
		for surface in visual.mesh.get_surface_count():
			var material: StandardMaterial3D = visual.mesh.surface_get_material(surface)
			if material.albedo_texture == preload("res://assets/textures/garage/concrete_wall_009_color.jpg") and visual.gi_mode == GeometryInstance3D.GI_MODE_STATIC:
				assert(not material.emission_enabled)
				assert(visual.mesh.surface_get_arrays(surface)[Mesh.ARRAY_TEX_UV2] != null)
				baked_concrete = true
	assert(baked_concrete)
	var player = game.players_root.get_node("1")
	assert(player.model_meshes[0].gi_mode == GeometryInstance3D.GI_MODE_DYNAMIC)
	assert(world is Garage and game.atmosphere.indoor and not game.atmosphere.sun)
	assert(player.spawn_position.is_equal_approx(world.player_spawn.position + Vector3.LEFT * 3.0))

	var space := world.get_world_3d().direct_space_state
	var shadows = world.get_node("PositionalShadows")
	shadows.configure(3, 140.0, 4096)
	shadows.select(Vector3(21.8, 1.6, 0.0))
	shadows.advance(0.2)
	var first_shadows: Array = shadows._desired.keys()
	assert(first_shadows.size() == 4)
	assert(first_shadows[0].global_position.is_equal_approx(Vector3(21.8, 3.56, 0.0)))
	for fixture: Light3D in first_shadows:
		var pair: Array = shadows._moving_shadow_lights[fixture]
		assert(pair.size() == 2 and pair[0].shadow_enabled and pair[1].light_negative)
		assert(pair[0].shadow_caster_mask & Garage.STRUCTURE_LAYER == 0)
		assert(fixture.shadow_caster_mask == Garage.STRUCTURE_LAYER)
		assert(pair[0].light_cull_mask == (Garage.STRUCTURE_LAYER | Garage.MOVING_LAYER))
		assert(pair[0].light_cull_mask == pair[1].light_cull_mask and pair[0].light_energy == pair[1].light_energy)
	var raised_deck := 2.0 * Garage.RISE
	shadows.select(Vector3(42.0, raised_deck + 0.50, 0.0))
	assert(shadows._desired.size() == 4)
	assert(shadows._desired.keys()[0].global_position.y > raised_deck)
	assert(shadows._desired.keys()[0].global_position.y < raised_deck + Garage.RISE)
	shadows.advance(0.08)
	assert(shadows._opacity.size() == 6)
	assert(shadows._opacity[first_shadows[0]] < 1.0)
	shadows.advance(0.35)
	for lamp: Light3D in first_shadows:
		assert(not lamp.shadow_enabled)
	shadows.select(Vector3(-41.8, 1.6, 0.0))
	shadows.advance(0.35)
	var wall: Light3D = shadows._desired.keys()[0]
	assert(not wall.is_in_group("garage_shadow_fixture"))
	assert(shadows._moving_shadow_lights[wall][0].shadow_enabled)
	shadows.configure(0, 140.0, 0)
	assert(shadows._opacity.is_empty() and root.positional_shadow_atlas_size == 0)
	assert(shadows._moving_shadow_lights.is_empty())
	for deck in Garage.DECKS:
		var y := deck * Garage.RISE
		for point: Vector2 in [Vector2(-23, 0), Vector2(42, 0), Vector2(0, 32)]:
			assert(_floor_at(space, Vector3(point.x, y, point.y)))
		var ceiling := PhysicsRayQueryParameters3D.create(Vector3(40, y + 1.5, 5), Vector3(40, y + Garage.RISE, 5))
		ceiling.hit_back_faces = true
		assert(not space.intersect_ray(ceiling).is_empty(), "Deck %d is open to the sky" % (deck + 1))
		assert(_floor_at(space, Vector3(69, y, -27.7)), "Missing stairwell landing")
		if deck + 1 < Garage.DECKS:
			assert(_floor_at(space, Vector3(71, y + Garage.RISE * 0.5, -35.0)), "Missing half-landing")
			for side: float in [-1.0, 1.0]:
				assert(_floor_at(space, Vector3(side * Garage.RAMP_X, y + Garage.RISE * 0.5, 0)))
	player.settings.camera_first_person = false
	player.cam_pitch.rotation.x = -1.10
	await create_timer(0.2).timeout
	assert(player.camera.global_position.y < Garage.RISE - 0.4 and player._follow_distance < 1.0)

	player.global_position = Vector3(Garage.HALF_X + 2.14, 0.02, -27.5)
	player.velocity = Vector3.ZERO
	player.cam_yaw.rotation.y = 0.0
	player.reset_physics_interpolation()
	await create_timer(0.16).timeout
	var walk := InputEventKey.new()
	walk.physical_keycode = KEY_W
	walk.pressed = true
	Input.parse_input_event(walk)
	for frame in 300:
		await physics_frame
		if player.global_position.z < -33.1:
			break
	walk.pressed = false
	Input.parse_input_event(walk)
	assert(absf(player.global_position.y - Garage.RISE * 0.5) < 0.05, "Player could not walk to the half-landing.")

	# Climb the four alternating levels with the Sports Car and its suspension.
	for deck in Garage.DECKS - 1:
		var side := 1.0 if deck % 2 == 0 else -1.0
		var start := Vector3(side * Garage.RAMP_X, deck * Garage.RISE, side * (Garage.WELL_END + 4.0))
		var heading := Basis.IDENTITY if side > 0.0 else Basis(Vector3.UP, PI)
		var prop: Node3D = game.props._spawn_as_host("car", Transform3D(heading, start), 1)
		var chassis: RigidBody3D = game.props.car_chassis(prop.name)
		game.props._set_seat_as_host(prop.name, 999)
		for frame in 600:
			game.props._set_drive_input(999, prop.name, 0.60, 0.0, false)
			await physics_frame
			if -side * chassis.position.z >= Garage.WELL_END + 0.6:
				break
		var height := (deck + 1) * Garage.RISE
		assert(-side * chassis.position.z >= Garage.WELL_END, "Car did not clear ramp %d" % (deck + 1))
		assert(absf(chassis.position.y - height - 0.63) < 0.32)
		assert(chassis.global_basis.y.y > 0.93, "Car tipped on ramp %d" % (deck + 1))
		game.props.request_remove(prop.name)
		print("GARAGE: car climbed to P%d" % (deck + 2))
	game._leave_game("")
	await create_timer(0.25).timeout
	assert(root.positional_shadow_atlas_size == original_atlas)
	assert(Sfx.positional_bus() == &"Master" and not AudioServer.is_bus_effect_enabled(reverb, 0))
	game.queue_free()
	await process_frame
	print("GARAGE: fully baked structure, walkable stairs, camera clearance and nearest-fixture shadows passed.")
	quit()


func _floor_at(space: PhysicsDirectSpaceState3D, spot: Vector3) -> bool:
	var query := PhysicsRayQueryParameters3D.create(spot + Vector3.UP * 0.46, spot - Vector3.UP * 0.14)
	var hit := space.intersect_ray(query)
	return not hit.is_empty() and absf(hit.position.y - spot.y) < 0.025 and hit.normal.y > 0.98
