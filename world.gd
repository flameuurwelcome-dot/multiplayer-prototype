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

const IndustrialYard := preload("res://industrial_yard.gd")
const INDUSTRIAL_LOTS := [IndustrialYard.YARD, IndustrialYard.ACCESS]

const SEED := 20261203

const TERRAIN_HALF_SIZE := 480.0 # terrain reaches 480 m from the center in every direction
const TERRAIN_CHUNK_CELLS := 40
const TREE_CHUNK_SIZE := 96.0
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

const GROUND_SHADER := """
shader_type spatial;

uniform vec3 grass_light : source_color = vec3(0.36, 0.58, 0.20);
uniform vec3 grass_dark : source_color = vec3(0.22, 0.42, 0.13);
uniform sampler2D grass_detail : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 dirt : source_color = vec3(0.42, 0.36, 0.25);
uniform vec3 rock : source_color = vec3(0.45, 0.43, 0.41);
uniform vec3 snow : source_color = vec3(0.93, 0.95, 0.98);

varying vec3 world_pos;
varying vec3 world_normal;
varying float patches;
varying float snow_line;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
			mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	patches = value_noise(world_pos.xz * 0.045);
	snow_line = 95.0 + value_noise(world_pos.xz * 0.03) * 25.0;
}

void fragment() {
	vec3 detail = texture(grass_detail, world_pos.xz / 7.0).rgb;
	float speckle = dot(detail, vec3(0.30, 0.59, 0.11));
	vec3 color = mix(grass_dark, grass_light, patches);
	color *= 0.73 + speckle * 2.15;

	// Steep ground turns to dirt, then rock. High ground gets snow.
	float steep = 1.0 - normalize(world_normal).y;
	color = mix(color, dirt, smoothstep(0.18, 0.32, steep));
	float rock_cover = max(smoothstep(0.30, 0.48, steep), smoothstep(55.0, 80.0, world_pos.y));
	color = mix(color, rock * (0.85 + speckle * 0.65), rock_cover);
	color = mix(color, snow, smoothstep(snow_line, snow_line + 12.0, world_pos.y) * (1.0 - smoothstep(0.35, 0.6, steep)));

	ALBEDO = color;
	ROUGHNESS = 0.95;
}
"""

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

	_build_sky_and_sun()
	_build_terrain()
	_build_boundary()
	_build_test_grid()
	_build_test_bowl()
	var yard := IndustrialYard.new()
	yard.name = "IndustrialYard"
	add_child(yard)
	_build_trees()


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
	var peaks := 55.0 + (_ridges.get_noise_2d(x, z) * 0.5 + 0.5) * 95.0
	height += mountain * mountain * peaks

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
	var sky_material := ProceduralSkyMaterial.new()
	sky_material.sky_top_color = Color(0.32, 0.52, 0.82)
	sky_material.sky_horizon_color = Color(0.70, 0.78, 0.86)
	sky_material.ground_horizon_color = Color(0.70, 0.78, 0.86)
	sky_material.ground_bottom_color = Color(0.25, 0.32, 0.25)
	var sky := Sky.new()
	sky.sky_material = sky_material

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	# Distant haze so the mountains fade into the sky.
	env.fog_enabled = true
	env.fog_light_color = Color(0.70, 0.78, 0.86)
	env.fog_density = 0.0008
	env.fog_sky_affect = 0.0
	env.fog_aerial_perspective = 0.4
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	world_env.add_to_group("world_environment") # graphics.gd changes its effects
	add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50.0, -30.0, 0.0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 140.0
	sun.add_to_group("sun") # graphics.gd sets its shadows
	add_child(sun)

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

	var ground := StaticBody3D.new()
	ground.name = "Ground"
	add_child(ground)

	# Visuals: a smooth mesh through the grid of points.
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	vertices.resize(points * points)
	normals.resize(points * points)
	for row in points:
		for col in points:
			var i := row * points + col
			vertices[i] = Vector3(-TERRAIN_HALF_SIZE + col * CELL, heights[i], -TERRAIN_HALF_SIZE + row * CELL)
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

	var shader := Shader.new()
	shader.code = GROUND_SHADER
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("grass_detail", preload("res://assets/textures/aerial_grass_rock_diff_1k.jpg"))
	for row in range(0, points - 1, TERRAIN_CHUNK_CELLS):
		for col in range(0, points - 1, TERRAIN_CHUNK_CELLS):
			var chunk_width := mini(TERRAIN_CHUNK_CELLS, points - 1 - col) + 1
			var chunk_height := mini(TERRAIN_CHUNK_CELLS, points - 1 - row) + 1
			var chunk_vertices := PackedVector3Array()
			var chunk_normals := PackedVector3Array()
			for offset in chunk_height:
				var start := (row + offset) * points + col
				chunk_vertices.append_array(vertices.slice(start, start + chunk_width))
				chunk_normals.append_array(normals.slice(start, start + chunk_width))
			var visual := MeshInstance3D.new()
			visual.mesh = _terrain_mesh(chunk_vertices, chunk_normals, _terrain_indices(chunk_width, chunk_height))
			visual.material_override = material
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


