extends MeshInstance3D

const RANGE := 20.0
const MIN_SIZE := 0.25
const MAX_SIZE := 8.0

var dragging := false
var _body: RigidBody3D
var _axis := 0
var _side := 1
var _drag_vector := Vector2.UP
var _units_per_pixel := 0.01
var _requested_size := 0.0
var _last_sent := 0.0


func _ready() -> void:
	top_level = true
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mesh = ImmediateMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.albedo_color = Color("#6df8df")
	material_override = material
	hide()


func aim(hit: Dictionary) -> void:
	if dragging:
		return
	_body = null
	if hit.is_empty() or hit.collider.get_meta("prop_kind", "") != "resize_cube":
		return
	_body = hit.collider
	var normal := _body.global_basis.inverse() * (hit["normal"] as Vector3)
	_axis = normal.abs().max_axis_index()
	_side = 1 if normal[_axis] >= 0.0 else -1


func begin(camera: Camera3D) -> void:
	if not is_instance_valid(_body):
		return
	var size := _box().size
	var face := Vector3.ZERO
	face[_axis] = _side * size[_axis] * 0.5
	var center := _body.to_global(face)
	var outward := _body.global_basis[_axis] * _side
	var screen_axis := camera.unproject_position(center + outward) - camera.unproject_position(center)
	if screen_axis.length() >= 15.0:
		_drag_vector = screen_axis.normalized()
		_units_per_pixel = 1.0 / screen_axis.length()
	else:
		_drag_vector = Vector2.UP
		_units_per_pixel = camera.global_position.distance_to(center) / 450.0
	_requested_size = size[_axis]
	_last_sent = _requested_size
	dragging = true


func drag(relative: Vector2) -> void:
	_requested_size = clampf(_requested_size + relative.dot(_drag_vector) * _units_per_pixel, MIN_SIZE, MAX_SIZE)


func send_size(props: Node) -> void:
	if not dragging or not is_instance_valid(_body):
		return
	var size := clampf(snappedf(_requested_size, 0.05), MIN_SIZE, MAX_SIZE)
	if not is_equal_approx(size, _last_sent):
		props.request_resize(_body.get_meta("prop_name"), _axis, _side, size)
		_last_sent = size


func finish(props: Node) -> void:
	send_size(props)
	dragging = false


func clear() -> void:
	dragging = false
	_body = null
	hide()


func _process(_delta: float) -> void:
	if not is_instance_valid(_body) or not _body.is_inside_tree():
		clear()
		return
	global_transform = _body.get_global_transform_interpolated()
	var half := _box().size * 0.5
	var first := (_axis + 1) % 3
	var second := (_axis + 2) % 3
	var center := Vector3.ZERO
	center[_axis] = _side * (half[_axis] + 0.012)
	var guide := mesh as ImmediateMesh
	guide.clear_surfaces()
	guide.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for edge in 4:
		var along := first if edge < 2 else second
		var across := second if edge < 2 else first
		var side := -1.0 if edge % 2 == 0 else 1.0
		var corner := center
		corner[across] = half[across] * side
		var width := Vector3.ZERO
		width[across] = -side * minf(0.022, half[across] * 0.16)
		var end := Vector3.ZERO
		end[along] = half[along]
		guide.surface_add_vertex(corner - end)
		guide.surface_add_vertex(corner + end)
		guide.surface_add_vertex(corner + end + width)
		guide.surface_add_vertex(corner - end)
		guide.surface_add_vertex(corner + end + width)
		guide.surface_add_vertex(corner - end + width)
	guide.surface_end()
	show()


func _box() -> BoxShape3D:
	return (_body.get_child(0) as CollisionShape3D).shape as BoxShape3D
