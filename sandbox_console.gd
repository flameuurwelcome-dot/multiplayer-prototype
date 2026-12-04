extends CanvasLayer

signal action_requested(command: String)

const THEME := preload("res://interface_theme.tres")

var settings
var in_game := false
var cheats_enabled := false
var _cheats: HBoxContainer
var _output: RichTextLabel
var _entry: LineEdit
var _previous_mouse := Input.MOUSE_MODE_VISIBLE
var _last_command := ""


func _ready() -> void:
	layer = 13
	var backdrop := ColorRect.new()
	backdrop.color = Color(0.025, 0.03, 0.035, 0.55)
	add_child(backdrop)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var center := CenterContainer.new()
	center.theme = THEME
	add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := PanelContainer.new()
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.custom_minimum_size.x = 615
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)
	var heading := Label.new()
	heading.text = "Sandbox console"
	heading.theme_type_variation = &"TechnicalLabel"
	heading.add_theme_font_size_override("font_size", 26)
	box.add_child(heading)

	_cheats = HBoxContainer.new()
	box.add_child(_cheats)
	for action: Array in [
		["Noon", "time 12"], ["Midnight", "time 0"], ["Give tools", "give"],
		["Clear props", "clear"],
	]:
		var button := Button.new()
		button.text = action[0]
		button.pressed.connect(_submit.bind(action[1]))
		_cheats.add_child(button)

	_output = RichTextLabel.new()
	_output.accessibility_name = "Console output"
	_output.scroll_following = true
	_output.custom_minimum_size.y = 195
	box.add_child(_output)
	_entry = LineEdit.new()
	_entry.accessibility_name = "Console command"
	_entry.placeholder_text = "Type help for commands"
	_entry.text_submitted.connect(_submit)
	_entry.gui_input.connect(_on_entry_input)
	box.add_child(_entry)
	hide()


func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if not key or not key.pressed or key.echo:
		return
	if visible and (key.keycode == KEY_ESCAPE or key.physical_keycode == KEY_QUOTELEFT):
		close()
	elif key.physical_keycode == KEY_QUOTELEFT and in_game and not settings.menu_open:
		_open()
	else:
		return
	get_viewport().set_input_as_handled()


func _open() -> void:
	_previous_mouse = Input.mouse_mode
	if settings.spawn_menu_open:
		_previous_mouse = Input.MOUSE_MODE_CAPTURED
	settings.menu_open = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_cheats.visible = cheats_enabled
	show()
	_entry.grab_focus()


func close(restore_mouse := true) -> void:
	if not visible:
		return
	hide()
	settings.menu_open = false
	if restore_mouse:
		Input.mouse_mode = _previous_mouse


func reset() -> void:
	close(false)
	_output.clear()
	_entry.clear()
	_last_command = ""


func write(message: String) -> void:
	_output.add_text(message + "\n")


func _submit(command: String) -> void:
	var clean := command.strip_edges()
	if clean.is_empty():
		return
	_last_command = clean
	_entry.clear()
	write("> " + clean)
	action_requested.emit(clean)


func _on_entry_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_UP:
		_entry.text = _last_command
		_entry.caret_column = _last_command.length()
		_entry.accept_event()
