extends Node3D

const YARD := Rect2(-153.0, -94.0, 120.0, 94.0)
const ACCESS := Rect2(-33.0, -19.0, 21.0, 10.0)

var _asphalt := _surface(preload("res://assets/textures/asphalt_03_diff_1k.jpg"), 4.0)
var _concrete := _surface(preload("res://assets/textures/concrete_floor_worn_001_diff_1k.jpg"), 4.0,
		preload("res://assets/textures/concrete_floor_worn_001_nor_gl_512.png"))
var _metal := _surface(preload("res://assets/textures/corrugated_iron_02_diff_1k.jpg"), 2.2,
		preload("res://assets/textures/corrugated_iron_02_nor_gl_512.png"))
var _brick := _surface(preload("res://assets/textures/red_bricks_04_diff_1k.jpg"), 2.8,
		preload("res://assets/textures/red_bricks_04_nor_gl_512.png"))
var _wood := _surface(preload("res://assets/textures/plywood_diff_1k.jpg"), 2.0)
var _steel := _color_material(Color("#26333b"))
var _glass := _color_material(Color("#233c46"))
var _paint := _color_material(Color("#caa65c"))
var _bulbs := _color_material(Color("#e2e9dd"), true)
var _walls: Dictionary
var _gable_surface: SurfaceTool
var _body: StaticBody3D


func _ready() -> void:
	_asphalt.albedo_color = Color("#959b9b")
	_metal.metallic = 0.27
	_metal.roughness = 0.62
	_glass.roughness = 0.25
	_glass.metallic = 0.32

	_begin("ServiceRoad", Vector3.ZERO)
	for area in [YARD, ACCESS]:
		var center: Vector2 = area.get_center()
		_box(Vector3(center.x, -0.13, center.y), Vector3(area.size.x, 0.30, area.size.y), _asphalt)
	for x in range(-140, -43, 8):
		_box(Vector3(x, 0.024, -34.0), Vector3(2.9, 0.014, 0.15), _paint, false)
	for x in range(-29, -12, 5):
		_box(Vector3(x, 0.024, -14.0), Vector3(2.1, 0.014, 0.13), _paint, false)
	_finish()

	_warehouse("WarehouseA", Vector3(-113, 0, -65), 34.0, 28.0, Color("#83a8b3"), 9.4)
	_warehouse("WarehouseB", Vector3(-64, 0, -64), 35.0, 26.0, Color("#aaa28a"), 7.9)
	_small_building("Workshop", Vector3(-130, 0, -18), 25.0, 17.0, 5.1, _brick, 6.6)
	_small_building("SiteOffice", Vector3(-57, 0, -19), 18.0, 15.0, 4.1, _concrete, 3.2)


