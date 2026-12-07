extends SceneTree

## Builds the car scenes (scenes/props/car.scn and drift_car.scn) from the parts that
## tools/build_cars.py made out of the downloaded models:
##   godot --headless --path . --script res://tools/build_cars.gd -- SOURCE_DIR
## A scene is one of Godot's vehicle bodies (VehicleBody3D; car.gd adds its wheel nodes) with
## two collision hulls, the body with its cabin, the glass, the steering wheel ("Steering",
## which turns about its meta "column") and four hubs ("FL Wheel", "FR Wheel", "BL Wheel",
## "BR Wheel"). A hub holds "Spin" (the wheel, which turns) and a brake caliper that does
## not. The left wheels are the model's; the right ones are the same, mirrored.
## The materials are made here, one per kind of surface, so a car is a handful of draw
## calls: CARS says which of the model's materials is which kind, and which of the model's
## textures (assets/vehicles/cars/) it wears. Run it again after changing a colour; edits
## made to the scenes in the editor are overwritten.

const BODY := preload("res://assets/vehicles/car_body.gdshader")
const GLASS := preload("res://assets/vehicles/car_glass.gdshader")
const RIDE := 0.45 # the body's origin is this far above the ground
const HUBS := {"FL": "FL Wheel", "FR": "FR Wheel", "RL": "BL Wheel", "RR": "BR Wheel"}

const TEXTURES := "res://assets/vehicles/cars/"

# Kind of surface: [colour, metallic, roughness, clear coat, glow, extra glow while braking,
# the red parts of its texture are tail lamps]. The colour multiplies the texture, where the
# car gives the kind one.
const SURFACES := {
	"paint": [Color(0.5, 0.5, 0.5), 0.72, 0.3, 1.0, 0.0, 0.0, 0.0],
	"cabin": [Color(1.0, 1.0, 1.0), 0.0, 0.6, 0.0, 0.0, 0.0, 1.0],
	"wheel": [Color(1.0, 1.0, 1.0), 0.25, 0.5, 0.0, 0.0, 0.0, 0.0],
	"rubber": [Color(0.02, 0.02, 0.021), 0.0, 0.86, 0.0, 0.0, 0.0, 0.0],
	"alloy": [Color(0.5, 0.5, 0.51), 1.0, 0.34, 0.0, 0.0, 0.0, 0.0],
	"caliper": [Color(0.55, 0.42, 0.06), 0.4, 0.4, 0.0, 0.0, 0.0, 0.0],
	"tail_lamp": [Color(1.0, 1.0, 1.0), 0.0, 0.3, 0.0, 0.35, 2.6, 0.0],
}

# source: the model as tools/build_cars.py wrote it. materials: the model's material -> the
# kind of surface. textures: the kind -> the model's texture for it. panes: [glass lower
# than this above the ground is a lamp cover, the windscreen ends and the rear window
# starts here along the car].
const CARS := {
	"car": {
		"source": "supercar", "paint": Color(0.62, 0.035, 0.02), "colours": {"cabin": Color(1.7, 1.7, 1.7)},
		"glass": {"Y7_glass": [Color(0.016, 0.02, 0.025), 0.42, 1.0]},
		"materials": {"Y7_body": "paint", "Y7_interior": "cabin", "Y7_wheel": "wheel", "Y7_brake": "wheel"},
		"textures": {"paint": "sports_body.png", "cabin": "sports_cabin.png", "wheel": "sports_wheel.png"},
		"panes": [0.66, 0.2],
	},
	"drift_car": {
		"source": "saloon", "paint": Color(0.02, 0.1, 0.5), "colours": {"cabin": Color(1.25, 1.25, 1.25)},
		"glass": {"S8_glass": [Color(0.016, 0.02, 0.025), 0.45, 1.0]},
		"materials": {"S8_carpaint": "paint", "S8_interior": "cabin", "S8_rear_lights": "tail_lamp", "S8_rim": "alloy",
			"S8_tyre": "rubber", "S8_caliper": "caliper"},
		"textures": {"paint": "drift_body.png", "cabin": "drift_cabin.png", "tail_lamp": "drift_lamps.png"},
		"panes": [0.93, 0.5],
	},
}


func _init() -> void:
	var arguments := OS.get_cmdline_user_args()
	if arguments.is_empty():
		push_error("Give the folder tools/build_cars.py wrote to.")
		quit(1)
		return
	for kind: String in CARS:
		_build(kind, arguments[0])
	quit()


