extends "res://map_geometry.gd"

const Atmosphere := preload("res://atmosphere.gd")
const DECKS := 5
const RISE := 4.25
const HALF_X := 67.0
const HALF_Z := 41.0
const WELL_END := 24.0
const WELL_EDGE := 10.6
const RAMP_X := 5.30
const STALL_WIDTH := 2.8
const STALLS := 18
const SPAWN := Vector3(0.0, 0.08, 32.5)
const STARTER_OFFSET := Vector3(13.0, 0.0, 25.5)
const FLOOR_COLOR := preload("res://assets/textures/garage/garage_floor_color.jpg")
const FLOOR_NORMAL := preload("res://assets/textures/garage/garage_floor_normal.png")
const WALL_COLOR := preload("res://assets/textures/garage/concrete_wall_009_color.jpg")
const WALL_NORMAL := preload("res://assets/textures/garage/concrete_wall_009_normal.png")
const LEVEL_COLORS := ["#b38e50", "#4e8d83", "#567ca4", "#ab6c54", "#827594"]
const SHADOW_SLOTS := [0, 2, 3, 4, 6]
const SHADOW_REFRESH := 0.15
const SHADOW_HANDOFF := 0.70

var _slab := _surface(FLOOR_COLOR, 2.7, FLOOR_NORMAL)
var _walls_concrete := _surface(WALL_COLOR, 2.5, WALL_NORMAL)
var _soffit := _surface(WALL_COLOR, 3.1, WALL_NORMAL)
var _curb := _color_material(Color("#8e8c82"))
var _steel := _color_material(Color("#303b3e"))
var _galvanized := _color_material(Color("#777e7a"))
var _glass := _color_material(Color("#344a4e"))
var _pipe := _color_material(Color("#713c32"))
var _paint := _color_material(Color("#e2decd"))
var _yellow := _color_material(Color("#d4a746"))
var _tube := _color_material(Color("#f5f0df"), true)
var _exit := _color_material(Color("#479274"), true)
var _shadow_fixtures: Array[Light3D] = []
var _active_shadows: Array[Light3D] = []
var _shadow_limit := 0
var _shadow_range := 0.0
var _shadow_timer := 0.0
var _shadow_origin := Vector3.INF
var _old_atlas_size := 0
var _old_atlas_layout := PackedInt32Array()


func _ready() -> void:
	var viewport := get_viewport()
	_old_atlas_size = viewport.positional_shadow_atlas_size
	# Give the small group of nearby casters equal-sized atlas tiles.
	for quadrant in 4:
		_old_atlas_layout.append(viewport.get_positional_shadow_atlas_quadrant_subdiv(quadrant))
		viewport.set_positional_shadow_atlas_quadrant_subdiv(quadrant, Viewport.SHADOW_ATLAS_QUADRANT_SUBDIV_4)
	add_to_group("garage_lighting")
	var atmosphere := Atmosphere.new()
	atmosphere.name = "Atmosphere"
	atmosphere.indoor = true
	add_child(atmosphere)
	var env := atmosphere.environment
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("#dce1e9")
	env.ambient_light_energy = 0.29
	env.sdfgi_energy = 1.2
	env.sdfgi_bounce_feedback = 0.40
	env.sdfgi_min_cell_size = 0.24
	var world_env: WorldEnvironment = atmosphere.get_child(0)
	world_env.set_meta("base_fog_density", 0.0017)
	world_env.set_meta("base_volumetric_fog_density", 0.0014)
	_slab.albedo_color = Color("#dedee5")
	_slab.roughness = 0.90
	_slab.roughness_texture = preload("res://assets/textures/garage/garage_floor_rough.jpg")
	_slab.normal_scale = 0.36
	_walls_concrete.albedo_color = Color("#d6dbdf")
	_walls_concrete.roughness = 0.83
	_walls_concrete.normal_scale = 0.32
	_soffit.albedo_color = Color("#9da2a8")
	_soffit.normal_scale = 0.22
	_tube.emission_energy_multiplier = 2.45
	_glass.roughness = 0.24
	_glass.metallic = 0.16
	_ambient_fill(_walls_concrete, 0.14)
	_ambient_fill(_soffit, 0.10)
	_ambient_fill(_slab, 0.07)
	for material in [_curb, _steel, _galvanized, _paint, _yellow, _pipe]:
		_ambient_fill(material, 0.085)
	for deck in DECKS:
		var accent := _color_material(Color(LEVEL_COLORS[deck]))
		_ambient_fill(accent, 0.12)
		_build_deck(deck, accent)
		_build_parking(deck, -1.0, accent)
		_build_parking(deck, 1.0, accent)
		_build_stairs(deck, accent)
		if deck + 1 < DECKS:
			for side: float in [-1.0, 1.0]:
				_build_ramp(deck, side)
	_begin("Roof", Vector3.ZERO)
	_box(Vector3(0, DECKS * RISE - 0.13, 0), Vector3(2.0 * HALF_X, 0.6, 2.0 * HALF_Z), _walls_concrete)
	_finish()


