extends CanvasLayer

signal import_requested(data: PackedByteArray, options: Dictionary)

const ThemeResource := preload("res://interface_theme.tres")
const Obj := preload("res://obj_model.gd")

var settings
var _dialog: FileDialog
var _root: CenterContainer
var _preview: SubViewport
var _preview_camera: Camera3D
var _preview_model: MeshInstance3D
var _preview_hint: Label
var _file_name: Label
var _message: Label
var _import_button: Button
var _choose_button: Button
var _dimension_fields: Array[SpinBox] = []
var _mass: SpinBox
var _friction: SpinBox
var _bounce: SpinBox
var _collision: OptionButton
var _frozen: CheckButton
var _data: PackedByteArray
var _model := {}
var _dragging := false
var _yaw := -0.45
var _pitch := -0.22
var _zoom := 1.0
var _pending := false
var _updating_dimensions := false
var _restore_mouse := Input.MOUSE_MODE_CAPTURED


func _ready() -> void:
	layer = 11
	var backdrop := ColorRect.new()
	backdrop.color = Color(0.035, 0.04, 0.05, 0.83)
	add_child(backdrop)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_root = CenterContainer.new()
	_root.theme = ThemeResource
	add_child(_root)
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := PanelContainer.new()
	_root.add_child(panel)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 10)
	panel.add_child(body)

	var title := Label.new()
	title.text = "Import OBJ"
	title.theme_type_variation = &"TechnicalLabel"
	title.add_theme_font_size_override("font_size", 24)
	body.add_child(title)

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 16)
	body.add_child(columns)
	_build_preview(columns)

	var form := VBoxContainer.new()
	form.custom_minimum_size.x = 295
	form.add_theme_constant_override("separation", 7)
	columns.add_child(form)
	_choose_button = _add_button(form, "Choose OBJ…", func() -> void: _dialog.popup_centered(Vector2i(760, 480)))
	_file_name = Label.new()
	_file_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	form.add_child(_file_name)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 16)
	grid.add_theme_constant_override("v_separation", 6)
	form.add_child(grid)
	for axis in ["Width (X)", "Height (Y)", "Depth (Z)"]:
		var field := _field(grid, axis, Obj.MIN_DIMENSION, INF, 0.01, 1.0, "m")
		field.value_changed.connect(func(_value: float) -> void: _update_dimensions())
		_dimension_fields.append(field)
	_mass = _field(grid, "Mass", 0.001, INF, 0.001, 10.0, "kg")
	_friction = _field(grid, "Friction", 0.0, 1.0, 0.05, 0.65)
	_bounce = _field(grid, "Bounce", 0.0, 1.0, 0.05, 0.0)
	_label(grid, "Collision")
	_collision = OptionButton.new()
	_collision.add_item("Convex hull")
	_collision.add_item("Bounding box")
	grid.add_child(_collision)
	_frozen = CheckButton.new()
	_frozen.text = "Spawn frozen"
	form.add_child(_frozen)

	_message = Label.new()
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message.custom_minimum_size.y = 40
	body.add_child(_message)

	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.add_theme_constant_override("separation", 8)
	body.add_child(actions)
	_add_button(actions, "Cancel", close)
	_import_button = _add_button(actions, "Import & spawn", _submit)

	_dialog = FileDialog.new()
	_dialog.theme = ThemeResource
	_dialog.title = "Choose an OBJ model"
	_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_dialog.filters = PackedStringArray(["*.obj ; Wavefront OBJ"])
	_dialog.file_selected.connect(_load_file)
	add_child(_dialog)
	hide()


func _build_preview(parent: Control) -> void:
	var column := VBoxContainer.new()
	column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(column)
	var frame := SubViewportContainer.new()
	frame.custom_minimum_size = Vector2(350, 322)
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	frame.stretch = true
	frame.gui_input.connect(_preview_input)
	column.add_child(frame)
	_preview = SubViewport.new()
	_preview.own_world_3d = true
	_preview.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_preview.msaa_3d = Viewport.MSAA_2X
	frame.add_child(_preview)
	var world := WorldEnvironment.new()
	world.environment = Environment.new()
	world.environment.background_mode = Environment.BG_COLOR
	world.environment.background_color = Color("#20262d")
	world.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	world.environment.ambient_light_color = Color("#cbd5e5")
	world.environment.ambient_light_energy = 0.52
	_preview.add_child(world)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-42.0, -32.0, 0.0)
	light.light_energy = 1.25
	_preview.add_child(light)
	_preview_model = MeshInstance3D.new()
	var material := StandardMaterial3D.new()
	material.albedo_color = Color("#9babbe")
	material.roughness = 0.58
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_preview_model.material_override = material
	_preview.add_child(_preview_model)
	_preview_camera = Camera3D.new()
	_preview_camera.fov = 36.0
	_preview.add_child(_preview_camera)
	_preview_camera.make_current()
	_preview_hint = _label(column, "")
	_preview_hint.modulate.a = 0.72


