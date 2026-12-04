extends CanvasLayer

## Hold Q to open the spawn menu (like Garry's Mod), click something to spawn it
## where you're aiming, let go of Q to close it. A quick tap of Q keeps it open
## until you tap Q again. You can still walk while it's open.

signal spawn_requested(kind: String)
signal clear_requested

const ITEMS := [
	["Ragdoll Dummy", "ragdoll"],
	["Crate", "crate"],
	["Resize Cube", "resize_cube"],
	["Ball", "ball"],
	["Car", "car"],
	["Donut (HD)", "donut"],
	["Gravity Gun", "pickup_gravity"],
	["Launcher", "pickup_launcher"],
	["Remover", "pickup_remover"],
	["Cube Resizer", "pickup_resizer"],
]

const InterfaceTheme := preload("res://interface_theme.tres")

var settings # shared settings object, handed to us by main.gd
var in_game := false # main.gd sets this

var _panel_root: CenterContainer
var _mouse_was_captured := false
var _last_cursor := Vector2.INF
var _opened_at_msec := 0
var _open_tween: Tween


func _ready() -> void:
	layer = 5 # above the HUD, below the pause menu
	_panel_root = CenterContainer.new()
	_panel_root.theme = InterfaceTheme
	_panel_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_panel_root)
	var panel := PanelContainer.new()
	_panel_root.add_child(panel)

	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(520, 0)
	box.add_theme_constant_override("separation", 12)
	panel.add_child(box)

	var title := Label.new()
	title.text = "Spawn"
	title.theme_type_variation = &"TechnicalLabel"
	title.add_theme_font_size_override("font_size", 30)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	var hint := Label.new()
	hint.text = "Click one to drop it where you're looking"
	hint.theme_type_variation = &"MutedLabel"
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(hint)

	_add_section(box, "Things", ITEMS.filter(func(item: Array) -> bool: return not item[1].begins_with("pickup_")))
	_add_section(box, "Tools", ITEMS.filter(func(item: Array) -> bool: return item[1].begins_with("pickup_")))

	box.add_child(HSeparator.new())
	var clear_button := Button.new()
	clear_button.text = "Clear everything spawned"
	clear_button.custom_minimum_size.y = 40
	clear_button.focus_mode = Control.FOCUS_NONE
	clear_button.pressed.connect(clear_requested.emit)
	box.add_child(clear_button)

	visible = false


func _add_section(box: VBoxContainer, heading_text: String, items: Array) -> void:
	var heading := Label.new()
	heading.text = heading_text
	heading.theme_type_variation = &"AccentLabel"
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(heading)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	box.add_child(grid)
	for item in items:
		var button := Button.new()
		button.text = item[0]
		button.custom_minimum_size.y = 46
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(spawn_requested.emit.bind(item[1]))
		grid.add_child(button)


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
	elif visible and Time.get_ticks_msec() - _opened_at_msec > 300:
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
		get_viewport().warp_mouse(get_viewport().get_visible_rect().size * 0.5)


func close() -> void:
	_last_cursor = get_viewport().get_mouse_position()
	visible = false
	settings.spawn_menu_open = false
	if _mouse_was_captured and in_game and not settings.menu_open:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