func _exit_tree() -> void:
	var viewport := get_viewport()
	if viewport:
		viewport.positional_shadow_atlas_size = _old_atlas_size
		for quadrant in _old_atlas_layout.size():
			viewport.set_positional_shadow_atlas_quadrant_subdiv(quadrant, _old_atlas_layout[quadrant])
	super._exit_tree()


func _ambient_fill(material: StandardMaterial3D, energy: float) -> void:
	# Keep distant concrete readable through both the light fades and the SDFGI cascade transition.
	material.emission_enabled = true
	material.emission = material.albedo_color
	if material.albedo_texture:
		material.emission_texture = material.albedo_texture
		material.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
	material.emission_energy_multiplier = energy


func set_shadow_quality(level: int, distance: float, atlas_size: int) -> void:
	get_viewport().positional_shadow_atlas_size = mini(atlas_size, 4096)
	_shadow_limit = SHADOW_SLOTS[level]
	_shadow_range = distance
	_shadow_origin = Vector3.INF
	_shadow_timer = 0.0
	if _shadow_limit == 0:
		for lamp in _active_shadows:
			lamp.shadow_enabled = false
		_active_shadows.clear()


func _process(delta: float) -> void:
	super._process(delta)
	if _shadow_limit == 0:
		return
	_shadow_timer -= delta
	if _shadow_timer > 0.0:
		return
	var camera := get_viewport().get_camera_3d()
	if camera and _shadow_origin.distance_squared_to(camera.global_position) > 0.16:
		_update_nearby_shadows(camera.global_position)
	_shadow_timer = SHADOW_REFRESH


func _update_nearby_shadows(origin: Vector3) -> void:
	_shadow_origin = origin
	var candidates := []
	for lamp in _shadow_fixtures:
		var distance := origin.distance_to(lamp.global_position)
		if distance <= _shadow_range and distance < lamp.distance_fade_begin:
			# Keep an existing caster until another fixture is meaningfully closer.
			var rank := distance - SHADOW_HANDOFF if lamp.shadow_enabled else distance
			candidates.append([rank, lamp])
	candidates.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var selected: Array[Light3D] = []
	var space := get_world_3d().direct_space_state
	var ray := PhysicsRayQueryParameters3D.create(origin, origin)
	for candidate: Array in candidates:
		var lamp: Light3D = candidate[1]
		ray.to = lamp.global_position
		var obstruction := space.intersect_ray(ray)
		var collider: Variant = obstruction.get("collider")
		if collider is StaticBody3D and collider.get_parent() == self:
			continue
		selected.append(lamp)
		if selected.size() == _shadow_limit:
			break
	for lamp in _active_shadows:
		if lamp not in selected:
			lamp.shadow_enabled = false
	for lamp in selected:
		if not lamp.shadow_enabled:
			lamp.shadow_enabled = true
	_active_shadows = selected


