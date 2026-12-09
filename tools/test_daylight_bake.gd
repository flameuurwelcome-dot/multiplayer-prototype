extends SceneTree


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	assert(RenderingServer.get_current_rendering_method() == &"forward_plus")
	root.size = Vector2i(1160, 720)
	var game := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(game)
	game.settings.apply_preset("High")
	game.settings.auto_exposure = false
	game.session_rules.map = "market"
	game.session_rules.hour = 14.0
	game._start_offline_test_game()
	game.settings.hud_hidden = true
	game._sync_hud()
	game.players_root.get_node("1").hide()
	game.props._clear_as_host()
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.make_current()
	camera.position = Vector3(4.5, 2.3, 11.1)
	camera.look_at(Vector3(-11.5, 1.65, -19))

	var menu: CanvasLayer = game.pause_menu
	menu._open_graphics()
	var daylight: Node = game.world.get_node("DaylightBake")
	var original: LightmapGIData = daylight.lightmap.light_data
	assert(menu._daylight_row.visible and not menu._daylight_button.disabled)
	menu._daylight_button.pressed.emit()
	assert(daylight.busy and menu._daylight_button.text == "Cancel bake")
	menu._daylight_button.pressed.emit()
	await process_frame
	assert(not daylight.busy and daylight.lightmap.light_data == original)

	menu.close_all()
	var pavement := Vector2(0.19, 0.74)
	var live_pavement: float = await surface_light(pavement)
	game.atmosphere.sun.hide()
	var unlit: float = await surface_light()
	game.atmosphere.sun.show()
	menu._daylight_button.pressed.emit()
	while daylight.busy:
		await process_frame
	assert(daylight.baked and daylight.lightmap.light_data != original)
	assert(daylight.lightmap.light_data.get_user_count() == original.get_user_count())
	assert(daylight._source == game.atmosphere.sun)
	var baked_light: float = await surface_light()
	assert(baked_light > unlit + 0.25, "Daylight should reach the static crosswalk from the new atlas.")
	var baked_pavement: float = await surface_light(pavement)
	assert(baked_pavement > live_pavement * 0.80, "Flat pavement should keep its daylight without depth banding.")
	game.atmosphere.sun.hide()
	var without_live_sun: float = await surface_light()
	assert(absf(baked_light - without_live_sun) < 0.04, "Static diffuse sunlight should remain with the live sun hidden.")
	game.atmosphere.sun.show()

	game.settings.shadows = 0
	game.settings.apply_graphics(root)
	for helper: Light3D in daylight._shadow_pair:
		assert(not helper.visible)
	game.atmosphere.configure(22.0, false)
	assert(not daylight.baked and daylight.lightmap.light_data == original)
	await daylight.bake()
	assert(daylight.baked and daylight._source == game.atmosphere.moon)
	game.atmosphere.configure(22.0, true)
	assert(not daylight.baked and menu._daylight_button.disabled)
	game._leave_game("")
	menu._open_graphics()
	assert(not menu._daylight_row.visible)

	for map: String in ["garage", "studio", "flat", "range", "mega"]:
		game.session_rules.map = map
		game.session_rules.cycle = false
		game.session_rules.hour = 14.0
		game._start_offline_test_game()
		var spawn: Marker3D = game.world.get_node("PlayerSpawn")
		camera.position = spawn.global_position + Vector3.UP * 1.7
		camera.make_current()
		var yard_light := 0.0
		var yard_point := Vector2(0.5, 0.667)
		if map == "range":
			camera.position = Vector3(-59, 6, -9)
			camera.look_at(Vector3(-85, 2, -31))
			menu.close_all()
			yard_light = await surface_light(yard_point)
		menu._open_graphics()
		var mode = game.world.get_node("DaylightBake")
		assert(menu._daylight_row.visible and not menu._daylight_button.disabled)
		menu._daylight_button.pressed.emit()
		while mode.busy:
			await process_frame
		assert(mode.baked and menu._daylight_button.text == "Restore live lighting")
		menu.close_all()
		if map == "range":
			assert(await surface_light(yard_point) > yard_light * 0.90, "Baking must preserve sunlight on the open yard.")
		if map == "garage":
			assert(mode.lightmap.light_data == mode._original)
		if map == "studio":
			assert(mode.lightmap.light_data != mode._original)
			var rig = game.world.get_node("Lighting")
			rig._set_blackout(true)
			assert(not mode.baked and mode.lightmap.light_data == null)
			rig._set_blackout(false)
			assert(mode.lightmap.light_data == mode._original)
		else:
			menu._daylight_button.pressed.emit()
			assert(not mode.baked)
		game._leave_game("")

	game.queue_free()
	await process_frame
	print("RUNTIME LIGHTING: all six maps, cancellation, baked sun and moon, and rig changes passed.")
	quit()


func surface_light(screen_point := Vector2(0.431, 0.694)) -> float:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var frame := root.get_texture().get_image()
	var pixel := Vector2i(Vector2(frame.get_size()) * screen_point)
	return frame.get_pixelv(pixel).get_luminance()
