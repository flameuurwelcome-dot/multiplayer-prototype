extends Node3D

## The outdoor map, built in code: rolling green grass with trees, a big grid-floored
## testing area to the east, and a ring of mountains around the edge.
##
## Everything comes from a fixed random seed, so every player's computer builds the
## exact same hills and trees (that matters: each computer does its own collisions).
##
## Layout (meters, seen from above, +X = east, -Z = north):
##   - Spawn: the white box at (0, 0, 0) on a flat clearing.
##   - Test grid: a 150 x 150 m grey grid slab centered at (150, 0, 0), with ramps,
##     stairs and blocks of known sizes to try physics on.
##   - Industrial yard: warehouses, workshop and site office northwest of spawn.
##   - Mountains rise from about 250 m out and fill the edge of the map.

const Atmosphere := preload("res://atmosphere.gd")
const Forest := preload("res://forest.gd")
const Meadow := preload("res://meadow.gd")
const IndustrialYard := preload("res://industrial_yard.gd")
const INDUSTRIAL_LOTS := [IndustrialYard.YARD, IndustrialYard.ACCESS]

const SEED := 20261203

const TERRAIN_HALF_SIZE := 480.0 # terrain reaches 480 m from the center in every direction
const TERRAIN_CHUNK_CELLS := 40
const CELL := 3.0 # meters between terrain points
const PLAY_HALF_SIZE := 330.0 # invisible walls stop walking players here (deep in the foothills)

const SPAWN_CLEAR_RADIUS := 28.0 # flat clearing around the spawn box
const GRID_CENTER := Vector2(150.0, 0.0) # x, z
const GRID_HALF_SIZE := 75.0
const GRID_SLAB_TOP := 0.05 # tiny lip, walkable
const BOWL_CENTER := Vector2(280.0, 0.0)
const BOWL_RADIUS := 52.0
const BOWL_APRON := 59.0
const BOWL_DEPTH := 16.5

const MOUNTAIN_START := 245.0
const MOUNTAIN_FULL := 390.0

const TREE_COUNT := 420
const GROVES := [Vector2(-208, -73), Vector2(-177, 106), Vector2(-104, -177),
	Vector2(28, -151), Vector2(63, 132), Vector2(184, 138), Vector2(253, -132)]

const GROUND_SHADER := preload("res://valley_ground.gdshader")
const TRACKS := [Vector4(-5.0, -2.0, -21.0, -14.0), Vector4(7.0, 8.0, 76.0, 17.0)]

# Grey dev-style grid: thin lines every meter, thick lines every 4 m, plus a slight
# checker every 4 m, so distances and speeds are easy to judge.
const GRID_SHADER := """
shader_type spatial;

uniform vec3 base_a : source_color = vec3(0.34, 0.35, 0.37);
uniform vec3 base_b : source_color = vec3(0.30, 0.31, 0.33);
uniform vec3 line_color : source_color = vec3(0.62, 0.64, 0.66);
uniform vec3 major_color : source_color = vec3(1.0, 0.70, 0.36);

varying vec3 world_pos;
varying vec3 local_normal;

float grid_line(vec2 p, float spacing, float width) {
	vec2 coord = p / spacing;
	vec2 derivative = fwidth(coord);
	vec2 g = abs(fract(coord - 0.5) - 0.5) / derivative;
	float line = min(g.x, g.y);
	return 1.0 - clamp(line - width, 0.0, 1.0);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	local_normal = abs(NORMAL);
}

void fragment() {
	// Pick the two world axes that lie flat on this face, so walls get a grid too.
	vec2 p = world_pos.xz;
	if (local_normal.x > local_normal.y && local_normal.x > local_normal.z) { p = world_pos.zy; }
	else if (local_normal.z > local_normal.y) { p = world_pos.xy; }
	vec2 cell = floor(p / 4.0);
	vec3 color = mix(base_a, base_b, mod(cell.x + cell.y, 2.0));
	color = mix(color, line_color, grid_line(p, 1.0, 0.3) * 0.35);
	color = mix(color, major_color, grid_line(p, 16.0, 0.9) * 0.8);
	ALBEDO = color;
	ROUGHNESS = 0.8;
}
"""

var _noise := FastNoiseLite.new()
var _ridges := FastNoiseLite.new()
var _ravines := FastNoiseLite.new()
var _terrain_heights := PackedFloat32Array()
var _terrain_points := 0
var _grid_material: ShaderMaterial


