extends SceneTree

const Settings := preload("res://scripts/ui/settings.gd")

func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var game = load("res://main.tscn").instantiate()
	root.add_child(game)
	var rail: ColorRect = game.menu.get_node("TitleRail")
	assert(rail.color.a == 1.0 and rail.size.x == game.lobby_content.size.x)
	game.lobby_content.hide()
	assert(not rail.visible)
	game.lobby_content.show()
	assert(rail.visible)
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
			assert(not env.sdfgi_enabled and not env.ssil_enabled)
			assert(env.ssr_enabled == (forward_plus and preset == "Max"))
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
	var lightmap: LightmapGI = game.world.get_node("LightmapGI")
	var bake := lightmap.light_data
	assert(bake != null and bake.get_user_count() > 0)
	assert(game.players_root.get_node("1").use_baked_light_probes)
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
	assert(lightmap.light_data == null and game.atmosphere.environment.sdfgi_enabled == forward_plus)
	var studio_shadows = game.world.get_node("PositionalShadows")
	for strip: SpotLight3D in strips:
		assert(strip.light_energy == 3.5 and strip.visible and studio_shadows._fixtures.has(strip))
	studio_shadows.select(strips[2].global_position)
	studio_shadows.advance(0.2)
	assert(studio_shadows._moving_shadow_lights[strips[2]][0].shadow_enabled)
	assert(studio_shadows._moving_shadow_lights[strips[2]][0].spot_angle < 90.0)
	lighting._set_blackout(true)
	assert(lightmap.light_data == null and not game.atmosphere.environment.sdfgi_enabled)
	assert(game.atmosphere.environment.sdfgi_energy == 0.0)
	for strip: SpotLight3D in strips:
		assert(not strip.visible)
	lighting._set_blackout(false)
	assert(game.atmosphere.environment.sdfgi_energy > 0.0)
	lighting._replace_all(lighting._defaults)
	assert(lightmap.light_data == bake and not game.atmosphere.environment.sdfgi_enabled)
	lighting._set_blackout(true)
	assert(lightmap.light_data == null)
	lighting._set_blackout(false)
	assert(lightmap.light_data == bake)
	game.pause_menu._graphics_widgets["shadows"][0].item_selected.emit(0)
	for light: SpotLight3D in get_nodes_in_group("studio_lights"):
		assert(not light.shadow_enabled)
	assert(root.positional_shadow_atlas_size == 0 and lobby.positional_shadow_atlas_size == 0)
	game._leave_game("")
	assert(root.positional_shadow_atlas_size == defaults and not root.is_in_group("studio_viewports"))
	game._set_world("market")
	assert(is_equal_approx(game.atmosphere.environment.fog_density, 0.00043 * 0.65))
	var market_bake: LightmapGIData = game.world.get_node("LightmapGI").light_data
	assert(market_bake != null and not game.atmosphere.environment.sdfgi_enabled)
	for receiver in market_bake.get_user_count():
		assert(game.world.get_node("LightmapGI").get_node(market_bake.get_user_path(receiver)) is MeshInstance3D)
	assert(game.atmosphere.sun.light_bake_mode == Light3D.BAKE_DISABLED)
	assert(game.atmosphere.moon.light_bake_mode == Light3D.BAKE_DISABLED)
	game.atmosphere.configure(0.0, false)
	assert(game.atmosphere.moon.visible and not game.atmosphere.sun.visible)
	assert(not game.atmosphere.moon.shadow_enabled)
	game.pause_menu._graphics_widgets["shadows"][0].item_selected.emit(2)
	assert(game.atmosphere.moon.shadow_enabled)
	var canopy: Node3D = game.world.get_node("FuelCanopy")
	var market_shadows = game.world.get_node("PositionalShadows")
	market_shadows.select(canopy.global_position + Vector3(0, 1.5, 2.5))
	market_shadows.advance(0.2)
	var active: Array = market_shadows._desired.keys()
	assert(not active.is_empty())
	for fixture: Light3D in active:
		var pair: Array = market_shadows._moving_shadow_lights[fixture]
		assert(pair.size() == 2 and pair[0].shadow_enabled and pair[1].light_negative)
	var exterior: Light3D = game.world.get_node("VergeRetainingWalls").find_children("*", "SpotLight3D", true, false)[0]
	market_shadows.select(exterior.global_position + Vector3.DOWN)
	market_shadows.advance(0.35)
	assert(not exterior.is_in_group("baked_shadow_fixture") and exterior.shadow_enabled)
	game.atmosphere.configure(14.0, false)
	assert(game.atmosphere.sun.visible and not game.atmosphere.moon.visible)
	print("HYBRID LIGHTING: Studio controls, Market bake bindings and day/night shadows passed.")
	quit()
