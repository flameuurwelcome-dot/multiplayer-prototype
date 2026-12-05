extends "res://map_geometry.gd"

const Atmosphere := preload("res://atmosphere.gd")
const StudioLighting := preload("res://studio_lighting.gd")
const StudioConsole := preload("res://studio_console.gd")
const SWEEP_FLOOR := 0.022
const STAGE_MARK := Vector3(0.0, 0.117, -8.1)
const WALL_PANELS := 9
const WALL_PANEL_SPACING := 3.45
const CONCRETE := preload("res://assets/textures/concrete_floor_worn_001_diff_1k.jpg")
const CONCRETE_NORMAL := preload("res://assets/textures/concrete_floor_worn_001_nor_gl_512.png")

var _floor := _surface(CONCRETE, 4.8, CONCRETE_NORMAL)
var _plaster := _surface(CONCRETE, 3.6, CONCRETE_NORMAL)
var _steel := _color_material(Color("#303437"))
var _trim := _color_material(Color("#666964"))
var _panel := _color_material(Color("#374548"))
var _paint := _color_material(Color("#b49765"))
var menu_preview := false
var lighting: StudioLighting
var console: StudioConsole
var _shadow_layout: PackedInt32Array
var _shadow_atlas_size := 0


func _ready() -> void:
	var viewport := get_viewport()
	_shadow_atlas_size = viewport.positional_shadow_atlas_size
	_shadow_layout = StudioLighting.reserve_shadow_slots(viewport, menu_preview)
	viewport.add_to_group("studio_viewports")
	var atmosphere := Atmosphere.new()
	atmosphere.name = "Atmosphere"
	atmosphere.indoor = true
	add_child(atmosphere)
	if menu_preview:
		atmosphere.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		atmosphere.environment.ambient_light_color = Color("#bac7d1")
		atmosphere.environment.ambient_light_energy = 0.39
	lighting = StudioLighting.new()
	lighting.name = "Lighting"
	add_child(lighting)
	_floor.albedo_color = Color("#aba8a2")
	_floor.roughness = 0.67
	_floor.normal_scale = 0.40
	_plaster.albedo_color = Color("#707879")
	_plaster.normal_scale = 0.20
	_light_stage()
	_build_room()
	_build_cyclorama()
	_build_turntable()
	_build_rig()
	lighting.set_environment(atmosphere.environment)
	if not menu_preview:
		console = StudioConsole.new()
		console.lighting = lighting
		console.position = Vector3(0, 0, 15.8)
		console.rotation.y = PI
		add_child(console)
		lighting.control_position = console.to_global(StudioConsole.CENTER)


func _exit_tree() -> void:
	var viewport := get_viewport()
	if viewport:
		viewport.remove_from_group("studio_viewports")
		viewport.positional_shadow_atlas_size = _shadow_atlas_size
		for quadrant in _shadow_layout.size():
			viewport.set_positional_shadow_atlas_quadrant_subdiv(quadrant, _shadow_layout[quadrant])
	super._exit_tree()