func _ready() -> void:
	_noise.seed = SEED
	_noise.frequency = 0.012
	_noise.fractal_octaves = 3
	_ridges.seed = SEED + 1
	_ridges.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_ridges.frequency = 0.006
	_ridges.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_ridges.fractal_octaves = 4
	_ravines.seed = SEED + 27
	_ravines.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_ravines.frequency = 0.027
	_ravines.fractal_octaves = 3

	_build_sky_and_sun()
	_build_terrain()
	_build_boundary()
	_build_test_grid()
	_build_test_bowl()
	var yard := IndustrialYard.new()
	yard.name = "IndustrialYard"
	add_child(yard)
	_build_trees()
	var meadow := Meadow.new()
	meadow.name = "Meadow"
	meadow.placement = _grass_placement
	add_child(meadow)


# Ground height (meters) at any point on the map. Same answer on every computer.
func height_at(x: float, z: float) -> float:
	var hills := _noise.get_noise_2d(x, z) * 3.5

	# Flatten the spawn clearing and the area around the test grid.
	var spawn_distance := Vector2(x, z).length()
	var flat := smoothstep(SPAWN_CLEAR_RADIUS + 25.0, SPAWN_CLEAR_RADIUS, spawn_distance)
	var grid_distance := _distance_outside_grid(x, z)
	flat = maxf(flat, smoothstep(30.0, 0.0, grid_distance))
	var point := Vector2(x, z)
	for lot: Rect2 in INDUSTRIAL_LOTS:
		var distance := point.distance_to(point.clamp(lot.position, lot.end))
		flat = maxf(flat, 1.0 - smoothstep(3.0, 15.0, distance))
	var height := hills * (1.0 - flat)

	# Mountains: a rounded square ring around the map, rough and ridged.
	var edge := pow(pow(absf(x), 4.0) + pow(absf(z), 4.0), 0.25)
	var mountain := smoothstep(MOUNTAIN_START, MOUNTAIN_FULL, edge)
	var foothill := smoothstep(145.0, 320.0, edge)
	height += foothill * (7.0 + _noise.get_noise_2d(x * 0.43 - 89.0, z * 0.43) * 18.0) * (1.0 - flat)
	if mountain > 0.0:
		var warp_x := _noise.get_noise_2d(x * 0.67 + 193.0, z * 0.67) * 46.0
		var warp_z := _noise.get_noise_2d(x * 0.67, z * 0.67 - 161.0) * 46.0
		var crest := _ridges.get_noise_2d(x + warp_x, z + warp_z) * 0.5 + 0.5
		var mass := _noise.get_noise_2d(x * 0.29 + 61.0, z * 0.29 + 393.0) * 24.0
		var peaks := 37.0 + pow(crest, 1.45) * 110.0 + mass
		var ravine := absf(_ravines.get_noise_2d(x + warp_x * 0.7, z + warp_z * 0.7))
		var channels := 1.0 - smoothstep(0.035, 0.27, ravine)
		height += mountain * mountain * (peaks - channels * 10.0)

	# Sink the ground a little under the grid slab, so the slab sits flush.
	if grid_distance <= 0.0:
		return -0.5
	var bowl_distance := point.distance_to(BOWL_CENTER)
	if bowl_distance < BOWL_APRON + 24.0:
		var blend := smoothstep(BOWL_APRON + 4.0, BOWL_APRON + 24.0, bowl_distance)
		height = lerpf(_bowl_height(bowl_distance) - 0.85, height, blend)
	return height


func _distance_outside_grid(x: float, z: float) -> float:
	var dx := absf(x - GRID_CENTER.x) - GRID_HALF_SIZE
	var dz := absf(z - GRID_CENTER.y) - GRID_HALF_SIZE
	return maxf(dx, dz)


func is_in_test_area(x: float, z: float) -> bool:
	return _distance_outside_grid(x, z) < 8.0 or Vector2(x, z).distance_to(BOWL_CENTER) < BOWL_APRON + 7.0


# ---------------------------------------------------------------------------
# Sky and light
# ---------------------------------------------------------------------------

