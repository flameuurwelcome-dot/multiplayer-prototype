extends SceneTree

## Builds the plane's scene (scenes/props/plane.scn) from what tools/build_plane.py made out of
## FlightGear's Cessna 172P:
##   godot --path . --script res://tools/build_plane.gd -- SOURCE_DIR      (not headless)
## The scene is a rigid body with five collision hulls (cabin, tail cone, wing, stabiliser,
## fin), the body and the glass, and one mesh for each part that moves: the propeller (and
## the disc drawn for it at speed), ailerons, flaps, elevators, rudder and the three legs.
## They all sit where the source has them; plane.gd turns each about the hinge the source
## gives. What plane.gd flies it with (the strips of the wing and tail, the propeller, the
## fuselage, the wheels) is kept on the body as the meta "facts".
## Run it again after changing a material; edits made to the scene in the editor are overwritten.

const FOLDER := "res://assets/vehicles/plane/"
const RIDE := 1.33 # the body's origin is this far above the ground, standing on its wheels
const PARTS := ["Body", "Glass", "Propeller", "Blur", "AileronL", "AileronR", "Flaps", "ElevatorL", "ElevatorR", "Rudder",
		"NoseGear", "GearL", "GearR"]
# Kind of surface: [metallic, roughness, clear coat]
const PAINT := [0.0, 0.34, 0.6]
const TRIM := [0.0, 0.82, 0.0]
var colours := {} # what the source paints the surfaces that have no texture

const LOOKS := {"fuselage": PAINT, "wing": PAINT, "tail": PAINT, "interior": TRIM, "panel": TRIM, "panel_parts": [0.0, 0.6, 0.0],
		"fuel_selector": TRIM}


func _init() -> void:
	var arguments := OS.get_cmdline_user_args()
	if arguments.is_empty():
		push_error("Give the folder tools/build_plane.py wrote to.")
		quit(1)
		return
	var folder: String = arguments[0]
	var facts: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("plane.json")))
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	if document.append_from_file(folder.path_join("plane.glb"), state) != OK:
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
	for part: String in PARTS:
		var instance := _part(model, part, looks)
		if instance == null:
			push_error("The model has no " + part)
			continue
		instance.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		if part == "Blur":
			instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			instance.visible = false
		_add(chassis, instance)
	facts.erase("hulls")
	facts.erase("triangles")
	facts.erase("colours")
	chassis.set_meta(&"facts", facts)
	var scene := PackedScene.new()
	scene.pack(chassis)
	var saved := ResourceSaver.save(scene, "res://scenes/props/plane.scn", ResourceSaver.FLAG_COMPRESS)
	print("PLANE saved the scene (%s), %d kinds of surface" % [error_string(saved), looks.size()])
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
		var named := material.resource_name if material else "fuselage"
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
	if part == "Body":
		builder.generate_lods(60.0, 60.0, [])
	var instance := MeshInstance3D.new()
	instance.name = part
	instance.mesh = builder.get_mesh()
	instance.mesh.resource_name = part
	print("PLANE   %s: %d triangles in %d surfaces (%s)" % [part, triangles, merged.size(), ", ".join(merged.keys())])
	return instance


# "wing|2" is the wing's material on a sheet that is seen from both sides.
func _look(named: String, looks: Dictionary) -> StandardMaterial3D:
	if looks.has(named):
		return looks[named]
	var material := StandardMaterial3D.new()
	material.resource_name = named
	var kind := named.trim_suffix("|2")
	if named.ends_with("|2"):
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
	if kind == "glass":
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.albedo_color = Color(0.62, 0.74, 0.72, 0.2)
		material.roughness = 0.04
		material.metallic_specular = 0.8
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
	elif kind == "prop":
		# The propeller at speed: a see-through disc with the blades smeared round it.
		material.albedo_texture = load(FOLDER + "prop.png")
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		material.roughness = 0.5
	else:
		var surface: Array = LOOKS.get(kind, TRIM)
		if ResourceLoader.exists(FOLDER + kind + ".png"):
			material.albedo_texture = load(FOLDER + kind + ".png")
		else:
			var colour: Array = colours.get(kind, [0.3, 0.3, 0.3])
			material.albedo_color = Color(colour[0], colour[1], colour[2])
		material.metallic = surface[0]
		material.roughness = surface[1]
		if surface[2] > 0.0:
			material.clearcoat_enabled = true
			material.clearcoat = surface[2]
			material.clearcoat_roughness = 0.08
	looks[named] = material
	return material


func _add(root: Node, child: Node) -> void:
	root.add_child(child)
	child.owner = root
