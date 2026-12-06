extends SceneTree

## Builds scenes/maps/winter_decor.tscn, the Range's Christmas decorations: a decorated
## tree with presents north of the spawn platform, snowmen, candy canes, strings of bulbs
## along the platform and a greeting. Run from the project folder, with a display (a
## headless run saves the bulbs and ornaments without their places):
##   godot --script res://tools/build_winter.gd
## The result is an ordinary scene: move or restyle things in the editor afterwards.
## winter.gd adds it to the Range and dims the "festive_glow" lights by day.

const OUTPUT := "res://scenes/maps/winter_decor.tscn"
const TREE_AT := Vector3(0.0, 0.0, -20.0)
# Each tier of the tree: height of its rim, how tall it is, radius of the rim.
const TIERS := [Vector3(1.0, 3.0, 3.2), Vector3(2.6, 2.8, 2.7), Vector3(4.2, 2.6, 2.15), Vector3(5.7, 2.3, 1.6), Vector3(7.0, 2.2, 1.05)]
const BULB_COLORS := [Color(1.0, 0.16, 0.1), Color(1.0, 0.7, 0.12), Color(0.15, 0.9, 0.3), Color(0.2, 0.5, 1.0), Color(1.0, 0.3, 0.8)]
const ORNAMENT_COLORS := [Color(0.75, 0.04, 0.06), Color(0.95, 0.7, 0.2), Color(0.08, 0.25, 0.8), Color(0.85, 0.87, 0.9)]
const WRAPPING := [Color(0.75, 0.06, 0.08), Color(0.08, 0.45, 0.16), Color(0.1, 0.25, 0.7), Color(0.9, 0.72, 0.2), Color(0.92, 0.92, 0.9), Color(0.5, 0.12, 0.6)]

var _root: Node3D
var _rng := RandomNumberGenerator.new()
var _snow: StandardMaterial3D
var _wire: StandardMaterial3D
var _bulbs: Array[Vector3] = []


func _init() -> void:
	_rng.seed = 2412
	_root = Node3D.new()
	_root.name = "WinterDecor"
	_snow = _paint(Color(0.93, 0.95, 0.98), 0.85)
	_wire = _paint(Color(0.03, 0.08, 0.04), 0.7)
	_tree()
	_presents()
	_snowman("Snowman1", Vector3(-7.5, 0.0, -13.5))
	_snowman("Snowman2", Vector3(7.2, 0.0, -14.5))
	_snowman("Snowman3", Vector3(-11.0, 0.0, 7.5))
	_canes()
	_platform_lights()
	_bulb_strings()
	for side in [-1.0, 1.0]:
		var greeting := Label3D.new()
		greeting.name = "GreetingNorth" if side < 0.0 else "GreetingSouth"
		greeting.text = "MERRY CHRISTMAS"
		greeting.font = load("res://assets/SpaceMono-Bold.ttf")
		greeting.font_size = 96
		greeting.outline_size = 16
		greeting.pixel_size = 0.0045
		greeting.modulate = Color(0.86, 0.08, 0.1)
		greeting.outline_modulate = Color(1.0, 0.98, 0.94)
		greeting.position = Vector3(0.0, 1.0, 2.03 * side)
		greeting.rotation.y = PI if side < 0.0 else 0.0
		_add(_root, greeting)
	var scene := PackedScene.new()
	scene.pack(_root)
	print("WINTER ", error_string(ResourceSaver.save(scene, OUTPUT)))
	_root.free()
	quit()


func _add(parent: Node, child: Node) -> void:
	parent.add_child(child)
	child.owner = _root


func _paint(color: Color, roughness := 0.8, metallic := 0.0) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = roughness
	material.metallic = metallic
	return material


func _shape(parent: Node, mesh: Mesh, at: Vector3, material: Material, part := "Mesh") -> MeshInstance3D:
	var visual := MeshInstance3D.new()
	visual.name = part
	visual.mesh = mesh
	visual.material_override = material
	visual.position = at
	_add(parent, visual)
	return visual


