extends CanvasLayer

const MenuMotion := preload("res://scripts/ui/menu_motion.gd")

signal import_requested(data: PackedByteArray, options: Dictionary)

const Obj := preload("res://scripts/props/obj_model.gd")

var settings
@onready var _dialog: FileDialog = %Dialog
@onready var _root: CenterContainer = %Root
@onready var _preview: SubViewport = %Preview
@onready var _preview_camera: Camera3D = %PreviewCamera
@onready var _preview_model: MeshInstance3D = %PreviewModel
@onready var _preview_hint: Label = %PreviewHint
@onready var _file_name: Label = %FileName
@onready var _message: Label = %Message
@onready var _import_button: Button = %ImportButton
@onready var _choose_button: Button = %ChooseButton
var _dimension_fields: Array[SpinBox] = []
@onready var _mass: SpinBox = %Mass
@onready var _friction: SpinBox = %Friction
@onready var _bounce: SpinBox = %Bounce
@onready var _collision: OptionButton = %Collision
@onready var _frozen: CheckButton = %Frozen
var _data: PackedByteArray
var _model := {}
var _dragging := false
var _yaw := -0.45
var _pitch := -0.22
var _zoom := 1.0
var _pending := false
var _updating_dimensions := false
var _restore_mouse := Input.MOUSE_MODE_CAPTURED


func _ready() -> void:
	_dimension_fields.assign([%Width, %Height, %Depth])
	for field in _dimension_fields:
		field.value_changed.connect(func(_value: float) -> void: _update_dimensions())
	_preview.get_parent().gui_input.connect(_preview_input)
	_choose_button.pressed.connect(func() -> void: _dialog.popup_centered(Vector2i(760, 480)))
	_dialog.file_selected.connect(_load_file)
	_import_button.pressed.connect(_submit)
	%Cancel.pressed.connect(close)
	hide()


func open(restore_mouse: int) -> void:
	_restore_mouse = restore_mouse
	_pending = false
	_dragging = false
	_data.clear()
	_model.clear()
	_preview_model.mesh = null
	_file_name.text = "No file selected"
	_preview_hint.text = "Model preview"
	_message.text = "Geometry only · up to %s · shared with this session." % Obj.MAX_FILE_LABEL
	_import_button.disabled = true
	_choose_button.disabled = false
	settings.menu_open = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	show()
	MenuMotion.expand(_root.get_node("PanelContainer"))
	_choose_button.grab_focus()


func close(restore_mouse := true) -> void:
	if not visible:
		return
	_dialog.hide()
	hide()
	_pending = false
	_dragging = false
	settings.menu_open = false
	if restore_mouse:
		Input.mouse_mode = _restore_mouse


func finish(error: String) -> void:
	if not visible or not _pending:
		return
	_pending = false
	if error.is_empty():
		close()
	else:
		_message.text = error
		_import_button.disabled = false
		_choose_button.disabled = false


func _input(event: InputEvent) -> void:
	if visible and not _dialog.visible and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		close()


func _load_file(path: String) -> void:
	_data.clear()
	_model.clear()
	_preview_model.mesh = null
	_import_button.disabled = true
	_preview_hint.text = "Model preview"
	_file_name.text = Obj.file_label(path.get_file())
	var file := FileAccess.open(path, FileAccess.READ)
	if not file:
		_message.text = "Couldn’t open the file."
		return
	if file.get_length() > Obj.MAX_BYTES:
		_message.text = Obj.FILE_SIZE_ERROR
		return
	_data = Obj.geometry_bytes(file.get_buffer(file.get_length()))
	_model = Obj.parse(_data)
	if _model.has("error"):
		_message.text = _model.error
		return
	_updating_dimensions = true
	for axis in 3:
		_dimension_fields[axis].value = maxf(_model.extents[axis], Obj.MIN_DIMENSION)
	_updating_dimensions = false
	_zoom = 1.0
	_yaw = -0.45
	_pitch = -0.22
	_update_dimensions()
	_preview_hint.text = "Drag to spin  ·  Scroll to zoom"
	_message.text = "%s triangles · Geometry only" % (int(_model.corners.size()) / 3)
	_import_button.disabled = false


func _dimensions() -> Vector3:
	return Vector3(_dimension_fields[0].value, _dimension_fields[1].value, _dimension_fields[2].value)


func _update_dimensions() -> void:
	if not _model.has("points") or _updating_dimensions:
		return
	var dimensions := _dimensions()
	if not dimensions.is_finite():
		return
	# Fit even map-sized imports in the same preview camera.
	var proportions := dimensions / dimensions[dimensions.max_axis_index()]
	_preview_model.mesh = Obj.make_mesh(_model, proportions)
	_preview_camera.position.z = 2.25 * _zoom


func _process(delta: float) -> void:
	if not visible or not _preview_model.mesh:
		return
	if not _dragging:
		_yaw = wrapf(_yaw + delta * 0.34, -PI, PI)
	_preview_model.rotation = Vector3(_pitch, _yaw, 0.0)


func _preview_input(event: InputEvent) -> void:
	if _model.is_empty() or not _preview_model.mesh:
		return
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_dragging = event.pressed
		elif event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			_zoom = clampf(_zoom * (0.90 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.11), 0.55, 2.0)
			_preview_camera.position.z = 2.25 * _zoom
	elif event is InputEventMouseMotion and _dragging:
		_yaw = wrapf(_yaw + event.relative.x * 0.012, -PI, PI)
		_pitch = clampf(_pitch + event.relative.y * 0.012, -1.2, 1.2)


func _submit() -> void:
	if _pending or not _model.has("points"):
		return
	_pending = true
	_import_button.disabled = true
	_choose_button.disabled = true
	_message.text = "Sharing model with the session…"
	import_requested.emit(_data, {"label": _file_name.text, "size": _dimensions(),
			"physics": Vector3(_mass.value, _friction.value, _bounce.value),
			"convex": _collision.selected == 0, "frozen": _frozen.button_pressed})
