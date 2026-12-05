extends CanvasLayer

## Q opens the catalog. Tap to keep it open or hold and release to dismiss it.

signal spawn_requested(kind: String, bomb_settings: Vector2)
signal import_requested(restore_mouse: int)
signal cached_model_requested(model_id: String)
signal clear_requested

const Items := preload("res://items.gd")
const Guns := preload("res://guns.gd")
const Furniture := preload("res://furniture_props.gd")
const InterfaceTheme := preload("res://interface_theme.tres")

const CATALOG := {
	"Props": [["Crate", "crate"], ["Wooden Crate", "wooden_crate"], ["Cardboard Box", "cardboard_box"],
		["Resize Cube", "resize_cube"], ["Ball", "ball"], ["Football", "football"], ["Tyre", "tyre"],
		["Trash Can", "trash_can"], ["Road Barrier", "road_barrier"], ["Wet Floor Sign", "floor_sign"],
		["Donut", "donut"]],
	"Furniture": [["Wooden Table", "table"], ["Sofa", "sofa"]], # the sittable chairs are added in _ready
	"Explosives": [["Bomb", "bomb"], ["Custom Bomb…", "custom_bomb"], ["Explosive Barrel", "barrel"],
		["Propane Tank", "propane_tank"]],
	"Characters": [["Ragdoll Dummy", "ragdoll"], ["Sparring Bot", "sparring_bot"]],
	"Vehicles": [["Car", "car"]],
}
# Slot order in the baked sheet. Append new icons when rebaking with tools/bake_spawn_thumbnails.gd.
const THUMBNAILS := ["crate", "resize_cube", "ball", "donut", "bomb", "ragdoll", "sparring_bot", "car",
	"pickup_gravity", "pickup_launcher", "pickup_remover", "pickup_resizer", "pickup_welder",
	"pickup_pistol", "pickup_shotgun", "pickup_rifle", "_model",
	"chair_wood", "chair_patio", "chair_lounge", "chair_office",
	"wooden_crate", "cardboard_box", "football", "tyre", "trash_can", "road_barrier", "floor_sign",
	"table", "sofa", "barrel", "propane_tank"]
const THUMBNAIL_SIZE := Vector2i(180, 116)
const SHEET_COLUMNS := 4
const SHEET_PATH := "res://assets/spawn_thumbnails.webp"

var settings
var in_game := false
var _panel_root: PanelContainer
var _search: LineEdit
var _section: Label
var _count: Label
var _categories := {}
var _catalog: ItemList
var _empty: Label
var _bomb_options: VBoxContainer
var _session_models := {}
var _models_dirty := false
var _icons := {}
var _groups := {}
var _category := "All items"
var _mouse_was_captured := false
var _last_cursor := Vector2.INF
var _opened_at_msec := 0
var _open_tween: Tween


