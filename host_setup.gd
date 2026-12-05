extends CenterContainer

signal confirmed(rules: Dictionary)
signal canceled

const Rules := preload("res://session_rules.gd")
var _checks := {}
var _hour: SpinBox
var _hour_label: Label
var _cycle_label: Label
var _map: Label
var _submit: Button
var _map_id := "range"


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := PanelContainer.new()
	add_child(panel)
	var body := VBoxContainer.new()
	body.custom_minimum_size.x = 410
	body.add_theme_constant_override("separation", 14)
	panel.add_child(body)

	var title := Label.new()
	title.text = "Game setup"
	title.theme_type_variation = &"TechnicalLabel"
	title.add_theme_font_size_override("font_size", 30)
	body.add_child(title)

	_map = Label.new()
	_map.theme_type_variation = &"AccentLabel"
	body.add_child(_map)
	body.add_child(HSeparator.new())

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 24)
	grid.add_theme_constant_override("v_separation", 10)
	body.add_child(grid)

	_hour = SpinBox.new()
	_hour.min_value = 0.0
	_hour.max_value = 23.75
	_hour.step = 0.25
	_hour.suffix = "h"
	_hour.custom_minimum_size.x = 115
	_hour_label = _add_row(grid, "Starting time (24-hour)", _hour)
	for key: String in Rules.TOGGLES:
		var check := CheckButton.new()
		var label := _add_row(grid, Rules.TOGGLES[key], check)
		if key == "cycle":
			_cycle_label = label
		_checks[key] = check

	body.add_child(HSeparator.new())
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	body.add_child(buttons)
	var back := Button.new()
	back.text = "Back"
	back.custom_minimum_size = Vector2(94, 40)
	back.pressed.connect(canceled.emit)
	buttons.add_child(back)
	_submit = Button.new()
	_submit.text = "Start server"
	_submit.custom_minimum_size = Vector2(154, 40)
	_submit.theme_type_variation = &"AccentButton"
	_submit.pressed.connect(_submit_settings)
	buttons.add_child(_submit)
	hide()


func open(rules: Dictionary) -> void:
	_map_id = rules.map
	_map.text = Rules.MAPS[_map_id]
	_hour.value = rules.hour
	var outdoor := not Rules.INDOOR_MAPS.has(_map_id)
	_hour.visible = outdoor
	_hour_label.visible = outdoor
	_cycle_label.visible = outdoor
	_checks["cycle"].visible = outdoor
	for key in _checks:
		_checks[key].button_pressed = rules[key]
	if not outdoor:
		_checks["cycle"].button_pressed = false
	show()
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
