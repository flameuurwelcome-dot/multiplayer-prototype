extends Node3D

const Lighting := preload("res://scripts/world/studio/studio_lighting.gd")
const PIXELS := Vector2i(1280, 720)
const SCREEN := Vector2(2.56, 1.44)
const CENTER := Vector3(0.0, 1.46, 0.18)
const FIELDS := [
	[&"intensity", "Brightness", "", 0.05],
	[&"range", "Throw", " m", 0.1],
	[&"beam", "Beam width", "°", 0.5],
	[&"edge", "Edge falloff", "", 0.05],
	[&"pan", "Pan", "°", 0.5],
	[&"tilt", "Tilt", "°", 0.5],
]

var lighting: Lighting
@onready var _display: SubViewport = %Display
@onready var _stage_view: SubViewport = %StageView
@onready var _camera: Camera3D = %Camera
@onready var _prompt: Label3D = %Prompt
var _player: CharacterBody3D
var _previous_mouse := Input.MOUSE_MODE_CAPTURED
@onready var _fixtures: ItemList = %Fixtures
@onready var _title: Label = %Title
@onready var _enabled: CheckButton = %Enabled
@onready var _blackout: CheckButton = %Blackout
@onready var _color: ColorPicker = %Color
var _fields: Dictionary
var _index := 0
var _last_pointer := Vector2.ZERO
var _setting_color := false
var _queued_color: Dictionary
var _hud_hidden := false


func _ready() -> void:
	_stage_view.world_3d = get_world_3d()
	_stage_view.add_to_group("studio_viewports")
	Lighting.reserve_shadow_slots(_stage_view)
	%Screen.material_override.albedo_texture = _display.get_texture()
	%StagePreview.texture = _stage_view.get_texture()
	for caption in lighting.fixture_names:
		_fixtures.add_item(caption)
	_fixtures.item_selected.connect(_select_fixture)
	_blackout.toggled.connect(func(on: bool) -> void: lighting.request_change(-1, &"blackout", on))
	_enabled.toggled.connect(func(on: bool) -> void: lighting.request_change(_index, &"enabled", on))
	%ResetRoom.pressed.connect(_reset.bind(-1))
	%ExitEsc.pressed.connect(close)
	%ResetFixture.pressed.connect(func() -> void: _reset(_index))
	_color.color_changed.connect(_queue_color)
	for field: Array in FIELDS:
		var name_from_field: String = String(field[0]).to_pascal_case()
		var input: SpinBox = get_node("%" + name_from_field)
		var id: StringName = field[0]
		input.value_changed.connect(func(value: float) -> void: lighting.request_change(_index, id, value))
		_fields[id] = input
	set_process(false)
	set_process_input(false)
	lighting.fixture_changed.connect(_fixture_changed)
	lighting.blackout_changed.connect(_blackout.set_pressed_no_signal)
	_select_fixture(0)


func open(player: CharacterBody3D) -> void:
	if _player or player.health == 0 or player.settings.menu_open or player.settings.spawn_menu_open:
		return
	_player = player
	_previous_mouse = Input.mouse_mode
	_player.settings.menu_open = true
	_player.body_pivot.hide()
	_player.name_tag.hide()
	_player.combat.hud.hide()
	_prompt.hide()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_camera.far = maxf(player.settings.view_distance, _camera.position.distance_to(CENTER) + 0.05)
	_camera.make_current()
	_fit_camera()
	_stage_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_display.notify_mouse_entered()
	_last_pointer = PIXELS * 0.5
	_select_fixture(_index)
	set_process(true)
	set_process_input(true)


func close() -> void:
	if not is_processing():
		return
	_send_color()
	if is_instance_valid(_player):
		_player.settings.menu_open = false
		_player.body_pivot.visible = _player.health > 0
		_player._update_name_tag_visibility()
		_player.combat.hud.visible = not _player.settings.hud_hidden
		_player.camera.make_current()
		Input.mouse_mode = _previous_mouse
	_player = null
	_prompt.visible = not _hud_hidden
	_display.gui_release_focus()
	_display.notify_mouse_exited()
	_stage_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	set_process(false)
	set_process_input(false)


func set_hud_hidden(hidden: bool) -> void:
	_hud_hidden = hidden
	_prompt.visible = not hidden and not is_instance_valid(_player)


func _process(_delta: float) -> void:
	if not is_instance_valid(_player) or _player.health == 0 or _player.global_position.distance_to(to_global(CENTER)) > 4.2:
		close()
		return
	_fit_camera()


func _fit_camera() -> void:
	var size := get_viewport().get_visible_rect().size
	var aspect := size.x / maxf(size.y, 1.0)
	var height := maxf(SCREEN.y, SCREEN.x / aspect) * 1.13
	_camera.fov = rad_to_deg(2.0 * atan(height / 2.50))


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.keycode == KEY_F1:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouse and is_instance_valid(_player):
		var from := to_local(_camera.project_ray_origin(event.position))
		var toward := to_local(_camera.project_ray_origin(event.position) + _camera.project_ray_normal(event.position)) - from
		var hit := from + toward * ((CENTER.z - from.z) / toward.z) - CENTER
		var cursor := (Vector2(hit.x, -hit.y) / SCREEN + Vector2(0.5, 0.5)) * Vector2(PIXELS)
		var forwarded := event.duplicate() as InputEventMouse
		forwarded.position = cursor
		forwarded.global_position = cursor
		if forwarded is InputEventMouseMotion:
			forwarded.relative = cursor - _last_pointer
		_last_pointer = cursor
		_display.push_input(forwarded, true)
		get_viewport().set_input_as_handled()
	elif event is InputEventKey:
		_display.push_input(event, true)
		get_viewport().set_input_as_handled()


func _select_fixture(index: int) -> void:
	_index = index
	_fixtures.select(index)
	_title.text = lighting.fixture_names[index]
	_fixture_changed(index)


func _fixture_changed(index: int) -> void:
	var state := lighting.values(index)
	_fixtures.set_item_custom_fg_color(index, Color("#e2eeeb") if state.enabled else Color("#81908f"))
	if index != _index:
		return
	_enabled.set_pressed_no_signal(state.enabled)
	for field in _fields:
		var control: SpinBox = _fields[field]
		control.set_value_no_signal(state[field])
	if not _queued_color.has(index):
		_setting_color = true
		_color.color = state.color
		_setting_color = false


func _reset(index: int) -> void:
	if index == -1:
		_queued_color.clear()
	else:
		_queued_color.erase(index)
	lighting.request_change(index, &"reset")


func _queue_color(tint: Color) -> void:
	if _setting_color:
		return
	if _queued_color.is_empty():
		get_tree().create_timer(0.045).timeout.connect(_send_color)
	_queued_color[_index] = tint


func _send_color() -> void:
	var pending := _queued_color
	_queued_color = {}
	if is_instance_valid(_player):
		for index: int in pending:
			lighting.request_change(index, &"color", pending[index])
