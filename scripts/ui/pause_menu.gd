extends CanvasLayer

## The Esc menu (Resume / Respawn / Settings / Controls / Leave / Quit), the Settings
## screen and the Controls screen.
## Multiplayer games can't really pause, so the world keeps running underneath;
## your own player just stops listening to your keys while the menu is open.

signal leave_requested
signal respawn_requested
signal photo_requested
signal pose_selected(pose: StringName)
signal lobby_settings_closed
signal avatar_requested(from_settings: bool)

const Settings := preload("res://scripts/ui/settings.gd")
const PlayerMotion := preload("res://scripts/player/player_motion.gd")
const MenuMotion := preload("res://scripts/ui/menu_motion.gd")
const DaylightBake := preload("res://scripts/world/daylight_bake.gd")

var settings # the shared settings object, handed to us by main.gd
var in_game := false # main.gd sets this; Esc only opens the menu during a game

@onready var backdrop: ColorRect = %Backdrop
@onready var pause_root: Control = %PauseRoot
@onready var settings_root: Control = %SettingsRoot
@onready var controls_root: Control = %ControlsRoot
@onready var controls_back: Button = %ControlsBack
@onready var graphics_root: Control = %GraphicsRoot
@onready var graphics_done: Button = %GraphicsDone
@onready var credits_root: Control = %CreditsRoot
@onready var poses_root: Control = %PosesRoot
var _pose_buttons := {}
var _pose_mouse: Input.MouseMode
var _pose_previous_menu := false
var _preset_buttons := {} # preset name -> Button
@onready var _preset_note: Label = %PresetNote
var _graphics_widgets := {} # setting -> [control, option row from Settings.OPTIONS]
var _daylight: DaylightBake
var _daylight_row: VBoxContainer
var _daylight_button: Button
var _daylight_status: Label
@onready var match_connection: Label = %MatchConnection # room code / how to join, shown at the top of the pause menu
@onready var match_players: Label = %MatchPlayers
var settings_opened_from_main_menu := false
@onready var resume_button: Button = %ResumeButton

# Settings widgets (kept so we can show the current values when the screen opens)
@onready var camera_choice: OptionButton = %CameraChoice
@onready var sensitivity_field: SpinBox = %SensitivityField
@onready var invert_y_box: CheckButton = %InvertYBox
@onready var steering_limit_box: CheckButton = %SteeringLimitBox
@onready var fov_field: SpinBox = %FovField


func _ready() -> void:
	resume_button.pressed.connect(resume)
	%Respawn.pressed.connect(respawn_requested.emit)
	%PhotoMode.pressed.connect(photo_requested.emit)
	%PausePlayerModel.pressed.connect(avatar_requested.emit.bind(false))
	%Settings.pressed.connect(_on_settings_pressed)
	%Controls.pressed.connect(_open_controls)
	%LeaveGame.pressed.connect(_on_leave_pressed)
	%Quit.pressed.connect(_on_quit_pressed)
	%Credits.pressed.connect(_open_credits)
	controls_back.pressed.connect(open_pause)
	credits_root.get_node("TextureRect").gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed:
			open_pause()
	)
	camera_choice.item_selected.connect(_on_camera_selected)
	sensitivity_field.value_changed.connect(_on_sensitivity_changed)
	invert_y_box.toggled.connect(_on_invert_y_toggled)
	steering_limit_box.toggled.connect(_on_steering_limit_toggled)
	fov_field.value_changed.connect(_on_fov_changed)
	%GraphicsAndDisplay.pressed.connect(_open_graphics)
	%SettingsPlayerModel.pressed.connect(avatar_requested.emit.bind(true))
	%Reset.pressed.connect(_on_reset_pressed)
	%Done.pressed.connect(_close_settings)
	graphics_done.pressed.connect(_close_graphics)
	%PosesDone.pressed.connect(close_poses)
	_populate_graphics()
	_populate_poses()
	close_all()


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo or key.keycode != KEY_ESCAPE:
		return
	if poses_root.visible:
		close_poses()
	elif graphics_root.visible:
		_close_graphics()
	elif settings_root.visible:
		_close_settings()
	elif controls_root.visible or credits_root.visible:
		open_pause()
	elif pause_root.visible:
		resume()
	elif in_game:
		open_pause()
	else:
		return
	get_viewport().set_input_as_handled()


