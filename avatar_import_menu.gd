extends CanvasLayer

signal closed
signal saved_model_changed

const INTERFACE_THEME := preload("res://interface_theme.tres")
const Model := preload("res://avatar_model.gd")
const Converter := preload("res://avatar_converter.gd")
const Workshop := preload("res://avatar_workshop.gd")
const MANNEQUIN := preload("res://assets/mannequin.glb")
const PREFERENCES := "user://player-model.cfg"
const SAVED_MODEL := "user://player-model.glb"
const LARGE_MODEL_BYTES := 10_000_000

var props: Node3D
var in_game := false
var _config := ConfigFile.new()
var _converter: Converter
var _workshop: Workshop
var _workshop_url: LineEdit
var _load_link: Button
var _open_steam: Button
var _model_picker: OptionButton
var _variant_scroll: ScrollContainer
var _variants: VBoxContainer
var _skin_picker: OptionButton
var _bodygroup_pickers := {}
var _preview_model: Button
var _choices: Array = []
var _collection := false
var _workshop_entry := {}
var _roots := PackedStringArray()
var _missing: Array = []
var _steam_id := ""
var _files: FileDialog
var _blender_file: FileDialog
var _export_file: FileDialog
var _large_model: ConfirmationDialog
var _choose: Button
var _choose_blender: Button
var _rotate: Button
var _wear: Button
var _default: Button
var _export: Button
var _status: Label
var _title: Label
var _blender: String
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
var _saved_rig := {}


func _ready() -> void:
	layer = 12
	_config.load(PREFERENCES)
	_blender = str(_config.get_value("tools", "blender", ""))
	if not FileAccess.file_exists(_blender):
		_blender = Converter.find_blender()
	_converter = Converter.new()
	_converter.status_changed.connect(func(message: String) -> void: _status.text = message)
	add_child(_converter)
	_workshop = Workshop.new()
	_workshop.status_changed.connect(func(message: String) -> void: _status.text = message)
	add_child(_workshop)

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
	var link_row := HBoxContainer.new()
	content.add_child(link_row)
	_workshop_url = LineEdit.new()
	_workshop_url.placeholder_text = "Garry’s Mod Workshop link"
	_workshop_url.max_length = 2048
	_workshop_url.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_workshop_url.text_submitted.connect(_load_workshop)
	link_row.add_child(_workshop_url)
	_load_link = _button(link_row, "Load Workshop", func() -> void: _load_workshop(_workshop_url.text))
	_load_link.theme_type_variation = &"AccentButton"
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 16)
	content.add_child(columns)
	_build_preview(columns)

	var controls := VBoxContainer.new()
	controls.custom_minimum_size.x = 290
	controls.add_theme_constant_override("separation", 8)
	columns.add_child(controls)
	_title = Label.new()
	_title.theme_type_variation = &"AccentLabel"
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	controls.add_child(_title)
	_model_picker = OptionButton.new()
	_model_picker.fit_to_longest_item = false
	_model_picker.custom_minimum_size.y = 34
	_model_picker.get_popup().max_size.y = 340
	_model_picker.item_selected.connect(_select_workshop_model)
	controls.add_child(_model_picker)
	_variant_scroll = ScrollContainer.new()
	_variant_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_variant_scroll.custom_minimum_size.y = 88
	controls.add_child(_variant_scroll)
	_variants = VBoxContainer.new()
	_variants.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_variant_scroll.add_child(_variants)
	_preview_model = _button(controls, "Preview model", _preview_workshop_model)
	_open_steam = _button(controls, "Open in Steam", func() -> void: Workshop.open_in_steam(_steam_id))
	controls.add_child(HSeparator.new())
	_wear = _button(controls, "Use this model", _wear_model)
	_wear.theme_type_variation = &"AccentButton"
	_default = _button(controls, "Use mannequin", _use_default)
	var preview_actions := HBoxContainer.new()
	controls.add_child(preview_actions)
	_rotate = _button(preview_actions, "Rotate 90°", _rotate_preview)
	_export = _button(preview_actions, "Save GLB…", _open_export)
	var local_actions := HBoxContainer.new()
	controls.add_child(local_actions)
	_choose = _button(local_actions, "Open file…", func() -> void: _files.popup_centered_ratio(0.78))
	_choose_blender = _button(local_actions, "Blender location…", func() -> void: _blender_file.popup_centered_ratio(0.78))
	var footer := HBoxContainer.new()
	content.add_child(footer)
	_status = Label.new()
	_status.custom_minimum_size.y = 43
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.theme_type_variation = &"MutedLabel"
	footer.add_child(_status)
	_button(footer, "Back", dismiss)

	_files = _file_dialog("Choose a player model", FileDialog.FILE_MODE_OPEN_FILE,
			PackedStringArray(["*.mdl,*.glb,*.gma ; Player models and addons", "*.mdl ; Source model", "*.glb ; Binary glTF", "*.gma ; Garry’s Mod addon"]))
	_files.file_selected.connect(_load_file)
	_blender_file = _file_dialog("Choose the Blender executable", FileDialog.FILE_MODE_OPEN_FILE, PackedStringArray())
	_blender_file.file_selected.connect(_set_blender)
	_export_file = _file_dialog("Save converted GLB", FileDialog.FILE_MODE_SAVE_FILE, PackedStringArray(["*.glb ; Binary glTF"]))
	_export_file.file_selected.connect(_save_glb)
	_large_model = ConfirmationDialog.new()
	_large_model.title = "Large player model"
	_large_model.ok_button_text = "Do it anyway"
	_large_model.dialog_autowrap = true
	_large_model.exclusive = true
	_large_model.theme = INTERFACE_THEME
	_large_model.confirmed.connect(_equip_preview)
	add_child(_large_model)
	_update_controls()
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
	_workshop_url.grab_focus()