func _ready() -> void:
	layer = 5
	_groups = CATALOG.duplicate()
	_groups["Furniture"] = Furniture.ITEMS.keys().map(func(id: String) -> Array:
		return [Furniture.ITEMS[id].label, id]
	) + CATALOG["Furniture"]
	_groups["Tools"] = _pickups(Items.DROPPABLE)
	_groups["Weapons"] = _pickups(Guns.IDS)
	_load_icons()

	_panel_root = PanelContainer.new()
	_panel_root.theme = InterfaceTheme
	var outline := InterfaceTheme.get_stylebox("panel", "PanelContainer").duplicate() as StyleBoxFlat
	outline.content_margin_top = 18
	outline.content_margin_bottom = 18
	_panel_root.add_theme_stylebox_override("panel", outline)
	add_child(_panel_root)
	var frame := VBoxContainer.new()
	frame.add_theme_constant_override("separation", 13)
	_panel_root.add_child(frame)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 20)
	frame.add_child(header)
	var title := Label.new()
	title.text = "Spawn menu"
	title.theme_type_variation = &"TechnicalLabel"
	title.add_theme_font_size_override("font_size", 23)
	header.add_child(title)
	_search = LineEdit.new()
	_search.placeholder_text = "Search all items"
	_search.tooltip_text = "Search all items (Ctrl+F)"
	_search.clear_button_enabled = true
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.text_changed.connect(func(_value: String) -> void: _refresh_catalog())
	_search.text_submitted.connect(_submit_search)
	header.add_child(_search)
	frame.add_child(HSeparator.new())

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 14)
	frame.add_child(body)
	var rail := ScrollContainer.new()
	rail.custom_minimum_size.x = 146
	rail.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(rail)
	var categories := VBoxContainer.new()
	categories.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rail.add_child(categories)
	var group := ButtonGroup.new()
	var selected := StyleBoxFlat.new()
	selected.bg_color = Color("#35302a")
	selected.border_color = Color("#efb368")
	selected.border_width_left = 2
	selected.content_margin_left = 16
	for category: String in ["All items"] + _groups.keys() + ["Session models"]:
		var button := _button(category)
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.toggle_mode = true
		button.button_group = group
		button.theme_type_variation = &"MenuAction"
		button.add_theme_stylebox_override("pressed", selected)
		button.add_theme_color_override("font_pressed_color", Color("#ffc481"))
		button.pressed.connect(_select_category.bind(category))
		categories.add_child(button)
		_categories[category] = button
	body.add_child(VSeparator.new())

	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 8)
	body.add_child(content)
	var heading := HBoxContainer.new()
	content.add_child(heading)
	_section = Label.new()
	_section.theme_type_variation = &"TechnicalLabel"
	_section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.add_child(_section)
	_count = Label.new()
	_count.add_theme_font_size_override("font_size", 13)
	_count.modulate = Color(0.72, 0.76, 0.81)
	heading.add_child(_count)

	var browser := Control.new()
	browser.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_child(browser)
	_catalog = ItemList.new()
	_catalog.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_catalog.icon_mode = ItemList.ICON_MODE_TOP
	_catalog.fixed_icon_size = Vector2i(118, 76)
	_catalog.fixed_column_width = 148
	_catalog.max_columns = 0
	_catalog.max_text_lines = 2
	_catalog.same_column_width = true
	_catalog.add_theme_font_size_override("font_size", 14)
	_catalog.add_theme_color_override("font_color", Color("#dde1e6"))
	_catalog.add_theme_constant_override("h_separation", 6)
	_catalog.add_theme_constant_override("v_separation", 8)
	_catalog.add_theme_constant_override("icon_margin", 4)
	_catalog.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	var tile := StyleBoxFlat.new()
	tile.bg_color = Color("#373028")
	tile.border_color = Color("#a17e56")
	tile.set_border_width_all(1)
	_catalog.add_theme_stylebox_override("selected", tile)
	_catalog.add_theme_stylebox_override("selected_focus", tile)
	var hover := StyleBoxFlat.new()
	hover.bg_color = Color("#30343c")
	_catalog.add_theme_stylebox_override("hovered", hover)
	_catalog.item_clicked.connect(func(index: int, _position: Vector2, mouse_button: int) -> void:
		if mouse_button == MOUSE_BUTTON_LEFT:
			_activate(index)
	)
	browser.add_child(_catalog)
	_empty = Label.new()
	_empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_empty.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	browser.add_child(_empty)
	_build_bomb_options(browser)

	frame.add_child(HSeparator.new())
	var footer := HBoxContainer.new()
	frame.add_child(footer)
	var import_button := _button("Import OBJ…")
	import_button.pressed.connect(func() -> void:
		var restore := Input.MOUSE_MODE_CAPTURED if _mouse_was_captured else Input.MOUSE_MODE_VISIBLE
		close(false)
		import_requested.emit(restore)
	)
	footer.add_child(import_button)
	var space := Control.new()
	space.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(space)
	var clear_button := _button("Clear all")
	clear_button.tooltip_text = "Remove spawned props"
	clear_button.theme_type_variation = &"MenuAction"
	clear_button.pressed.connect(clear_requested.emit)
	footer.add_child(clear_button)

	get_viewport().size_changed.connect(_layout)
	_layout()
	_refresh_catalog()
	visible = false