func _build_deck(deck: int, accent: StandardMaterial3D) -> void:
	_begin("P%d Ramp Hall" % (deck + 1), Vector3.UP * deck * RISE)
	for end: float in [-1.0, 1.0]:
		var landing_z := end * (HALF_Z + WELL_END) * 0.5
		_deck_slab(Vector3(0, 0, landing_z), Vector2(2.0 * WELL_EDGE, HALF_Z - WELL_END))
		_box(Vector3(0, 1.90, end * HALF_Z), Vector3(2.0 * WELL_EDGE + 0.05, 4.70, 0.50), _walls_concrete)
		_box(Vector3(0, 0.58, end * (HALF_Z - 0.26)), Vector3(2.0 * WELL_EDGE, 1.16, 0.03), accent, false)
		_box(Vector3(0, 0.40, end * WELL_END), Vector3(0.5, 0.80, 0.62), _curb)
		_box(Vector3(0, 0.84, end * (WELL_END + 0.31)), Vector3(0.27, 0.12, 0.055), _yellow, false)
		for lane: float in [-1.0, 1.0]:
			var going_up := lane == end
			if (going_up and deck + 1 >= DECKS) or (not going_up and deck == 0):
				_barrier(Vector3(lane * RAMP_X, 0, end * WELL_END), 10.1)
				continue
			_lane_arrow(Vector3(lane * RAMP_X, 0.012, end * 29.7), -end if going_up else end)
			var label := "P%d   /   UP" % (deck + 2) if going_up else "P%d   /   DOWN" % deck
			_board(label, Vector3(lane * RAMP_X, 3.20, end * 27.0), Vector2(4.0, 0.52), end, _steel)
		for x in [-7.7, 0.0, 7.7]:
			_fixture(Vector3(x, 3.67, landing_z - 1.6), true)
		_light(Vector3(0, 2.72, landing_z), Vector3.UP, Color("#f8edde"), 0.65, 5.0, 64.0, false)
		var plate := _sign("P%d" % (deck + 1), Vector3(0, 2.40, end * (HALF_Z - 0.27)), 0.024)
		plate.rotation.y = PI if end > 0.0 else 0.0
		plate.outline_size = 0
		plate.modulate = Color("#dedacf")
		plate.shaded = true
	if deck == 0:
		_box(Vector3(0, -0.20, 0), Vector3(2.0 * WELL_EDGE, 0.4, 2.0 * WELL_END), _slab)
	for side: float in [-1.0, 1.0]:
		var rail_x := side * WELL_EDGE
		_box(Vector3(rail_x, 0.28, 0), Vector3(0.22, 0.56, 2.0 * WELL_END), _curb)
		_box(Vector3(rail_x, 0.95, 0), Vector3(0.10, 0.11, 2.0 * WELL_END), _steel, false)
		for z in range(-22, 24, 4):
			_box(Vector3(rail_x, 0.74, z), Vector3(0.085, 0.48, 0.085), _steel, false)
	_finish(true)