func dismiss(notify := true) -> void:
	if visible:
		_large_model.hide()
		hide()
		set_process(false)
		_dragging = false
		if notify:
			closed.emit()


func _input(event: InputEvent) -> void:
	if not visible or not event is InputEventKey or not event.pressed or event.echo or event.keycode != KEY_ESCAPE:
		return
	if _files.visible or _blender_file.visible or _export_file.visible or _large_model.visible:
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


func _load_workshop(value: String) -> void:
	if _busy or _sharing:
		return
	_busy = true
	_reset_workshop_choices()
	_update_controls()
	var entry := await _workshop.fetch(value)
	if entry.has("error"):
		_steam_id = entry.get("id", "")
		_status.text = entry.error
	elif entry.has("collection"):
		_collection = true
		_fill_model_picker(entry.collection)
		_status.text = "Choose an addon from %s." % entry.title if not _choices.is_empty() else "No Garry’s Mod addons found in this collection."
	else:
		await _inspect_addon(entry)
	_busy = false
	_update_controls()


func _inspect_addon(entry: Dictionary) -> void:
	var result := await _converter.inspect_workshop(entry, _blender)
	if result.has("error"):
		_status.text = result.error
		return
	_workshop_entry = entry
	_roots = PackedStringArray(result.get("roots", []))
	_missing = Array(entry.get("unavailable", [])) + result.get("warnings", [])
	_fill_model_picker(result.get("models", []))
	if _choices.is_empty():
		_status.text = "This addon contains no supported humanoid player models."
	elif _choices.size() == 1:
		await _convert_selected()
	else:
		_status.text = "%d models in %s. Choose one to preview." % [_choices.size(), entry.title]
		if not _missing.is_empty():
			_status.text += " Some required addons are unavailable."


func _reset_workshop_choices() -> void:
	_steam_id = ""
	_collection = false
	_workshop_entry = {}
	_roots.clear()
	_missing.clear()
	_fill_model_picker([])


func _fill_model_picker(choices: Array) -> void:
	_choices = choices
	_model_picker.clear()
	for choice: Dictionary in choices:
		_model_picker.add_item(str(choice.label))
		if choice.has("file"):
			_model_picker.set_item_tooltip(_model_picker.item_count - 1, choice.file)
	if not choices.is_empty():
		_model_picker.select(0)
	_select_workshop_model(_model_picker.selected)


func _select_workshop_model(index: int) -> void:
	for child in _variants.get_children():
		_variants.remove_child(child)
		child.queue_free()
	_skin_picker = null
	_bodygroup_pickers.clear()
	if not _collection and index >= 0:
		var choice: Dictionary = _choices[index]
		var skin_count := int(choice.get("skins", 1))
		if skin_count > 1:
			var skins := PackedStringArray()
			for skin in skin_count:
				skins.append(str(skin + 1))
			_skin_picker = _variant_picker("Skin", skins)
		for part: Dictionary in choice.get("bodygroups", []):
			_bodygroup_pickers[part.name] = _variant_picker(part.name.capitalize(), PackedStringArray(part.choices))
	_update_controls()


func _variant_picker(caption: String, values: PackedStringArray) -> OptionButton:
	var row := HBoxContainer.new()
	_variants.add_child(row)
	var label := Label.new()
	label.text = caption
	label.custom_minimum_size.x = 94
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(label)
	var picker := OptionButton.new()
	picker.fit_to_longest_item = false
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picker.get_popup().max_size.y = 292
	for value in values:
		picker.add_item(value)
	row.add_child(picker)
	return picker


func _preview_workshop_model() -> void:
	if _busy or _sharing or _model_picker.selected < 0:
		return
	if _collection:
		var id: String = _choices[_model_picker.selected].id
		_workshop_url.text = Workshop.COMMUNITY + id
		await _load_workshop(_workshop_url.text)
		return
	_busy = true
	_update_controls()
	await _convert_selected()
	_busy = false
	_update_controls()


