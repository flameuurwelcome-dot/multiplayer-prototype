extends SceneTree

const Settings := preload("res://scripts/ui/settings.gd")

func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var game = load("res://main.tscn").instantiate()
	root.add_child(game)
	var shade: TextureRect = game.menu.get_node("TitleShade")
	for sample in 33:
		var color: Color = shade.texture.gradient.sample(float(sample) / 32.0)
		assert(Vector3(color.r, color.g, color.b).is_zero_approx(), "The title overlay tints the backdrop.")
	var defaults := root.positional_shadow_atlas_size
	var lobby: SubViewport = game.studio_menu._viewport
	var rules: Dictionary = game.session_rules.duplicate()
	rules.map = "studio"
	game._apply_session(rules)
	game._start_offline_test_game()
	var feed: SubViewport = game.world.console._stage_view
	var forward_plus := RenderingServer.get_current_rendering_method() == "forward_plus"
	for preset in ["Low", "Max"]:
		game.pause_menu._preset_buttons[preset].pressed.emit()
		for view: Viewport in [root, lobby, feed]:
			assert(is_equal_approx(view.scaling_3d_scale, game.settings.render_scale))
			assert(view.msaa_3d == game.settings.msaa and view.use_taa == (forward_plus and game.settings.taa))
			assert(view.mesh_lod_threshold == Settings.LOD_THRESHOLDS[game.settings.model_detail])
			assert(is_equal_approx(view.get_camera_3d().far, game.settings.view_distance))
		var atlas: int = Settings.SHADOW_SIZES[game.settings.shadows]
		assert(root.positional_shadow_atlas_size == atlas and lobby.positional_shadow_atlas_size == atlas)
		assert(feed.positional_shadow_atlas_size == atlas >> 2)
		for photo_set: WorldEnvironment in get_nodes_in_group("world_environment"):
			var env := photo_set.environment
			assert(env.volumetric_fog_enabled == forward_plus and env.fog_enabled != forward_plus)
			assert(env.sdfgi_enabled == (forward_plus and preset == "Max"))
			assert(env.ssr_enabled == env.sdfgi_enabled and env.ssil_enabled == env.sdfgi_enabled)
	var density: SpinBox = game.pause_menu._graphics_widgets["fog_density"][0]
	for multiplier in [3.25, 0.0, 0.65]:
		density.value = multiplier
		for photo_set: WorldEnvironment in get_nodes_in_group("world_environment"):
			var env := photo_set.environment
			assert(is_equal_approx(env.fog_density, 0.004 * multiplier))
			assert(is_equal_approx(env.volumetric_fog_density, 0.006 * multiplier))
			assert((env.fog_enabled or env.volumetric_fog_enabled) == (multiplier > 0.0))
	var saved = game.settings.get_script().new()
	saved.load_from_disk()
	assert(is_equal_approx(saved.fog_density, 0.65))
	var lighting = game.world.lighting
	var key_lens: Material = lighting._lenses[0]
	var stage_lenses: Array[Node] = game.world.find_children("Lens*", "MeshInstance3D", true, false)
	assert(stage_lenses.any(func(lens: MeshInstance3D) -> bool: return lens.mesh.material == key_lens))
	assert(key_lens != game.studio_menu._viewport.get_node("Studio").lighting._lenses[0])
	var strip_index: int = lighting.fixture_names.find("Right wall strips")
	var strips: Array = lighting._lights[strip_index]
	assert(strips.size() == 9)
	var strip_state: Dictionary = lighting.values(strip_index)
	strip_state.intensity = 3.5
	lighting._replace_fixture(strip_index, strip_state)
	for strip: SpotLight3D in strips:
		assert(strip.light_energy == 3.5 and strip.visible and strip.shadow_enabled)
	lighting._set_blackout(true)
	assert(game.atmosphere.environment.sdfgi_energy == 0.0)
	for strip: SpotLight3D in strips:
		assert(not strip.visible)
	lighting._set_blackout(false)
	assert(game.atmosphere.environment.sdfgi_energy > 0.0)
	game.pause_menu._graphics_widgets["shadows"][0].item_selected.emit(0)
	for light: SpotLight3D in get_nodes_in_group("studio_lights"):
		assert(not light.shadow_enabled)
	assert(root.positional_shadow_atlas_size == 0 and lobby.positional_shadow_atlas_size == 0)
	game._leave_game("")
	assert(root.positional_shadow_atlas_size == defaults and not root.is_in_group("studio_viewports"))
	game._set_world("market")
	assert(is_equal_approx(game.atmosphere.environment.fog_density, 0.00043 * 0.65))
	print("STUDIO GRAPHICS: lobby, match and console monitor respond to presets and shadow controls.")
	quit()
