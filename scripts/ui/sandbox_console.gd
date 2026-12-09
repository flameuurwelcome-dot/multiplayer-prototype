extends CanvasLayer

const MenuMotion := preload("res://scripts/ui/menu_motion.gd")

signal action_requested(command: String)

var settings
var in_game := false
var cheats_enabled := false
@onready var _cheats: HBoxContainer = %Cheats
@onready var _output: RichTextLabel = %Output
@onready var _entry: LineEdit = %Entry
var _previous_mouse := Input.MOUSE_MODE_VISIBLE
var _last_command := ""


func _ready() -> void:
	%Noon.pressed.connect(_submit.bind("time 12"))
	%Midnight.pressed.connect(_submit.bind("time 0"))
	%GiveTools.pressed.connect(_submit.bind("give"))
	%ClearProps.pressed.connect(_submit.bind("clear"))
	_entry.text_submitted.connect(_submit)
	_entry.gui_input.connect(_on_entry_input)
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
	MenuMotion.expand($CenterContainer/PanelContainer)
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