func _build_sky_and_sun() -> void:
	var air := Atmosphere.new()
	air.name = "Atmosphere"
	add_child(air)

	# A barely-there face high above the spawn. You only notice it if you look up.
	var face_material := StandardMaterial3D.new()
	face_material.albedo_texture = preload("res://assets/sky_face.png")
	face_material.albedo_color = Color(1.0, 1.0, 1.0, 0.045)
	face_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	face_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	face_material.disable_fog = true
	var face_quad := QuadMesh.new()
	face_quad.size = Vector2(700.0, 700.0)
	var face := MeshInstance3D.new()
	face.mesh = face_quad
	face.material_override = face_material
	face.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	face.position = Vector3(0.0, 500.0, 0.0)
	face.rotation.x = PI / 2.0 # facing down, upright when you face north and look up
	add_child(face)


# ---------------------------------------------------------------------------
# Terrain
# ---------------------------------------------------------------------------

func _build_terrain() -> void:
	var points := int(TERRAIN_HALF_SIZE * 2.0 / CELL) + 1
	var heights := PackedFloat32Array()
	heights.resize(points * points)
	for row in points:
		var z := -TERRAIN_HALF_SIZE + row * CELL
		for col in points:
			var x := -TERRAIN_HALF_SIZE + col * CELL
			heights[row * points + col] = height_at(x, z)
	_terrain_heights = heights
	_terrain_points = points

	var ground := StaticBody3D.new()
	ground.name = "Ground"
	add_child(ground)

	# Visuals: a smooth mesh through the grid of points.
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var turf := PackedColorArray()
	vertices.resize(points * points)
	normals.resize(points * points)
	turf.resize(points * points)
	for row in points:
		for col in points:
			var i := row * points + col
			vertices[i] = Vector3(-TERRAIN_HALF_SIZE + col * CELL, heights[i], -TERRAIN_HALF_SIZE + row * CELL)
			turf[i] = Color(_meadow_density(Vector2(vertices[i].x, vertices[i].z)), 0.0, 0.0)
			var left := heights[row * points + maxi(col - 1, 0)]
			var right := heights[row * points + mini(col + 1, points - 1)]
			var up := heights[maxi(row - 1, 0) * points + col]
			var down := heights[mini(row + 1, points - 1) * points + col]
			normals[i] = Vector3(left - right, 2.0 * CELL, up - down).normalized()
	var ground_mesh := _terrain_mesh(vertices, normals, _terrain_indices(points, points))

	# Keep the continuous trimesh for thin ragdoll limbs while culling visuals in chunks.
	var collision := CollisionShape3D.new()
	collision.shape = ground_mesh.create_trimesh_shape()
	ground.add_child(collision)

	var material := ShaderMaterial.new()
	material.shader = GROUND_SHADER
	material.set_shader_parameter("meadow_map", preload("res://assets/textures/valley_meadow.png"))
	material.set_shader_parameter("meadow_normal", preload("res://assets/textures/valley_meadow_normal.png"))
	material.set_shader_parameter("trail_map", preload("res://assets/textures/valley_trail.png"))
	material.set_shader_parameter("trail_normal", preload("res://assets/textures/valley_trail_normal.png"))
	material.set_shader_parameter("cliff_map", preload("res://assets/textures/valley_cliff.png"))
	material.set_shader_parameter("cliff_normal", preload("res://assets/textures/valley_cliff_normal.png"))
	material.set_shader_parameter("snow_map", preload("res://assets/textures/valley_snow.jpg"))
	material.set_shader_parameter("tracks", PackedVector4Array(TRACKS))
	for row in range(0, points - 1, TERRAIN_CHUNK_CELLS):
		for col in range(0, points - 1, TERRAIN_CHUNK_CELLS):
			var chunk_width := mini(TERRAIN_CHUNK_CELLS, points - 1 - col) + 1
			var chunk_height := mini(TERRAIN_CHUNK_CELLS, points - 1 - row) + 1
			var chunk_vertices := PackedVector3Array()
			var chunk_normals := PackedVector3Array()
			var chunk_turf := PackedColorArray()
			for offset in chunk_height:
				var start := (row + offset) * points + col
				chunk_vertices.append_array(vertices.slice(start, start + chunk_width))
				chunk_normals.append_array(normals.slice(start, start + chunk_width))
				chunk_turf.append_array(turf.slice(start, start + chunk_width))
			var visual := MeshInstance3D.new()
			visual.mesh = _terrain_mesh(chunk_vertices, chunk_normals, _terrain_indices(chunk_width, chunk_height), chunk_turf)
			visual.material_override = material
			var area := Rect2(Vector2(chunk_vertices[0].x, chunk_vertices[0].z),
				Vector2(chunk_width - 1, chunk_height - 1) * CELL)
			if Vector2.ZERO.distance_squared_to(Vector2.ZERO.clamp(area.position, area.end)) > 220.0 * 220.0:
				visual.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			ground.add_child(visual)


