extends RefCounted

## Scanned props from Poly Haven (CC0, see assets/CREDITS.txt). Each is one rigid body: a
## mesh from assets/props/ with albedo, ORM and normal textures, a collision shape fitted
## to it and a believable weight. tools/build_props.py makes the files.

# kind: weight in kg, collision shape (box, cylinder, sphere, hull or boxes), optional bounce.
# "blast" (radius in m, speed in m/s) marks the ones that explode when shot or blown up.
const DATA := {
	"wooden_crate": {"mass": 24.0, "shape": "box"},
	"cardboard_box": {"mass": 2.0, "shape": "box"},
	"barrel": {"mass": 22.0, "shape": "cylinder", "blast": Vector2(10.0, 34.0)},
	"propane_tank": {"mass": 14.0, "shape": "cylinder", "blast": Vector2(7.0, 26.0)},
	"trash_can": {"mass": 7.0, "shape": "cylinder"},
	"tyre": {"mass": 9.0, "shape": "cylinder", "bounce": 0.45},
	"football": {"mass": 0.6, "shape": "sphere", "bounce": 0.7},
	# Furniture is a few boxes (centre, size) so things fit under the table and on the seat.
	"table": {"mass": 18.0, "shape": "boxes", "boxes": [
		[Vector3(0, 0.239, 0), Vector3(1.8, 0.07, 0.657)], [Vector3(0, -0.17, 0), Vector3(1.65, 0.04, 0.05)],
		[Vector3(-0.824, -0.034, -0.247), Vector3(0.07, 0.48, 0.07)], [Vector3(0.824, -0.034, -0.247), Vector3(0.07, 0.48, 0.07)],
		[Vector3(-0.824, -0.034, 0.247), Vector3(0.07, 0.48, 0.07)], [Vector3(0.824, -0.034, 0.247), Vector3(0.07, 0.48, 0.07)]]},
	"sofa": {"mass": 40.0, "shape": "boxes", "boxes": [
		[Vector3(0, -0.209, 0.02), Vector3(1.57, 0.378, 0.62)], [Vector3(0, 0, -0.244), Vector3(1.57, 0.796, 0.17)],
		[Vector3(-0.688, -0.039, 0.02), Vector3(0.195, 0.72, 0.62)], [Vector3(0.688, -0.039, 0.02), Vector3(0.195, 0.72, 0.62)]]},
	"road_barrier": {"mass": 260.0, "shape": "hull"},
	"floor_sign": {"mass": 1.5, "shape": "hull"},
}

const CRATE_SIZE := 0.8

# Built once per match: props.gd keeps one of these.
var _meshes := {}
var _shapes := {}
var _materials := {}


func mesh_for(kind: String) -> Mesh:
	if not _meshes.has(kind):
		var scene: Node = load("res://assets/props/%s.glb" % kind).instantiate()
		_meshes[kind] = (scene.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).mesh
		scene.free()
	return _meshes[kind]


func material_for(kind: String) -> ORMMaterial3D:
	if not _materials.has(kind):
		var material := ORMMaterial3D.new()
		material.albedo_texture = load("res://assets/props/%s_albedo.jpg" % kind)
		material.orm_texture = load("res://assets/props/%s_orm.jpg" % kind)
		material.normal_enabled = true
		material.normal_texture = load("res://assets/props/%s_normal.jpg" % kind)
		_materials[kind] = material
	return _materials[kind]


func shape_for(kind: String) -> Shape3D:
	if not _shapes.has(kind):
		var mesh := mesh_for(kind)
		var size := mesh.get_aabb().size
		var shape: Shape3D
		match DATA[kind].shape:
			"box":
				shape = BoxShape3D.new()
				shape.size = size
			"cylinder":
				shape = CylinderShape3D.new()
				shape.radius = minf(size.x, size.z) * 0.5
				shape.height = size.y
			"sphere":
				shape = SphereShape3D.new()
				shape.radius = (size.x + size.y + size.z) / 6.0
			"hull":
				shape = mesh.create_convex_shape(true, true)
		_shapes[kind] = shape
	return _shapes[kind]


# The plain crate: a plywood box framed and braced with darker boards. Built once.
func crate_mesh() -> ArrayMesh:
	if _meshes.has("crate"):
		return _meshes["crate"]
	var board := 0.09
	var wood := StandardMaterial3D.new()
	wood.albedo_texture = load("res://assets/textures/plywood_diff_1k.jpg")
	wood.albedo_color = Color(0.83, 0.73, 0.59)
	wood.normal_enabled = true
	wood.normal_texture = load("res://assets/textures/plywood_nor_gl_512.png")
	wood.roughness = 0.78
	wood.uv1_triplanar = true
	wood.uv1_scale = Vector3.ONE * 1.25
	var frame := wood.duplicate() as StandardMaterial3D
	frame.albedo_color = Color(0.55, 0.43, 0.3)
	var panels := [[Vector3.ONE * (CRATE_SIZE - 0.03), Transform3D.IDENTITY]]
	var boards := []
	var edge := (CRATE_SIZE - board) * 0.5
	for axis in 3:
		for a: float in [-1.0, 1.0]:
			for b: float in [-1.0, 1.0]:
				var dimensions := Vector3.ONE * board
				dimensions[axis] = CRATE_SIZE
				var at := Vector3.ZERO
				at[(axis + 1) % 3] = a * edge
				at[(axis + 2) % 3] = b * edge
				boards.append([dimensions, Transform3D(Basis(), at)])
	for turn in 4: # a diagonal brace across each side
		var side := Basis(Vector3.UP, turn * PI / 2.0)
		boards.append([Vector3((CRATE_SIZE - board) * sqrt(2.0) - board, board, 0.03),
				Transform3D(side * Basis(Vector3.BACK, PI / 4.0), side * Vector3(0, 0, CRATE_SIZE * 0.5 - 0.015))])
	var mesh := ArrayMesh.new()
	for surface: Array in [[panels, wood], [boards, frame]]:
		var builder := SurfaceTool.new()
		builder.begin(Mesh.PRIMITIVE_TRIANGLES)
		for box: Array in surface[0]:
			var part := BoxMesh.new()
			part.size = box[0]
			builder.append_from(part, 0, box[1])
		builder.set_material(surface[1])
		builder.commit(mesh)
	_meshes["crate"] = mesh
	return mesh


func build(prop: Node3D, kind: String, where: Transform3D, simulate: bool, make_body: Callable) -> Array:
	var info: Dictionary = DATA[kind]
	var mesh := mesh_for(kind)
	var lift := Vector3.UP * (mesh.get_aabb().size.y * 0.5 + 0.02)
	var body: RigidBody3D = make_body.call(prop, "body", where * Transform3D(Basis(), lift), shape_for(kind), mesh,
			Color.WHITE, info.mass, simulate)
	(body.get_child(-1) as MeshInstance3D).material_override = material_for(kind) # the mesh was added last
	for box: Array in info.get("boxes", []):
		var part := BoxShape3D.new()
		part.size = box[1]
		var collider := CollisionShape3D.new()
		collider.shape = part
		collider.position = box[0]
		body.add_child(collider)
	if info.has("bounce"):
		var surface := PhysicsMaterial.new()
		surface.bounce = info.bounce
		body.physics_material_override = surface
	if info.has("blast"):
		prop.set_meta("bomb_settings", info.blast)
	return [body]