func _warehouse(label: String, center: Vector3, width: float, depth: float, color: Color, height: float) -> void:
	var wall := _metal.duplicate() as StandardMaterial3D
	wall.albedo_color = color
	var roof := _metal.duplicate() as StandardMaterial3D
	roof.albedo_color = color.lightened(0.24)
	_begin(label, center)
	var half := width * 0.5
	var front := depth * 0.5
	var opening := 10.6
	var door_height := 5.65
	_box(Vector3(0, 0.04, 0), Vector3(width + 0.1, 0.08, depth + 0.25), _concrete)
	_box(Vector3(0, (height + door_height) * 0.5, front),
			Vector3(width, height - door_height, 0.35), wall)
	for side in [-1.0, 1.0]:
		_box(Vector3(side * (half + opening * 0.5) * 0.5, door_height * 0.5, front),
				Vector3(half - opening * 0.5, door_height, 0.35), wall)
		_box(Vector3(side * half, height * 0.5, 0), Vector3(0.35, height, depth), wall)
		_box(Vector3(side * opening * 0.5, door_height * 0.5, front + 0.27),
				Vector3(0.25, door_height, 0.33), _steel, false)
		_box(Vector3(side * half, 0.58, 0), Vector3(0.52, 1.15, depth), _concrete, false)
		_box(Vector3(side * half * 0.5, height + 0.78, 0),
				Vector3(half * 1.027 + 0.65, 0.31, depth + 1.3), roof, true,
				Basis(Vector3.BACK, -side * atan2(1.56, half)))
		for row in [-1.0, 0.0, 1.0]:
			var z: float = row * (front - 2.9)
			_box(Vector3(side * (half - 0.38), height * 0.5, z), Vector3(0.40, height, 0.43), _steel, false)
	_gable(front + 0.16, half, height, 1.56, wall, true)
	_box(Vector3(0, height * 0.5, -front), Vector3(width, height, 0.36), wall)
	_gable(-front - 0.17, half, height, 1.56, wall, false)
	_box(Vector3(0, door_height + 0.16, front + 0.24), Vector3(opening + 0.5, 0.34, 0.52), _steel, false)
	for i in 4:
		_box(Vector3(-7.5 + i * 5.0, height - 1.30, front + 0.19),
				Vector3(3.9, 0.93, 0.07), _glass, false)
	_box(Vector3(0, 0.044, front + 1.1), Vector3(opening + 1.2, 0.086, 2.2), _concrete)
	for side in [-1.0, 1.0]:
		_box(Vector3(side * (opening * 0.5 + 0.40), 0.52, front + 1.45),
				Vector3(0.20, 1.05, 0.20), _paint)
		_box(Vector3(side * 4.9, 0.087, 0.0), Vector3(0.10, 0.01, depth - 4.0), _paint, false)
	for z: float in [-front * 0.57, front * 0.40]:
		_box(Vector3(0, height - 1.37, z), Vector3(width - 0.7, 0.26, 0.36), _steel, false)
		_fixture(Vector3(0, height - 1.6, z), 14.0, Color("#dbeaff"), true)
	for tier in 3:
		_box(Vector3(-half + 2.5, 0.56 + tier * 1.1, -front + 3.0),
				Vector3(2.3 - tier * 0.32, 1.1, 2.25), _wood)
		_box(Vector3(half - 3.0, 0.42, -front + 2.3 + tier * 1.5),
				Vector3(1.5, 0.83, 1.45), _wood)
	_finish()
	_sign(label.replace("Warehouse", "WAREHOUSE  "), Vector3(0, door_height + 1.18, front + 0.24), 0.012)


func _small_building(label: String, center: Vector3, width: float, depth: float,
		height: float, facade: Material, opening: float) -> void:
	_begin(label, center)
	var half := width * 0.5
	var front := depth * 0.5
	var header := minf(height - 0.65, 3.15)
	_box(Vector3(0, 0.04, 0), Vector3(width + 0.10, 0.08, depth + 0.25), _concrete)
	_box(Vector3(0, height * 0.5, -front), Vector3(width, height, 0.32), facade)
	_box(Vector3(0, (height + header) * 0.5, front), Vector3(width, height - header, 0.32), facade)
	for side in [-1.0, 1.0]:
		_box(Vector3(side * half, height * 0.5, 0), Vector3(0.32, height, depth), facade)
		var facade_center: float = side * (half + opening * 0.5) * 0.5
		_box(Vector3(facade_center, header * 0.5, front), Vector3(half - opening * 0.5, header, 0.32), facade)
		_box(Vector3(facade_center, 1.92, front + 0.176), Vector3(half * 0.43, 1.17, 0.05), _glass, false)
		_box(Vector3(facade_center, 1.27, front + 0.29), Vector3(half * 0.46, 0.12, 0.28), _steel, false)
	_box(Vector3(0, height + 0.08, 0), Vector3(width + 0.68, 0.38, depth + 0.71), _steel)
	_box(Vector3(0, header - 0.03, front + 0.54), Vector3(opening + 0.7, 0.14, 1.22), _steel, false)
	_box(Vector3(0, 0.039, front + 0.99), Vector3(opening + 0.9, 0.076, 2.0), _concrete)
	_box(Vector3(-half + 1.85, 0.55, -front + 1.1), Vector3(2.9, 1.1, 1.2), _wood)
	_fixture(Vector3(0, height - 0.48, -front * 0.4), 10.2, Color("#ffe4b5"), true)
	_finish()
	_sign("WORKSHOP" if label == "Workshop" else "SITE OFFICE",
			Vector3(0, header + 0.44, front + 0.22), 0.008)


