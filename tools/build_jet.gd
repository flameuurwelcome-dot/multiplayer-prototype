extends SceneTree

## Builds the jet's scene (scenes/props/jet.scn) from what tools/build_jet.py made out of
## FlightGear's F-16:
##   godot --path . --script res://tools/build_jet.gd -- SOURCE_DIR      (not headless)
## The scene is a rigid body with seven collision hulls (nose, middle, rear, the two wings, the
## tailplanes and the fin), the body, the canopy glass and the nozzle, and one mesh for each
## part that moves: the two tailplanes, flaperons and leading-edge flaps, the rudder, the four
## speed-brake panels and every piece of the undercarriage. They all sit where the source has
## them; jet.gd turns each about the hinge the source gives and folds the undercarriage through
## the poses the Python script worked out. What jet.gd flies it with (the strips of the wing and
## tail, the fuselage, the wheels, the hinges) is kept on the body as the meta "facts".
## Run it again after changing a material; edits made to the scene in the editor are overwritten.

const FOLDER := "res://assets/vehicles/jet/"
const RIDE := 1.74 # the body's origin is this far above the ground, standing on its wheels
# Kind of surface: [metallic, roughness]
const LOOKS := {"f16": [0.1, 0.5], "nozzle_GE": [0.75, 0.42], "nozzle_ring": [0.8, 0.4]}
var colours := {} # what the source paints the surfaces that have no texture


func _init() -> void:
	var arguments := OS.get_cmdline_user_args()
	if arguments.is_empty():
		push_error("Give the folder tools/build_jet.py wrote to.")
		quit(1)
		return
	var folder: String = arguments[0]
	var facts: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("jet.json")))
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	if document.append_from_file(folder.path_join("jet.glb"), state) != OK:
		push_error("Could not read the model.")
		quit(1)
		return
	var model := document.generate_scene(state)
	var looks := {}
	colours = facts.get("colours", {})

	var chassis := RigidBody3D.new()
	chassis.name = "chassis"
	chassis.position = Vector3(0.0, RIDE, 0.0)
	chassis.continuous_cd = true
	chassis.contact_monitor = true
	chassis.max_contacts_reported = 8
	var hulls: Dictionary = facts.hulls
	for hull: String in hulls:
		var points := PackedVector3Array()
		for point: Array in hulls[hull]:
			points.append(Vector3(point[0], point[1], point[2]))
		var shape := ConvexPolygonShape3D.new()
		shape.points = points
		var collision := CollisionShape3D.new()
		collision.name = hull
		collision.shape = shape
		_add(chassis, collision)
	for part: String in facts.parts:
		var instance := _part(model, part, looks)
		if instance == null:
			push_error("The model has no " + part)
			continue
		instance.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		_add(chassis, instance)
	facts.erase("hulls")
	facts.erase("triangles")
	facts.erase("colours")
	chassis.set_meta(&"facts", facts)
	var scene := PackedScene.new()
	scene.pack(chassis)
	var saved := ResourceSaver.save(scene, "res://scenes/props/jet.scn", ResourceSaver.FLAG_COMPRESS)
	print("JET saved the scene (%s), %d kinds of surface" % [error_string(saved), looks.size()])
	chassis.free()
	model.free()
	quit()


# The named part of the model as one mesh, its surfaces merged by material.
func _part(model: Node, part: String, looks: Dictionary) -> MeshInstance3D:
	var node := model.find_child(part, true, false)
	if node == null:
		return null
	var source: Variant = node.get("mesh")
	var merged := {} # material -> [points, normals, uvs, corners]
	for surface: int in source.get_surface_count():
		var arrays: Array = source.get_surface_arrays(surface) if source is ImporterMesh else source.surface_get_arrays(surface)
		var material: Material = source.get_surface_material(surface) if source is ImporterMesh else source.surface_get_material(surface)
		# Nobody sits inside the model's shell but the pilot: seen from both sides, the body
		# is what the pilot sees of the jet around the canopy.
		var named := (material.resource_name if material else "f16").trim_suffix("|2") + ("|2" if part == "Body" or (material and material.resource_name.ends_with("|2")) else "")
		if not merged.has(named):
			merged[named] = [PackedVector3Array(), PackedVector3Array(), PackedVector2Array(), PackedInt32Array()]
		var into: Array = merged[named]
		var first: int = into[0].size()
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		into[0].append_array(points)
		into[1].append_array(arrays[Mesh.ARRAY_NORMAL])
		into[2].append_array(arrays[Mesh.ARRAY_TEX_UV])
		var corners: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(points.size()))
		for corner in corners:
			into[3].append(first + corner)
	var builder := ImporterMesh.new()
	var triangles := 0
	for named: String in merged:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = merged[named][0]
		arrays[Mesh.ARRAY_NORMAL] = merged[named][1]
		arrays[Mesh.ARRAY_TEX_UV] = merged[named][2]
		arrays[Mesh.ARRAY_INDEX] = merged[named][3]
		triangles += merged[named][3].size() / 3
		builder.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, _look(named, looks), named, Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
	if part == "Body" or part.begins_with("Lef") or part.begins_with("Flap"):
		builder.generate_lods(60.0, 60.0, [])
	var instance := MeshInstance3D.new()
	instance.name = part
	instance.mesh = builder.get_mesh()
	instance.mesh.resource_name = part
	print("JET   %s: %d triangles in %d surfaces (%s)" % [part, triangles, merged.size(), ", ".join(merged.keys())])
	return instance


# "f16|2" is the paint on a sheet that is seen from both sides.
func _look(named: String, looks: Dictionary) -> StandardMaterial3D:
	if looks.has(named):
		return looks[named]
	var material := StandardMaterial3D.new()
	material.resource_name = named
	var kind := named.trim_suffix("|2")
	if named.ends_with("|2"):
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
	if kind == "glass":
		# The canopy's thin gold coating.
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.albedo_color = Color(0.78, 0.66, 0.4, 0.24)
		material.roughness = 0.04
		material.metallic = 0.3
		material.metallic_specular = 0.9
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
	else:
		var surface: Array = LOOKS.get(kind, [0.6, 0.5])
		if ResourceLoader.exists(FOLDER + kind + ".png"):
			material.albedo_texture = load(FOLDER + kind + ".png")
		else:
			var colour: Array = colours.get(kind, [0.3, 0.3, 0.3])
			material.albedo_color = Color(colour[0], colour[1], colour[2]) * 0.45
		material.metallic = surface[0]
		material.roughness = surface[1]
	looks[named] = material
	return material


func _add(root: Node, child: Node) -> void:
	root.add_child(child)
	child.owner = root
