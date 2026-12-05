extends CanvasLayer

## The Esc menu (Resume / Respawn / Settings / Controls / Leave / Quit), the Settings
## screen and the Controls screen. Everything sits in one centered panel.
## Multiplayer games can't really pause, so the world keeps running underneath;
## your own player just stops listening to your keys while the menu is open.

signal leave_requested
signal respawn_requested
signal photo_requested
signal pose_selected(pose: StringName)
signal lobby_settings_closed
signal avatar_requested(from_settings: bool)

const InterfaceTheme := preload("res://interface_theme.tres")
const Graphics := preload("res://graphics.gd")
const PlayerMotion := preload("res://player_motion.gd")
const CREDITS_PICTURE := preload("res://assets/credits_picture.webp")

var settings # the shared settings object, handed to us by main.gd
var in_game := false # main.gd sets this; Esc only opens the menu during a game

var backdrop: ColorRect
var pause_root: Control
var settings_root: Control
var controls_root: Control
var controls_back: Button
var graphics_root: Control
var graphics_done: Button
var credits_root: Control
var poses_root: Control
var _pose_buttons := {}
var _pose_mouse: Input.MouseMode
var _pose_previous_menu := false
var _preset_buttons := {} # preset name -> Button
var _preset_note: Label
var _graphics_widgets := {} # setting -> [control, option row from graphics.gd]
var match_connection: Label # room code / how to join, shown at the top of the pause menu
var match_players: Label
var settings_opened_from_main_menu := false
var resume_button: Button
var screen_tween: Tween

# Settings widgets (kept so we can show the current values when the screen opens)
var camera_choice: OptionButton
var sensitivity_field: SpinBox
var invert_y_box: CheckButton
var fov_field: SpinBox


func _ready() -> void:
	layer = 10 # draw on top of the HUD and main menu

	backdrop = ColorRect.new()
	backdrop.color = Color(0.03, 0.035, 0.045, 0.76)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop) # also stops clicks from reaching the game

	pause_root = _build_pause_screen()
	settings_root = _build_settings_screen()
	controls_root = _build_controls_screen()
	graphics_root = _build_graphics_screen()
	credits_root = _build_credits_screen()
	poses_root = _build_poses_screen()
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
	var box := _make_panel(root, "Paused", 320)

	# How friends can join, right at the top so nobody has to go looking for it.
	match_connection = Label.new()
	match_connection.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	match_connection.theme_type_variation = &"AccentLabel"
	match_connection.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(match_connection)
	match_players = Label.new()
	match_players.theme_type_variation = &"MutedLabel"
	match_players.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(match_players)

	resume_button = _add_button(box, "Resume", resume)
	resume_button.theme_type_variation = &"AccentButton"
	_add_button(box, "Respawn", respawn_requested.emit)
	_add_button(box, "Photo Mode", photo_requested.emit)
	_add_button(box, "Player Model", avatar_requested.emit.bind(false))
	_add_button(box, "Settings", _on_settings_pressed)
	_add_button(box, "Controls", _open_controls)
	box.add_child(HSeparator.new())
	var bottom := HBoxContainer.new()
	box.add_child(bottom)
	_add_button(bottom, "Leave game", _on_leave_pressed).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_add_button(bottom, "Quit", _on_quit_pressed).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Out of the way: a small, plain link under everything else.
	var credits := _add_button(box, "Credits", _open_credits)
	credits.theme_type_variation = &"MenuAction"
	credits.custom_minimum_size.y = 24
	credits.add_theme_font_size_override("font_size", 13)
	credits.modulate.a = 0.6
	return root


func _open_controls() -> void:
	pause_root.hide()
	_reveal(controls_root)
	controls_back.grab_focus()


