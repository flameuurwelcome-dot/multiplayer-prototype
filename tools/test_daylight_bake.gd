extends SceneTree


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	assert(RenderingServer.get_current_rendering_method() == &"forward_plus")
	root.size = Vector2i(1160, 720)
	var game := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(game)
	game.settings.apply_preset("High")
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

	game.queue_free()
	await process_frame
	print("RUNTIME LIGHTMAP: cancellation, baked sun and moon, shadow options and clock changes passed.")
	quit()


func surface_light(screen_point := Vector2(0.431, 0.694)) -> float:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var frame := root.get_texture().get_image()
	var pixel := Vector2i(Vector2(frame.get_size()) * screen_point)
	return frame.get_pixelv(pixel).get_luminance()
