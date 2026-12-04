extends Node3D

const GRASS := preload("res://meadow.gdshader")
const CELL_SIZE := 18.0
const REACH := [Vector2(36, 0), Vector2(51, 20), Vector2(66, 29), Vector2(85, 40)]
const GRID := [26, 38]
const TINT_DRY := Color("#9a9166")
const TINT_FRESH := Color("#586a35")

var placement: Callable
var _cells: Dictionary[Vector3i, MultiMeshInstance3D] = {}
var _pending: Array[Vector3i] = []
var _generating_around := Vector2i(99999, 99999)
var _materials: Array[ShaderMaterial] = []
var _meshes: Array[Mesh] = []
var _detail := 2


func _ready() -> void:
	add_to_group("meadow")
	for tier in 2:
		var material := ShaderMaterial.new()
		material.shader = GRASS
		_materials.append(material)
		_meshes.append(_blade_mesh(tier > 0))
	_set_reach()


func set_detail(detail: int) -> void:
	if detail == _detail:
		return
	_detail = detail
	_set_reach()
	_generating_around = Vector2i(99999, 99999)


func _set_reach() -> void:
	for tier in _materials.size():
		var reach: float = REACH[_detail][tier]
		_materials[tier].set_shader_parameter("reach", Vector2(reach * 0.72, reach))
	for key in _cells:
		var visual := _cells[key]
		if is_instance_valid(visual):
			visual.visibility_range_end = float(REACH[_detail][key.z]) + CELL_SIZE


func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if not camera:
		return
	var position := to_local(camera.global_position)
	var cell := Vector2i((Vector2(position.x, position.z) / CELL_SIZE).floor())
	if cell != _generating_around:
		_generating_around = cell
		_queue_nearby(cell)
	if not _pending.is_empty():
		_build_cell(_pending.pop_front())


func _queue_nearby(center: Vector2i) -> void:
	_pending.clear()
	for key in _cells.keys():
		var reach: float = REACH[_detail][key.z]
		if reach == 0.0 or Vector2(key.x - center.x, key.y - center.y).length() * CELL_SIZE > reach + 2.6 * CELL_SIZE:
			if is_instance_valid(_cells[key]):
				_cells[key].queue_free()
			_cells.erase(key)
	for tier in 2:
		var reach: float = REACH[_detail][tier]
		if reach == 0.0:
			continue
		var radius := ceili(reach / CELL_SIZE + 1.5)
		for z in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				var key := Vector3i(center.x + x, center.y + z, tier)
				if not _cells.has(key) and Vector2(x, z).length() * CELL_SIZE <= reach + 1.5 * CELL_SIZE:
					_pending.append(key)
	_pending.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		return Vector2i(a.x, a.y).distance_squared_to(center) < Vector2i(b.x, b.y).distance_squared_to(center))


func _build_cell(key: Vector3i) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(key)
	var tier := key.z
	var count: int = GRID[tier]
	var spacing := CELL_SIZE / count
	var origin := Vector2(key.x, key.y) * CELL_SIZE
	var data := PackedFloat32Array()
	data.resize(count * count * 16)
	data.fill(0.0)
	var written := 0
	var lowest := INF
	var highest := -INF
	for row in count:
		for column in count:
			var point := Vector2(column + rng.randf(), row + rng.randf()) * spacing
			var sample: Vector2 = placement.call(origin + point)
			if rng.randf() >= sample.y:
				continue
			var yaw := rng.randf() * TAU
			var width := rng.randf_range(0.72, 1.38)
			var height := rng.randf_range(0.45, 1.37)
			var u := cos(yaw) * width
			var v := sin(yaw) * width
			var tint := TINT_FRESH.lerp(TINT_DRY, pow(rng.randf(), 2.1)).srgb_to_linear()
			lowest = minf(lowest, sample.x)
			highest = maxf(highest, sample.x)
			data[written] = u
			data[written + 2] = v
			data[written + 3] = point.x
			data[written + 5] = height
			data[written + 7] = sample.x - 0.022
			data[written + 8] = -v
			data[written + 10] = u
			data[written + 11] = point.y
			data[written + 12] = tint.r
			data[written + 13] = tint.g
			data[written + 14] = tint.b
			data[written + 15] = 1.0
			written += 16
	# Remember empty cells too, including building footprints and the test platform.
	_cells[key] = null
	if written == 0:
		return
	data.resize(written)
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = _meshes[tier]
	multimesh.instance_count = written / 16
	multimesh.buffer = data
	multimesh.custom_aabb = AABB(Vector3(-0.6, lowest - 0.1, -0.6),
		Vector3(CELL_SIZE + 1.2, highest - lowest + 0.85, CELL_SIZE + 1.2))
	var visual := MultiMeshInstance3D.new()
	visual.multimesh = multimesh
	visual.material_override = _materials[tier]
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visual.position = Vector3(origin.x, 0.0, origin.y)
	visual.visibility_range_end = float(REACH[_detail][tier]) + CELL_SIZE
	add_child(visual)
	_cells[key] = visual


func _blade_mesh(close_up: bool) -> Mesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := 5 if close_up else 3
	for blade in count:
		var radial := Vector3.RIGHT.rotated(Vector3.UP, blade * 2.399963)
		var side := radial.cross(Vector3.UP) * (0.024 - blade * 0.002)
		var root := radial * (0.010 + blade * 0.033)
		var height := 0.20 + 0.061 * posmod(blade * 7 + count, 4)
		var bend := 0.11 + blade * 0.021
		var middle := root + Vector3.UP * height * 0.56 + radial * bend * 0.34
		var tip := root + Vector3.UP * height + radial * bend
		var vertices := [root - side, root + side, middle - side * 0.59, middle + side * 0.59, tip]
		var indices := [0, 1, 2, 2, 1, 3, 2, 3, 4] if close_up and blade < 3 else [0, 1, 4]
		for index: int in indices:
			surface.set_uv(Vector2(0.0, [0.0, 0.0, 0.56, 0.56, 1.0][index]))
			surface.set_normal(Vector3.UP)
			surface.add_vertex(vertices[index])
	surface.index()
	return surface.commit()
