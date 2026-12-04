extends "res://map_geometry.gd"

## Wide Awake is an original roadside forecourt with indoor and outdoor build space.
## The forecourt origin is flat and unobstructed for joining players and starter props.

const Atmosphere := preload("res://atmosphere.gd")
const Forest := preload("res://forest.gd")

var _asphalt := _surface(preload("res://assets/textures/asphalt_03_diff_1k.jpg"), 4.4,
		preload("res://assets/textures/asphalt_03_nor_gl_512.png"))
var _gravel := _surface(preload("res://assets/textures/aerial_grass_rock_diff_1k.jpg"), 6.0,
		preload("res://assets/textures/aerial_grass_rock_nor_gl_512.png"))
var _concrete := _surface(preload("res://assets/textures/concrete_floor_worn_001_diff_1k.jpg"), 3.5,
		preload("res://assets/textures/concrete_floor_worn_001_nor_gl_512.png"))
var _brick := _surface(preload("res://assets/textures/red_bricks_04_diff_1k.jpg"), 2.5,
		preload("res://assets/textures/red_bricks_04_nor_gl_512.png"))
var _tiles := _surface(preload("res://assets/textures/long_white_tiles_diff_1k.jpg"), 1.3,
		preload("res://assets/textures/long_white_tiles_nor_gl_512.png"))
var _floor := _surface(preload("res://assets/textures/square_floor_diff_1k.jpg"), 2.0,
		preload("res://assets/textures/square_floor_nor_gl_512.png"))
var _steel := _color_material(Color("#253335"))
var _teal := _color_material(Color("#317c74"))
var _ivory := _color_material(Color("#e8e5d0"))
var _orange := _color_material(Color("#ef8044"))
var _yellow := _color_material(Color("#d1ad57"))
var _warm_tube := _color_material(Color("#ffb77b"), true)
var _white_tube := _color_material(Color("#d9eeea"), true)
var _glass := _color_material(Color(0.56, 0.81, 0.84, 0.24))


func _ready() -> void:
	var atmosphere := Atmosphere.new()
	atmosphere.name = "Atmosphere"
	add_child(atmosphere)
	_gravel.albedo_color = Color("#758368")
	_asphalt.roughness = 0.68
	_asphalt.albedo_color = Color("#8f9ba8")
	_glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_glass.roughness = 0.18
	_build_landscape()
	_build_streets()
	_build_market()
	_build_canopy()
	_build_service_bay()
	_build_court()
	_build_road_edge()
	_build_verges()


func _build_landscape() -> void:
	const EXTENT := 410.0
	const CELLS := 82
	const STEP := EXTENT * 2.0 / CELLS
	var noise := FastNoiseLite.new()
	noise.seed = 424133
	noise.frequency = 0.011
	noise.fractal_octaves = 3
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_material(_gravel)
	for z in CELLS + 1:
		for x in CELLS + 1:
			var point := Vector2(x * STEP - EXTENT, z * STEP - EXTENT)
			var verge := maxf(absf(point.x) - 132.0, absf(point.y) - 115.0)
			var swell := smoothstep(4.0, 98.0, verge)
			var height := -0.34 + swell * (13.0 + noise.get_noise_2dv(point) * 38.0)
			surface.add_vertex(Vector3(point.x, height, point.y))
	for row in CELLS:
		for col in CELLS:
			var a := row * (CELLS + 1) + col
			var b := a + CELLS + 1
			for index in [a, a + 1, b, a + 1, b + 1, b]:
				surface.add_index(index)
	surface.generate_normals()
	var visual := MeshInstance3D.new()
	visual.name = "Hills"
	visual.mesh = surface.commit()
	add_child(visual)


