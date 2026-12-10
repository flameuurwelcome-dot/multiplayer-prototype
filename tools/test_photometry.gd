extends SceneTree

const Photometry := preload("res://scripts/world/photometry.gd")


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	assert(Photometry.physical_units())
	assert(Photometry.direct_lux(Photometry.SUN_LUX, 0.9) > 90000.0)
	assert(Photometry.direct_lux(Photometry.SUN_LUX, -0.1) == 0.0)
	assert(Photometry.direct_lux(Photometry.SUN_LUX, 0.10) < 25000.0)
	var game = load("res://main.tscn").instantiate()
	root.add_child(game)
	game._set_world("market")
	var sky = game.atmosphere
	var sky_normalization: float = sky.environment.background_intensity
	sky.configure(0.0, false)
	assert(is_equal_approx(sky.environment.background_intensity, sky_normalization))
	assert(sky.get_node("Skylight").light_intensity_lux < 1.0)
	var moon: DirectionalLight3D = sky.moon
	assert(moon.visible and not sky.sun.visible)
	var ground_lux := moon.light_intensity_lux * moon.light_energy * moon.global_basis.z.y
	assert(ground_lux > 0.07 and ground_lux < 0.13)
	var fixture: SpotLight3D = game.world.get_node("FuelCanopy").find_children("*", "SpotLight3D", true, false)[0]
	assert(is_equal_approx(fixture.light_intensity_lumens * fixture.light_energy, 10000.0))
	assert(fixture.spot_attenuation == 2.0)
	assert(Photometry.atlas_scale(game.world.get_node("LightmapGI").light_data) < 0.02)
	sky.configure(14.0, false)
	assert(sky.get_node("Skylight").light_intensity_lux > 2500.0)
	var forward_plus := RenderingServer.get_current_rendering_method() == &"forward_plus"
	if forward_plus and DisplayServer.get_name() != "headless":
		check_bake_exposure(game.world)
	game.pause_menu._graphics_widgets["auto_exposure"][0].toggled.emit(false)
	assert(not sky._exposure.auto_exposure_enabled)
	assert(is_equal_approx(sky.environment.tonemap_exposure, sky.METER_GREY / sky._reference))
	assert(sky._exposure.exposure_multiplier == 1.0)
	game.pause_menu._graphics_widgets["auto_exposure"][0].toggled.emit(true)
	assert(sky._exposure.auto_exposure_enabled == forward_plus)
	if forward_plus:
		assert(sky.environment.tonemap_exposure == 1.0)

	var camera_attributes: CameraAttributesPractical = sky._exposure.duplicate()
	if forward_plus and DisplayServer.get_name() != "headless":
		for id in ["garage", "studio"]:
			game._set_world(id)
			check_bake_exposure(game.world)
	game._unload_world()
	game.queue_free()
	await process_frame
	if forward_plus and DisplayServer.get_name() != "headless":
		await test_meter(camera_attributes)
	print("PHOTOMETRY: sun, moon, fixture output, atlases and exposure controls passed.")
	quit()


func check_bake_exposure(world: Node3D) -> void:
	var authored := (load(world.scene_file_path) as PackedScene).instantiate()
	var original: LightmapGIData = authored.get_node("LightmapGI").light_data
	var calibrated: LightmapGIData = world.get_node("LightmapGI").light_data
	var before: PackedColorArray = original.get("probe_data").sh
	var after: PackedColorArray = calibrated.get("probe_data").sh
	var scale := Photometry.atlas_scale(calibrated)
	assert(before.size() > 0 and before.size() == after.size())
	for index in before.size():
		assert(after[index].is_equal_approx(before[index] * scale), "Probes and the static atlas must share the same exposure.")
	authored.free()


func test_meter(attributes: CameraAttributesPractical) -> void:
	root.size = Vector2i(640, 400)
	var world := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_intensity = 1.0 / Photometry.NORMALIZATION
	environment.background_color = Color(0.74, 0.74, 0.74)
	world.environment = environment
	world.camera_attributes = attributes
	root.add_child(world)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.make_current()
	var patch := MeshInstance3D.new()
	patch.mesh = QuadMesh.new()
	patch.mesh.size = Vector2(0.36, 0.36)
	patch.position.z = -2.0
	var chart := ShaderMaterial.new()
	chart.shader = Shader.new()
	chart.shader.code = "shader_type spatial; render_mode unshaded; void fragment() { ALBEDO = vec3(0.036); }"
	patch.material_override = chart
	camera.add_child(patch)
	await create_timer(1.5).timeout
	var bright := await patch_light()
	environment.background_color = Color(0.16, 0.16, 0.16)
	var early := await patch_light()
	await create_timer(2.4).timeout
	var dark := await patch_light()
	assert(dark > bright + 0.10, "The same patch should become brighter as the camera adapts to a dark room.")
	assert(early < dark - 0.06, "Exposure should adapt over time.")
	environment.background_color = Color(0.74, 0.74, 0.74)
	await create_timer(2.4).timeout
	assert(await patch_light() < dark - 0.10, "Exposure should come back down in bright light.")


func patch_light() -> float:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	return image.get_pixelv(image.get_size() / 2).get_luminance()