func _build_parking(deck: int, side: float, accent: StandardMaterial3D) -> void:
	_begin("P%d %s Parking" % [deck + 1, "East" if side > 0.0 else "West"], Vector3.UP * deck * RISE)
	var mid_x := side * (HALF_X + WELL_EDGE) * 0.5
	var deck_width := HALF_X - WELL_EDGE
	_deck_slab(Vector3(mid_x, 0, 0), Vector2(deck_width, 2.0 * HALF_Z))
	for end: float in [-1.0, 1.0]:
		var z := end * HALF_Z
		_box(Vector3(mid_x, 1.90, z), Vector3(deck_width, 4.70, 0.50), _walls_concrete)
		_box(Vector3(mid_x, 0.58, z - end * 0.26), Vector3(deck_width, 1.16, 0.03), accent, false)
		for x in [20.5, 40.3, 56.7]:
			_fixture(Vector3(side * x, 3.66, end * 32.6), false)
		var sign := _sign("%s   /   P%d" % ["EAST" if side > 0.0 else "WEST", deck + 1],
			Vector3(mid_x, 2.46, z - end * 0.27), 0.012)
		sign.rotation.y = PI if end > 0.0 else 0.0
		sign.shaded = true
		sign.outline_size = 0
		if side > 0.0 or deck > 0:
			_crosswalk(side * 59.0, end * 28.4)
	if side < 0.0:
		_side_wall(side, -HALF_Z, HALF_Z, accent)
	else:
		_side_wall(side, -HALF_Z, -29.0, accent)
		_side_wall(side, -26.5, HALF_Z, accent)
		_box(Vector3(HALF_X, 3.33, -27.75), Vector3(0.50, 1.84, 2.5), _walls_concrete)
		_board("STAIRS   →", Vector3(64.5, 3.0, -26.3), Vector2(3.5, 0.48), 1.0, _steel)

	var painted_rows := [15.0, 28.6, 35.3, 48.6] if deck == DECKS - 1 else [15.0, 28.6, 35.3, 48.6, 63.8]
	for lane_x in [21.8, 42.0, 56.2]:
		for z in [-22.4, -11.2, 0.0, 11.2, 22.4]:
			if z != 0.0:
				_box(Vector3(side * lane_x, 0.010, z), Vector3(0.10, 0.012, 2.9), _yellow, false)
			_fixture(Vector3(side * lane_x, 3.66, z), true)
			if lane_x == 42.0:
				_light(Vector3(side * lane_x, 2.75, z), Vector3.UP, Color("#fff1df"), 0.54, 4.8, 65.0, false)
		for end: float in [-1.0, 1.0]:
			_lane_arrow(Vector3(side * lane_x + 1.6, 0.012, end * 24.4), 1.0)
			_lane_arrow(Vector3(side * lane_x - 1.6, 0.012, end * 24.4), -1.0)
	for x in painted_rows:
		for stall in STALLS + 1:
			var z := (float(stall) - STALLS * 0.5) * STALL_WIDTH
			_box(Vector3(side * x, 0.009, z), Vector3(5.20, 0.012, 0.083), _paint, false)
	for x in [11.5, 32.0, 52.3]:
		for z in [-25.2, -16.8, -8.4, 0.0, 8.4, 16.8, 25.2]:
			var pier := Vector3(side * x, 0, z)
			_pillar(pier, accent)
			_pier_light(pier + Vector3(side * 0.40, 2.36, 0.16), side)
		_box(Vector3(side * x, 3.67, 0), Vector3(0.76, 0.42, 60.5), _walls_concrete)
		_box(Vector3(side * x + 0.61, 3.55, 0), Vector3(0.23, 0.14, 64.0), _galvanized, false)
		for z in range(-28, 29, 7):
			_box(Vector3(side * x + 0.61, 3.70, z), Vector3(0.32, 0.34, 0.115), _steel, false)
	for z in [-30.5, 30.5]:
		_box(Vector3(mid_x, 3.64, z), Vector3(deck_width, 0.46, 0.75), _walls_concrete)
	_pipe_run(side * 51.4)
	if deck == 0 and side < 0.0:
		_attendant_booth(Vector3(-16.2, 0.0, 34.1), accent)
		_shutter(Vector3(-58.0, 0, -40.6), "SECURITY", accent)
	if deck == 1 and side > 0.0:
		_charging_row()
	if deck == DECKS - 1 and side < 0.0:
		_shutter(Vector3(-59.0, 0, -40.6), "SERVICE BAY", accent)
	if deck == DECKS - 1 and side > 0.0:
		_shutter(Vector3(58.8, 0, 40.6), "MAINTENANCE", accent, -1.0)
	_finish(true)


func _deck_slab(at: Vector3, size: Vector2) -> void:
	_box(at - Vector3.UP * 0.20, Vector3(size.x, 0.40, size.y), _slab)
	_box(at - Vector3.UP * 0.401, Vector3(size.x, 0.018, size.y), _soffit, false)


func _side_wall(side: float, from: float, to: float, accent: StandardMaterial3D) -> void:
	var z := (from + to) * 0.5
	_box(Vector3(side * HALF_X, 1.9, z), Vector3(0.5, 4.7, to - from), _walls_concrete)
	_box(Vector3(side * (HALF_X - 0.26), 0.58, z), Vector3(0.03, 1.16, to - from), accent, false)
	_box(Vector3(side * (HALF_X - 0.425), 0.09, z), Vector3(0.32, 0.18, to - from), _curb)


func _pillar(at: Vector3, accent: StandardMaterial3D) -> void:
	_box(at + Vector3.UP * 1.99, Vector3(0.68, 3.98, 0.78), _walls_concrete)
	_box(at + Vector3.UP * 0.54, Vector3(0.695, 1.08, 0.797), accent, false)
	for x in [-0.33, 0.33]:
		for z in [-0.387, 0.387]:
			var corner := at + Vector3(x, 0.46, z)
			_box(corner, Vector3(0.095, 0.92, 0.095), _steel, false)
			for y in [-0.25, 0.0, 0.25]:
				_box(corner + Vector3.UP * y, Vector3(0.103, 0.075, 0.105), _yellow, false)


func _pipe_run(x: float) -> void:
	var pipe := CylinderMesh.new()
	pipe.top_radius = 0.068
	pipe.bottom_radius = 0.068
	pipe.height = 58.0
	pipe.radial_segments = 10
	pipe.rings = 1
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_material(_pipe)
	surface.append_from(pipe, 0, Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(x, 3.43, 0)))
	_walls[_pipe] = surface
	for z in range(-26, 28, 5):
		_box(Vector3(x, 3.59, z), Vector3(0.07, 0.43, 0.08), _steel, false)
		_box(Vector3(x, 3.32, z), Vector3(0.034, 0.16, 0.034), _galvanized, false)


