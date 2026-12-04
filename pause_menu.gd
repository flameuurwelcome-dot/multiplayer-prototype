extends CanvasLayer

## The Esc menu (Resume / Settings / Leave game / Quit) and the Settings screen.
## Multiplayer games can't really pause, so the world keeps running underneath;
## your own player just stops listening to your keys while the menu is open.

signal leave_requested
signal respawn_requested
signal lobby_settings_closed

const MAX_FPS_CHOICES := [0, 60, 144, 240, 360] # 0 = unlimited
const InterfaceTheme := preload("res://interface_theme.tres")

var settings # the shared settings object, handed to us by main.gd
var in_game := false # main.gd sets this; Esc only opens the menu during a game

var backdrop: ColorRect
var pause_root: Control
var settings_root: Control
var match_root: Control
var match_tabs: TabContainer
var match_connection: Label
var match_players: Label
var match_back: Button
var settings_opened_from_main_menu := false
var resume_button: Button
var screen_tween: Tween

# Settings widgets (kept so we can show the current values when the screen opens)
var camera_choice: OptionButton
var sensitivity_slider: HSlider
var sensitivity_value: Label
var invert_y_box: CheckButton
var fov_slider: HSlider
var fov_value: Label
var fullscreen_box: CheckButton
var vsync_box: CheckButton
var max_fps_choice: OptionButton
var show_fps_box: CheckButton


func _ready() -> void:
	layer = 10 # draw on top of the HUD and main menu

	backdrop = ColorRect.new()
	backdrop.color = Color(0.03, 0.035, 0.045, 0.76)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop) # also stops clicks from reaching the game

	pause_root = _build_pause_screen()
	settings_root = _build_settings_screen()
	match_root = _build_match_screen()
	close_all()


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo or key.keycode != KEY_ESCAPE:
		return
	if settings_root.visible:
		_close_settings()
	elif match_root.visible:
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
	match_root.hide()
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
	match_root.hide()


func open_settings(from_main_menu: bool) -> void:
	settings_opened_from_main_menu = from_main_menu
	settings.menu_open = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_show_current_values()
	backdrop.visible = true
	pause_root.visible = false
	_reveal(settings_root)
	camera_choice.grab_focus()


func _reveal(screen: Control) -> void:
	if screen_tween:
		screen_tween.kill()
	screen.show()
	screen.modulate.a = 0.65
	screen_tween = create_tween()
	screen_tween.tween_property(screen, "modulate:a", 1.0, 0.13)


func _close_settings() -> void:
	if settings_opened_from_main_menu:
		close_all()
		lobby_settings_closed.emit()
	else:
		open_pause()


# ---------------------------------------------------------------------------
# Pause screen
# ---------------------------------------------------------------------------

func _build_pause_screen() -> Control:
	var root := CenterContainer.new()
	var box := _make_panel(root, "Paused", 290)
	root.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	root.position = Vector2(36, 106)
	root.reset_size()

	resume_button = _add_button(box, "Resume", resume)
	resume_button.theme_type_variation = &"AccentButton"
	_add_button(box, "Respawn", respawn_requested.emit)
	_add_button(box, "Match Info", _open_match_info)
	_add_button(box, "Settings", _on_settings_pressed)
	box.add_child(HSeparator.new())
	_add_button(box, "Leave game", _on_leave_pressed)
	_add_button(box, "Quit to desktop", _on_quit_pressed)
	return root


func _open_match_info() -> void:
	pause_root.hide()
	match_tabs.current_tab = 0
	_reveal(match_root)
	match_back.grab_focus()


