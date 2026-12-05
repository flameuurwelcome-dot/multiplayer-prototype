extends SceneTree


func _initialize() -> void:
	_verify.call_deferred()


func _verify() -> void:
	assert(DisplayServer.get_name() != "headless", "Run with a rendering backend to test saved MultiMesh data.")
	var game := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(game)
	await process_frame
	var menu: Node = game.get("studio_menu")
	menu.set_avatar({})
	menu.set_process(false)
	var studio: Node3D = menu._viewport.get_node("Studio")
	var flat := StandardMaterial3D.new()
	flat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flat.albedo_color = Color(1, 0, 1)
	for mesh: MeshInstance3D in menu._mannequin_meshes:
		mesh.material_override = flat

	for shot in menu.SHOTS.size():
		menu._shot = shot
		menu._elapsed = menu.SHOTS[shot][4] * 0.5
		menu._frame_shot()
		await RenderingServer.frame_post_draw
		var on_stage := _count_mannequin(menu._viewport)
		studio.hide()
		await RenderingServer.frame_post_draw
		var unobstructed := _count_mannequin(menu._viewport)
		studio.show()
		assert(unobstructed > 0 and on_stage >= unobstructed * 0.95,
				"Studio geometry clips the mannequin in title shot %d." % (shot + 1))

	for id in ["range", "market"]:
		game.call("_set_world", id)
		var vegetation: Node3D = game.get("world").get_node("Vegetation")
		_verify_instances(vegetation)
		await RenderingServer.frame_post_draw
	var donut := (load("res://scenes/props/donut.scn") as PackedScene).instantiate()
	_verify_instances(donut)
	donut.free()
	game.queue_free()
	await process_frame
	await RenderingServer.frame_post_draw
	print("AUTHORED VISUALS: all four title shots, both forests and donut instances passed.")
	quit()


func _count_mannequin(viewport: SubViewport) -> int:
	var screenshot := viewport.get_texture().get_image()
	screenshot.convert(Image.FORMAT_RGBA8)
	var pixels := screenshot.get_data()
	var count := 0
	for offset in range(0, pixels.size(), 4):
		if pixels[offset] > 130 and pixels[offset + 1] < 80 and pixels[offset + 2] > 130:
			count += 1
	return count


func _verify_instances(scene: Node) -> void:
	var batches := scene.find_children("*", "MultiMeshInstance3D", true, false)
	assert(not batches.is_empty())
	for batch: MultiMeshInstance3D in batches:
		var instances := batch.multimesh
		assert(instances.instance_count > 0 and not instances.buffer.is_empty())
		var pose := instances.get_instance_transform(0)
		assert(pose.is_finite() and not is_zero_approx(pose.basis.determinant()),
				"%s has an invalid saved instance transform." % String(scene.get_path_to(batch)))