func _terrain_indices(width: int, height: int) -> PackedInt32Array:
	var indices := PackedInt32Array()
	for row in height - 1:
		for col in width - 1:
			var a := row * width + col
			var b := a + 1
			var c := a + width
			indices.append_array([a, b, c, b, c + 1, c])
	return indices


func _ground_at(point: Vector2) -> Vector3:
	var p := (point + Vector2.ONE * TERRAIN_HALF_SIZE) / CELL
	var x := clampi(floori(p.x), 0, _terrain_points - 2)
	var z := clampi(floori(p.y), 0, _terrain_points - 2)
	var u := clampf(p.x - x, 0.0, 1.0)
	var v := clampf(p.y - z, 0.0, 1.0)
	var i := z * _terrain_points + x
	var a := _terrain_heights[i]
	var b := _terrain_heights[i + 1]
	var c := _terrain_heights[i + _terrain_points]
	var d := _terrain_heights[i + _terrain_points + 1]
	if u + v <= 1.0:
		return Vector3(a + u * (b - a) + v * (c - a), (b - a) / CELL, (c - a) / CELL)
	return Vector3(d + (1.0 - v) * (b - d) + (1.0 - u) * (c - d), (d - c) / CELL, (d - b) / CELL)


func _terrain_mesh(vertices: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array,
		turf := PackedColorArray()) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	if not turf.is_empty():
		arrays[Mesh.ARRAY_COLOR] = turf
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


# Invisible walls in the foothills, so walking players can't wander off the map.
# (VClip flight ignores them.)
func _build_boundary() -> void:
	var walls := StaticBody3D.new()
	walls.name = "MapEdge"
	add_child(walls)
	for side in 4:
		var shape := BoxShape3D.new()
		shape.size = Vector3(PLAY_HALF_SIZE * 2.0 + 40.0, 400.0, 10.0)
		var collision := CollisionShape3D.new()
		collision.shape = shape
		collision.rotation.y = side * PI / 2.0
		var edge := PLAY_HALF_SIZE + 21.0 if side == 3 else PLAY_HALF_SIZE
		collision.position = Vector3(0.0, 150.0, -(edge + 5.0)).rotated(Vector3.UP, side * PI / 2.0)
		walls.add_child(collision)


# ---------------------------------------------------------------------------
# Test grid
# ---------------------------------------------------------------------------

func _build_test_grid() -> void:
	var shader := Shader.new()
	shader.code = GRID_SHADER
	_grid_material = ShaderMaterial.new()
	_grid_material.shader = shader

	var center := Vector3(GRID_CENTER.x, 0.0, GRID_CENTER.y)
	var size := GRID_HALF_SIZE * 2.0
	_add_block("TestGrid", Vector3(size, 2.0, size), Transform3D(Basis(), center + Vector3(0.0, GRID_SLAB_TOP - 1.0, 0.0)))

	var top := GRID_SLAB_TOP
	# Ramps at 15, 30 and 45 degrees (45 is about as steep as you can walk up).
	var ramp_x := [-50.0, -40.0, -30.0]
	var ramp_angles := [15.0, 30.0, 45.0]
	for i in 3:
		var angle := deg_to_rad(ramp_angles[i])
		var length := 14.0
		var ramp_basis := Basis(Vector3.RIGHT, -angle) # low end at the north, rising to the south
		var rise := sin(angle) * length * 0.5
		var run := cos(angle) * length * 0.5
		var where := center + Vector3(ramp_x[i], top + rise - 0.25 * cos(angle), -40.0 + run)
		_add_block("Ramp%d" % int(ramp_angles[i]), Vector3(6.0, 0.5, length), Transform3D(ramp_basis, where))
		_add_sign("%d°" % int(ramp_angles[i]), center + Vector3(ramp_x[i], top + 0.6, -40.0 + run * 2.0 + 2.5))

	# Stairs: 20 low steps of 0.12 m (low enough for the player's capsule to walk up).
	for step in 20:
		var step_size := Vector3(5.0, 0.12 * (step + 1), 0.5)
		_add_block("Stair%d" % step, step_size, Transform3D(Basis(), center + Vector3(-15.0, top + step_size.y * 0.5, -46.0 + step * 0.5)))

	# Blocks of known heights: 0.5, 1, 2 and 4 m cubes.
	var x := 0.0
	for cube_size in [0.5, 1.0, 2.0, 4.0]:
		_add_block("Cube%s" % String.num(cube_size), Vector3.ONE * cube_size, Transform3D(Basis(), center + Vector3(x, top + cube_size * 0.5, -45.0)))
		_add_sign("%s m" % String.num(cube_size), center + Vector3(x, top + cube_size + 0.5, -45.0))
		x += cube_size + 3.0

	# A long wall to throw things at, and a tall tower to drop things from.
	_add_block("Wall", Vector3(40.0, 6.0, 1.0), Transform3D(Basis(), center + Vector3(25.0, top + 3.0, 55.0)))
	_add_block("Tower", Vector3(6.0, 20.0, 6.0), Transform3D(Basis(), center + Vector3(55.0, top + 10.0, -55.0)))
	_add_sign("20 m", center + Vector3(55.0, top + 20.8, -55.0))

	_add_sign("TEST AREA", center + Vector3(-GRID_HALF_SIZE + 6.0, top + 3.0, 0.0), 220)