func _layout() -> void:
	var screen := get_viewport().get_visible_rect().size
	var drawer := Vector2(minf(screen.x - 40, 860), minf(screen.y - 44, 566))
	_panel_root.position = Vector2(20, roundf((screen.y - drawer.y) * 0.5))
	_panel_root.size = drawer


func _pickups(ids: Array) -> Array:
	return ids.map(func(id: String) -> Array: return [Items.TOOLS[id].name, Items.PICKUP_PREFIX + id])


func _load_icons() -> void:
	if not ResourceLoader.exists(SHEET_PATH):
		return
	var sheet := load(SHEET_PATH) as Texture2D
	if sheet == null:
		return
	for index in THUMBNAILS.size():
		var icon := AtlasTexture.new()
		icon.atlas = sheet
		icon.region = Rect2(Vector2i(index % SHEET_COLUMNS, index / SHEET_COLUMNS) * THUMBNAIL_SIZE, THUMBNAIL_SIZE)
		icon.filter_clip = true
		_icons[THUMBNAILS[index]] = icon


func _select_category(category: String) -> void:
	_category = category
	_search.text = ""
	_refresh_catalog()


func _refresh_catalog() -> void:
	_models_dirty = false
	var words := _search.text.to_lower().strip_edges().split(" ", false)
	var searching := not words.is_empty()
	_catalog.clear()
	for category: String in _groups:
		if searching or category == _category or _category == "All items":
			for item: Array in _groups[category]:
				_add_match(item[0], item[1], category, words)
	if searching or _category in ["All items", "Session models"]:
		for id: String in _session_models:
			_add_match(_session_models[id], id, "Session models", words)
	for category: String in _categories:
		_categories[category].set_pressed_no_signal(not searching and category == _category)
	_bomb_options.hide()
	_catalog.show()
	_catalog.get_v_scroll_bar().value = 0
	_section.text = "Search results" if searching else _category
	_count.text = "%d items" % _catalog.item_count if _catalog.item_count != 1 else "1 item"
	_empty.visible = _catalog.item_count == 0
	_empty.text = "No matching items" if searching else "Models imported in this match appear here."


func _add_match(label: String, id: String, category: String, words: PackedStringArray) -> void:
	var imported := category == "Session models"
	var searchable := ("%s %s %s" % [label, "" if imported else id.replace("_", " "), category]).to_lower()
	for word in words:
		if not searchable.contains(word):
			return
	var art := "bomb" if id == "custom_bomb" else id
	var index := _catalog.add_item(label, _icons.get(art, _icons.get("_model")))
	_catalog.set_item_metadata(index, [id, imported])
	_catalog.set_item_tooltip(index, label if imported else "%s · %s" % [label, category])
	_catalog.set_item_custom_bg_color(index, Color("#23262c"))


func _submit_search(_term: String) -> void:
	if not _catalog.visible or _catalog.item_count == 0:
		return
	_catalog.grab_focus()
	_catalog.select(0)
	_catalog.ensure_current_is_visible()
	if _catalog.item_count == 1:
		_activate(0)


func _activate(index: int) -> void:
	var item: Array = _catalog.get_item_metadata(index)
	if item[1]:
		cached_model_requested.emit(item[0])
	elif item[0] == "custom_bomb":
		_catalog.hide()
		_bomb_options.show()
		_section.text = "Custom Bomb"
		_count.text = ""
	else:
		spawn_requested.emit(item[0], Vector2.ZERO)


func add_cached_model(model_id: String, label: String) -> void:
	_session_models[model_id] = label
	_models_dirty = true


func clear_cached_models() -> void:
	_session_models.clear()
	_models_dirty = true