func _solid(parent: Node, shape: Shape3D, at: Vector3) -> void:
	var collision := CollisionShape3D.new()
	collision.shape = shape
	collision.position = at
	_add(parent, collision)


func _ball(radius: float, segments := 16) -> SphereMesh:
	var ball := SphereMesh.new()
	ball.radius = radius
	ball.height = radius * 2.0
	ball.radial_segments = segments
	ball.rings = segments / 2
	return ball


func _rod(top: float, bottom: float, height: float, segments := 12) -> CylinderMesh:
	var rod := CylinderMesh.new()
	rod.top_radius = top
	rod.bottom_radius = bottom
	rod.height = height
	rod.radial_segments = segments
	rod.rings = 1
	return rod


# A round tube along a path. UV.x goes round it and UV.y along it, in meters.
func _tube(path: PackedVector3Array, radius: float, sides: int, flat_side: Vector3, closed := false) -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := path.size() + (1 if closed else 0)
	var along := 0.0
	for i in count:
		var here := path[i % path.size()]
		var before := path[(i - 1 + path.size()) % path.size()] if closed or i > 0 else here
		var after := path[(i + 1) % path.size()] if closed or i < path.size() - 1 else here
		if i > 0:
			along += here.distance_to(path[i - 1])
		var heading := (after - before).normalized()
		var across := heading.cross(flat_side).normalized()
		var over := across.cross(heading)
		for side in sides + 1:
			var turn := TAU * side / sides
			var out := across * cos(turn) + over * sin(turn)
			surface.set_normal(out)
			surface.set_uv(Vector2(float(side) / sides, along))
			surface.add_vertex(here + out * radius)
	for i in count - 1:
		for side in sides:
			var a := i * (sides + 1) + side
			for vertex in [a, a + 1, a + sides + 1, a + 1, a + sides + 2, a + sides + 1]:
				surface.add_index(vertex)
	return surface.commit()


# How far the tree's surface is from its middle on one tier, part of the way up it.
func _on_tier(tier: Vector3, part: float, turn: float, out := 0.0) -> Vector3:
	var radius := tier.z * (1.0 - part) + out
	return Vector3(cos(turn) * radius, tier.x + tier.y * part, sin(turn) * radius)


