extends CenterContainer

const MenuMotion := preload("res://scripts/ui/menu_motion.gd")

signal confirmed(rules: Dictionary)
signal canceled

const Rules := preload("res://scripts/network/session_rules.gd")
var _checks := {}
@onready var _hour: SpinBox = %Hour
@onready var _hour_label: Label = %HourLabel
var _labels := {}
@onready var _map: Label = %Map
@onready var _submit: Button = %Submit
var _map_id := "range"


func _ready() -> void:
	var grid: GridContainer = %SettingsGrid
	%Back.pressed.connect(canceled.emit)
	_submit.pressed.connect(_submit_settings)
	for key: String in Rules.TOGGLES:
		var check := CheckButton.new()
		_labels[key] = _add_row(grid, Rules.TOGGLES[key], check)
		_checks[key] = check

	hide()


func open(rules: Dictionary, offline := false) -> void:
	_map_id = rules.map
	_map.text = Rules.MAPS[_map_id]
	_hour.value = rules.hour
	var outdoor := not Rules.INDOOR_MAPS.has(_map_id)
	_hour.visible = outdoor
	_hour_label.visible = outdoor
	_submit.text = "Start offline game" if offline else "Start server"
	_labels["cheats"].text = "Enable cheats" if offline else Rules.TOGGLES.cheats
	for key in _checks:
		var shown: bool = (key != "cycle" or outdoor) and (not offline or key not in ["guest_spawn", "guest_clear", "pvp"])
		_labels[key].visible = shown
		_checks[key].visible = shown
		_checks[key].button_pressed = rules[key]
	if not outdoor:
		_checks["cycle"].button_pressed = false
	show()
	MenuMotion.expand($PanelContainer)
	_submit.grab_focus()


func _submit_settings() -> void:
	var rules := {"map": _map_id, "hour": _hour.value}
	for key in _checks:
		rules[key] = _checks[key].button_pressed
	confirmed.emit(rules)


func _unhandled_key_input(event: InputEvent) -> void:
	if visible and event.is_pressed() and event.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		canceled.emit()


func _add_row(grid: GridContainer, caption: String, field: Control) -> Label:
	var label := Label.new()
	label.text = caption
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(label)
	field.accessibility_name = caption
	grid.add_child(field)
	return label