func _build_room() -> void:
	_begin("Soundstage", Vector3.ZERO)
	_box(Vector3(0, -0.22, 2), Vector3(34, 0.44, 32), _floor)
	_box(Vector3(0, 7.36, 2), Vector3(34, 0.72, 32), _steel)
	for side in [-1.0, 1.0]:
		var wing := "Left" if side < 0.0 else "Right"
		var rail_lens := _spot(wing + " wall strips", Vector3(side * 16.0, 3.55, 3.44),
				Vector3(side * 16.56, 1.0, 3.44), Color("#ffd3a1"), 0.95, 6.5, 120, false, true)
		var door_lens := _spot(wing + " bay wash", Vector3(side * 9.7, 5.2, -8.5),
				Vector3(side * 12.0, 1.6, -13.6), Color("#f4d7b5"), 3.0, 13, 49)
		_box(Vector3(side * 16.9, 3.5, 2), Vector3(0.28, 7.0, 32), _plaster)
		_box(Vector3(0, 3.5, 2 + side * 15.9), Vector3(34, 7.0, 0.28), _plaster)
		for i in WALL_PANELS:
			var z := -12.0 + i * WALL_PANEL_SPACING
			_box(Vector3(side * 16.58, 3.5, z), Vector3(0.46, 7.0, 0.30), _steel)
			_box(Vector3(side * 16.56, 1.95, z + 1.64), Vector3(0.12, 2.55, 2.65), _panel, false)
			_box(Vector3(side * 16.46, 3.56, z + 1.64), Vector3(0.10, 0.13, 2.25), rail_lens, false)
		_box(Vector3(side * 7.12, 0.006, -8.6), Vector3(0.045, 0.012, 8), _paint, false)
		_box(Vector3(side * 8.42, 2.70, -12.28), Vector3(2.5, 5.4, 0.28), _steel)
		for slat in 9:
			var x: float = side * (7.28 + slat * 0.285)
			_box(Vector3(x, 2.70, -12.10), Vector3(0.18, 5.38, 0.11), _panel, false)
		_box(Vector3(side * 7.06, 2.70, -12.02), Vector3(0.055, 4.55, 0.08), door_lens, false)
		_box(Vector3(side * 11.9, 0.61, -11.5), Vector3(3.5, 1.22, 1.42), _steel)
		_box(Vector3(side * 11.9, 1.24, -11.5), Vector3(3.55, 0.10, 1.47), _trim, false)
		for edge in [-1.0, 1.0]:
			_box(Vector3(side * 11.9 + edge * 1.45, 0.61, -10.76), Vector3(0.09, 1.24, 0.09), _trim, false)
		_box(Vector3(side * 12.3, 2.29, -13.69), Vector3(4.15, 4.58, 0.30), _steel, false)
		for slat in 18:
			_box(Vector3(side * 12.3, 0.30 + slat * 0.225, -13.51), Vector3(3.82, 0.028, 0.05), _trim, false)
		var stand := Vector3(side * 4.88, 0.0, -10.4)
		_box(stand + Vector3.UP * 0.035, Vector3(0.88, 0.07, 0.11), _steel)
		_box(stand + Vector3.UP * 0.041, Vector3(0.11, 0.08, 0.88), _steel)
		_box(stand + Vector3.UP * 1.05, Vector3(0.085, 2.1, 0.085), _trim, false)
		var angle := Basis.looking_at(Vector3(-side * 1.0, 0.20, 0.58))
		_box(stand + Vector3.UP * 2.12, Vector3(0.56, 0.52, 0.40), _steel, false, angle)
		var lens_position := stand + Vector3.UP * 2.12 - angle.z * 0.21
		var stand_lens := _spot(wing + " stage stand", lens_position, lens_position - angle.z,
				Color("#c5dfed"), 0.55, 7, 44)
		_box(lens_position, Vector3(0.43, 0.39, 0.027), stand_lens, false, angle)
	_finish(true)


func _build_cyclorama() -> void:
	const WIDTH := 6.95
	const RADIUS := 2.8
	const START_Z := -9.35
	var points := PackedVector3Array([Vector3(0, SWEEP_FLOOR, -5.9)])
	var normals := PackedVector3Array([Vector3.UP])
	for i in 25:
		var angle := PI * 0.5 * i / 24.0
		points.append(Vector3(0, SWEEP_FLOOR + RADIUS * (1.0 - cos(angle)), START_Z - RADIUS * sin(angle)))
		normals.append(Vector3(0, cos(angle), sin(angle)))
	points.append(Vector3(0, 6.6, START_Z - RADIUS))
	normals.append(Vector3.BACK)

	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for row in points.size():
		for side in [-1.0, 1.0]:
			surface.set_normal(normals[row])
			surface.add_vertex(points[row] + Vector3(side * WIDTH, 0, 0))
	for row in points.size() - 1:
		var v := row * 2
		for index in [v, v + 2, v + 1, v + 1, v + 2, v + 3]:
			surface.add_index(index)
	var material := _surface(CONCRETE, 6.0, CONCRETE_NORMAL)
	material.albedo_color = Color("#637277")
	material.normal_scale = 0.14
	material.roughness = 0.85
	surface.set_material(material)
	var backdrop := MeshInstance3D.new()
	backdrop.name = "Cyclorama"
	backdrop.mesh = surface.commit()
	add_child(backdrop)
	backdrop.create_trimesh_collision()


func _build_turntable() -> void:
	var table := MeshInstance3D.new()
	table.name = "Turntable"
	var mesh := CylinderMesh.new()
	mesh.top_radius = 1.85
	mesh.bottom_radius = 1.94
	mesh.height = STAGE_MARK.y - SWEEP_FLOOR
	mesh.radial_segments = 72
	mesh.rings = 0
	table.mesh = mesh
	table.position = STAGE_MARK - Vector3.UP * mesh.height * 0.5
	table.material_override = _surface(CONCRETE, 3.4, CONCRETE_NORMAL)
	table.material_override.albedo_color = Color("#828b8a")
	table.material_override.roughness = 0.38
	add_child(table)
	table.create_trimesh_collision()