func _build(kind: String, folder: String) -> void:
	var car: Dictionary = CARS[kind]
	var facts: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join(car.source + ".json")))
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	if document.append_from_file(folder.path_join(car.source + ".glb"), state) != OK:
		push_error("Could not read the model for " + kind)
		return
	var model := document.generate_scene(state)
	var looks := {} # one material per kind of surface, shared by every part of this car
	var down := Vector3(0.0, -RIDE, 0.0)

	var chassis := VehicleBody3D.new()
	chassis.name = "chassis"
	chassis.position = Vector3(0.0, RIDE, 0.0)
	chassis.continuous_cd = true
	chassis.contact_monitor = true
	chassis.max_contacts_reported = 8
	for index in facts.hulls.size():
		var points := PackedVector3Array()
		for point: Array in facts.hulls[index]:
			points.append(Vector3(point[0], point[1], point[2]) + down)
		var shape := ConvexPolygonShape3D.new()
		shape.points = points
		var collision := CollisionShape3D.new()
		collision.name = ["Collision", "Cabin"][index]
		collision.shape = shape
		_add(chassis, chassis, collision)
	for part: String in ["Body", "Glass"]:
		var shell := _part(model, part, car, looks)
		shell.position = down
		shell.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		_add(chassis, chassis, shell)
	var steering := _part(model, "Steering", car, looks)
	if steering:
		var hub: Array = facts.steering.hub
		var column: Array = facts.steering.column
		steering.position = Vector3(hub[0], hub[1], hub[2]) + down
		steering.set_meta(&"column", Vector3(column[0], column[1], column[2]).normalized())
		_add(chassis, chassis, steering)
	var wheel := _part(model, "Wheel", car, looks)
	var rear_wheel := _part(model, "WheelRear", car, looks)
	var caliper := _part(model, "Caliper", car, looks)
	for key: String in HUBS:
		var at: Array = facts.wheels[key]
		var mirror := Basis.from_scale(Vector3(-1.0 if key.ends_with("R") else 1.0, 1.0, 1.0))
		var hub := Node3D.new()
		hub.name = HUBS[key]
		hub.position = Vector3(at[0], at[1], at[2]) + down
		_add(chassis, chassis, hub)
		var spin := Node3D.new()
		spin.name = "Spin"
		_add(chassis, hub, spin)
		var tyre := (rear_wheel if rear_wheel and key.begins_with("R") else wheel).duplicate() as MeshInstance3D
		tyre.name = "Tyre"
		tyre.basis = mirror
		_add(chassis, spin, tyre)
		if caliper:
			var grip := caliper.duplicate() as MeshInstance3D
			grip.name = "Caliper"
			grip.basis = mirror
			_add(chassis, hub, grip)
	var scene := PackedScene.new()
	scene.pack(chassis)
	var path := "res://scenes/props/%s.scn" % kind
	var saved := ResourceSaver.save(scene, path, ResourceSaver.FLAG_COMPRESS)
	print("CARS %s: saved %s (%s), %d kinds of surface, wheels %s, radius %s" % [kind, path, error_string(saved), looks.size(),
			facts.wheels, facts.radius])
	chassis.free()
	model.free()


# The named part of the model as one mesh, its surfaces merged by kind.
func _part(model: Node, part: String, car: Dictionary, looks: Dictionary) -> MeshInstance3D:
	var node := model.find_child(part, true, false)
	if node == null:
		return null
	var source: Variant = node.get("mesh")
	var merged := {} # kind -> [points, normals, places on the texture, corners]
	var count: int = source.get_surface_count()
	for surface in count:
		var arrays: Array = source.get_surface_arrays(surface) if source is ImporterMesh else source.surface_get_arrays(surface)
		var material: Material = source.get_surface_material(surface) if source is ImporterMesh else source.surface_get_material(surface)
		var named := material.resource_name if material else ""
		var kind: String = "glass:" + named if car.glass.has(named) else car.materials.get(named, "")
		if kind.is_empty():
			push_warning("%s: no kind of surface for the material '%s'" % [part, named])
			kind = "plastic"
		if not merged.has(kind):
			merged[kind] = [PackedVector3Array(), PackedVector3Array(), PackedVector2Array(), PackedInt32Array()]
		var into: Array = merged[kind]
		var first: int = into[0].size()
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		into[0].append_array(points)
		into[1].append_array(arrays[Mesh.ARRAY_NORMAL])
		if arrays[Mesh.ARRAY_TEX_UV] != null:
			into[2].append_array(arrays[Mesh.ARRAY_TEX_UV])
		into[2].resize(into[0].size())
		var corners: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(points.size()))
		for corner in corners:
			into[3].append(first + corner)
	var builder := ImporterMesh.new()
	var triangles := 0
	for kind: String in merged:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = merged[kind][0]
		arrays[Mesh.ARRAY_NORMAL] = merged[kind][1]
		if car.textures.has(kind):
			arrays[Mesh.ARRAY_TEX_UV] = merged[kind][2]
		arrays[Mesh.ARRAY_INDEX] = merged[kind][3]
		if kind.begins_with("glass:"):
			_panes(arrays, car.panes)
		triangles += merged[kind][3].size() / 3
		builder.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, _look(kind, car, looks), kind, Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
	builder.generate_lods(60.0, 60.0, [])
	var instance := MeshInstance3D.new()
	instance.name = part
	instance.mesh = builder.get_mesh()
	instance.mesh.resource_name = part
	print("CARS   %s: %d triangles in %d surfaces (%s)" % [part, triangles, merged.size(), ", ".join(merged.keys())])
	return instance