func _convert_selected() -> void:
	var choice: Dictionary = _choices[_model_picker.selected]
	var groups := {}
	for name in _bodygroup_pickers:
		groups[name] = _bodygroup_pickers[name].selected
	var skin := _skin_picker.selected if _skin_picker else 0
	var result := await _converter.convert(choice.path, _blender, _roots,
		_workshop_entry.get("mounts", PackedStringArray()), skin, groups)
	if _show_conversion(result, choice.label) and not _missing.is_empty():
		_status.text = "Preview ready. Some required addons are unavailable."


func _show_conversion(result: Dictionary, label: String) -> bool:
	if result.has("data"):
		return _preview_data(result.data, label, 0)
	_status.text = result.error
	return false


func _load_file(path: String) -> void:
	if _busy or _sharing:
		return
	_busy = true
	_reset_workshop_choices()
	_update_controls()
	var label := path.get_file().get_basename()
	match path.get_extension().to_lower():
		"gma":
			await _inspect_addon({"primary": path, "title": label, "mounts": Workshop.installed_game_content()})
		"mdl":
			var result := await _converter.convert(path, _blender, PackedStringArray(), Workshop.installed_game_content())
			_show_conversion(result, label)
		_:
			var file := FileAccess.open(path, FileAccess.READ)
			if file:
				_preview_data(file.get_buffer(file.get_length()), label, 0)
			else:
				_status.text = Model.FILE_ERROR
	_busy = false
	_update_controls()


func _set_blender(path: String) -> void:
	_blender = path
	_config.set_value("tools", "blender", path)
	_config.save(PREFERENCES)
	_status.text = "Blender location saved."


func _load_saved() -> void:
	_saved_loaded = true
	if not FileAccess.file_exists(SAVED_MODEL):
		return
	if _preview_data(FileAccess.get_file_as_bytes(SAVED_MODEL), str(_config.get_value("model", "label", "Player model")),
			clampi(int(_config.get_value("model", "turn", 0)), 0, 3)):
		_saved_rig = _asset


func saved_avatar() -> Dictionary:
	if not _config.get_value("model", "enabled", false):
		return {}
	if not _saved_loaded:
		_load_saved()
	if _saved_rig.is_empty():
		return {}
	return {"rig": _saved_rig, "turn": int(_config.get_value("model", "turn", 0))}


func _preview_data(data: PackedByteArray, label: String, turn: int) -> bool:
	var asset := Model.parse(data)
	if asset.has("error"):
		_status.text = asset.error
		return false
	_data = data
	_asset = asset
	_name = label.left(48)
	_turn = turn
	_pivot.rotation.y = -0.20
	_status.text = ""
	if visible:
		_show_preview()
	_update_controls()
	return true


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
	if _data.size() > LARGE_MODEL_BYTES:
		_large_model.dialog_text = "%s is %.1f MB. It may take longer for everyone in the match to download and load." % [_name, _data.size() / 1_000_000.0]
		_large_model.popup_centered(Vector2i(400, 130))
		_large_model.get_cancel_button().grab_focus()
		return
	_equip_preview()


func _equip_preview() -> void:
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
	_saved_rig = _asset
	_saved_loaded = true
	saved_model_changed.emit()


func _use_default() -> void:
	_config.set_value("model", "enabled", false)
	_config.save(PREFERENCES)
	if in_game:
		props.request_default_avatar()
	saved_model_changed.emit()
	_status.text = "Mannequin selected."


func _open_export() -> void:
	_export_file.current_file = _name.validate_filename() + ".glb"
	_export_file.popup_centered_ratio(0.78)


func _save_glb(path: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	_status.text = "GLB saved." if file and file.store_buffer(_data) else "The game could not save the GLB."


func _update_controls() -> void:
	_title.text = "Mannequin" if _asset.is_empty() else _name
	var locked := _busy or _sharing
	_workshop_url.editable = not locked
	_load_link.disabled = locked
	_open_steam.visible = not _steam_id.is_empty()
	_open_steam.disabled = locked
	_model_picker.visible = not _choices.is_empty()
	_model_picker.disabled = locked
	_variant_scroll.visible = _variants.get_child_count() > 0
	if _skin_picker:
		_skin_picker.disabled = locked
	for picker: OptionButton in _bodygroup_pickers.values():
		picker.disabled = locked
	_preview_model.visible = not _choices.is_empty()
	_preview_model.disabled = locked or _model_picker.selected < 0
	_preview_model.text = "Open selected addon" if _collection else "Preview model"
	_choose.disabled = locked
	_choose_blender.disabled = locked
	_rotate.disabled = _asset.is_empty() or locked
	_wear.disabled = _asset.is_empty() or locked
	_default.disabled = locked
	_export.disabled = _asset.is_empty() or locked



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