# ---------------------------------------------------------------------------
# Opening and closing
# ---------------------------------------------------------------------------

func open_pause() -> void:
	settings.menu_open = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	backdrop.visible = true
	_reveal(pause_root)
	settings_root.visible = false
	controls_root.hide()
	graphics_root.hide()
	credits_root.hide()
	resume_button.grab_focus()


func resume() -> void:
	close_all()
	if in_game:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func close_all() -> void:
	if settings:
		settings.menu_open = false
	backdrop.visible = false
	pause_root.visible = false
	settings_root.visible = false
	controls_root.hide()
	graphics_root.hide()
	credits_root.hide()
	poses_root.hide()


func open_settings(from_main_menu: bool) -> void:
	settings_opened_from_main_menu = from_main_menu
	settings.menu_open = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_show_current_values()
	backdrop.visible = true
	pause_root.visible = false
	_reveal(settings_root)
	camera_choice.grab_focus()


# Shows one screen and hides all the others.
func _reveal(screen: Control) -> void:
	for other in [pause_root, settings_root, controls_root, graphics_root, credits_root, poses_root]:
		if other != screen:
			other.hide()
	screen.show()
	var origin := Vector2(0.0, 0.5) if screen == pause_root else Vector2(0.5, 0.5)
	MenuMotion.expand(screen.get_child(0), origin)


func _close_settings() -> void:
	if settings_opened_from_main_menu:
		close_all()
		lobby_settings_closed.emit()
	else:
		open_pause()


# ---------------------------------------------------------------------------
# Pause screen
# ---------------------------------------------------------------------------

func _open_controls() -> void:
	pause_root.hide()
	_reveal(controls_root)
	controls_back.grab_focus()


func _on_settings_pressed() -> void:
	open_settings(false)


func _on_leave_pressed() -> void:
	leave_requested.emit()


func _on_quit_pressed() -> void:
	get_tree().quit()


# ---------------------------------------------------------------------------
# Settings screen
# ---------------------------------------------------------------------------

func _on_camera_selected(index: int) -> void:
	settings.camera_first_person = index == 1
	_settings_changed()


func _on_sensitivity_changed(value: float) -> void:
	settings.mouse_sensitivity = value
	_settings_changed()


func _on_invert_y_toggled(on: bool) -> void:
	settings.invert_y = on
	_settings_changed()


func _on_steering_limit_toggled(on: bool) -> void:
	settings.steering_limit = on
	_settings_changed()


func _on_fov_changed(value: float) -> void:
	settings.fov = value
	_settings_changed()


func _on_reset_pressed() -> void:
	settings.reset_to_defaults()
	_settings_changed()
	_show_current_values()


func _settings_changed() -> void:
	settings.save()
	settings.apply_display()
	settings.apply_graphics(get_viewport())


# ---------------------------------------------------------------------------
# Graphics screen: presets on top, then every option (built from Settings.OPTIONS)
# ---------------------------------------------------------------------------

func _open_graphics() -> void:
	settings_root.hide()
	_show_graphics_values()
	if is_instance_valid(_daylight):
		_daylight.changed.disconnect(_show_daylight)
	_daylight = get_tree().get_first_node_in_group("daylight_bake") if in_game else null
	if _daylight:
		_daylight.changed.connect(_show_daylight)
	_show_daylight()
	_reveal(graphics_root)
	graphics_done.grab_focus()


func _close_graphics() -> void:
	graphics_root.hide()
	_reveal(settings_root)


