extends Node3D

const Lighting := preload("res://studio_lighting.gd")
const InterfaceTheme := preload("res://interface_theme.tres")
const PIXELS := Vector2i(1280, 720)
const SCREEN := Vector2(2.56, 1.44)
const CENTER := Vector3(0.0, 1.46, 0.18)
const FIELDS := [
	[&"intensity", "Brightness", "", 0.05],
	[&"range", "Throw", " m", 0.1],
	[&"beam", "Beam width", "°", 0.5],
	[&"edge", "Edge falloff", "", 0.05],
	[&"pan", "Pan", "°", 0.5],
	[&"tilt", "Tilt", "°", 0.5],
]

var lighting: Lighting
var _display: SubViewport
var _stage_view: SubViewport
var _camera: Camera3D
var _prompt: Label3D
var _player: CharacterBody3D
var _previous_mouse := Input.MOUSE_MODE_CAPTURED
var _fixtures: ItemList
var _title: Label
var _enabled: CheckButton
var _blackout: CheckButton
var _color: ColorPicker
var _fields: Dictionary
var _index := 0
var _last_pointer := Vector2.ZERO
var _setting_color := false
var _queued_color: Dictionary
var _hud_hidden := false


func _ready() -> void:
	var body := StaticBody3D.new()
	body.set_meta("studio_console", true)
	add_child(body)
	_box(body, Vector3(0, 0.12, 0.04), Vector3(2.77, 0.24, 0.92), Color("#242b2d"))
	_box(body, Vector3(0, 0.56, -0.12), Vector3(1.75, 0.84, 0.40), Color("#323b3e"))
	_box(body, CENTER - Vector3(0, 0, 0.13), Vector3(SCREEN.x + 0.18, SCREEN.y + 0.18, 0.24), Color("#434a49"))
	var housing := BoxShape3D.new()
	housing.size = Vector3(SCREEN.x + 0.20, 2.28, 0.47)
	var collision := CollisionShape3D.new()
	collision.shape = housing
	collision.position = Vector3(0, 1.14, -0.065)
	body.add_child(collision)

	_display = SubViewport.new()
	_display.size = PIXELS
	_display.disable_3d = true
	_display.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	add_child(_display)
	_build_stage_view()
	_build_controls()

	var monitor := MeshInstance3D.new()
	var glass := QuadMesh.new()
	glass.size = SCREEN
	monitor.mesh = glass
	monitor.position = CENTER
	monitor.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	monitor.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	var panel := StandardMaterial3D.new()
	panel.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	panel.albedo_texture = _display.get_texture()
	monitor.material_override = panel
	add_child(monitor)

	_prompt = Label3D.new()
	_prompt.text = "[E] Lighting console"
	_prompt.position = CENTER + Vector3(0, 0.92, 0.0)
	_prompt.pixel_size = 0.005
	_prompt.font_size = 44
	_prompt.outline_size = 10
	_prompt.visibility_range_end = 9.0
	add_child(_prompt)

	_camera = Camera3D.new()
	_camera.position = CENTER + Vector3(0, 0, 1.25)
	_camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_camera.near = 0.08
	add_child(_camera)
	set_process(false)
	set_process_input(false)
	lighting.fixture_changed.connect(_fixture_changed)
	lighting.blackout_changed.connect(_blackout.set_pressed_no_signal)
	_select_fixture(0)


func open(player: CharacterBody3D) -> void:
	if _player or player.health == 0 or player.settings.menu_open or player.settings.spawn_menu_open:
		return
	_player = player
	_previous_mouse = Input.mouse_mode
	_player.settings.menu_open = true
	_player.body_pivot.hide()
	_player.name_tag.hide()
	_player.combat.hud.hide()
	_prompt.hide()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_camera.far = maxf(player.settings.view_distance, _camera.position.distance_to(CENTER) + 0.05)
	_camera.make_current()
	_fit_camera()
	_stage_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_display.notify_mouse_entered()
	_last_pointer = PIXELS * 0.5
	_select_fixture(_index)
	set_process(true)
	set_process_input(true)


