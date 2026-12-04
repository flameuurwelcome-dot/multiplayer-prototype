extends Node3D

const GRASS := preload("res://meadow.gdshader")
const CELL_SIZE := 12.0
const GRID := 29
const REACH := [Vector2(0, 31), Vector2(13, 37), Vector2(17, 46), Vector2(19, 52)]
const TINT_DRY := Color("#929069")
const TINT_FRESH := Color("#647943")

var placement: Callable
var _cells: Dictionary[Vector2i, MultiMeshInstance3D] = {}
var _pending: Array[Vector2i] = []
var _center := Vector2i(99999, 99999)
var _last_lod_position := Vector3.INF
var _materials: Array[ShaderMaterial] = []
var _meshes: Array[Mesh] = []
var _detail := 2


func _ready() -> void:
	add_to_group("meadow")
	for band in 2:
		var material := ShaderMaterial.new()
		material.shader = GRASS
		material.set_shader_parameter("clump", band == 1)
		_materials.append(material)
		_meshes.append(_blade_mesh(band == 0))


func set_detail(detail: int) -> void:
	if detail == _detail:
		return
	_detail = detail
	_center = Vector2i(99999, 99999)
	_last_lod_position = Vector3.INF


func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if not camera:
		return
	var position := to_local(camera.global_position)
	var cell := Vector2i((Vector2(position.x, position.z) / CELL_SIZE).floor())
	if cell != _center:
		_center = cell
		_queue_nearby(cell)
	if position.distance_squared_to(_last_lod_position) > 1.0:
		_last_lod_position = position
		for batch in _cells.values():
			if is_instance_valid(batch):
				_update_lod(batch, position)
	if not _pending.is_empty():
		_build_cell(_pending.pop_front(), position)


func _queue_nearby(center: Vector2i) -> void:
	_pending.clear()
	var radius := ceili(REACH[_detail].y / CELL_SIZE) + 1
	for key in _cells.keys():
		if Vector2(key - center).length_squared() > pow(radius + 1, 2.0):
			if is_instance_valid(_cells[key]):
				_cells[key].queue_free()
			_cells.erase(key)
	for z in range(-radius, radius + 1):
		for x in range(-radius, radius + 1):
			var key := center + Vector2i(x, z)
			if not _cells.has(key) and x * x + z * z <= radius * radius:
				_pending.append(key)
	_pending.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return a.distance_squared_to(center) < b.distance_squared_to(center))


func _update_lod(visual: MultiMeshInstance3D, camera: Vector3) -> void:
	var bounds := visual.multimesh.custom_aabb
	var local := camera - visual.position
	var distance := local.distance_to(bounds.get_center())
	var reach: Vector2 = REACH[_detail]
	var already_near := visual.multimesh.mesh == _meshes[0] and visual.visible
	var near := reach.x > 0.0 and distance < reach.x + (1.3 if already_near else -1.3)
	if distance >= reach.y:
		visual.visible = false
		return
	var band := 0 if near else 1
	if visual.multimesh.mesh != _meshes[band]:
		visual.multimesh.mesh = _meshes[band]
		visual.material_override = _materials[band]
	visual.visible = true
	var density := 1.0 if near else lerpf(0.66, 0.06, smoothstep(reach.x, reach.y, distance))
	visual.multimesh.visible_instance_count = roundi(visual.multimesh.instance_count * density)


func _build_cell(key: Vector2i, camera: Vector3) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(key)
	var spacing := CELL_SIZE / GRID
	var origin := Vector2(key) * CELL_SIZE
	var order := range(GRID * GRID)
	# A stable random prefix lets distant batches submit fewer plants without clearing rows.
	for i in range(order.size() - 1, 0, -1):
		var other := rng.randi_range(0, i)
		var saved: int = order[i]
		order[i] = order[other]
		order[other] = saved
	var data := PackedFloat32Array()
	data.resize(order.size() * 16)
	data.fill(0.0)
	var written := 0
	var lowest := INF
	var highest := -INF
	for index: int in order:
		var point := Vector2(index % GRID + rng.randf(), index / GRID + rng.randf()) * spacing
		var sample: Vector2 = placement.call(origin + point)
		if rng.randf() >= sample.y:
			continue
		var yaw := rng.randf() * TAU
		var width := rng.randf_range(0.75, 1.34)
		var height := rng.randf_range(0.61, 1.38) * lerpf(0.74, 1.15, sample.y)
		var u := cos(yaw) * width
		var v := sin(yaw) * width
		var dry := clampf(0.47 * rng.randf() + 0.58 * (1.0 - sample.y), 0.0, 1.0)
		var tint := TINT_FRESH.lerp(TINT_DRY, dry).srgb_to_linear()
		lowest = minf(lowest, sample.x)
		highest = maxf(highest, sample.x)
		data[written] = u
		data[written + 2] = v
		data[written + 3] = point.x
		data[written + 5] = height
		data[written + 7] = sample.x - 0.026
		data[written + 8] = -v
		data[written + 10] = u
		data[written + 11] = point.y
		data[written + 12] = tint.r
		data[written + 13] = tint.g
		data[written + 14] = tint.b
		data[written + 15] = 1.0
		written += 16
	_cells[key] = null
	if written == 0:
		return
	data.resize(written)
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = _meshes[0]
	multimesh.instance_count = written / 16
	multimesh.buffer = data
	multimesh.custom_aabb = AABB(Vector3(-0.65, lowest - 0.1, -0.65),
		Vector3(CELL_SIZE + 1.3, highest - lowest + 0.9, CELL_SIZE + 1.3))
	var visual := MultiMeshInstance3D.new()
	visual.multimesh = multimesh
	visual.material_override = _materials[0]
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visual.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	visual.position = Vector3(origin.x, 0.0, origin.y)
	_update_lod(visual, camera)
	add_child(visual)
	_cells[key] = visual


func _blade_mesh(close_up: bool) -> Mesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := 5 if close_up else 3
	for i in count:
		var radial := Vector3.RIGHT.rotated(Vector3.UP, i * 2.399963)
		var side := radial.cross(Vector3.UP) * ((0.035 - i * 0.003) if close_up else 0.066)
		var root := radial * (0.01 + i * 0.026)
		var height := 0.22 + 0.054 * posmod(i * 7 + count, 5)
		var bend := 0.12 + i * 0.033
		var mid := root + Vector3.UP * height * 0.66 + radial * bend * 0.43
		var tip := root + Vector3.UP * height + radial * bend
		var vertices := [root - side, root + side, mid - side * 0.64, mid + side * 0.64, tip]
		var heights := [0.0, 0.0, 0.62, 0.62, 1.0]
		var indices := [0, 1, 2, 2, 1, 3, 2, 3, 4] if close_up and i < 2 else [0, 1, 4]
		for index: int in indices:
			surface.set_uv(Vector2(0.0, heights[index]))
			surface.set_normal((Vector3.UP + radial * 0.42).normalized())
			surface.add_vertex(vertices[index])
	surface.index()
	return surface.commit()