func _populate_graphics() -> void:
	var presets: HBoxContainer = %PresetButtons
	for preset in Settings.PRESETS:
		var button := _add_button(presets, preset, _on_preset_pressed.bind(preset))
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_preset_buttons[preset] = button
	var list: VBoxContainer = %GraphicsOptions
	for section in Settings.OPTIONS:
		var heading := Label.new()
		heading.text = section[0]
		heading.theme_type_variation = &"DisplayLabel"
		heading.add_theme_font_size_override("font_size", 23)
		list.add_child(heading)
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override("h_separation", 18)
		grid.add_theme_constant_override("v_separation", 6)
		list.add_child(grid)
		for option in section[1]:
			_add_graphics_row(grid, option)
		if section[0] == "Lighting":
			_daylight_row = VBoxContainer.new()
			list.add_child(_daylight_row)
			_daylight_button = _add_button(_daylight_row, "Bake current lighting", _toggle_daylight)
			_daylight_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			_daylight_status = Label.new()
			_daylight_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			_daylight_status.theme_type_variation = &"MutedLabel"
			_daylight_row.add_child(_daylight_status)
			_daylight_row.hide()
	_add_secret_row(list)


func _toggle_daylight() -> void:
	if not is_instance_valid(_daylight):
		return
	if _daylight.busy or _daylight.baked:
		_daylight.restore()
	else:
		_daylight.bake()


func _show_daylight() -> void:
	_daylight_row.visible = is_instance_valid(_daylight) and _daylight.available()
	if not _daylight_row.visible:
		return
	_daylight_button.text = "Cancel bake" if _daylight.busy else (
		"Restore live lighting" if _daylight.baked else _daylight.action_label())
	_daylight_button.disabled = not (_daylight.can_bake() or _daylight.busy or _daylight.baked)
	_daylight_status.text = _daylight.status
	if _daylight_status.text.is_empty() and _daylight_button.disabled:
		_daylight_status.text = "Set a fixed time in the session to bake."
	_daylight_status.visible = not _daylight_status.text.is_empty()


func _add_graphics_row(grid: GridContainer, option: Array) -> void:
	var setting: String = option[0]
	var kind = option[2] if option.size() > 2 else null
	var control: Control
	if kind == null:
		var switch := CheckButton.new()
		if setting == "auto_exposure" and RenderingServer.get_current_rendering_method() != &"forward_plus":
			switch.disabled = true
			switch.tooltip_text = "Auto exposure requires Forward+."
		switch.toggled.connect(func(on: bool) -> void: _graphics_changed(setting, on))
		control = switch
	elif kind is Vector3:
		var field := _number(option[1], kind, func(value: float) -> void: _graphics_changed(setting, value))
		field.suffix = option[3]
		control = field
	else:
		var choice := OptionButton.new()
		var labels: Array = kind.keys() if kind is Dictionary else kind
		for label in labels:
			choice.add_item(label)
		choice.item_selected.connect(func(index: int) -> void:
			_graphics_changed(setting, kind.values()[index] if kind is Dictionary else index))
		control = choice
	_graphics_widgets[setting] = [control, option]
	_add_row(grid, option[1], control)


# The secret: a nearly invisible switch below everything else that only shows up when
# the mouse is over it. It turns your player into a protogen (everyone sees it).
func _add_secret_row(list: VBoxContainer) -> void:
	var spacer := Control.new()
	spacer.custom_minimum_size.y = 40 # tucked away below the last option
	list.add_child(spacer)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 18)
	grid.modulate.a = 0.06
	list.add_child(grid)
	_add_graphics_row(grid, ["protogen", "Protogen mode"])
	var fade := [null]
	var reveal := func(alpha: float) -> void:
		if fade[0]:
			fade[0].kill()
		fade[0] = grid.create_tween()
		fade[0].tween_property(grid, "modulate:a", alpha, 0.2)
	for control in [grid] + grid.get_children():
		control.mouse_entered.connect(reveal.bind(1.0))
		control.mouse_exited.connect(reveal.bind(0.06))