func _tree() -> void:
	var tree := StaticBody3D.new()
	tree.name = "ChristmasTree"
	tree.position = TREE_AT
	_add(_root, tree)
	_shape(tree, _rod(0.3, 0.38, 1.4), Vector3(0.0, 0.7, 0.0), _paint(Color(0.2, 0.12, 0.07), 0.9), "Trunk")
	var mound := _shape(tree, _ball(1.0, 24), Vector3.ZERO, _snow, "SnowMound")
	mound.scale = Vector3(4.6, 0.16, 4.6)
	var cone := _rod(0.0, 1.0, 1.0, 40)
	cone.rings = 3
	var boughs := ShaderMaterial.new()
	boughs.shader = load("res://assets/winter/christmas_tree.gdshader")
	var ornaments: Array[Vector3] = []
	for i in TIERS.size():
		var tier: Vector3 = TIERS[i]
		var part := _shape(tree, cone, Vector3(0.0, tier.x + tier.y * 0.5, 0.0), boughs, "Tier%d" % (i + 1))
		part.scale = Vector3(tier.z, tier.y, tier.z)
		# The part of this tier that the one above leaves in view.
		var shown: float = (TIERS[i + 1].x - tier.x) / tier.y if i + 1 < TIERS.size() else 0.8
		for row in [0.04, shown * 0.85]:
			var around := maxi(int(TAU * tier.z * (1.0 - row) / 0.85), 4)
			var start := _rng.randf() * TAU
			for k in around:
				ornaments.append(_on_tier(tier, row, start + TAU * k / around, 0.06) - Vector3(0.0, 0.06, 0.0))
		# A garland of bulbs that rises and dips its way round the tier.
		var garland := PackedVector3Array()
		var steps := int(TAU * tier.z * 4.0)
		var dips := maxi(int(tier.z * 3.0), 3)
		for k in steps:
			var turn := TAU * k / steps
			garland.append(_on_tier(tier, shown * (0.45 + 0.13 * sin(turn * dips)), turn, 0.03))
		_shape(tree, _tube(garland, 0.012, 4, Vector3.UP, true), Vector3.ZERO, _wire, "Garland%d" % (i + 1))
		var bulbs := int(TAU * tier.z * 0.75 / 0.3)
		for k in bulbs:
			var turn := TAU * k / bulbs
			_bulbs.append(TREE_AT + _on_tier(tier, shown * (0.45 + 0.13 * sin(turn * dips)), turn, 0.07))
	var baubles := MultiMesh.new()
	baubles.transform_format = MultiMesh.TRANSFORM_3D
	baubles.use_colors = true
	baubles.mesh = _ball(0.11, 12)
	baubles.instance_count = ornaments.size()
	for i in ornaments.size():
		baubles.set_instance_transform(i, Transform3D(Basis(), ornaments[i]))
		baubles.set_instance_color(i, ORNAMENT_COLORS[i % ORNAMENT_COLORS.size()])
	var shiny := _paint(Color.WHITE, 0.22, 0.85)
	shiny.vertex_color_use_as_albedo = true
	var hung := MultiMeshInstance3D.new()
	hung.name = "Ornaments"
	hung.multimesh = baubles
	hung.material_override = shiny
	_add(tree, hung)
	var top: Vector3 = TIERS.back()
	var gold := _paint(Color(1.0, 0.8, 0.25), 0.3, 0.6)
	gold.emission_enabled = true
	gold.emission = Color(1.0, 0.72, 0.2)
	gold.emission_energy_multiplier = 1.4
	_shape(tree, _star(0.55, 0.23, 0.13), Vector3(0.0, top.x + top.y + 0.42, 0.0), gold, "Star")
	_solid(tree, _cylinder(0.4, 1.1), Vector3(0.0, 0.55, 0.0))
	_solid(tree, _cylinder(2.5, 1.6), Vector3(0.0, 1.9, 0.0))
	_solid(tree, _cylinder(1.7, 2.4), Vector3(0.0, 3.9, 0.0))
	_solid(tree, _cylinder(0.9, 3.2), Vector3(0.0, 6.7, 0.0))
	# Warm light on the tree and the snow around it, mostly for the night.
	for i in 3:
		var glow := OmniLight3D.new()
		glow.name = "Glow%d" % (i + 1)
		glow.light_color = Color(1.0, 0.76, 0.48)
		glow.light_energy = 1.6
		glow.omni_range = 10.0
		glow.position = Vector3(cos(TAU * i / 3.0 + 0.5) * 5.2, 3.2, sin(TAU * i / 3.0 + 0.5) * 5.2)
		_add(tree, glow)
		glow.add_to_group(&"festive_glow", true)


func _cylinder(radius: float, height: float) -> CylinderShape3D:
	var shape := CylinderShape3D.new()
	shape.radius = radius
	shape.height = height
	return shape


# A five-pointed star, thick in the middle and sharp at the rim.
func _star(outer: float, inner: float, thick: float) -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 10:
		var a := Vector3.UP.rotated(Vector3.BACK, TAU * i / 10.0) * (outer if i % 2 == 0 else inner)
		var b := Vector3.UP.rotated(Vector3.BACK, TAU * (i + 1) / 10.0) * (inner if i % 2 == 0 else outer)
		for face in [[Vector3.BACK * thick, b, a], [Vector3.FORWARD * thick, a, b]]:
			surface.set_normal(((face[2] - face[0]) as Vector3).cross(face[1] - face[0]).normalized())
			for corner: Vector3 in face:
				surface.add_vertex(corner)
	return surface.commit()


