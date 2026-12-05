extends SceneTree


func _initialize() -> void:
	_check_range.call_deferred()


func _check_range() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		assert(ProjectSettings.load_resource_pack(args[0], true), "Range update pack did not mount")
	var game := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(game)
	game.call("_set_world", "range")
	var range_map: Node3D = game.get("world")
	var terrain := range_map.get_node("Ground")
	assert(terrain.is_class("Terrain3D"))
	var data: Object = terrain.get("data")
	assert(data.get_region_count() == 16)
	assert(terrain.get("collision_mode") == 3)
	await physics_frame
	var space := root.world_3d.direct_space_state
	for point in [Vector2(23.3, 55.9), Vector2(-256.2, 101.8), Vector2(-255.8, 101.8), Vector2(0, -320)]:
		var query := PhysicsRayQueryParameters3D.create(Vector3(point.x, 300.0, point.y),
			Vector3(point.x, -50.0, point.y))
		var hit := space.intersect_ray(query)
		assert(not hit.is_empty(), "Missing terrain collision at %s" % point)
		var height: float = range_map.call("height_at", point.x, point.y)
		assert(absf(hit.position.y - height) < 0.12, "Terrain collision mismatch at %s: %s vs %s" % [point, hit.position.y, height])
	var bowl := space.intersect_ray(PhysicsRayQueryParameters3D.create(
		Vector3(280, 300, 0), Vector3(280, -50, 0)))
	assert(not bowl.is_empty() and absf(bowl.position.y + 16.46) < 0.01, "Unexpected driving bowl collision: %s" % bowl)
	game.call("_start_offline_test_game")
	var props: Node3D = game.get("props")
	var spawn := Vector3(23.3, float(range_map.call("height_at", 23.3, 55.9)), 55.9)
	var dummy: Node3D = props.call("_spawn_as_host", "ragdoll", Transform3D(Basis.IDENTITY, spawn + Vector3.UP * 2.4), 1)
	for i in 180:
		await physics_frame
	var parts: Array = dummy.get_meta("bodies")
	for part: RigidBody3D in parts:
		assert(part.global_position.is_finite() and part.global_position.y > spawn.y - 0.16,
			"Ragdoll part slipped through the Range terrain")
	var target := spawn + Vector3.UP * 3.6
	props.call("begin_grab", dummy.name, 2, Vector3.ZERO, target)
	for i in 120:
		props.call("update_grab", target)
		await physics_frame
	assert(parts[2].global_position.distance_to(target) < 0.72, "Ragdoll stuck on the Range terrain")
	print("RANGE TEST loaded 16 Terrain3D regions, crossed a region seam, checked the bowl and picked up a dropped ragdoll")
	quit()