func open(restore_mouse: int) -> void:
	_restore_mouse = restore_mouse
	_pending = false
	_dragging = false
	_data.clear()
	_model.clear()
	_preview_model.mesh = null
	_file_name.text = "No file selected"
	_preview_hint.text = "Model preview"
	_message.text = "Geometry only · up to %s · shared with this session." % Obj.MAX_FILE_LABEL
	_import_button.disabled = true
	_choose_button.disabled = false
	settings.menu_open = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	show()
	_choose_button.grab_focus()


func close(restore_mouse := true) -> void:
	if not visible:
		return
	_dialog.hide()
	hide()
	_pending = false
	_dragging = false
	settings.menu_open = false
	if restore_mouse:
		Input.mouse_mode = _restore_mouse


func finish(error: String) -> void:
	if not visible or not _pending:
		return
	_pending = false
	if error.is_empty():
		close()
	else:
		_message.text = error
		_import_button.disabled = false
		_choose_button.disabled = false


func _input(event: InputEvent) -> void:
	if visible and not _dialog.visible and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		close()


func _load_file(path: String) -> void:
	_data.clear()
	_model.clear()
	_preview_model.mesh = null
	_import_button.disabled = true
	_preview_hint.text = "Model preview"
	_file_name.text = Obj.file_label(path.get_file())
	var file := FileAccess.open(path, FileAccess.READ)
	if not file:
		_message.text = "Couldn’t open the file."
		return
	if file.get_length() > Obj.MAX_BYTES:
		_message.text = Obj.FILE_SIZE_ERROR
		return
	_data = Obj.geometry_bytes(file.get_buffer(file.get_length()))
	_model = Obj.parse(_data)
	if _model.has("error"):
		_message.text = _model.error
		return
	_updating_dimensions = true
	for axis in 3:
		_dimension_fields[axis].value = maxf(_model.extents[axis], Obj.MIN_DIMENSION)
	_updating_dimensions = false
	_zoom = 1.0
	_yaw = -0.45
	_pitch = -0.22
	_update_dimensions()
	_preview_hint.text = "Drag to spin  ·  Scroll to zoom"
	_message.text = "%s triangles · Geometry only" % (int(_model.corners.size()) / 3)
	_import_button.disabled = false


func _dimensions() -> Vector3:
	return Vector3(_dimension_fields[0].value, _dimension_fields[1].value, _dimension_fields[2].value)


func _update_dimensions() -> void:
	if not _model.has("points") or _updating_dimensions:
		return
	var dimensions := _dimensions()
	if not dimensions.is_finite():
		return
	# Fit even map-sized imports in the same preview camera.
	var proportions := dimensions / dimensions[dimensions.max_axis_index()]
	_preview_model.mesh = Obj.make_mesh(_model, proportions)
	_preview_camera.position.z = 2.25 * _zoom


func _process(delta: float) -> void:
	if not visible or not _preview_model.mesh:
		return
	if not _dragging:
		_yaw = wrapf(_yaw + delta * 0.34, -PI, PI)
	_preview_model.rotation = Vector3(_pitch, _yaw, 0.0)


func _preview_input(event: InputEvent) -> void:
	if _model.is_empty() or not _preview_model.mesh:
		return
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_dragging = event.pressed
		elif event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			_zoom = clampf(_zoom * (0.90 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.11), 0.55, 2.0)
			_preview_camera.position.z = 2.25 * _zoom
	elif event is InputEventMouseMotion and _dragging:
		_yaw = wrapf(_yaw + event.relative.x * 0.012, -PI, PI)
		_pitch = clampf(_pitch + event.relative.y * 0.012, -1.2, 1.2)


func _submit() -> void:
	if _pending or not _model.has("points"):
		return
	_pending = true
	_import_button.disabled = true
	_choose_button.disabled = true
	_message.text = "Sharing model with the session…"
	import_requested.emit(_data, {"label": _file_name.text, "size": _dimensions(),
			"physics": Vector3(_mass.value, _friction.value, _bounce.value),
			"convex": _collision.selected == 0, "frozen": _frozen.button_pressed})


func _field(parent: Control, text: String, minimum: float, maximum: float, step: float, initial: float, unit := "") -> SpinBox:
	_label(parent, text)
	var field := SpinBox.new()
	field.min_value = minimum
	if is_finite(maximum):
		field.max_value = maximum
	else:
		field.allow_greater = true
	field.step = step
	field.value = initial
	field.suffix = unit
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(field)
	return field


func _label(parent: Control, text: String) -> Label:
	var label := Label.new()
	label.text = text
	parent.add_child(label)
	return label


func _add_button(parent: Control, text: String, pressed: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(pressed)
	parent.add_child(button)
	return button