func _graphics_changed(setting: String, value) -> void:
	settings.set(setting, value)
	if Settings.is_preset_setting(setting):
		settings.graphics_preset = "Custom"
	_settings_changed()
	_show_graphics_values()


func _on_preset_pressed(preset: String) -> void:
	settings.apply_preset(preset)
	_settings_changed()
	_show_graphics_values()


func _show_graphics_values() -> void:
	for preset in _preset_buttons:
		_preset_buttons[preset].theme_type_variation = &"AccentButton" if preset == settings.graphics_preset else &""
	_preset_note.visible = settings.graphics_preset == "Custom"
	for setting in _graphics_widgets:
		var control: Control = _graphics_widgets[setting][0]
		var option: Array = _graphics_widgets[setting][1]
		var value = settings.get(setting)
		if control is CheckButton:
			control.set_pressed_no_signal(value)
		elif control is OptionButton:
			var kind = option[2]
			control.select(maxi(kind.values().find(value), 0) if kind is Dictionary else int(value))
		elif control is SpinBox:
			control.set_value_no_signal(value)


# ---------------------------------------------------------------------------
# Credits screen
# ---------------------------------------------------------------------------

func _open_credits() -> void:
	_reveal(credits_root)


# Just the picture. Click it (or press Esc) to go back.
func _show_current_values() -> void:
	camera_choice.select(1 if settings.camera_first_person else 0)
	sensitivity_field.set_value_no_signal(settings.mouse_sensitivity)
	invert_y_box.set_pressed_no_signal(settings.invert_y)
	steering_limit_box.set_pressed_no_signal(settings.steering_limit)
	fov_field.set_value_no_signal(settings.fov)


func _populate_poses() -> void:
	var grid: GridContainer = %PoseButtons
	var labels := {&"": "Clear pose"}
	labels.merge(PlayerMotion.STATIC_POSES)
	for pose: StringName in labels:
		var button := _add_button(grid, labels[pose], _select_pose.bind(pose))
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_pose_buttons[pose] = button


func open_poses(current_pose: StringName) -> void:
	_pose_previous_menu = settings.menu_open
	_pose_mouse = Input.mouse_mode
	settings.menu_open = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_reveal(poses_root)
	_show_pose_selection(current_pose)
	_pose_buttons[current_pose].grab_focus()


func close_poses() -> void:
	poses_root.hide()
	settings.menu_open = _pose_previous_menu
	Input.mouse_mode = _pose_mouse


func _select_pose(pose: StringName) -> void:
	pose_selected.emit(pose)
	_show_pose_selection(pose)


func _show_pose_selection(pose: StringName) -> void:
	for name in _pose_buttons:
		_pose_buttons[name].theme_type_variation = &"AccentButton" if name == pose else &""


# ---------------------------------------------------------------------------
# Small UI helpers
# ---------------------------------------------------------------------------

# Fills `root` (a full-screen CenterContainer) with a panel and returns the
# vertical box inside it, already holding a title.
func _add_button(parent: Control, text: String, on_pressed: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size.y = 44
	button.pressed.connect(on_pressed)
	parent.add_child(button)
	return button


func _add_row(grid: GridContainer, label_text: String, control: Control) -> void:
	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size.y = 36
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(label)
	if control is BaseButton:
		control.accessibility_name = label_text
	control.custom_minimum_size.x = 244
	control.size_flags_horizontal = Control.SIZE_SHRINK_END
	control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	grid.add_child(control)


func _number(label: String, bounds: Vector3, changed: Callable) -> SpinBox:
	var field := SpinBox.new()
	field.accessibility_name = label
	field.min_value = bounds.x
	if is_finite(bounds.y):
		field.max_value = bounds.y
	else:
		field.allow_greater = true
	field.step = bounds.z
	field.value_changed.connect(changed)
	return field