func _build_streets() -> void:
	_begin("Crossroads", Vector3.ZERO)
	_box(Vector3(0, -1.0, 0), Vector3(277, 1.6, 240), _gravel)
	_box(Vector3(0, -0.24, -7), Vector3(145, 0.48, 131), _asphalt)
	_box(Vector3(0, -0.20, 38), Vector3(263, 0.44, 17), _asphalt)
	_box(Vector3(-63, -0.22, -26), Vector3(13, 0.44, 104), _asphalt)
	_box(Vector3(18, -0.025, -19), Vector3(64, 0.20, 6.1), _concrete)
	for x in range(-124, 124, 8):
		_box(Vector3(x, 0.025, 38), Vector3(3.8, 0.008, 0.13), _yellow, false)
	for x in range(12, 48, 3):
		_box(Vector3(x, 0.012, -13), Vector3(0.11, 0.01, 5), _ivory, false)
	for z in range(-69, 89, 8):
		_box(Vector3(-63, 0.006, z), Vector3(0.11, 0.01, 3.7), _yellow, false)
	for i in 9:
		_box(Vector3(1.5, 0.027, 9.5 - i * 1.05), Vector3(3.6, 0.010, 0.54), _ivory, false)
	for x in [-31.0, 38.0, 62.0]:
		_box(Vector3(x, 0.12, 20.5), Vector3(16, 0.24, 3.0), _concrete)
		_box(Vector3(x, 0.23, 20.5), Vector3(14.7, 0.08, 1.95), _gravel, false)
	_finish()


func _build_market() -> void:
	_begin("WideAwakeMarket", Vector3(14, 0, -31))
	_box(Vector3(0, -0.055, 0), Vector3(43, 0.26, 17.6), _floor)
	_box(Vector3(0, 5.27, 0), Vector3(43.9, 0.48, 18.2), _steel)
	_box(Vector3(0, 2.60, -8.6), Vector3(43, 5.2, 0.35), _brick)
	for side in [-1.0, 1.0]:
		_box(Vector3(side * 21.35, 2.6, 0), Vector3(0.36, 5.2, 17.1), _brick)
		_box(Vector3(side * 11.7, 0.69, 8.6), Vector3(19.4, 1.38, 0.35), _tiles)
		_box(Vector3(side * 11.7, 2.38, 8.6), Vector3(19.4, 2.0, 0.20), _glass)
		for i in 6:
			_box(Vector3(side * (2.02 + i * 3.45), 2.32, 8.79), Vector3(0.15, 2.78, 0.24), _steel, false)
	_box(Vector3(0, 4.29, 8.64), Vector3(43.8, 1.86, 0.52), _teal)
	_box(Vector3(0, 3.43, 8.95), Vector3(43.8, 0.07, 0.14), _warm_tube, false)
	_box(Vector3(0, 5.23, 8.95), Vector3(43.8, 0.08, 0.16), _ivory, false)
	_box(Vector3(0, 0.066, 9.29), Vector3(4.5, 0.132, 1.5), _concrete)
	for x in [-2.10, 2.10]:
		_box(Vector3(x, 1.68, 8.76), Vector3(0.20, 3.36, 0.35), _steel)
	# Counter, central shelf aisles and refrigerated cases keep walkable gaps.
	_box(Vector3(-14.4, 0.58, 4.7), Vector3(7.8, 1.16, 1.44), _teal)
	_box(Vector3(-14.4, 1.21, 4.7), Vector3(7.95, 0.14, 1.54), _ivory)
	for x in [-7.0, 2.0, 11.0]:
		for end in [-1.0, 1.0]:
			_box(Vector3(x, 1.06, -1.8 + end * 3.0), Vector3(1.5, 2.0, 0.15), _steel)
		_box(Vector3(x, 1.02, -1.8), Vector3(0.14, 1.92, 6.1), _steel)
		for tier in range(4):
			_box(Vector3(x, 0.24 + tier * 0.52, -1.8), Vector3(1.54, 0.08, 6.1), _ivory, tier == 0)
			for slot in range(5):
				var shade := _teal if (tier + slot) % 2 == 0 else _orange
				_box(Vector3(x + 0.36, 0.43 + tier * 0.52, -4.05 + slot * 1.0),
						Vector3(0.57, 0.28, 0.67), shade, false)
	for i in 7:
		var x := 1.2 + i * 2.45
		_box(Vector3(x, 1.33, -7.96), Vector3(2.38, 2.50, 1.05), _steel)
		_box(Vector3(x, 1.45, -7.41), Vector3(2.10, 1.98, 0.08), _teal, false)
		_box(Vector3(x, 2.39, -7.35), Vector3(1.94, 0.09, 0.03), _white_tube, false)
	for x in [-14.0, 0.0, 14.0]:
		for z in [-4.8, 4.4]:
			_lamp(Vector3(x, 4.88, z), Color("#d4f0ff"), 3.0, 16.0)
	_finish()
	var logo := _sign("WIDE  AWAKE", Vector3(-8.0, 4.26, 8.94), 0.019)
	logo.modulate = Color("#fff0cc")
	var small := _sign("FOOD  /  FUEL   •   24H", Vector3(12.8, 4.25, 8.95), 0.0065)
	small.modulate = Color("#ffd09d")
	_sign("CHECKOUT", Vector3(-14.1, 3.42, 2.15), 0.006)


