extends Node3D

const GRASS := preload("res://meadow.gdshader")
const CELL_SIZE := 12.0
const TUFTS := preload("res://assets/textures/meadow_clumps.png")
const GRID := 25
const STRIDE := 16
const REACH := [Vector2(0, 31), Vector2(13, 37), Vector2(17, 46), Vector2(19, 52)]
const TINT_DRY := Color(1.22, 1.10, 0.87)
const TINT_FRESH := Color(0.91, 1.08, 0.97)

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
		material.set_shader_parameter("billboard", band == 1)
		material.set_shader_parameter("clumps", TUFTS)
		_materials.append(material)
		_meshes.append(_clump_mesh(band == 0))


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
	data.resize(order.size() * STRIDE)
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
		var width := rng.randf_range(0.83, 1.33)
		var height := rng.randf_range(0.67, 1.38) * lerpf(0.77, 1.23, sample.y)
		var u := cos(yaw) * width
		var v := sin(yaw) * width
		var dry := clampf(0.47 * rng.randf() + 0.58 * (1.0 - sample.y), 0.0, 1.0)
		var tint := TINT_FRESH.lerp(TINT_DRY, dry)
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
		data[written + 15] = (rng.randi_range(0, 3) + 0.5) * 0.25
		written += STRIDE
	_cells[key] = null
	if written == 0:
		return
	data.resize(written)
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = _meshes[0]
	multimesh.instance_count = written / STRIDE
	multimesh.buffer = data
	multimesh.custom_aabb = AABB(Vector3(-0.84, lowest - 0.1, -0.84),
		Vector3(CELL_SIZE + 1.68, highest - lowest + 0.9, CELL_SIZE + 1.68))
	var visual := MultiMeshInstance3D.new()
	visual.multimesh = multimesh
	visual.material_override = _materials[0]
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visual.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	visual.position = Vector3(origin.x, 0.0, origin.y)
	_update_lod(visual, camera)
	add_child(visual)
	_cells[key] = visual


func _clump_mesh(close: bool) -> Mesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for card in (2 if close else 1):
		var side := Vector3.RIGHT.rotated(Vector3.UP, card * 1.26)
		var bend := side.cross(Vector3.UP) * (0.10 if close else 0.0)
		var width := (0.83 - card * 0.10) if close else 1.08
		var height := (0.39 - card * 0.052) if close else 0.35
		var vertices := [
			-side * width * 0.5, side * width * 0.5,
			-side * width * 0.5 + Vector3.UP * height + bend,
			side * width * 0.5 + Vector3.UP * height + bend,
		]
		var uvs := [Vector2(0, 1), Vector2(1, 1), Vector2(0, 0), Vector2(1, 0)]
		for index in [0, 2, 1, 1, 2, 3]:
			surface.set_uv(uvs[index])
			surface.set_uv2(Vector2(card, 0))
			surface.set_normal(Vector3.UP)
			surface.add_vertex(vertices[index])
	surface.index()
	return surface.commit()
