extends SceneTree


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var game = load("res://main.tscn").instantiate()
	root.add_child(game)
	game.session_rules.map = "studio"
	game._start_offline_test_game()
	var menu = game.spawn_menu
	_q(menu, true)
	_q(menu, false)
	assert(menu.visible and game.settings.spawn_menu_open)
	assert(not game.combat.hud.visible)
	assert(menu._catalog.get_item_icon(0) is AtlasTexture)
	var panel: Control = menu._panel_root
	if DisplayServer.accessibility_should_reduce_animation() != 1:
		assert(panel.scale.x < 1.0 and panel.scale.y < 1.0)
	await create_timer(0.3).timeout
	assert(panel.scale.is_equal_approx(Vector2.ONE) and is_equal_approx(panel.modulate.a, 1.0))

	menu._categories["Tools"].pressed.emit()
	assert(menu._catalog.item_count == 1 and menu._catalog.get_item_text(0) == "Multi-Tool")
	_search(menu, "resize cube")
	assert(menu._catalog.item_count == 1 and menu._catalog.get_item_text(0) == "Resize Cube")
	var before: int = game.props.get_child_count()
	menu._catalog.item_clicked.emit(0, Vector2.ZERO, MOUSE_BUTTON_RIGHT)
	assert(game.props.get_child_count() == before)
	menu._catalog.item_clicked.emit(0, Vector2.ZERO, MOUSE_BUTTON_LEFT)
	assert(game.props.get_child_count() == before + 1)

	_search(menu, "office chair")
	assert(menu._catalog.item_count == 1 and menu._catalog.get_item_text(0) == "Mesh Office Chair")
	menu._categories["Furniture"].pressed.emit()
	assert(menu._catalog.item_count == 6) # four chairs, the table and the sofa
	for index in menu._catalog.item_count:
		var kind: String = menu._catalog.get_item_metadata(index)[0]
		var icon := menu._catalog.get_item_icon(index) as AtlasTexture
		assert(icon and icon.region.end.y <= icon.atlas.get_height())
		menu._catalog.item_clicked.emit(index, Vector2.ZERO, MOUSE_BUTTON_LEFT)
		var prop: Node3D = game.props.get_child(-1)
		assert(prop.get_meta("kind") == kind and game.props.can_weld(prop.name))
		var body: RigidBody3D = game.props.get_prop_body(prop.name, 0)
		assert(body.find_children("*", "CollisionShape3D", false, false).size() > 1)
		assert(not body.find_children("*", "MeshInstance3D", true, false).is_empty())

	for index in 300:
		menu.add_cached_model("model_%d" % index, "Workbench %d" % index)
	_search(menu, "workbench 299")
	assert(menu._catalog.item_count == 1 and menu._catalog.get_item_metadata(0) == ["model_299", true])
	var requests: Array[String] = []
	menu.cached_model_requested.connect(func(id: String) -> void: requests.append(id))
	menu._catalog.item_clicked.emit(0, Vector2.ZERO, MOUSE_BUTTON_LEFT)
	assert(requests == ["model_299"])
	menu._categories["Session models"].pressed.emit()
	assert(menu._catalog.item_count == 300)
	menu.clear_cached_models()
	await process_frame
	await process_frame
	assert(menu._empty.visible and menu._catalog.item_count == 0)

	_search(menu, "custom bomb")
	menu._submit_search("custom bomb")
	assert(menu._bomb_options.visible and not menu._catalog.visible)
	var bombs: Array[Vector2] = []
	menu.spawn_requested.connect(func(kind: String, values: Vector2) -> void:
		if kind == "bomb":
			bombs.append(values)
	)
	for button: Button in menu._bomb_options.find_children("*", "Button", true, false):
		if button.text == "Spawn Custom Bomb":
			button.pressed.emit()
	assert(bombs == [Vector2(24, 90)])
	_q(menu, true)
	assert(not menu.visible and not game.settings.spawn_menu_open and not menu._bomb_options.visible)
	_q(menu, true)
	menu._opened_at_msec -= 400
	_q(menu, false)
	assert(not menu.visible)
	menu.open()
	menu.get_node("%ImportObj").pressed.emit()
	assert(not menu.visible and game.obj_menu.visible)
	game._leave_game("")
	await create_timer(0.4).timeout
	print("SPAWN MENU: Q tap/hold, atlas icons, categories, global search, furniture spawns, custom options and 300 session models passed.")
	quit()


func _q(menu, down: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = KEY_Q
	event.pressed = down
	menu._input(event)


func _search(menu, term: String) -> void:
	menu._search.text = term
	menu._search.text_changed.emit(term)