func _attendant_booth(at: Vector3, accent: StandardMaterial3D) -> void:
	_box(at + Vector3.UP * 0.13, Vector3(4.0, 0.26, 2.8), _curb)
	_box(at + Vector3.UP * 0.68, Vector3(3.36, 1.04, 2.30), _walls_concrete)
	_box(at + Vector3.UP * 1.64, Vector3(3.36, 0.93, 2.30), _glass)
	_box(at + Vector3.UP * 2.21, Vector3(3.53, 0.21, 2.46), accent)
	_box(at + Vector3.UP * 1.20 + Vector3.BACK * 1.13, Vector3(3.46, 0.10, 0.24), _galvanized, false)
	for x in [-1.65, 0.0, 1.65]:
		_box(at + Vector3(x, 1.64, 1.16), Vector3(0.067, 0.98, 0.055), _steel, false)
	for x in [-1.85, 1.85]:
		_box(at + Vector3(x, 0.48, 1.34), Vector3(0.15, 0.96, 0.15), _yellow)
	_board("ATTENDANT", at + Vector3(0, 2.49, 1.13), Vector2(2.85, 0.39), 1.0, _steel)
	_light(at + Vector3(0, 2.44, 1.62), Vector3(0, -0.82, 0.57), Color("#ffdcb4"), 1.7, 4.75, 55.0, false)


func _charging_row() -> void:
	var charging_green := _color_material(Color("#447f71"))
	for z in [-18.2, -15.4, -12.6]:
		_box(Vector3(63.8, 0.008, z), Vector3(5.08, 0.011, 2.63), charging_green, false)
		_box(Vector3(66.22, 0.70, z), Vector3(0.28, 1.40, 0.40), _steel)
		_box(Vector3(66.06, 1.02, z), Vector3(0.06, 0.22, 0.26), _exit, false)
		_box(Vector3(65.71, 0.082, z), Vector3(0.36, 0.164, 1.83), _curb)
		var sign := _sign("EV", Vector3(61.86, 0.021, z), 0.011)
		sign.rotation = Vector3(-PI * 0.5, -PI * 0.5, 0)
		sign.shaded = true
		sign.outline_size = 0


func _build_ramp(deck: int, side: float) -> void:
	_begin("Ramp %d %s" % [deck + 1, "East" if side > 0.0 else "West"], Vector3.UP * deck * RISE)
	# Shallow transitions at both ends keep a sedan's bumpers clear.
	var middle_grade := RISE / (2.0 * WELL_END - 4.0)
	var transition_rise := middle_grade * 2.0
	var points := [
		Vector3(side * RAMP_X, 0, side * WELL_END),
		Vector3(side * RAMP_X, transition_rise, side * (WELL_END - 4.0)),
		Vector3(side * RAMP_X, RISE - transition_rise, -side * (WELL_END - 4.0)),
		Vector3(side * RAMP_X, RISE, -side * WELL_END),
	]
	for i in points.size() - 1:
		var start: Vector3 = points[i]
		var end: Vector3 = points[i + 1]
		var length := start.distance_to(end)
		var orientation := Basis.looking_at(end - start)
		var mid := (start + end) * 0.5
		_box(mid - orientation.y * 0.16, Vector3(2.0 * RAMP_X, 0.32, length + 0.012), _slab, true, orientation)
		_box(mid - orientation.y * 0.321, Vector3(2.0 * RAMP_X, 0.014, length), _soffit, false, orientation)
		for edge: float in [-1.0, 1.0]:
			var inset := Vector3.RIGHT * edge * (RAMP_X - 0.145)
			_box(mid + inset + Vector3.UP * 0.28, Vector3(0.28, 0.56, length + 0.025), _curb, true, orientation)
			_box(mid + inset + Vector3.UP * 0.82, Vector3(0.095, 0.09, length + 0.025), _steel, false, orientation)
			for j in maxi(1, roundi(length / 4.0)):
				var at: Vector3 = start.lerp(end, (j + 0.5) / maxi(1, roundi(length / 4.0)))
				_box(at + inset + Vector3.UP * 0.60, Vector3(0.08, 0.52, 0.08), _steel, false)
		var marks := 1 if i != 1 else 9
		for j in marks:
			var at: Vector3 = start.lerp(end, (j + 0.5) / marks)
			_box(at + orientation.y * 0.009, Vector3(0.12, 0.013, 1.8), _yellow, false, orientation)
			if i == 1 and j % 2 == 0:
				_ramp_lamp(at + Vector3(-side * 4.96, 0.83, 0), side)
			if deck > 0 and i == 1 and j % 3 == 1:
				_fixture(at - orientation.y * 0.41, true)
	_finish(true)


