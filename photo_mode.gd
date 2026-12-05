extends Node3D

signal closed

const SCREENSHOTS := "user://screenshots"
const InterfaceTheme := preload("res://interface_theme.tres")
const HELP := "WASD Move  ·  Space / Ctrl Up / Down  ·  Shift Faster  ·  Scroll Zoom  ·  F1 HUD  ·  F2 Poses  ·  F12 Save  ·  Esc Back"

var active := false
var _camera: Camera3D
var _controls: CanvasLayer
var _hint: Label
var _player: CharacterBody3D
var _players: Node3D
var _render_scale: float
var _capturing := false
var _hud_hidden := false


func _ready() -> void:
	_camera = Camera3D.new()
	_camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(_camera)
	_controls = CanvasLayer.new()
	_controls.layer = 15
	add_child(_controls)
	var frame := PanelContainer.new()
	frame.theme = InterfaceTheme
	frame.theme_type_variation = &"OverlayPanel"
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_controls.add_child(frame)
	frame.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	frame.grow_horizontal = Control.GROW_DIRECTION_BOTH
	frame.grow_vertical = Control.GROW_DIRECTION_BEGIN
	frame.offset_bottom = -22
	_hint = Label.new()
	frame.add_child(_hint)
	_controls.hide()
	set_process(false)
	set_process_input(false)


func open(player: CharacterBody3D, players: Node3D) -> void:
	if active:
		return
	active = true
	_player = player
	_players = players
	_player.settings.menu_open = true
	for body in _players.get_children():
		body.set_photo_view(true)
	_camera.global_transform = _player.camera.get_global_transform_interpolated()
	_camera.fov = _player.camera.fov
	_camera.far = _player.camera.far
	_camera.make_current()
	var viewport := get_viewport()
	_render_scale = viewport.scaling_3d_scale
	viewport.scaling_3d_scale = 1.0
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_hint.text = HELP
	set_hud_hidden(_player.settings.hud_hidden)
	set_process(true)
	set_process_input(true)


func close_to_game() -> void:
	if not active:
		return
	active = false
	_controls.hide()
	set_process(false)
	set_process_input(false)
	for body in _players.get_children():
		body.set_photo_view(false)
	get_viewport().scaling_3d_scale = _render_scale
	if is_instance_valid(_player):
		_player.settings.menu_open = false
		_player.camera.make_current()
	_player = null


func set_hud_hidden(hidden: bool) -> void:
	_hud_hidden = hidden
	_controls.visible = active and not _hud_hidden and not _capturing


func _process(delta: float) -> void:
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return
	var move := Vector3(
		float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)),
		0.0,
		float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W)))
	var up := float(Input.is_physical_key_pressed(KEY_SPACE)) - float(Input.is_key_pressed(KEY_CTRL))
	var travel := _camera.basis * move + Vector3.UP * up
	var speed := 17.0 if Input.is_key_pressed(KEY_SHIFT) else 5.0
	_camera.position += travel.limit_length(1.0) * speed * delta


func _input(event: InputEvent) -> void:
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return
	if event is InputEventKey and event.keycode in [KEY_F1, KEY_F2]:
		return
	if event is InputEventMouseMotion:
		_camera.rotate_y(-event.relative.x * 0.0024)
		_camera.rotation.x = clampf(_camera.rotation.x - event.relative.y * 0.0024, -1.55, 1.55)
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_camera.fov = maxf(15.0, _camera.fov - 3.0)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_camera.fov = minf(115.0, _camera.fov + 3.0)
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_ESCAPE:
				if not _capturing:
					close_to_game()
					closed.emit()
			KEY_F12:
				_capture()
	get_viewport().set_input_as_handled()


func _capture() -> void:
	if _capturing or DisplayServer.get_name() == "headless":
		return
	_capturing = true
	_controls.hide()
	await RenderingServer.frame_post_draw
	if not active:
		_capturing = false
		return
	var folder := ProjectSettings.globalize_path(SCREENSHOTS)
	var path := ""
	if DirAccess.make_dir_recursive_absolute(folder) == OK:
		var stamp := Time.get_datetime_string_from_system().replace(":", "-")
		path = folder.path_join("Screenshot-%s-%04d.png" % [stamp, Time.get_ticks_msec() % 10000])
		if get_viewport().get_texture().get_image().save_png(path) != OK:
			path = ""
	_hint.text = "Saved to Screenshots  ·  F12 Save another  ·  Esc Back" if not path.is_empty() else "Screenshot couldn't be saved  ·  Esc Back"
	_capturing = false
	_controls.visible = not _hud_hidden