func _build_rig() -> void:
	_begin("LightingRig", Vector3.ZERO)
	for z in [-10.45, -4.3, 3.7, 11.2]:
		_box(Vector3(0, 6.36, z), Vector3(33.8, 0.29, 0.24), _steel)
		_box(Vector3(0, 6.54, z), Vector3(33.8, 0.07, 0.54), _trim, false)
	_finish()


func _light_stage() -> void:
	_begin("LightHousings", Vector3.ZERO)
	var subject := STAGE_MARK + Vector3.UP
	var key := Vector3(-5.15, 4.75, -3.65)
	var rim := Vector3(5.15, 4.75, -10.85)
	_softbox(key, subject, _spot("Stage key", key, subject, Color("#ffe0bb"), 4.2, 15, 36, true))
	_softbox(rim, subject, _spot("Stage rim", rim, subject, Color("#a8dfff"), 5.3, 15, 33, true))
	var fill := Vector3(2.65, 2.9, -4.9) if menu_preview else Vector3(3.0, 3.25, -3.0)
	_spot("Stage fill", fill, subject, Color("#d8e5ff"), 1.4 if menu_preview else 1.2, 11, 43)
	_spot("Backdrop wash", Vector3(1.4, 5.7, -8.7), Vector3(-0.6, 1.6, -12.0), Color("#aacbdf"), 1.55, 10, 48)
	for row in 3:
		var z: float = [-10.45, 3.7, 11.2][row]
		for x in [-11.0, 0.0, 11.0]:
			if x == 0.0 and z < 0.0:
				continue
			var at := Vector3(x, 5.91, z)
			var wing := "Left" if x < 0.0 else ("Right" if x > 0.0 else "Center")
			var lens := _spot("Ceiling %d · %s" % [row + 1, wing], at,
					at + Vector3(0.0, -5.0, 0.05), Color("#e5dccd"), 3.1, 14, 58)
			var fixture := Vector3(x * 0.955, 6.06, z)
			_box(fixture, Vector3(2.08, 0.14, 0.42), _steel, false)
			_box(fixture - Vector3.UP * 0.075, Vector3(1.97, 0.021, 0.32), lens, false)
	_finish(true)


func _softbox(point: Vector3, target: Vector3, lens: StandardMaterial3D) -> void:
	var aim := Basis.looking_at(target - point)
	_box(Vector3(point.x, 5.70, point.z), Vector3(0.14, 1.35, 0.14), _steel, false)
	_box(point + aim.z * 0.20, Vector3(2.22, 1.30, 0.38), _steel, false, aim)
	_box(point, Vector3(2.06, 1.14, 0.045), lens, false, aim)


func _spot(label: String, at: Vector3, target: Vector3, tint: Color, energy: float,
		reach: float, angle: float, stage_shadows := false, wall_strip := false) -> StandardMaterial3D:
	var light := SpotLight3D.new()
	light.name = "Fixture%d" % lighting.fixture_names.size()
	light.position = at + (target - at).normalized() * 0.13
	light.basis = Basis.looking_at(target - at)
	light.light_color = tint
	light.light_energy = energy
	light.spot_range = reach
	light.spot_angle = angle
	light.spot_angle_attenuation = 1.2
	light.light_bake_mode = Light3D.BAKE_DYNAMIC
	light.light_indirect_energy = 20.0 if wall_strip else 10.0
	light.shadow_enabled = stage_shadows or not menu_preview
	light.shadow_blur = 2.0
	if light.shadow_enabled:
		light.add_to_group("studio_lights")
	if stage_shadows:
		light.shadow_normal_bias = 1.4
		light.light_size = 0.14 if not menu_preview else 0.0
	lighting.add_child(light)
	var linked: Array[SpotLight3D] = []
	if wall_strip:
		for panel in WALL_PANELS:
			var offset := float(panel) - (WALL_PANELS - 1) * 0.5
			if is_zero_approx(offset):
				continue
			var strip := light.duplicate(Node.DUPLICATE_GROUPS) as SpotLight3D
			strip.position.z += offset * WALL_PANEL_SPACING
			lighting.add_child(strip, true)
			linked.append(strip)
	return lighting.register(light, label, linked)
