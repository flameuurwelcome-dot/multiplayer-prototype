extends CanvasLayer

signal closed

const INTERFACE_THEME := preload("res://interface_theme.tres")
const Model := preload("res://avatar_model.gd")
const Converter := preload("res://avatar_converter.gd")
const MANNEQUIN := preload("res://assets/mannequin.glb")
const PREFERENCES := "user://player-model.cfg"
const SAVED_MODEL := "user://player-model.glb"

var props: Node3D
var in_game := false
var _config := ConfigFile.new()
var _converter: Converter
var _files: FileDialog
var _blender_file: FileDialog
var _export_file: FileDialog
var _choose: Button
var _choose_blender: Button
var _rotate: Button
var _wear: Button
var _default: Button
var _export: Button
var _status: Label
var _title: Label
var _blender: String
var _waiting_mdl := ""
var _preview: Node3D
var _pivot: Node3D
var _dragging := false
var _data := PackedByteArray()
var _asset := {}
var _name := ""
var _turn := 0
var _busy := false
var _sharing := false
var _remember_share := false
var _saved_loaded := false


func _ready() -> void:
	layer = 12
	_config.load(PREFERENCES)
	_blender = str(_config.get_value("tools", "blender", ""))
	if not FileAccess.file_exists(_blender):
		_blender = Converter.find_blender()
	_converter = Converter.new()
	_converter.status_changed.connect(func(message: String) -> void: _status.text = message)
	add_child(_converter)

	var center := CenterContainer.new()
	center.theme = INTERFACE_THEME
	add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var card := PanelContainer.new()
	center.add_child(card)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 12)
	card.add_child(content)
	var heading := Label.new()
	heading.text = "Player Model"
	heading.theme_type_variation = &"TechnicalLabel"
	heading.add_theme_font_size_override("font_size", 27)
	content.add_child(heading)
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 16)
	content.add_child(columns)
	_build_preview(columns)

	var controls := VBoxContainer.new()
	controls.custom_minimum_size.x = 252
	controls.add_theme_constant_override("separation", 8)
	columns.add_child(controls)
	_title = Label.new()
	_title.theme_type_variation = &"AccentLabel"
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	controls.add_child(_title)
	_choose = _button(controls, "Choose .mdl or .glb…", func() -> void: _files.popup_centered_ratio(0.78))
	_choose_blender = _button(controls, "Blender location…", func() -> void: _blender_file.popup_centered_ratio(0.78))
	_rotate = _button(controls, "Rotate 90°", _rotate_preview)
	_export = _button(controls, "Save GLB…", _open_export)
	controls.add_child(HSeparator.new())
	_wear = _button(controls, "Use this model", _wear_model)
	_wear.theme_type_variation = &"AccentButton"
	_default = _button(controls, "Use mannequin", _use_default)
	_status = Label.new()
	_status.custom_minimum_size = Vector2(245, 48)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.theme_type_variation = &"MutedLabel"
	controls.add_child(_status)
	_button(content, "Back", dismiss)

	_files = _file_dialog("Choose a player model", FileDialog.FILE_MODE_OPEN_FILE,
			PackedStringArray(["*.mdl ; Source model", "*.glb ; Binary glTF", "*.mdl,*.glb ; Player models"]))
	_files.file_selected.connect(_load_file)
	_blender_file = _file_dialog("Choose the Blender executable", FileDialog.FILE_MODE_OPEN_FILE, PackedStringArray())
	_blender_file.file_selected.connect(_set_blender)
	_export_file = _file_dialog("Save converted GLB", FileDialog.FILE_MODE_SAVE_FILE, PackedStringArray(["*.glb ; Binary glTF"]))
	_export_file.file_selected.connect(_save_glb)
	hide()
	set_process(false)