func _build_controls_screen() -> Control:
	var root := CenterContainer.new()
	var box := _make_panel(root, "Controls", 760)
	var groups := GridContainer.new()
	groups.columns = 2
	groups.add_theme_constant_override("h_separation", 40)
	groups.add_theme_constant_override("v_separation", 18)
	box.add_child(groups)
	# Two columns, each a stack of groups.
	for stack in [
		[
			["Moving", [
				["WASD", "Walk"],
				["Shift / Ctrl", "Sprint / crouch"],
				["Space", "Jump"],
				["V", "Fly along your aim (Space up, Ctrl down)"],
				["F5", "First / third person"],
				["F1 / F2", "Toggle HUD / choose a pose"],
			]],
			["Things", [
				["E", "Pick up a tool / sit or stand / enter or exit a car"],
				["E / Space", "Respawn when knocked out"],
				["G", "Drop equipped item"],
				["Q", "Spawn menu"],
				["Z", "Undo your last spawn"],
				["`", "Sandbox console"],
			]],
		],
		[
			["Tools", [
				["1–9 / Scroll", "Switch tool"],
				["Left click", "Use tool"],
				["Right click", "Freeze (Gravity Gun) / hold (Launcher)"],
				["Hold R", "Turn what you're holding (+Ctrl snaps)"],
				["Welder", "Click two props to weld. Right click to unweld."],
				["Scroll", "Move what you're holding closer / farther"],
			]],
			["Guns", [
				["Left click", "Shoot (hold for the rifle)"],
				["Right click", "Aim down the sights"],
				["R", "Reload"],
			]],
			["In a car", [
				["W / S", "Drive / reverse"],
				["A / D", "Steer"],
				["Space", "Brake"],
				["E", "Get out"],
			]],
		],
	]:
		var column := VBoxContainer.new()
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		column.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		column.add_theme_constant_override("separation", 18)
		groups.add_child(column)
		for group in stack:
			var section := VBoxContainer.new()
			column.add_child(section)
			var heading := Label.new()
			heading.text = group[0]
			heading.theme_type_variation = &"AccentLabel"
			section.add_child(heading)
			var grid := GridContainer.new()
			grid.columns = 2
			grid.add_theme_constant_override("h_separation", 16)
			section.add_child(grid)
			for binding in group[1]:
				var key := Label.new()
				key.text = binding[0]
				key.theme_type_variation = &"KeyLabel"
				grid.add_child(key)
				var action := Label.new()
				action.text = binding[1]
				grid.add_child(action)

	controls_back = _add_button(box, "Back", open_pause)
	controls_back.theme_type_variation = &"AccentButton"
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
	var box := _make_panel(root, "Settings", 440)

	var gameplay := GridContainer.new() # one simple list of rows
	gameplay.columns = 2
	gameplay.add_theme_constant_override("h_separation", 18)
	gameplay.add_theme_constant_override("v_separation", 8)
	box.add_child(gameplay)

	camera_choice = OptionButton.new()
	camera_choice.add_item("Third person")
	camera_choice.add_item("First person")
	camera_choice.item_selected.connect(_on_camera_selected)
	_add_row(gameplay, "Camera", camera_choice)

	sensitivity_field = _number("Mouse sensitivity", Vector3(0.0, INF, 0.05), _on_sensitivity_changed)
	_add_row(gameplay, "Mouse sensitivity", sensitivity_field)

	invert_y_box = CheckButton.new()
	invert_y_box.toggled.connect(_on_invert_y_toggled)
	_add_row(gameplay, "Invert mouse Y", invert_y_box)

	fov_field = _number("Field of view", Vector3(1.0, 179.0, 1.0), _on_fov_changed)
	_add_row(gameplay, "Field of view", fov_field)
	fov_field.suffix = "°"

	_add_button(box, "Graphics and display", _open_graphics)
	_add_button(box, "Player Model", avatar_requested.emit.bind(true))

	box.add_child(HSeparator.new())
	var footer := HBoxContainer.new()
	box.add_child(footer)
	_add_button(footer, "Reset", _on_reset_pressed).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var back := _add_button(footer, "Done", _close_settings)
	back.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	back.theme_type_variation = &"AccentButton"
	var save_note := Label.new()
	save_note.text = "Changes save by themselves."
	save_note.theme_type_variation = &"MutedLabel"
	save_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(save_note)
	return root