func _build_match_screen() -> Control:
	var root := CenterContainer.new()
	var box := _make_panel(root, "Match Info", 430)
	match_tabs = TabContainer.new()
	match_tabs.use_hidden_tabs_for_min_size = false
	box.add_child(match_tabs)

	var session := VBoxContainer.new()
	session.name = "Session"
	session.add_theme_constant_override("separation", 8)
	match_tabs.add_child(session)

	match_connection = Label.new()
	match_connection.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	match_connection.theme_type_variation = &"AccentLabel"
	session.add_child(match_connection)

	match_players = Label.new()
	match_players.theme_type_variation = &"MutedLabel"
	session.add_child(match_players)

	var controls := GridContainer.new()
	controls.name = "Controls"
	controls.columns = 2
	controls.add_theme_constant_override("h_separation", 24)
	controls.add_theme_constant_override("v_separation", 6)
	match_tabs.add_child(controls)
	for binding in [
		["WASD", "Move"],
		["Shift / Ctrl", "Sprint / crouch"],
		["Space", "Jump"],
		["E", "Pick up tool / get in or out of car"],
		["G", "Drop the tool in your hand"],
		["Left click", "Use equipped tool"],
		["Right click", "Gravity Gun: freeze / Launcher: hold"],
		["1 - 5 / Scroll", "Switch tool"],
		["Scroll (holding)", "Adjust grab distance"],
		["In a car", "W/S drive, A/D steer, Space brake"],
		["Hold R", "Rotate held prop with mouse"],
		["Resizer + drag", "Resize an edge of a Resize Cube"],
		["R + Ctrl", "Snap rotation to 45°"],
		["Q / Z", "Spawn menu / undo your last prop"],
		["V", "Toggle VClip flight"],
		["Space / Ctrl", "Ascend / descend in flight"],
		["Shift", "Double flight speed"],
		["F5", "Switch camera"],
	]:
		var key := Label.new()
		key.text = binding[0]
		key.theme_type_variation = &"KeyLabel"
		controls.add_child(key)
		var action := Label.new()
		action.text = binding[1]
		controls.add_child(action)

	match_back = _add_button(box, "Back", open_pause)
	match_back.theme_type_variation = &"AccentButton"
	return root


func _on_settings_pressed() -> void:
	open_settings(false)


func _on_leave_pressed() -> void:
	leave_requested.emit()


func _on_quit_pressed() -> void:
	get_tree().quit()


# ---------------------------------------------------------------------------
# Settings screen
# ---------------------------------------------------------------------------

func _build_settings_screen() -> Control:
	var root := CenterContainer.new()
	var box := _make_panel(root, "Settings", 760)

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 36)
	box.add_child(columns)
	var gameplay := _add_settings_group(columns, "Gameplay")
	var display := _add_settings_group(columns, "Display")

	camera_choice = OptionButton.new()
	camera_choice.add_item("Third person")
	camera_choice.add_item("First person")
	camera_choice.item_selected.connect(_on_camera_selected)
	_add_row(gameplay, "Camera (F5)", camera_choice)

	var sens_row := _make_slider(0.1, 3.0, 0.05)
	sensitivity_slider = sens_row.get_child(0)
	sensitivity_slider.accessibility_name = "Mouse sensitivity"
	sensitivity_value = sens_row.get_child(1)
	sensitivity_slider.value_changed.connect(_on_sensitivity_changed)
	_add_row(gameplay, "Mouse sensitivity", sens_row)

	invert_y_box = CheckButton.new()
	invert_y_box.toggled.connect(_on_invert_y_toggled)
	_add_row(gameplay, "Invert mouse Y", invert_y_box)

	var fov_row := _make_slider(60.0, 110.0, 1.0)
	fov_slider = fov_row.get_child(0)
	fov_slider.accessibility_name = "Field of view"
	fov_value = fov_row.get_child(1)
	fov_slider.value_changed.connect(_on_fov_changed)
	_add_row(gameplay, "Field of view", fov_row)

	fullscreen_box = CheckButton.new()
	fullscreen_box.toggled.connect(_on_fullscreen_toggled)
	_add_row(display, "Fullscreen", fullscreen_box)

	vsync_box = CheckButton.new()
	vsync_box.toggled.connect(_on_vsync_toggled)
	_add_row(display, "VSync", vsync_box)

	max_fps_choice = OptionButton.new()
	for fps in MAX_FPS_CHOICES:
		max_fps_choice.add_item("Unlimited" if fps == 0 else str(fps))
	max_fps_choice.item_selected.connect(_on_max_fps_selected)
	_add_row(display, "Max FPS", max_fps_choice)

	show_fps_box = CheckButton.new()
	show_fps_box.toggled.connect(_on_show_fps_toggled)
	_add_row(display, "Show FPS counter", show_fps_box)

	box.add_child(HSeparator.new())
	var footer := HBoxContainer.new()
	box.add_child(footer)
	var save_note := Label.new()
	save_note.text = "Changes save automatically."
	save_note.theme_type_variation = &"MutedLabel"
	save_note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(save_note)
	_add_button(footer, "Reset to defaults", _on_reset_pressed)
	var back := _add_button(footer, "Back", _close_settings)
	back.custom_minimum_size.x = 100
	back.theme_type_variation = &"AccentButton"
	return root