func _terrain_mesh(vertices: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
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
	var chunks := {}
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
		var y := height_at(x, z)
		if y > 45.0:
			continue
		# Thin out the open meadows; denser in a few groves.
		if _noise.get_noise_2d(x * 0.6 + 500.0, z * 0.6) < -0.15 and y < 8.0:
			continue
		spots.append(Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * tree_scale), Vector3(x, y - 0.2, z)))

	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.top_radius = 0.22
	trunk_mesh.bottom_radius = 0.32
	trunk_mesh.height = 3.0
	trunk_mesh.radial_segments = 8
	trunk_mesh.rings = 0
	var trunk_material := StandardMaterial3D.new()
	trunk_material.albedo_color = Color(0.40, 0.27, 0.17)
	trunk_mesh.material = trunk_material

	# Pine-style foliage: three stacked cones.
	var leaf_material := StandardMaterial3D.new()
	leaf_material.albedo_color = Color(0.16, 0.38, 0.17)
	leaf_material.roughness = 0.9
	var foliage := SurfaceTool.new()
	foliage.begin(Mesh.PRIMITIVE_TRIANGLES)
	foliage.set_material(leaf_material)
	for dimensions in [Vector3(2.3, 3.0, 3.4), Vector3(1.8, 2.6, 4.8), Vector3(1.2, 2.2, 6.1)]:
		var cone := CylinderMesh.new()
		cone.top_radius = 0.0
		cone.bottom_radius = dimensions.x
		cone.height = dimensions.y
		cone.radial_segments = 10
		cone.rings = 0
		foliage.append_from(cone, 0, Transform3D(Basis(), Vector3.UP * dimensions.z))
	var leaf_mesh := foliage.commit()
	spots = spots.filter(func(spot: Transform3D) -> bool:
		var point := Vector2(spot.origin.x, spot.origin.z)
		return not IndustrialYard.YARD.grow(4.0).has_point(point) and not IndustrialYard.ACCESS.grow(3.0).has_point(point))
	for spot in spots:
		var cell := Vector2i(floori(spot.origin.x / TREE_CHUNK_SIZE), floori(spot.origin.z / TREE_CHUNK_SIZE))
		if not chunks.has(cell):
			var batch: Array[Transform3D] = []
			chunks[cell] = batch
		chunks[cell].append(spot)
	for cell in chunks:
		_add_multimesh("TreeTrunks_%d_%d" % [cell.x, cell.y], trunk_mesh, chunks[cell], Vector3.UP * 1.5)
		_add_multimesh("TreeLeaves_%d_%d" % [cell.x, cell.y], leaf_mesh, chunks[cell], Vector3.ZERO)

	# Each trunk gets a solid cylinder so players and props bump into it.
	var collisions := StaticBody3D.new()
	collisions.name = "Trees"
	add_child(collisions)
	var trunk_shape := CylinderShape3D.new()
	trunk_shape.radius = 0.32
	trunk_shape.height = 6.0
	for spot in spots:
		var collision := CollisionShape3D.new()
		collision.shape = trunk_shape
		collision.position = spot.origin + Vector3(0.0, 3.0 * spot.basis.get_scale().x, 0.0)
		collisions.add_child(collision)


func _add_multimesh(node_name: String, mesh: Mesh, spots: Array[Transform3D], offset: Vector3) -> void:
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = mesh
	multimesh.instance_count = spots.size()
	for i in spots.size():
		multimesh.set_instance_transform(i, spots[i] * Transform3D(Basis(), offset))
	var instance := MultiMeshInstance3D.new()
	instance.name = node_name
	instance.multimesh = multimesh
	add_child(instance)
