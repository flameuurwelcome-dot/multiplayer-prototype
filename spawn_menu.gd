extends CanvasLayer

## Hold Q to open the spawn menu (like Garry's Mod), click something to spawn it
## where you're aiming, let go of Q to close it. A quick tap of Q keeps it open
## until you tap Q again. You can still walk while it's open.

signal spawn_requested(kind: String)
signal clear_requested

const ITEMS := [
	["Ragdoll Dummy", "ragdoll"],
	["Crate", "crate"],
	["Ball", "ball"],
]

var settings # shared settings object, handed to us by main.gd
var in_game := false # main.gd sets this

var _panel_root: Control
var _mouse_was_captured := false
var _opened_at_msec := 0


func _ready() -> void:
	layer = 5 # above the HUD, below the pause menu
	_panel_root = CenterContainer.new()
	_panel_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel_root.mouse_filter = Control.MOUSE_FILTER_IGNORE # only the panel itself takes clicks
	add_child(_panel_root)

	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.12, 0.13, 0.15, 0.95)
	style.set_corner_radius_all(8)
	panel.add_theme_stylebox_override("panel", style)
	_panel_root.add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 20)
	panel.add_child(margin)

	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(320, 0)
	box.add_theme_constant_override("separation", 8)
	margin.add_child(box)

	var title := Label.new()
	title.text = "Spawn menu"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 24)
	box.add_child(title)

	var hint := Label.new()
	hint.text = "Click to spawn where you're aiming.\nHold Q and let go to close, or tap Q to keep it open."
	hint.modulate = Color(1, 1, 1, 0.6)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(hint)

	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	box.add_child(grid)
	for item in ITEMS:
		var button := Button.new()
		button.text = item[0]
		button.custom_minimum_size = Vector2(100, 64)
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(spawn_requested.emit.bind(item[1]))
		grid.add_child(button)

	box.add_child(HSeparator.new())
	var clear_button := Button.new()
	clear_button.text = "Remove everything"
	clear_button.focus_mode = Control.FOCUS_NONE
	clear_button.pressed.connect(clear_requested.emit)
	box.add_child(clear_button)

	visible = false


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
	settings.spawn_menu_open = true
	_mouse_was_captured = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func close() -> void:
	visible = false
	settings.spawn_menu_open = false
	if _mouse_was_captured and in_game and not settings.menu_open:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