func _build_canopy() -> void:
	_begin("FuelCanopy", Vector3(-17.5, 0, -10))
	_box(Vector3(0, 5.88, 0), Vector3(32, 0.70, 12.7), _steel)
	_box(Vector3(0, 5.87, 6.40), Vector3(32.2, 0.64, 0.26), _teal, false)
	_box(Vector3(0, 5.53, 6.55), Vector3(32.4, 0.10, 0.10), _warm_tube, false)
	for x in [-11.2, 0.0, 11.2]:
		_box(Vector3(x, 0.08, 0), Vector3(2.53, 0.16, 5.18), _concrete)
		_box(Vector3(x, 2.87, -1.55), Vector3(0.38, 5.7, 0.48), _steel)
		_box(Vector3(x, 1.03, 0.8), Vector3(1.29, 1.82, 0.70), _teal)
		_box(Vector3(x, 1.57, 1.17), Vector3(0.96, 0.56, 0.10), _ivory, false)
		_box(Vector3(x, 1.62, 1.24), Vector3(0.50, 0.21, 0.06), _steel, false)
		for z in [-2.0, 2.94]:
			_box(Vector3(x, 0.48, z), Vector3(0.21, 0.96, 0.21), _yellow)
		_lamp(Vector3(x, 5.46, 0.2), Color("#ffd3a1"), 4.1, 18.0)
	_finish()
	_sign("WIDE AWAKE   /   FUEL", Vector3(0, 5.90, 6.56), 0.0054)

	_begin("RoadsideSign", Vector3(52, 0, 27))
	_box(Vector3(0, 4.1, 0), Vector3(0.58, 8.2, 0.58), _steel)
	_box(Vector3(0, 8.33, 0), Vector3(5.15, 1.82, 0.52), _teal)
	_box(Vector3(0, 7.49, 0.27), Vector3(5.15, 0.10, 0.13), _warm_tube, false)
	_finish()
	_sign("WIDE AWAKE", Vector3(0, 8.57, 0.29), 0.0047)
	_sign("OPEN 24 HOURS", Vector3(0, 7.95, 0.30), 0.0035)


func _build_service_bay() -> void:
	_begin("ServiceGarage", Vector3(53, 0, -47))
	_box(Vector3(0, -0.06, 0), Vector3(22.5, 0.24, 14.2), _concrete)
	for side in [-1.0, 1.0]:
		_box(Vector3(side * 11.0, 2.6, 0), Vector3(0.38, 5.2, 14.1), _brick)
		_box(Vector3(side * 8.12, 2.0, 7), Vector3(6.1, 4.0, 0.35), _brick)
	_box(Vector3(0, 2.6, -7), Vector3(22, 5.2, 0.38), _brick)
	_box(Vector3(0, 4.68, 7), Vector3(22.1, 1.32, 0.44), _steel)
	_box(Vector3(0, 5.4, 0), Vector3(22.9, 0.35, 14.7), _steel)
	_box(Vector3(-6.25, 1.04, -5.7), Vector3(3.7, 2.08, 1.2), _concrete)
	_lamp(Vector3(0, 5.13, 0), Color("#c9ddff"), 4.0, 19.0)
	_finish()
	_sign("SERVICE BAY", Vector3(0, 4.56, 7.26), 0.0075)


