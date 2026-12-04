extends RefCounted

## A comically over-detailed donut: lumpy fried dough with the pale band around its
## middle, glossy pink icing with drips, and 1,500 sprinkles placed one by one.
## Over 150,000 triangles for something you can throw with the Launcher.
## Built once from a fixed seed, so it looks the same on every computer.

const RING := 0.45 # from the middle of the hole to the middle of the dough
const TUBE := 0.2 # how fat the dough is
const SQUASH := 0.85 # donuts are a bit flatter than round
const ICING := 0.022 # how thick the icing is
const AROUND := 288 # segments around the ring
const ACROSS := 144 # segments around the dough
const ICING_ROWS := 96
const SPRINKLES := 1500
const SPRINKLE_COLORS := [Color("#f5f0e6"), Color("#e8423f"), Color("#f7c531"), Color("#3fa3e8"),
		Color("#5cc45a"), Color("#a35ce8"), Color("#ff8fc8")]

static var _mesh: ArrayMesh
static var _sprinkles: MultiMesh
static var _noise: FastNoiseLite


static func build(prop: Node3D, where: Transform3D, simulate: bool, make_body: Callable) -> Array:
	if _mesh == null:
		_build_meshes()
	var radius := TUBE * 0.9
	var sphere := SphereShape3D.new()
	sphere.radius = radius
	var body: RigidBody3D = make_body.call(prop, "body", where * Transform3D(Basis(), Vector3(0, radius, 0)),
			sphere, _mesh, Color.WHITE, 6.0, simulate)
	# make_body paints a prop one color; the donut brings its own materials.
	# Its collision is a ring of balls (physics bodies can't have a hole otherwise).
	for child in body.get_children():
		if child is MeshInstance3D:
			child.material_override = null
		elif child is CollisionShape3D:
			child.position = Vector3(RING, 0, 0)
	for i in range(1, 12):
		var angle := TAU * i / 12.0
		var ball := CollisionShape3D.new()
		ball.shape = sphere
		ball.position = Vector3(cos(angle) * RING, 0, sin(angle) * RING)
		body.add_child(ball)
	var sprinkles := MultiMeshInstance3D.new()
	sprinkles.multimesh = _sprinkles
	body.add_child(sprinkles)
	return [body]


# A point on the donut. theta goes around the ring, phi around the dough
# (0 = outside edge, PI/2 = top, PI = inside edge). lift = how far above the dough.
static func _point(theta: float, phi: float, lift: float) -> Vector3:
	var base := Vector3(cos(theta) * (RING + cos(phi) * TUBE), sin(phi) * TUBE, sin(theta) * (RING + cos(phi) * TUBE))
	var lumps := _noise.get_noise_3dv(base * 1.0) * 0.022 # big soft lumps
	var radius := TUBE * (1.0 + lumps) + lift
	return Vector3(cos(theta) * (RING + cos(phi) * radius), sin(phi) * radius * SQUASH, sin(theta) * (RING + cos(phi) * radius))


static func _normal(theta: float, phi: float, lift: float, at: Vector3) -> Vector3:
	var along := _point(theta + 0.001, phi, lift) - at
	var across := _point(theta, phi + 0.001, lift) - at
	return across.cross(along).normalized()


# Where the icing stops on the outside (below 0) and inside (above PI): wavy, with drips.
static func _icing_edges(theta: float) -> Vector2:
	var c := Vector2(cos(theta), sin(theta))
	var outer_drip := pow(maxf(_noise.get_noise_2d(c.x * 40.0, c.y * 40.0 + 300.0), 0.0), 1.5) * 1.1
	var inner_drip := pow(maxf(_noise.get_noise_2d(c.x * 30.0 + 500.0, c.y * 30.0), 0.0), 1.5) * 0.8
	var wobble := _noise.get_noise_2d(c.x * 90.0, c.y * 90.0 - 200.0) * 0.08
	return Vector2(0.3 - outer_drip + wobble, PI - 0.3 + inner_drip - wobble)