func _build_preview(parent: Control) -> void:
	var holder := SubViewportContainer.new()
	holder.custom_minimum_size = Vector2(330, 336)
	holder.stretch = true
	holder.gui_input.connect(_preview_input)
	parent.add_child(holder)
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	holder.add_child(viewport)

	var atmosphere := WorldEnvironment.new()
	atmosphere.environment = Environment.new()
	atmosphere.environment.background_mode = Environment.BG_COLOR
	atmosphere.environment.background_color = Color("#20252b")
	atmosphere.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	atmosphere.environment.ambient_light_color = Color("#b0c5e2")
	atmosphere.environment.ambient_light_energy = 0.55
	viewport.add_child(atmosphere)

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-43, -37, 0)
	key.light_energy = 1.25
	viewport.add_child(key)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-11, 142, 0)
	fill.light_color = Color("#87a9d1")
	fill.light_energy = 0.55
	viewport.add_child(fill)

	var base := MeshInstance3D.new()
	var plinth := CylinderMesh.new()
	plinth.top_radius = 0.93
	plinth.bottom_radius = 0.97
	plinth.height = 0.08
	base.mesh = plinth
	var material := StandardMaterial3D.new()
	material.albedo_color = Color("#373f49")
	material.roughness = 0.76
	base.material_override = material
	base.position.y = -0.04
	viewport.add_child(base)

	var camera := Camera3D.new()
	camera.position = Vector3(0, 1.48, -4.28)
	camera.fov = 34.0
	viewport.add_child(camera)
	camera.look_at(Vector3(0, 0.94, 0))
	camera.make_current()
	_pivot = Node3D.new()
	viewport.add_child(_pivot)


func open() -> void:
	if not _saved_loaded:
		_load_saved()
	_show_preview()
	_update_controls()
	show()
	set_process(true)
	_choose.grab_focus()


func dismiss(notify := true) -> void:
	if visible:
		hide()
		set_process(false)
		_dragging = false
		if notify:
			closed.emit()


func _input(event: InputEvent) -> void:
	if not visible or not event is InputEventKey or not event.pressed or event.echo or event.keycode != KEY_ESCAPE:
		return
	if _files.visible or _blender_file.visible or _export_file.visible:
		return
	dismiss()
	get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if not _dragging:
		_pivot.rotate_y(delta * 0.31)


func _preview_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed
	elif event is InputEventMouseMotion and _dragging:
		if event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			_pivot.rotate_y(event.relative.x * 0.012)
		else:
			_dragging = false


func _load_file(path: String) -> void:
	if _busy or _sharing:
		return
	_busy = true
	_update_controls()
	var label := path.get_file().get_basename()
	if path.get_extension().to_lower() == "mdl":
		if _blender.is_empty():
			_waiting_mdl = path
			_status.text = "Choose Blender to convert this .mdl."
			_blender_file.popup_centered_ratio(0.75)
		else:
			var result := await _converter.convert(path, _blender)
			if result.has("data"):
				_preview_data(result.data, label, 0)
			else:
				_status.text = result.error
	else:
		var file := FileAccess.open(path, FileAccess.READ)
		if file and file.get_length() <= Model.MAX_BYTES:
			_preview_data(file.get_buffer(file.get_length()), label, 0)
		else:
			_status.text = Model.FILE_ERROR
	_busy = false
	_update_controls()


func _set_blender(path: String) -> void:
	_blender = path
	_config.set_value("tools", "blender", path)
	_config.save(PREFERENCES)
	if not _waiting_mdl.is_empty():
		var source := _waiting_mdl
		_waiting_mdl = ""
		_load_file(source)
	else:
		_status.text = "Blender location saved."


func _load_saved() -> void:
	_saved_loaded = true
	if not FileAccess.file_exists(SAVED_MODEL):
		return
	_preview_data(FileAccess.get_file_as_bytes(SAVED_MODEL), str(_config.get_value("model", "label", "Player model")),
			clampi(int(_config.get_value("model", "turn", 0)), 0, 3))


func _preview_data(data: PackedByteArray, label: String, turn: int) -> void:
	var asset := Model.parse(data)
	if asset.has("error"):
		_status.text = asset.error
		return
	_data = data
	_asset = asset
	_name = label.left(48)
	_turn = turn
	_pivot.rotation.y = -0.20
	_status.text = ""
	if visible:
		_show_preview()
	_update_controls()