func _build_court() -> void:
	_begin("PracticeCourt", Vector3(-39, 0, -56))
	_box(Vector3(0, 0.01, 0), Vector3(28, 0.18, 22), _concrete)
	for side in [-1.0, 1.0]:
		_box(Vector3(side * 12.9, 0.105, 0), Vector3(0.095, 0.012, 20.0), _ivory, false)
		_box(Vector3(0, 0.105, side * 9.95), Vector3(25.9, 0.012, 0.095), _ivory, false)
	_box(Vector3(0, 0.105, -5.4), Vector3(5.4, 0.012, 0.10), _ivory, false)
	_box(Vector3(0, 1.86, -10.5), Vector3(0.24, 3.71, 0.28), _steel)
	_box(Vector3(0, 3.44, -10.04), Vector3(1.65, 1.02, 0.13), _ivory)
	_box(Vector3(0, 3.04, -9.70), Vector3(0.58, 0.06, 0.56), _orange, false)
	_lamp(Vector3(0, 6.1, -10.75), Color("#cddafa"), 4.5, 27.0)
	_box(Vector3(0, 2.95, -10.76), Vector3(0.22, 5.9, 0.22), _steel)
	_finish()


func _build_road_edge() -> void:
	_begin("VergeRetainingWalls", Vector3.ZERO)
	for side in [-1.0, 1.0]:
		_box(Vector3(side * 137, 0.56, 0), Vector3(1, 1.35, 237), _concrete)
		_box(Vector3(0, 0.56, side * 118), Vector3(274, 1.35, 1), _concrete)
		for x in [-44.0, 34.0, 98.0]:
			var z: float = side * 47.0
			_box(Vector3(x, 3.44, z), Vector3(0.21, 6.88, 0.21), _steel)
			_lamp(Vector3(x, 6.64, z - side * 0.87), Color("#ffd2a2"), 3.7, 23.0)
	_finish()


func _build_verges() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 711429
	var trees: Array[Transform3D] = []
	var grass: Array[Transform3D] = []
	for i in 155:
		var x := rng.randf_range(-132.0, 132.0)
		var z := rng.randf_range(-114.0, 112.0)
		if (absf(x) < 73.0 and z > -73.0 and z < 58.0) or absf(z - 38.0) < 10.0:
			continue
		var pos := Vector3(x, -0.22, z)
		var scale := rng.randf_range(0.75, 1.45)
		trees.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0.0, TAU)).scaled(Vector3.ONE * scale), pos))
		for tuft in 9:
			var offset := Vector3(rng.randf_range(-3.2, 3.2), 0.0, rng.randf_range(-3.2, 3.2))
			grass.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0.0, TAU)), pos + offset))
	for planter_x in [-31.0, 38.0, 62.0]:
		for i in 33:
			var spot := Vector3(planter_x + rng.randf_range(-7.3, 7.3), 0.27, rng.randf_range(19.61, 21.39))
			var scale := Vector3.ONE * rng.randf_range(0.75, 1.35)
			grass.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0.0, TAU)).scaled(scale), spot))
	Forest.populate(self, trees, grass)


func _lamp(at: Vector3, tint: Color, energy: float, reach: float) -> void:
	_box(at + Vector3.UP * 0.095, Vector3(1.74, 0.22, 0.43), _steel, false)
	_box(at, Vector3(1.52, 0.055, 0.32), _white_tube, false)
	var light := SpotLight3D.new()
	light.position = at - Vector3.UP * 0.11
	light.rotation.x = -PI * 0.5
	light.light_color = tint
	light.light_energy = energy
	light.spot_range = reach
	light.spot_angle = 64.0
	light.spot_attenuation = 0.7
	light.distance_fade_enabled = true
	light.distance_fade_begin = 82.0
	light.distance_fade_shadow = 44.0
	light.distance_fade_length = 20.0
	light.set_meta("shadow_fixture", reach < 20.0)
	light.add_to_group("industrial_lights")
	_body.add_child(light)