func close() -> void:
	if not is_processing():
		return
	_send_color()
	if is_instance_valid(_player):
		_player.settings.menu_open = false
		_player.body_pivot.visible = _player.health > 0
		_player._update_name_tag_visibility()
		_player.combat.hud.visible = not _player.settings.hud_hidden
		_player.camera.make_current()
		Input.mouse_mode = _previous_mouse
	_player = null
	_prompt.visible = not _hud_hidden
	_display.gui_release_focus()
	_display.notify_mouse_exited()
	_stage_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	set_process(false)
	set_process_input(false)


func set_hud_hidden(hidden: bool) -> void:
	_hud_hidden = hidden
	_prompt.visible = not hidden and not is_instance_valid(_player)


func _process(_delta: float) -> void:
	if not is_instance_valid(_player) or _player.health == 0 or _player.global_position.distance_to(to_global(CENTER)) > 4.2:
		close()
		return
	_fit_camera()


func _fit_camera() -> void:
	var size := get_viewport().get_visible_rect().size
	var aspect := size.x / maxf(size.y, 1.0)
	var height := maxf(SCREEN.y, SCREEN.x / aspect) * 1.13
	_camera.fov = rad_to_deg(2.0 * atan(height / 2.50))


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.keycode == KEY_F1:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouse and is_instance_valid(_player):
		var from := to_local(_camera.project_ray_origin(event.position))
		var toward := to_local(_camera.project_ray_origin(event.position) + _camera.project_ray_normal(event.position)) - from
		var hit := from + toward * ((CENTER.z - from.z) / toward.z) - CENTER
		var cursor := (Vector2(hit.x, -hit.y) / SCREEN + Vector2(0.5, 0.5)) * Vector2(PIXELS)
		var forwarded := event.duplicate() as InputEventMouse
		forwarded.position = cursor
		forwarded.global_position = cursor
		if forwarded is InputEventMouseMotion:
			forwarded.relative = cursor - _last_pointer
		_last_pointer = cursor
		_display.push_input(forwarded, true)
		get_viewport().set_input_as_handled()
	elif event is InputEventKey:
		_display.push_input(event, true)
		get_viewport().set_input_as_handled()


func _build_stage_view() -> void:
	_stage_view = SubViewport.new()
	_stage_view.world_3d = get_world_3d()
	_stage_view.gui_disable_input = true
	_stage_view.size = Vector2i(480, 270)
	_stage_view.add_to_group("studio_viewports")
	Lighting.reserve_shadow_slots(_stage_view)
	_stage_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_stage_view)
	var camera := Camera3D.new()
	_stage_view.add_child(camera)
	camera.position = Vector3(-8.7, 3.60, 5.9)
	camera.look_at(Vector3(0, 1.5, -7.5))
	camera.fov = 50.0
	camera.make_current()


func _build_controls() -> void:
	var card := PanelContainer.new()
	card.theme = InterfaceTheme
	_display.add_child(card)
	card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 16)
	card.add_child(rows)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	rows.add_child(header)
	var heading := _label(header, "Studio lighting", &"TechnicalLabel", 38)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_blackout = CheckButton.new()
	_blackout.text = "Blackout"
	_blackout.add_theme_font_size_override("font_size", 20)
	_blackout.toggled.connect(func(on: bool) -> void: lighting.request_change(-1, &"blackout", on))
	header.add_child(_blackout)
	_button(header, "Reset room", _reset.bind(-1))
	_button(header, "Exit  ·  Esc", close)
	rows.add_child(HSeparator.new())

	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 24)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rows.add_child(body)
	var list := VBoxContainer.new()
	list.custom_minimum_size.x = 274
	body.add_child(list)
	_label(list, "Fixtures", &"MutedLabel", 22)
	_fixtures = ItemList.new()
	_fixtures.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_fixtures.add_theme_font_size_override("font_size", 21)
	_fixtures.add_theme_constant_override("v_separation", 12)
	list.add_child(_fixtures)
	for caption in lighting.fixture_names:
		_fixtures.add_item(caption)
	_fixtures.item_selected.connect(_select_fixture)
	_label(list, "Stage view", &"MutedLabel", 19)
	var stage := TextureRect.new()
	stage.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	stage.custom_minimum_size = Vector2(274, 154)
	stage.texture = _stage_view.get_texture()
	list.add_child(stage)

	var controls := VBoxContainer.new()
	controls.add_theme_constant_override("separation", 16)
	controls.custom_minimum_size.x = 380
	controls.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(controls)
	_title = _label(controls, "", &"TechnicalLabel", 28)
	var actions := HBoxContainer.new()
	controls.add_child(actions)
	_enabled = CheckButton.new()
	_enabled.text = "On"
	_enabled.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_enabled.toggled.connect(func(on: bool) -> void: lighting.request_change(_index, &"enabled", on))
	actions.add_child(_enabled)
	_button(actions, "Reset fixture", func() -> void: _reset(_index))
	for field: Array in FIELDS:
		_add_field(controls, field[0], field[1], field[2], field[3])

	var chroma := VBoxContainer.new()
	chroma.custom_minimum_size.x = 410
	body.add_child(chroma)
	_label(chroma, "Color", &"TechnicalLabel", 24)
	_color = ColorPicker.new()
	_color.edit_alpha = false
	_color.edit_intensity = false
	_color.color_modes_visible = false
	_color.picker_shape = ColorPicker.SHAPE_HSV_RECTANGLE
	_color.can_add_swatches = false
	_color.presets_visible = false
	_color.sampler_visible = false
	_color.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_color.color_changed.connect(_queue_color)
	chroma.add_child(_color)