func _bowl_height(radius: float) -> float:
	return GRID_SLAB_TOP - 0.01 - BOWL_DEPTH * (1.0 - smoothstep(10.0, BOWL_RADIUS, radius))


func _build_test_bowl() -> void:
	const SLICES := 96
	const RINGS := 36
	var vertices := PackedVector3Array([Vector3(0.0, _bowl_height(0.0), 0.0)])
	var normals := PackedVector3Array([Vector3.UP])
	var indices := PackedInt32Array()
	for ring in range(1, RINGS + 1):
		var radius := BOWL_APRON * ring / RINGS
		var height := _bowl_height(radius)
		var slope := (_bowl_height(radius + 0.05) - _bowl_height(radius - 0.05)) / 0.1
		for slice in SLICES:
			var angle := TAU * slice / SLICES
			var outward := Vector3(cos(angle), 0.0, sin(angle))
			vertices.append(outward * radius + Vector3.UP * height)
			normals.append((Vector3.UP - outward * slope).normalized())
			var current := 1 + (ring - 1) * SLICES
			var next := (slice + 1) % SLICES
			if ring == 1:
				indices.append_array([0, current + slice, current + next])
			else:
				var inner := current - SLICES
				indices.append_array([inner + slice, current + slice, current + next,
						inner + slice, current + next, inner + next])

	var bowl_mesh := _terrain_mesh(vertices, normals, indices)
	var body := StaticBody3D.new()
	body.name = "TestBowl"
	body.position = Vector3(BOWL_CENTER.x, 0.0, BOWL_CENTER.y)
	add_child(body)
	var collision := CollisionShape3D.new()
	collision.shape = bowl_mesh.create_trimesh_shape()
	body.add_child(collision)
	var visual := MeshInstance3D.new()
	visual.mesh = bowl_mesh
	visual.material_override = _grid_material
	body.add_child(visual)
	_add_sign("TEST BOWL", Vector3(223.0, 2.85, -19.0), 170)


func _add_block(block_name: String, size: Vector3, where: Transform3D) -> void:
	var body := StaticBody3D.new()
	body.name = block_name
	add_child(body)
	body.global_transform = where
	var shape := BoxShape3D.new()
	shape.size = size
	var collision := CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)
	var mesh := BoxMesh.new()
	mesh.size = size
	var visual := MeshInstance3D.new()
	visual.mesh = mesh
	visual.material_override = _grid_material
	body.add_child(visual)


func _add_sign(text: String, where: Vector3, font_size := 64) -> Label3D:
	var label := Label3D.new()
	label.text = text
	label.font_size = font_size
	label.pixel_size = 0.015
	label.outline_size = 14
	label.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
	label.position = where
	add_child(label)
	return label


# ---------------------------------------------------------------------------
# Trees
# ---------------------------------------------------------------------------