func _fixture(at: Vector3, distance_limit: float, tint: Color, shadows: bool) -> void:
	_box(at + Vector3.UP * 0.07, Vector3(2.25, 0.14, 0.42), _steel, false)
	_box(at, Vector3(2.03, 0.07, 0.30), _bulbs, false)
	var light := SpotLight3D.new()
	light.position = at - Vector3.UP * 0.10
	light.rotation.x = -PI * 0.5
	light.light_color = tint
	light.light_energy = 4.1
	light.spot_range = distance_limit
	light.spot_angle = 57.0
	light.spot_attenuation = 0.75
	light.spot_angle_attenuation = 0.65
	light.shadow_enabled = shadows
	light.distance_fade_enabled = true
	light.distance_fade_begin = 48.0
	light.distance_fade_shadow = 29.0
	light.distance_fade_length = 14.0
	light.light_bake_mode = Light3D.BAKE_DISABLED
	light.add_to_group("industrial_lights")
	_body.add_child(light)


func _begin(label: String, position: Vector3) -> void:
	_body = StaticBody3D.new()
	_body.name = label
	_body.position = position
	add_child(_body)
	_walls = {}
	_gable_surface = null


func _box(at: Vector3, size: Vector3, material: Material, solid := true, orientation := Basis.IDENTITY) -> void:
	var cube := BoxMesh.new()
	cube.size = size
	var pose := Transform3D(orientation, at)
	if not _walls.has(material):
		var surface := SurfaceTool.new()
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		surface.set_material(material)
		_walls[material] = surface
	_walls[material].append_from(cube, 0, pose)
	if solid:
		var collision := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = size
		collision.shape = shape
		collision.transform = pose
		_body.add_child(collision)


func _gable(z: float, half_width: float, height: float, rise: float, material: Material, front: bool) -> void:
	if _gable_surface == null:
		_gable_surface = SurfaceTool.new()
		_gable_surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		_gable_surface.set_material(material)
	var surface := _gable_surface
	var low_left := Vector3(-half_width, height - 0.07, z)
	var low_right := Vector3(half_width, height - 0.07, z)
	var peak := Vector3(0, height + rise, z)
	# Both the interior and exterior of the roof are visible.
	for side in [front, not front]:
		surface.set_normal(Vector3.BACK if side else Vector3.FORWARD)
		surface.add_vertex(low_left)
		surface.add_vertex(peak if side else low_right)
		surface.add_vertex(low_right if side else peak)
	var collision := CollisionShape3D.new()
	var shape := ConvexPolygonShape3D.new()
	var thickness := Vector3.BACK * (0.32 if front else -0.32)
	shape.points = PackedVector3Array([low_left, peak, low_right, low_left - thickness, peak - thickness, low_right - thickness])
	collision.shape = shape
	_body.add_child(collision)


func _finish() -> void:
	var mesh := ArrayMesh.new()
	for tool: SurfaceTool in _walls.values():
		tool.index()
		tool.commit(mesh)
	if _gable_surface:
		_gable_surface.commit(mesh)
	var visual := MeshInstance3D.new()
	visual.mesh = mesh
	_body.add_child(visual)


func _sign(text: String, at: Vector3, pixel_size: float) -> void:
	var sign := Label3D.new()
	sign.text = text
	sign.font_size = 68
	sign.pixel_size = pixel_size
	sign.outline_size = 7
	sign.position = at
	sign.visibility_range_end = 150.0
	_body.add_child(sign)


static func _surface(texture: Texture2D, repeat_size: float, normal: Texture2D = null) -> StandardMaterial3D:
	var surface := StandardMaterial3D.new()
	surface.albedo_texture = texture
	surface.roughness = 0.91
	surface.uv1_triplanar = true
	surface.uv1_world_triplanar = true
	surface.uv1_scale = Vector3.ONE / repeat_size
	surface.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	if normal:
		surface.normal_texture = normal
		surface.normal_enabled = true
		surface.normal_scale = 0.55
	return surface


static func _color_material(color: Color, emissive := false) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.71
	material.emission_enabled = emissive
	if emissive:
		material.emission = color
		material.emission_energy_multiplier = 1.25
	return material