func _show_preview() -> void:
	if _preview:
		_pivot.remove_child(_preview)
		_preview.queue_free()
	if _asset.is_empty():
		_preview = MANNEQUIN.instantiate()
		_preview.rotation.y = PI
	else:
		_preview = Model.instantiate(_asset, Model.DEFAULT_HEIGHT, _turn * PI / 2.0)
	_pivot.add_child(_preview)


func _rotate_preview() -> void:
	_turn = posmod(_turn + 1, 4)
	_show_preview()


func _wear_model() -> void:
	if _asset.is_empty() or _busy or _sharing:
		return
	if in_game:
		_share(true)
	else:
		_remember()


func enter_match() -> void:
	in_game = true
	if _config.get_value("model", "enabled", false) and FileAccess.file_exists(SAVED_MODEL):
		_sharing = true
		_remember_share = false
		props.request_avatar(FileAccess.get_file_as_bytes(SAVED_MODEL), str(_config.get_value("model", "label", "Player model")),
				clampi(int(_config.get_value("model", "turn", 0)), 0, 3))


func session_ended() -> void:
	in_game = false
	_sharing = false
	dismiss(false)


func _share(remember: bool) -> void:
	_sharing = true
	_remember_share = remember
	_update_controls()
	_status.text = "Sharing player model with the match…"
	props.request_avatar(_data, _name, _turn)


func finish(error: String) -> void:
	_sharing = false
	if not error.is_empty():
		_status.text = error
	elif _remember_share:
		_remember()
	else:
		_status.text = "Player model equipped."
	_update_controls()


func _remember() -> void:
	var staging := "user://player-model.%s.tmp" % OS.get_process_id()
	var file := FileAccess.open(staging, FileAccess.WRITE)
	if not file or not file.store_buffer(_data):
		_status.text = "The game could not save this model for future matches."
		return
	file.close()
	if DirAccess.rename_absolute(staging, SAVED_MODEL) != OK:
		DirAccess.remove_absolute(staging)
		_status.text = "The game could not save this model for future matches."
		return
	_config.set_value("model", "enabled", true)
	_config.set_value("model", "label", _name)
	_config.set_value("model", "turn", _turn)
	var saved := _config.save(PREFERENCES)
	_status.text = "Player model equipped." if in_game else "Player model saved for your next match."
	if saved != OK:
		_status.text = "The game could not save the player model preference."


func _use_default() -> void:
	_config.set_value("model", "enabled", false)
	_config.save(PREFERENCES)
	if in_game:
		props.request_default_avatar()
	_status.text = "Mannequin selected."


func _open_export() -> void:
	_export_file.current_file = _name.validate_filename() + ".glb"
	_export_file.popup_centered_ratio(0.78)


func _save_glb(path: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	_status.text = "GLB saved." if file and file.store_buffer(_data) else "The game could not save the GLB."


func _update_controls() -> void:
	_title.text = "Mannequin" if _asset.is_empty() else _name
	_choose.disabled = _busy or _sharing
	_choose_blender.disabled = _busy or _sharing
	_rotate.disabled = _asset.is_empty() or _busy or _sharing
	_wear.disabled = _asset.is_empty() or _busy or _sharing
	_default.disabled = _busy or _sharing
	_export.disabled = _asset.is_empty() or _busy or _sharing


func _file_dialog(caption: String, mode: FileDialog.FileMode, filters: PackedStringArray) -> FileDialog:
	var dialog := FileDialog.new()
	dialog.title = caption
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.file_mode = mode
	dialog.filters = filters
	add_child(dialog)
	return dialog


func _button(parent: Control, caption: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = caption
	button.theme_type_variation = &"MenuAction"
	button.custom_minimum_size.y = 34
	button.pressed.connect(callback)
	parent.add_child(button)
	return button