# Glass: every triangle gets three corners of its own and is told which pane it belongs to,
# in the first number of its place on the texture (glass has no other use for one). What
# faces sideways is a side window, the rest is the windscreen or the rear window, and glass
# that sits lower than the windows is a lamp cover. car_glass.gdshader cracks each pane by it.
func _panes(arrays: Array, panes: Array) -> void:
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var corners: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var new_points := PackedVector3Array()
	var new_normals := PackedVector3Array()
	var which := PackedVector2Array()
	var counts := [0, 0, 0, 0, 0]
	for triangle in corners.size() / 3:
		var a := corners[triangle * 3]
		var b := corners[triangle * 3 + 1]
		var c := corners[triangle * 3 + 2]
		var middle := (points[a] + points[b] + points[c]) / 3.0
		var facing := (normals[a] + normals[b] + normals[c]).normalized()
		var pane := 0
		if maxf(points[a].y, maxf(points[b].y, points[c].y)) < float(panes[0]):
			pane = 4
		elif absf(facing.x) > 0.5:
			pane = 2 if middle.x < 0.0 else 3
		elif middle.z > float(panes[1]):
			pane = 1
		counts[pane] += 1
		for corner: int in [a, b, c]:
			new_points.append(points[corner])
			new_normals.append(normals[corner])
			which.append(Vector2(pane / 4.0, 0.0))
	arrays[Mesh.ARRAY_VERTEX] = new_points
	arrays[Mesh.ARRAY_NORMAL] = new_normals
	arrays[Mesh.ARRAY_TEX_UV] = which
	arrays[Mesh.ARRAY_INDEX] = null
	print("CARS   glass: %d triangles of windscreen, %d of rear window, %d and %d of side windows, %d of lamp covers" % counts)


func _look(kind: String, car: Dictionary, looks: Dictionary) -> ShaderMaterial:
	if looks.has(kind):
		return looks[kind]
	var material := ShaderMaterial.new()
	material.resource_name = kind
	if kind.begins_with("glass:"):
		var glass: Array = car.glass[kind.trim_prefix("glass:")]
		material.shader = GLASS
		material.set_shader_parameter("albedo", glass[0])
		material.set_shader_parameter("clear", glass[1])
		material.set_shader_parameter("breaks", glass[2]) # windows crack and fall out; lamp covers stay
	else:
		var surface: Array = SURFACES[kind]
		material.shader = BODY
		material.set_shader_parameter("albedo", car.paint if kind == "paint" else car.colours.get(kind, surface[0]))
		material.set_shader_parameter("metallic", surface[1])
		material.set_shader_parameter("roughness", surface[2])
		material.set_shader_parameter("coat", surface[3])
		material.set_shader_parameter("glow", surface[4])
		material.set_shader_parameter("brake_glow", surface[5])
		material.set_shader_parameter("painted", 1.0 if kind == "paint" else 0.0)
		material.set_shader_parameter("red_lamps", surface[6])
		if car.textures.has(kind):
			material.set_shader_parameter("albedo_map", load(TEXTURES + String(car.textures[kind])))
	looks[kind] = material
	return material


func _add(root: Node, parent: Node, child: Node) -> void:
	parent.add_child(child)
	child.owner = root