static func _build_meshes() -> void:
	_noise = FastNoiseLite.new()
	_noise.seed = 1717
	_noise.frequency = 4.0
	_noise.fractal_octaves = 5

	_mesh = ArrayMesh.new()
	# Dough
	var dough_light := Color(0.96, 0.86, 0.62) # the pale ring where it floated in the oil
	var dough := Color(0.80, 0.54, 0.26)
	var fried := Color(0.58, 0.33, 0.13)
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	for i in AROUND + 1:
		var theta := TAU * i / AROUND
		for j in ACROSS + 1:
			var phi := TAU * j / ACROSS
			var p := _point(theta, phi, 0.0)
			verts.append(p)
			normals.append(_normal(theta, phi, 0.0, p))
			var up := absf(sin(phi))
			var color := dough.lerp(fried, smoothstep(0.35, 0.95, up) * 0.75)
			color = color.lerp(dough_light, smoothstep(0.22, 0.06, up) * (0.9 if cos(phi) > 0.0 else 0.5))
			colors.append(color.darkened(_noise.get_noise_3dv(p * 6.0) * 0.12 + 0.02))
	_add_surface(verts, normals, colors, AROUND, ACROSS, _dough_material())

	# Icing
	verts = PackedVector3Array()
	normals = PackedVector3Array()
	colors = PackedColorArray()
	var icing := Color(0.96, 0.52, 0.70)
	for i in AROUND + 1:
		var theta := TAU * i / AROUND
		var edges := _icing_edges(theta)
		for j in ICING_ROWS + 1:
			var phi := lerpf(edges.x, edges.y, float(j) / ICING_ROWS)
			var from_edge := minf(phi - edges.x, edges.y - phi)
			var lift := 0.0015 + ICING * smoothstep(0.0, 0.14, from_edge) # rounded lip at the edge
			var p := _point(theta, phi, lift)
			verts.append(p)
			normals.append(_normal(theta, phi, lift, p))
			colors.append(icing.darkened(0.06 * smoothstep(0.14, 0.0, from_edge)))
	_add_surface(verts, normals, colors, AROUND, ICING_ROWS, _icing_material())

	# Sprinkles, each placed and turned on its own
	var sprinkle := CapsuleMesh.new()
	sprinkle.radius = 0.0065
	sprinkle.height = 0.052
	sprinkle.radial_segments = 10
	sprinkle.rings = 3
	var sprinkle_material := StandardMaterial3D.new()
	sprinkle_material.vertex_color_use_as_albedo = true
	sprinkle_material.vertex_color_is_srgb = true
	sprinkle_material.roughness = 0.45
	sprinkle.material = sprinkle_material
	_sprinkles = MultiMesh.new()
	_sprinkles.transform_format = MultiMesh.TRANSFORM_3D
	_sprinkles.use_colors = true
	_sprinkles.mesh = sprinkle
	_sprinkles.instance_count = SPRINKLES
	var rng := RandomNumberGenerator.new()
	rng.seed = 1717
	for k in SPRINKLES:
		var theta := rng.randf() * TAU
		var phi := rng.randf_range(0.65, PI - 0.65)
		var lift := ICING + 0.0035
		var p := _point(theta, phi, lift)
		var n := _normal(theta, phi, lift, p)
		var tangent := (_point(theta + 0.001, phi, lift) - p).normalized()
		var turn := rng.randf() * TAU
		var direction := (tangent * cos(turn) + n.cross(tangent) * sin(turn)).normalized()
		var side := direction.cross(n).normalized()
		_sprinkles.set_instance_transform(k, Transform3D(Basis(side, direction, side.cross(direction)), p))
		_sprinkles.set_instance_color(k, SPRINKLE_COLORS[rng.randi() % SPRINKLE_COLORS.size()])


# Turns a (columns + 1) x (rows + 1) grid of points into triangles.
static func _add_surface(verts: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray,
		columns: int, rows: int, material: Material) -> void:
	var indices := PackedInt32Array()
	for i in columns:
		for j in rows:
			var a := i * (rows + 1) + j
			var b := a + rows + 1
			indices.append_array([a, b, a + 1, b, b + 1, a + 1]) # clockwise = facing out
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_mesh.surface_set_material(_mesh.get_surface_count() - 1, material)


static func _dough_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = true
	material.roughness = 0.85
	return material


static func _icing_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = true
	material.roughness = 0.2
	material.clearcoat_enabled = true
	material.clearcoat = 0.6
	material.clearcoat_roughness = 0.1
	return material