func _build_stairs(deck: int, accent: StandardMaterial3D) -> void:
	_begin("P%d Stairwell" % (deck + 1), Vector3.UP * deck * RISE)
	var x := HALF_X + 3.5
	_box(Vector3(x, -0.21, -27.25), Vector3(7.0, 0.42, 3.5), _slab)
	_box(Vector3(x + 3.50, 1.90, -31.2), Vector3(0.4, 4.70, 11.4), _walls_concrete)
	for z in [-36.9, -25.5]:
		_box(Vector3(x, 1.90, z), Vector3(7.38, 4.70, 0.38), _walls_concrete)
	if deck == DECKS - 1:
		_box(Vector3(x, 4.03, -31.2), Vector3(7.38, 0.44, 11.4), _walls_concrete)
	_box(Vector3(x, 0.016, -27.8), Vector3(6.85, 0.018, 1.9), accent, false)
	var sign := _sign("P%d   STAIRS" % (deck + 1), Vector3(x + 3.27, 2.04, -27.4), 0.009)
	sign.rotation.y = -PI * 0.5
	sign.shaded = true
	_fixture(Vector3(x, 3.55, -27.0), false)
	if deck + 1 < DECKS:
		var half_rise := RISE * 0.5
		var stair_z := -29.0
		var tread := 0.31
		var step := half_rise / 12.0
		var last_z := stair_z - 12.0 * tread
		_box(Vector3(x, half_rise - 0.14, (last_z - 36.9) * 0.5),
			Vector3(6.9, 0.28, last_z + 36.9), _slab)
		for flight in 2:
			var flight_x := x + (2.72 * flight - 1.36)
			for i in 12:
				var riser := i + 1 if flight == 0 else 12 - i
				var y := flight * half_rise + riser * step
				var z := stair_z - (i + 0.5) * tread
				_box(Vector3(flight_x, y - step, z), Vector3(2.66, step * 2.0, tread + 0.003), _walls_concrete)
				_box(Vector3(flight_x, y + 0.007, z + tread * 0.40), Vector3(2.59, 0.012, 0.045), _yellow, false)
			var from := Vector3(flight_x + (1.35 if flight == 0 else -1.35), flight * RISE + 0.90, stair_z)
			var to := Vector3(from.x, half_rise + 0.90, last_z)
			_box((from + to) * 0.5, Vector3(0.10, 0.10, from.distance_to(to)), _steel, false, Basis.looking_at(to - from))
			for j in 4:
				var stand := from.lerp(to, j / 3.0)
				_box(stand - Vector3.UP * 0.34, Vector3(0.09, 0.72, 0.09), _steel, false)
		_fixture(Vector3(x, half_rise + 3.47, -35.35), false)
	if deck == 0:
		_barrier(Vector3(x + 1.36, 0, -29.0), 2.6)
	if deck + 1 == DECKS:
		_barrier(Vector3(x - 1.36, 0, -29.0), 2.6)
	_finish(true)


func _barrier(at: Vector3, width: float) -> void:
	_box(at + Vector3.UP * 0.41, Vector3(width, 0.82, 0.26), _curb)
	_box(at + Vector3.UP * 0.82, Vector3(width, 0.09, 0.29), _yellow, false)


func _crosswalk(x: float, z: float) -> void:
	for i in 7:
		_box(Vector3(x, 0.012, z + (i - 3) * 0.54), Vector3(3.4, 0.015, 0.24), _paint, false)


func _lane_arrow(at: Vector3, direction: float) -> void:
	_box(at, Vector3(0.145, 0.012, 1.28), _paint, false)
	for side: float in [-1.0, 1.0]:
		var slant := Basis(Vector3.UP, -direction * side * 0.61)
		_box(at + Vector3(side * 0.225, 0.001, direction * 0.60), Vector3(0.145, 0.012, 0.71), _paint, false, slant)