func _presents() -> void:
	for i in 9:
		var turn := TAU * i / 9.0 + _rng.randf_range(-0.2, 0.2)
		var size := Vector3(_rng.randf_range(0.5, 1.1), _rng.randf_range(0.4, 0.9), _rng.randf_range(0.5, 1.1))
		var present := StaticBody3D.new()
		present.name = "Present%d" % (i + 1)
		present.position = TREE_AT + Vector3(cos(turn), 0.0, sin(turn)) * _rng.randf_range(3.7, 4.7) + Vector3.UP * (size.y * 0.5 + 0.04)
		present.rotation.y = _rng.randf() * TAU
		_add(_root, present)
		var box := BoxMesh.new()
		box.size = size
		_shape(present, box, Vector3.ZERO, _paint(WRAPPING[i % WRAPPING.size()], 0.55), "Box")
		var ribbon := _paint(WRAPPING[(i + 3) % WRAPPING.size()], 0.35)
		var width := minf(size.x, size.z) * 0.16
		for across in 2:
			var band := BoxMesh.new()
			band.size = size + Vector3.ONE * 0.012
			if across == 0:
				band.size.x = width
			else:
				band.size.z = width
			_shape(present, band, Vector3.ZERO, ribbon, "Ribbon%d" % (across + 1))
		var bow := _shape(present, _ball(0.1, 10), Vector3(0.0, size.y * 0.5 + 0.04, 0.0), ribbon, "Bow")
		bow.scale = Vector3(1.5, 0.7, 1.5)
		var shape := BoxShape3D.new()
		shape.size = size
		_solid(present, shape, Vector3.ZERO)


# A snowman that looks toward the spawn platform.
func _snowman(snowman_name: String, at: Vector3) -> void:
	var snowman := StaticBody3D.new()
	snowman.name = snowman_name
	snowman.position = at
	snowman.rotation.y = atan2(-at.x, -at.z)
	_add(_root, snowman)
	var coal := _paint(Color(0.03, 0.03, 0.035), 0.6)
	var stick := _paint(Color(0.22, 0.14, 0.08), 0.9)
	var wool := _paint(Color(0.72, 0.06, 0.08), 0.95)
	_shape(snowman, _ball(0.55), Vector3(0.0, 0.48, 0.0), _snow, "Base")
	_shape(snowman, _ball(0.4), Vector3(0.0, 1.22, 0.0), _snow, "Middle")
	_shape(snowman, _ball(0.28), Vector3(0.0, 1.78, 0.0), _snow, "Head")
	for side in [-1.0, 1.0]:
		_shape(snowman, _ball(0.035, 8), Vector3(0.1 * side, 1.86, 0.25), coal, "Eye")
		var arm := _shape(snowman, _rod(0.016, 0.024, 0.8, 6), Vector3(0.66 * side, 1.5, 0.0), stick, "Arm")
		arm.rotation.z = -0.95 * side
	for i in 3:
		_shape(snowman, _ball(0.04, 8), Vector3(0.0, 1.08 + 0.15 * i, sqrt(0.16 - pow(0.14 - 0.15 * i, 2.0)) + 0.005), coal, "Button%d" % (i + 1))
	var nose := _shape(snowman, _rod(0.0, 0.045, 0.28, 8), Vector3(0.0, 1.78, 0.4), _paint(Color(0.95, 0.42, 0.06), 0.7), "Nose")
	nose.rotation.x = PI / 2.0
	var scarf := TorusMesh.new()
	scarf.inner_radius = 0.19
	scarf.outer_radius = 0.31
	scarf.rings = 16
	scarf.ring_segments = 8
	_shape(snowman, scarf, Vector3(0.0, 1.56, 0.0), wool, "Scarf").scale.y = 0.8
	var hat := Node3D.new()
	hat.name = "Hat"
	hat.position = Vector3(0.0, 2.0, 0.0)
	hat.rotation = Vector3(-0.1, 0.0, 0.14)
	_add(snowman, hat)
	_shape(hat, _rod(0.3, 0.3, 0.03), Vector3.ZERO, coal, "Brim")
	_shape(hat, _rod(0.18, 0.19, 0.3), Vector3(0.0, 0.16, 0.0), coal, "Crown")
	_shape(hat, _rod(0.195, 0.195, 0.06), Vector3(0.0, 0.05, 0.0), wool, "Band")
	var shape := CapsuleShape3D.new()
	shape.radius = 0.5
	shape.height = 2.1
	_solid(snowman, shape, Vector3(0.0, 1.05, 0.0))