func _build_trees() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 2
	var spots: Array[Transform3D] = []
	var attempts := 0
	while spots.size() < TREE_COUNT and attempts < TREE_COUNT * 20:
		attempts += 1
		var x := rng.randf_range(-PLAY_HALF_SIZE + 10.0, PLAY_HALF_SIZE - 10.0)
		var z := rng.randf_range(-PLAY_HALF_SIZE + 10.0, PLAY_HALF_SIZE - 10.0)
		var tree_scale := rng.randf_range(0.75, 1.35)
		var yaw := rng.randf_range(0.0, TAU)
		# Not on the spawn clearing, the test area or high mountainsides.
		if Vector2(x, z).length() < SPAWN_CLEAR_RADIUS + 6.0 or is_in_test_area(x, z):
			continue
		var ground := _ground_at(Vector2(x, z))
		if ground.x > 54.0 or Vector2(ground.y, ground.z).length() > 0.64:
			continue
		var grove := _noise.get_noise_2d(x * 1.25 + 500.0, z * 1.25)
		if grove < 0.02 and rng.randf() > 0.20:
			continue
		spots.append(Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * tree_scale),
			Vector3(x, ground.x - 0.11, z)))

	spots = spots.filter(func(spot: Transform3D) -> bool:
		return _is_plantable(Vector2(spot.origin.x, spot.origin.z)))
	_fill_groves(spots, rng)
	Forest.populate(self, spots, [])


func _fill_groves(spots: Array[Transform3D], rng: RandomNumberGenerator) -> void:
	for center: Vector2 in GROVES:
		var planted := 0
		for attempt in 54:
			if planted >= 21:
				break
			var point := center + Vector2.RIGHT.rotated(rng.randf() * TAU) * sqrt(rng.randf()) * 25.0
			if not _is_plantable(point):
				continue
			var ground := _ground_at(point)
			if ground.x > 48.0 or Vector2(ground.y, ground.z).length() > 0.54:
				continue
			var origin := Vector3(point.x, ground.x - 0.09, point.y)
			if spots.any(func(tree: Transform3D) -> bool: return origin.distance_squared_to(tree.origin) < 20.25):
				continue
			var scale := rng.randf_range(0.62, 1.22)
			spots.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * scale), origin))
			planted += 1


func _grass_placement(point: Vector2) -> Vector2:
	if maxf(absf(point.x), absf(point.y)) > PLAY_HALF_SIZE + 27.0 or point.length_squared() < 36.0:
		return Vector2.ZERO
	if (is_in_test_area(point.x, point.y) or IndustrialYard.YARD.grow(0.7).has_point(point)
			or IndustrialYard.ACCESS.grow(0.7).has_point(point)):
		return Vector2.ZERO
	var ground := _ground_at(point)
	var slope := Vector2(ground.y, ground.z).length()
	if ground.x > 42.0 or slope > 0.72:
		return Vector2.ZERO
	var coverage := _meadow_density(point)
	if Rect2(-27.0, -22.0, 109.0, 46.0).has_point(point):
		for track: Vector4 in TRACKS:
			var start := Vector2(track.x, track.y)
			var end := Vector2(track.z, track.w)
			var heading := end - start
			var along := clampf((point - start).dot(heading) / heading.length_squared(), 0.0, 1.0)
			var bend := sin(along * TAU) * sin(along * PI) * 3.0
			var distance := point.distance_to(start + heading * along + heading.orthogonal().normalized() * bend)
			coverage *= smoothstep(0.92, 3.0, distance)
	coverage *= smoothstep(7.0, 15.0, point.length())
	coverage *= (1.0 - smoothstep(29.0, 42.0, ground.x)) * (1.0 - smoothstep(0.38, 0.72, slope))
	return Vector2(ground.x, coverage)


func _meadow_density(point: Vector2) -> float:
	var patches := _noise.get_noise_2d(point.x * 3.1 + 87.0, point.y * 3.1)
	return lerpf(0.40, 1.0, smoothstep(-0.29, 0.15, patches))


func _is_plantable(point: Vector2) -> bool:
	return point.length() >= SPAWN_CLEAR_RADIUS + 3.0 and not is_in_test_area(point.x, point.y) \
			and not IndustrialYard.YARD.grow(4.0).has_point(point) \
			and not IndustrialYard.ACCESS.grow(3.0).has_point(point)