func _board(label: String, at: Vector3, size: Vector2, face: float, material: Material) -> void:
	_box(at, Vector3(size.x, size.y, 0.13), material, false)
	var sign := _sign(label, at + Vector3.BACK * face * 0.073, 0.0065)
	sign.rotation.y = 0.0 if face > 0.0 else PI
	sign.outline_size = 0
	sign.modulate = Color("#f0ece0")


func _shutter(at: Vector3, label: String, accent: StandardMaterial3D, face := 1.0) -> void:
	_box(at + Vector3.UP * 1.60, Vector3(5.35, 3.20, 0.38), _steel)
	for i in 14:
		_box(at + Vector3(0, 0.16 + i * 0.206, face * 0.21), Vector3(5.12, 0.042, 0.05), _galvanized, false)
	_board(label, at + Vector3(0, 3.34, face * 0.26), Vector2(4.0, 0.50), face, accent)
	for x in [-2.9, 2.9]:
		_box(at + Vector3(x, 0.44, face * 0.73), Vector3(0.16, 0.88, 0.16), _yellow)
		_box(at + Vector3(x, 0.71, face * 0.73), Vector3(0.17, 0.13, 0.17), _steel, false)


func _fixture(at: Vector3, along_z: bool) -> void:
	var housing := Vector3(0.22, 0.125, 2.24) if along_z else Vector3(2.24, 0.125, 0.22)
	_box(at, housing, _steel, false)
	_box(at - Vector3.UP * 0.074, housing * Vector3(0.89, 0.29, 0.89), _tube, false)
	_light(at - Vector3.UP * 0.10, Vector3.DOWN, Color("#faf3e3"), 3.15, 8.6, 69.0, true)


func _ramp_lamp(at: Vector3, side: float) -> void:
	_box(at, Vector3(0.08, 0.15, 0.44), _steel, false)
	_box(at + Vector3.RIGHT * side * 0.06, Vector3(0.04, 0.11, 0.38), _exit, false)
	_light(at + Vector3.RIGHT * side * 0.14, Vector3(side, -0.27, 0), Color("#c2eadf"), 1.6, 10.2, 60.0, false)


func _pier_light(at: Vector3, side: float) -> void:
	_box(at, Vector3(0.11, 1.31, 0.19), _steel, false)
	_box(at + Vector3.RIGHT * side * 0.064, Vector3(0.03, 1.18, 0.135), _tube, false)
	var light := OmniLight3D.new()
	light.position = at + Vector3.RIGHT * side * 0.23
	light.light_color = Color("#d8e0e3")
	light.light_energy = 0.86
	light.light_indirect_energy = 2.0
	light.light_specular = 0.14
	light.light_volumetric_fog_energy = 0.06
	light.light_bake_mode = Light3D.BAKE_STATIC
	light.omni_range = 8.3
	light.omni_attenuation = 1.1
	light.distance_fade_enabled = true
	light.distance_fade_begin = 33.0
	light.distance_fade_length = 14.0
	light.distance_fade_shadow = light.distance_fade_begin
	light.omni_shadow_mode = OmniLight3D.SHADOW_DUAL_PARABOLOID
	light.shadow_enabled = false
	_body.add_child(light)
	_shadow_fixtures.append(light)


func _light(at: Vector3, direction: Vector3, tint: Color, energy: float, reach: float, angle: float, casts_nearby: bool) -> void:
	var light := SpotLight3D.new()
	light.position = at
	light.basis = Basis.looking_at(direction, Vector3.BACK if absf(direction.y) == 1.0 else Vector3.UP)
	light.light_color = tint
	light.light_energy = energy
	light.spot_range = reach
	light.spot_angle = angle
	light.spot_attenuation = 0.98
	light.spot_angle_attenuation = 0.85
	light.light_bake_mode = Light3D.BAKE_STATIC
	light.light_indirect_energy = 2.6
	light.distance_fade_enabled = true
	light.distance_fade_begin = 47.0
	light.distance_fade_shadow = light.distance_fade_begin
	light.distance_fade_length = 14.0
	light.shadow_enabled = false
	light.light_volumetric_fog_energy = 0.24
	_body.add_child(light)
	if casts_nearby:
		_shadow_fixtures.append(light)