func _build_bomb_options(browser: Control) -> void:
	_bomb_options = VBoxContainer.new()
	_bomb_options.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_bomb_options.add_theme_constant_override("separation", 12)
	browser.add_child(_bomb_options)
	var back := _button("Back to catalog")
	back.theme_type_variation = &"MenuAction"
	back.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	back.pressed.connect(_refresh_catalog)
	_bomb_options.add_child(back)
	var fields := GridContainer.new()
	fields.columns = 2
	_bomb_options.add_child(fields)
	var radius := _bomb_field(fields, "Blast radius", 24, "m", 0.1)
	var speed := _bomb_field(fields, "Launch speed", 90, "m/s")
	var confirm := _button("Spawn Custom Bomb")
	confirm.theme_type_variation = &"AccentButton"
	confirm.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	confirm.pressed.connect(func() -> void: spawn_requested.emit("bomb", Vector2(radius.value, speed.value)))
	_bomb_options.add_child(confirm)
	_bomb_options.hide()


func _bomb_field(fields: GridContainer, caption: String, initial: float, unit: String, minimum := 0.0) -> SpinBox:
	var label := Label.new()
	label.text = caption
	fields.add_child(label)
	var field := SpinBox.new()
	field.min_value = minimum
	field.allow_greater = true
	field.step = 0.1
	field.value = initial
	field.suffix = unit
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fields.add_child(field)
	return field


func _button(caption: String) -> Button:
	var button := Button.new()
	button.text = caption
	button.custom_minimum_size.y = 32
	button.add_theme_font_size_override("font_size", 14)
	return button


func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or key.echo:
		return
	var focus := get_viewport().gui_get_focus_owner()
	if visible and key.pressed:
		if key.ctrl_pressed and key.keycode == KEY_F:
			_search.grab_focus()
			_search.select_all()
			get_viewport().set_input_as_handled()
			return
		if focus == _catalog and key.keycode in [KEY_ENTER, KEY_KP_ENTER]:
			var selected := _catalog.get_selected_items()
			if not selected.is_empty():
				_activate(selected[0])
			get_viewport().set_input_as_handled()
			return
	if key.physical_keycode != KEY_Q and key.keycode != KEY_Q:
		return
	if visible and focus is LineEdit:
		return
	if key.pressed:
		if visible:
			close()
		elif in_game and not settings.menu_open:
			open()
	elif visible and not _bomb_options.visible and Time.get_ticks_msec() - _opened_at_msec > 300:
		close()


func _process(_delta: float) -> void:
	if visible and (settings.menu_open or not in_game):
		close()
	elif visible and _models_dirty and not _bomb_options.visible and (_category in ["All items", "Session models"] or not _search.text.is_empty()):
		_refresh_catalog()


func open() -> void:
	if visible:
		return
	visible = true
	_opened_at_msec = Time.get_ticks_msec()
	if _open_tween:
		_open_tween.kill()
	_panel_root.modulate.a = 0.0
	_panel_root.position.x = 12
	_open_tween = create_tween().set_parallel().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_open_tween.tween_property(_panel_root, "modulate:a", 1.0, 0.12)
	_open_tween.tween_property(_panel_root, "position:x", 20.0, 0.15)
	settings.spawn_menu_open = true
	if _models_dirty:
		_refresh_catalog()
	_mouse_was_captured = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if _last_cursor != Vector2.INF:
		get_viewport().warp_mouse(_last_cursor.clamp(Vector2.ZERO, get_viewport().get_visible_rect().size - Vector2.ONE))
	elif _mouse_was_captured:
		get_viewport().warp_mouse(_catalog.get_global_rect().get_center())


func close(restore_mouse := true) -> void:
	if _bomb_options.visible:
		_refresh_catalog()
	var focus := get_viewport().gui_get_focus_owner()
	if focus and _panel_root.is_ancestor_of(focus):
		focus.release_focus()
	_last_cursor = get_viewport().get_mouse_position()
	visible = false
	settings.spawn_menu_open = false
	if restore_mouse and _mouse_was_captured and in_game and not settings.menu_open:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
