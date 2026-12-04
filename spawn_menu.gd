extends CanvasLayer

## Hold Q to open the spawn menu (like Garry's Mod), click something to spawn it
## where you're aiming, let go of Q to close it. A quick tap of Q keeps it open
## until you tap Q again. You can still walk while it's open.

signal spawn_requested(kind: String, bomb_settings: Vector2)
signal import_requested(restore_mouse: int)
signal cached_model_requested(model_id: String)
signal clear_requested

const ITEMS := [
	["Ragdoll Dummy", "ragdoll"],
	["Sparring Bot", "sparring_bot"],
	["Crate", "crate"],
	["Resize Cube", "resize_cube"],
	["Ball", "ball"],
	["Car", "car"],
	["Donut (HD)", "donut"],
	["Bomb", "bomb"],
	["Gravity Gun", "pickup_gravity"],
	["Launcher", "pickup_launcher"],
	["Remover", "pickup_remover"],
	["Cube Resizer", "pickup_resizer"],
	["Welder", "pickup_welder"],
]

const InterfaceTheme := preload("res://interface_theme.tres")

var settings # shared settings object, handed to us by main.gd
var in_game := false # main.gd sets this

const BUTTON_HEIGHT := 30
const FONT_SIZE := 14

var _panel_root: PanelContainer
var _bomb_options: VBoxContainer
var _cached_models: MenuButton
var _mouse_was_captured := false
var _last_cursor := Vector2.INF
var _opened_at_msec := 0
var _open_tween: Tween


# A slim panel on the left edge, so you can still see what's in front of you.
# Each section folds up when you click its heading.
func _ready() -> void:
	layer = 5 # above the HUD, below the pause menu
	var column := VBoxContainer.new() # keeps the panel vertically centered as it folds
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	column.offset_left = 16
	add_child(column)
	_panel_root = PanelContainer.new()
	_panel_root.theme = InterfaceTheme
	column.add_child(_panel_root)

	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(236, 0)
	box.add_theme_constant_override("separation", 6)
	_panel_root.add_child(box)

	var title := Label.new()
	title.text = "Spawn"
	title.theme_type_variation = &"TechnicalLabel"
	title.add_theme_font_size_override("font_size", 20)
	box.add_child(title)

	_add_section(box, "Things", ITEMS.filter(func(item: Array) -> bool: return not item[1].begins_with("pickup_")))
	_add_section(box, "Tools", ITEMS.filter(func(item: Array) -> bool: return item[1].begins_with("pickup_")))
	_add_section(box, "Blasters", [
		["Pulse Blaster", "pickup_pulse"], ["Scatter Blaster", "pickup_scatter"], ["Repeater", "pickup_repeater"],
	], false)

	var custom_bomb := _small_button("Custom Bomb…")
	box.add_child(custom_bomb)
	_bomb_options = VBoxContainer.new()
	box.add_child(_bomb_options)
	_bomb_options.hide()
	custom_bomb.pressed.connect(func() -> void: _bomb_options.visible = not _bomb_options.visible)
	var fields := GridContainer.new()
	fields.columns = 2
	_bomb_options.add_child(fields)
	var radius := _bomb_field(fields, "Blast radius", 24, "m", 0.1)
	var speed := _bomb_field(fields, "Launch speed", 90, "m/s")
	var confirmed := _small_button("Spawn Custom Bomb")
	confirmed.pressed.connect(func() -> void: spawn_requested.emit("bomb", Vector2(radius.value, speed.value)))
	_bomb_options.add_child(confirmed)

	var import_button := _small_button("Import OBJ…")
	import_button.pressed.connect(func() -> void:
		var restore := Input.MOUSE_MODE_CAPTURED if _mouse_was_captured else Input.MOUSE_MODE_VISIBLE
		close(false)
		import_requested.emit(restore)
	)
	box.add_child(import_button)

	_cached_models = MenuButton.new()
	_cached_models.text = "Session models"
	_cached_models.custom_minimum_size.y = BUTTON_HEIGHT
	_cached_models.hide()
	_cached_models.get_popup().index_pressed.connect(func(index: int) -> void:
		cached_model_requested.emit(_cached_models.get_popup().get_item_metadata(index)))
	box.add_child(_cached_models)

	var clear_button := _small_button("Clear all")
	clear_button.modulate.a = 0.75
	clear_button.pressed.connect(clear_requested.emit)
	box.add_child(clear_button)

	visible = false


func add_cached_model(model_id: String, label: String) -> void:
	var list := _cached_models.get_popup()
	list.add_item(label)
	list.set_item_metadata(list.item_count - 1, model_id)
	_cached_models.show()


func clear_cached_models() -> void:
	_cached_models.get_popup().clear()
	_cached_models.hide()


func _add_section(box: VBoxContainer, heading_text: String, items: Array, expanded := true) -> void:
	var heading := _small_button("")
	heading.theme_type_variation = &"MenuAction"
	heading.alignment = HORIZONTAL_ALIGNMENT_LEFT
	heading.add_theme_color_override("font_color", Color(0.99, 0.73, 0.38))
	box.add_child(heading)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 4)
	grid.add_theme_constant_override("v_separation", 4)
	box.add_child(grid)
	grid.visible = expanded
	for item in items:
		var button := _small_button(item[0])
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.pressed.connect(spawn_requested.emit.bind(item[1], Vector2.ZERO))
		grid.add_child(button)
	var label_heading := func() -> void:
		heading.text = ("▾  " if grid.visible else "▸  ") + heading_text
	heading.pressed.connect(func() -> void:
		grid.visible = not grid.visible
		label_heading.call()
	)
	label_heading.call()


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


func _small_button(text: String) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size.y = BUTTON_HEIGHT
	button.add_theme_font_size_override("font_size", FONT_SIZE)
	button.focus_mode = Control.FOCUS_NONE
	return button


func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or key.echo:
		return
	if key.physical_keycode != KEY_Q and key.keycode != KEY_Q:
		return
	if key.pressed:
		if visible:
			close() # second tap
		elif in_game and not settings.menu_open:
			open()
			_opened_at_msec = Time.get_ticks_msec()
	elif visible and not _bomb_options.visible and not _cached_models.get_popup().visible and Time.get_ticks_msec() - _opened_at_msec > 300:
		close() # Q was held down (Garry's Mod style), so letting go closes it


func _process(_delta: float) -> void:
	# The pause menu (Esc) or leaving the game closes this menu.
	if visible and (settings.menu_open or not in_game):
		close()


func open() -> void:
	visible = true
	if _open_tween:
		_open_tween.kill()
	_panel_root.modulate.a = 0.0
	_open_tween = create_tween()
	_open_tween.tween_property(_panel_root, "modulate:a", 1.0, 0.12)
	settings.spawn_menu_open = true
	_mouse_was_captured = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if _last_cursor != Vector2.INF:
		get_viewport().warp_mouse(_last_cursor.clamp(Vector2.ZERO, get_viewport().get_visible_rect().size - Vector2.ONE))
	elif _mouse_was_captured:
		get_viewport().warp_mouse(_panel_root.get_global_rect().get_center())


func close(restore_mouse := true) -> void:
	_bomb_options.hide()
	_last_cursor = get_viewport().get_mouse_position()
	visible = false
	settings.spawn_menu_open = false
	if restore_mouse and _mouse_was_captured and in_game and not settings.menu_open:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
