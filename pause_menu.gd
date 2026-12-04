extends CanvasLayer

## The Esc menu (Resume / Settings / Leave game / Quit) and the Settings screen.
## Multiplayer games can't really pause, so the world keeps running underneath;
## your own player just stops listening to your keys while the menu is open.

signal leave_requested

const MAX_FPS_CHOICES := [0, 60, 144, 240, 360] # 0 = unlimited

var settings # the shared settings object, handed to us by main.gd
var in_game := false # main.gd sets this; Esc only opens the menu during a game

var backdrop: ColorRect
var pause_root: Control
var settings_root: Control
var settings_opened_from_main_menu := false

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
	backdrop.color = Color(0.0, 0.0, 0.0, 0.55)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop) # also stops clicks from reaching the game

	pause_root = _build_pause_screen()
	settings_root = _build_settings_screen()
	close_all()


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo or key.keycode != KEY_ESCAPE:
		return
	if settings_root.visible:
		_close_settings()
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
	pause_root.visible = true
	settings_root.visible = false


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


func open_settings(from_main_menu: bool) -> void:
	settings_opened_from_main_menu = from_main_menu
	settings.menu_open = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_show_current_values()
	backdrop.visible = true
	pause_root.visible = false
	settings_root.visible = true


func _close_settings() -> void:
	if settings_opened_from_main_menu:
		close_all()
	else:
		open_pause()


# ---------------------------------------------------------------------------
# Pause screen
# ---------------------------------------------------------------------------

func _build_pause_screen() -> Control:
	var root := CenterContainer.new()
	var box := _make_panel(root, "Paused")

	var note := Label.new()
	note.text = "The game keeps running while this menu is open."
	note.modulate = Color(1, 1, 1, 0.6)
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(note)

	_add_button(box, "Resume", resume)
	_add_button(box, "Settings", _on_settings_pressed)
	_add_button(box, "Leave game", _on_leave_pressed)
	_add_button(box, "Quit to desktop", _on_quit_pressed)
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
	var box := _make_panel(root, "Settings")

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 24)
	grid.add_theme_constant_override("v_separation", 10)
	box.add_child(grid)

	camera_choice = OptionButton.new()
	camera_choice.add_item("Third person")
	camera_choice.add_item("First person")
	camera_choice.item_selected.connect(_on_camera_selected)
	_add_row(grid, "Camera (F5)", camera_choice)

	var sens_row := _make_slider(0.1, 3.0, 0.05)
	sensitivity_slider = sens_row.get_child(0)
	sensitivity_value = sens_row.get_child(1)
	sensitivity_slider.value_changed.connect(_on_sensitivity_changed)
	_add_row(grid, "Mouse sensitivity", sens_row)

	invert_y_box = CheckButton.new()
	invert_y_box.toggled.connect(_on_invert_y_toggled)
	_add_row(grid, "Invert mouse Y", invert_y_box)

	var fov_row := _make_slider(60.0, 110.0, 1.0)
	fov_slider = fov_row.get_child(0)
	fov_value = fov_row.get_child(1)
	fov_slider.value_changed.connect(_on_fov_changed)
	_add_row(grid, "Field of view", fov_row)

	fullscreen_box = CheckButton.new()
	fullscreen_box.toggled.connect(_on_fullscreen_toggled)
	_add_row(grid, "Fullscreen", fullscreen_box)

	vsync_box = CheckButton.new()
	vsync_box.toggled.connect(_on_vsync_toggled)
	_add_row(grid, "VSync", vsync_box)

	max_fps_choice = OptionButton.new()
	for fps in MAX_FPS_CHOICES:
		max_fps_choice.add_item("Unlimited" if fps == 0 else str(fps))
	max_fps_choice.item_selected.connect(_on_max_fps_selected)
	_add_row(grid, "Max FPS", max_fps_choice)

	show_fps_box = CheckButton.new()
	show_fps_box.toggled.connect(_on_show_fps_toggled)
	_add_row(grid, "Show FPS counter", show_fps_box)

	box.add_child(HSeparator.new())
	_add_button(box, "Reset to defaults", _on_reset_pressed)
	_add_button(box, "Back", _close_settings)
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
func _make_panel(root: CenterContainer, title_text: String) -> VBoxContainer:
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new() # solid background so nothing shows through
	style.bg_color = Color(0.12, 0.13, 0.15)
	style.set_corner_radius_all(8)
	panel.add_theme_stylebox_override("panel", style)
	root.add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 24)
	panel.add_child(margin)

	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(380, 0)
	box.add_theme_constant_override("separation", 10)
	margin.add_child(box)

	var title := Label.new()
	title.text = title_text
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 28)
	box.add_child(title)
	return box


func _add_button(parent: Control, text: String, on_pressed: Callable) -> void:
	var button := Button.new()
	button.text = text
	button.pressed.connect(on_pressed)
	parent.add_child(button)


func _add_row(grid: GridContainer, label_text: String, control: Control) -> void:
	var label := Label.new()
	label.text = label_text
	grid.add_child(label)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(control)


# A slider with a number next to it. Child 0 is the slider, child 1 the number.
func _make_slider(min_value: float, max_value: float, step: float) -> HBoxContainer:
	var row := HBoxContainer.new()
	var slider := HSlider.new()
	slider.min_value = min_value
	slider.max_value = max_value
	slider.step = step
	slider.custom_minimum_size = Vector2(180, 0)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(slider)
	var value_label := Label.new()
	value_label.custom_minimum_size = Vector2(44, 0)
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(value_label)
	return row