func _add_field(parent: VBoxContainer, field: StringName, caption: String, suffix: String, step: float) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := _label(row, caption, &"Label", 22)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var input := SpinBox.new()
	input.custom_minimum_size = Vector2(158, 45)
	input.add_theme_font_size_override("font_size", 21)
	input.accessibility_name = caption
	var bounds: Vector2 = Lighting.ADJUSTMENTS[field]
	input.min_value = bounds.x
	input.max_value = bounds.y if is_finite(bounds.y) else 100.0
	input.allow_greater = not is_finite(bounds.y)
	input.step = step
	input.suffix = suffix
	input.value_changed.connect(func(value: float) -> void: lighting.request_change(_index, field, value))
	row.add_child(input)
	_fields[field] = input


func _select_fixture(index: int) -> void:
	_index = index
	_fixtures.select(index)
	_title.text = lighting.fixture_names[index]
	_fixture_changed(index)


func _fixture_changed(index: int) -> void:
	var state := lighting.values(index)
	_fixtures.set_item_custom_fg_color(index, Color("#e2eeeb") if state.enabled else Color("#81908f"))
	if index != _index:
		return
	_enabled.set_pressed_no_signal(state.enabled)
	for field in _fields:
		var control: SpinBox = _fields[field]
		control.set_value_no_signal(state[field])
	if not _queued_color.has(index):
		_setting_color = true
		_color.color = state.color
		_setting_color = false


func _reset(index: int) -> void:
	if index == -1:
		_queued_color.clear()
	else:
		_queued_color.erase(index)
	lighting.request_change(index, &"reset")


func _queue_color(tint: Color) -> void:
	if _setting_color:
		return
	if _queued_color.is_empty():
		get_tree().create_timer(0.045).timeout.connect(_send_color)
	_queued_color[_index] = tint


func _send_color() -> void:
	var pending := _queued_color
	_queued_color = {}
	if is_instance_valid(_player):
		for index: int in pending:
			lighting.request_change(index, &"color", pending[index])


func _label(parent: Control, caption: String, style: StringName, size: int) -> Label:
	var label := Label.new()
	label.text = caption
	label.theme_type_variation = style
	label.add_theme_font_size_override("font_size", size)
	parent.add_child(label)
	return label


func _button(parent: Control, caption: String, action: Callable) -> void:
	var button := Button.new()
	button.text = caption
	button.custom_minimum_size.y = 44
	button.add_theme_font_size_override("font_size", 20)
	button.pressed.connect(action)
	parent.add_child(button)


func _box(parent: Node3D, at: Vector3, size: Vector3, color: Color) -> void:
	var instance := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	instance.mesh = box
	instance.position = at
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.68
	instance.material_override = material
	parent.add_child(instance)