func _on_camera_selected(index: int) -> void:
	settings.camera_first_person = index == 1
	_settings_changed()


func _on_sensitivity_changed(value: float) -> void:
	settings.mouse_sensitivity = value
	_settings_changed()


func _on_invert_y_toggled(on: bool) -> void:
	settings.invert_y = on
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
# Graphics screen: presets on top, then every option (built from graphics.gd)
# ---------------------------------------------------------------------------

func _open_graphics() -> void:
	settings_root.hide()
	_show_graphics_values()
	_reveal(graphics_root)
	graphics_done.grab_focus()


func _close_graphics() -> void:
	graphics_root.hide()
	_reveal(settings_root)


func _build_graphics_screen() -> Control:
	var root := CenterContainer.new()
	var box := _make_panel(root, "Graphics", 600)

	var presets := HBoxContainer.new()
	box.add_child(presets)
	for preset in Graphics.PRESETS:
		var button := _add_button(presets, preset, _on_preset_pressed.bind(preset))
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_preset_buttons[preset] = button
	_preset_note = Label.new()
	_preset_note.theme_type_variation = &"MutedLabel"
	_preset_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_preset_note)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.y = 380
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 10)
	scroll.add_child(list)
	for section in Graphics.OPTIONS:
		var heading := Label.new()
		heading.text = section[0]
		heading.theme_type_variation = &"AccentLabel"
		list.add_child(heading)
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override("h_separation", 18)
		grid.add_theme_constant_override("v_separation", 6)
		list.add_child(grid)
		for option in section[1]:
			_add_graphics_row(grid, option)
	_add_secret_row(list)

	graphics_done = _add_button(box, "Done", _close_graphics)
	graphics_done.theme_type_variation = &"AccentButton"
	return root


func _add_graphics_row(grid: GridContainer, option: Array) -> void:
	var setting: String = option[0]
	var kind = option[2] if option.size() > 2 else null
	var control: Control
	if kind == null:
		var switch := CheckButton.new()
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
	if Graphics.is_preset_setting(setting):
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
	_preset_note.text = "Custom: you changed something below" if settings.graphics_preset == "Custom" \
			else "Preset: %s" % settings.graphics_preset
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
func _build_credits_screen() -> Control:
	var root := CenterContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(root)
	var picture := TextureRect.new()
	picture.texture = CREDITS_PICTURE
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.custom_minimum_size = Vector2(560, 560)
	picture.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed:
			open_pause()
	)
	root.add_child(picture)
	return root


# Put the saved values into the widgets without triggering their "changed" signals.
func _show_current_values() -> void:
	camera_choice.select(1 if settings.camera_first_person else 0)
	sensitivity_field.set_value_no_signal(settings.mouse_sensitivity)
	invert_y_box.set_pressed_no_signal(settings.invert_y)
	fov_field.set_value_no_signal(settings.fov)


func _build_poses_screen() -> Control:
	var root := CenterContainer.new()
	var box := _make_panel(root, "Poses", 380)
	root.anchor_right = 0.0
	root.offset_left = 12.0
	root.offset_right = 452.0
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 6)
	box.add_child(grid)
	var labels := {&"": "Clear pose"}
	labels.merge(PlayerMotion.STATIC_POSES)
	for pose: StringName in labels:
		var button := _add_button(grid, labels[pose], _select_pose.bind(pose))
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_pose_buttons[pose] = button
	_add_button(box, "Done", close_poses)
	return root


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
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	return box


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
	grid.add_child(label)
	if control is BaseButton:
		control.accessibility_name = label_text
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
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