func _on_camera_selected(index: int) -> void:
	settings.camera_first_person = index == 1
	_settings_changed()


func _on_sensitivity_changed(value: float) -> void:
	settings.mouse_sensitivity = value
	sensitivity_value.text = "%.2f" % value
	_settings_changed()


func _on_invert_y_toggled(on: bool) -> void:
	settings.invert_y = on
	_settings_changed()


func _on_fov_changed(value: float) -> void:
	settings.fov = value
	fov_value.text = str(int(value))
	_settings_changed()


func _on_fullscreen_toggled(on: bool) -> void:
	settings.fullscreen = on
	_settings_changed()


func _on_vsync_toggled(on: bool) -> void:
	settings.vsync = on
	_settings_changed()


func _on_max_fps_selected(index: int) -> void:
	settings.max_fps = MAX_FPS_CHOICES[index]
	_settings_changed()


func _on_show_fps_toggled(on: bool) -> void:
	settings.show_fps = on
	_settings_changed()


func _on_reset_pressed() -> void:
	settings.reset_to_defaults()
	_settings_changed()
	_show_current_values()


func _settings_changed() -> void:
	settings.save()
	settings.apply_display()


# Put the saved values into the widgets without triggering their "changed" signals.
func _show_current_values() -> void:
	camera_choice.select(1 if settings.camera_first_person else 0)
	sensitivity_slider.set_value_no_signal(settings.mouse_sensitivity)
	sensitivity_value.text = "%.2f" % settings.mouse_sensitivity
	invert_y_box.set_pressed_no_signal(settings.invert_y)
	fov_slider.set_value_no_signal(settings.fov)
	fov_value.text = str(int(settings.fov))
	fullscreen_box.set_pressed_no_signal(settings.fullscreen)
	vsync_box.set_pressed_no_signal(settings.vsync)
	var fps_index: int = MAX_FPS_CHOICES.find(settings.max_fps)
	max_fps_choice.select(maxi(fps_index, 0))
	show_fps_box.set_pressed_no_signal(settings.show_fps)


# ---------------------------------------------------------------------------
# Small UI helpers
# ---------------------------------------------------------------------------

# Fills `root` (a full-screen CenterContainer) with a panel and returns the
# vertical box inside it, already holding a title.
func _make_panel(root: CenterContainer, title_text: String, min_width: int) -> VBoxContainer:
	root.theme = InterfaceTheme
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	var panel := PanelContainer.new()
	root.add_child(panel)

	var box := VBoxContainer.new()
	box.custom_minimum_size.x = min_width
	box.add_theme_constant_override("separation", 14)
	panel.add_child(box)

	var title := Label.new()
	title.text = title_text
	title.theme_type_variation = &"TechnicalLabel"
	title.add_theme_font_size_override("font_size", 36)
	box.add_child(title)
	return box


func _add_button(parent: Control, text: String, on_pressed: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size.y = 44
	button.pressed.connect(on_pressed)
	parent.add_child(button)
	return button


func _add_settings_group(parent: HBoxContainer, title_text: String) -> GridContainer:
	var group := VBoxContainer.new()
	group.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	group.add_theme_constant_override("separation", 12)
	parent.add_child(group)

	var title := Label.new()
	title.text = title_text
	title.theme_type_variation = &"AccentLabel"
	group.add_child(title)
	group.add_child(HSeparator.new())

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 18)
	grid.add_theme_constant_override("v_separation", 10)
	group.add_child(grid)
	return grid


func _add_row(grid: GridContainer, label_text: String, control: Control) -> void:
	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size.y = 36
	grid.add_child(label)
	if control is BaseButton:
		control.accessibility_name = label_text
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	grid.add_child(control)


# A slider with a number next to it. Child 0 is the slider, child 1 the number.
func _make_slider(min_value: float, max_value: float, step: float) -> HBoxContainer:
	var row := HBoxContainer.new()
	var slider := HSlider.new()
	slider.min_value = min_value
	slider.max_value = max_value
	slider.step = step
	slider.custom_minimum_size = Vector2(96, 0)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(slider)
	var value_label := Label.new()
	value_label.custom_minimum_size = Vector2(44, 0)
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(value_label)
	return row