# Candy canes at the foot of both stairs and in an arc in front of the tree.
func _canes() -> void:
	var path := PackedVector3Array([Vector3.ZERO, Vector3(0.0, 0.75, 0.0), Vector3(0.0, 1.5, 0.0)])
	for i in range(1, 13):
		var turn := PI * i / 12.0
		path.append(Vector3(0.24 - cos(turn) * 0.24, 1.5 + sin(turn) * 0.24, 0.0))
	path.append(Vector3(0.48, 1.42, 0.0))
	var cane := _tube(path, 0.07, 12, Vector3.BACK)
	var striped := ShaderMaterial.new()
	striped.shader = load("res://assets/winter/candy_cane.gdshader")
	var spots: Array[Vector4] = [] # x, y, z and which way the hook leans
	for x in [-8.1, 8.1]:
		for z in [-1.7, 1.7]:
			spots.append(Vector4(x, 0.0, z, 0.0 if x > 0.0 else PI))
	for i in 6:
		var turn := deg_to_rad(-62.5 + 25.0 * i)
		spots.append(Vector4(TREE_AT.x + sin(turn) * 6.3, 0.0, TREE_AT.z + cos(turn) * 6.3, turn + (PI if i % 2 == 0 else 0.0)))
	for i in spots.size():
		var stick := StaticBody3D.new()
		stick.name = "CandyCane%d" % (i + 1)
		stick.position = Vector3(spots[i].x, spots[i].y - 0.05, spots[i].z)
		stick.rotation.y = spots[i].w
		_add(_root, stick)
		_shape(stick, cane, Vector3.ZERO, striped, "Cane")
		_solid(stick, _cylinder(0.08, 1.7), Vector3(0.0, 0.85, 0.0))


# A swag of bulbs under the rim of each long side of the spawn platform.
func _platform_lights() -> void:
	for side in [-1.0, 1.0]:
		var wire := PackedVector3Array()
		for i in 103:
			var x := -5.1 + 0.1 * i
			var swag := Vector3(x, 1.84 - 0.17 * sin(PI * fposmod(x + 5.1, 2.04) / 2.04), 2.2 * side)
			wire.append(swag)
			if i % 3 == 1:
				_bulbs.append(swag - Vector3(0.0, 0.05, 0.0))
		_shape(_root, _tube(wire, 0.01, 4, Vector3.BACK), Vector3.ZERO, _wire, "PlatformWireNorth" if side < 0.0 else "PlatformWireSouth")


func _bulb_strings() -> void:
	var lights := MultiMesh.new()
	lights.transform_format = MultiMesh.TRANSFORM_3D
	lights.use_colors = true
	lights.mesh = _ball(0.045, 8)
	lights.instance_count = _bulbs.size()
	for i in _bulbs.size():
		lights.set_instance_transform(i, Transform3D(Basis(), _bulbs[i]))
		lights.set_instance_color(i, BULB_COLORS[i % BULB_COLORS.size()])
	var lit := ShaderMaterial.new()
	lit.shader = load("res://assets/winter/bulbs.gdshader")
	var strings := MultiMeshInstance3D.new()
	strings.name = "Bulbs"
	strings.multimesh = lights
	strings.material_override = lit
	strings.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_add(_root, strings)
