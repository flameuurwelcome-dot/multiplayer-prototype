extends SceneTree

## Builds the car scenes (scenes/props/car.scn and drift_car.scn) from the parts that
## tools/build_cars.py made out of the downloaded models:
##   godot --path . --script res://tools/build_cars.gd -- SOURCE_DIR      (not headless)
## A scene is one of Godot's vehicle bodies (VehicleBody3D; car.gd adds its wheel nodes) with
## two collision hulls, the body and the glass, and four hubs
## ("FL Wheel", "FR Wheel", "BL Wheel", "BR Wheel"). A hub holds "Spin" (the wheel and the
## brake disc, which turn) and a caliper that does not. One wheel serves all four: mirrored
## on the right and scaled at the back.
## The materials are made here, one per kind of surface, so a car is a handful of draw
## calls: CARS says which of the model's materials is which kind. Run it again after
## changing a colour; edits made to the scenes in the editor are overwritten.

const BODY := preload("res://assets/vehicles/car_body.gdshader")
const GLASS := preload("res://assets/vehicles/car_glass.gdshader")
const RIDE := 0.45 # the body's origin is this far above the ground
const HUBS := {"FL": "FL Wheel", "FR": "FR Wheel", "RL": "BL Wheel", "RR": "BR Wheel"}

# Kind of surface: [colour, metallic, roughness, clear coat, glow, extra glow while braking]
const SURFACES := {
	"paint": [Color(0.5, 0.5, 0.5), 0.72, 0.3, 1.0, 0.0, 0.0],
	"gloss_black": [Color(0.012, 0.012, 0.014), 0.3, 0.28, 1.0, 0.0, 0.0],
	"dark_paint": [Color(0.05, 0.05, 0.055), 0.8, 0.3, 0.6, 0.0, 0.0],
	"carbon": [Color(0.028, 0.028, 0.032), 0.35, 0.4, 0.55, 0.0, 0.0],
	"plastic": [Color(0.022, 0.022, 0.024), 0.0, 0.62, 0.0, 0.0, 0.0],
	"rubber": [Color(0.02, 0.02, 0.021), 0.0, 0.86, 0.0, 0.0, 0.0],
	"gunmetal": [Color(0.16, 0.16, 0.17), 0.95, 0.34, 0.0, 0.0, 0.0],
	"black_metal": [Color(0.03, 0.03, 0.032), 0.8, 0.42, 0.0, 0.0, 0.0],
	"metal": [Color(0.56, 0.56, 0.57), 1.0, 0.36, 0.0, 0.0, 0.0],
	"steel": [Color(0.42, 0.42, 0.43), 1.0, 0.45, 0.0, 0.0, 0.0],
	"chrome": [Color(0.9, 0.9, 0.9), 1.0, 0.06, 0.0, 0.0, 0.0],
	"red": [Color(0.62, 0.02, 0.02), 0.3, 0.32, 0.7, 0.0, 0.0],
	"dark_red": [Color(0.2, 0.01, 0.01), 0.7, 0.4, 0.0, 0.0, 0.0],
	"trim": [Color(0.035, 0.035, 0.038), 0.0, 0.7, 0.0, 0.0, 0.0],
	"gloss_trim": [Color(0.012, 0.012, 0.014), 0.0, 0.18, 0.0, 0.0, 0.0],
	"seat": [Color(0.35, 0.09, 0.03), 0.0, 0.66, 0.0, 0.0, 0.0],
	"white": [Color(0.75, 0.75, 0.73), 0.0, 0.6, 0.0, 0.0, 0.0],
	"screen": [Color(0.03, 0.09, 0.12), 0.0, 0.12, 0.0, 0.9, 0.0],
	"headlamp": [Color(0.86, 0.93, 1.0), 0.0, 0.2, 0.0, 3.2, 0.0],
	"day_lamp": [Color(0.8, 0.86, 0.95), 0.0, 0.3, 0.0, 1.2, 0.0],
	"tail_lamp": [Color(0.75, 0.02, 0.01), 0.0, 0.3, 0.0, 0.9, 3.4],
	"red_lens": [Color(0.3, 0.01, 0.01), 0.0, 0.15, 0.0, 0.25, 1.2],
	"amber_lamp": [Color(0.85, 0.3, 0.02), 0.0, 0.3, 0.0, 0.35, 0.0],
}

const CARS := {
	"car": {
		"source": "sports_car", "paint": Color(0.015, 0.11, 0.42), "colours": {"seat": Color(0.4, 0.11, 0.035)},
		"glass": {"GlassMat": [Color(0.06, 0.01, 0.01), 0.7, 0.0], "WindowGlassMat": [Color(0.016, 0.02, 0.025), 0.42, 1.0]},
		"materials": {
			"BodyMat": "paint", "BodyMat_BK": "gloss_black", "BodyGlossBlackMat": "gloss_black", "CarbonBlack": "carbon",
			"MeshBlack": "plastic", "Chassis_Black": "black_metal", "TireMat": "rubber", "GomBlack": "rubber",
			"EngineSilver2": "gunmetal", "BrakeRotarySilver": "steel", "BoltSilver": "metal", "SusArm_Silver2": "metal",
			"Suspention_Black": "black_metal", "suspension_red": "black_metal", "Suspention_Red": "red",
			"WheelHubColor": "dark_red", "CamCover": "red", "RedMat": "red", "Interior_Black": "trim",
			"Interior_GlossBlack": "gloss_trim", "Interior_Silver": "metal", "Interior_Red": "red", "Interior_White": "white",
			"Interior_Monitor": "screen", "SeatColor": "seat", "Seat_Black": "trim", "PedalsSilver_mat": "metal",
			"LightReflectMat": "chrome", "SmallHeadLights": "day_lamp", "HeadLight_LED": "headlamp",
			"HeadLightBK_Mat": "gloss_trim", "StopLightBK_Mat": "gloss_trim", "RearLights": "tail_lamp",
			"SpotLightCover_Mat": "red_lens", "Winker_Mat": "amber_lamp", "MirrorMat": "chrome",
		},
	},
	"drift_car": {
		"source": "concept_car", "paint": Color(0.55, 0.012, 0.012), "colours": {"seat": Color(0.2, 0.012, 0.008)},
		"glass": {"Glass": [Color(0.016, 0.02, 0.025), 0.45, 1.0]},
		"materials": {
			"Paint 1 Carmine": "paint", "Paint 2 Carmine": "dark_paint", "Material_2": "plastic", "Mechanical": "black_metal",
			"Hardware": "metal", "Mirror": "chrome", "Headlight": "headlamp", "Brakelight": "tail_lamp",
			"Signallight": "amber_lamp", "Dashboard": "screen", "Interior 1": "trim", "Interior 2": "trim",
			"Panel Sides": "trim", "Interior 3 Carmine": "seat", "Floormat": "plastic", "Rim1": "gloss_black",
			"Rim2": "chrome", "Disc": "steel", "Brake": "red", "Tireside": "rubber", "Tiretread": "rubber",
		},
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
	var wheel := _part(model, "Wheel", car, looks)
	var rotor := _part(model, "Rotor", car, looks)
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
		var tyre := wheel.duplicate() as MeshInstance3D
		tyre.name = "Tyre"
		tyre.basis = mirror.scaled(Vector3.ONE * (float(facts.rear_scale) if key.begins_with("R") else 1.0))
		_add(chassis, spin, tyre)
		if rotor:
			var disc := rotor.duplicate() as MeshInstance3D
			disc.name = "Disc"
			disc.basis = mirror
			_add(chassis, spin, disc)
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
	var merged := {} # kind -> [points, normals, corners]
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
			merged[kind] = [PackedVector3Array(), PackedVector3Array(), PackedInt32Array()]
		var into: Array = merged[kind]
		var first: int = into[0].size()
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		into[0].append_array(points)
		into[1].append_array(arrays[Mesh.ARRAY_NORMAL])
		var corners: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(points.size()))
		for corner in corners:
			into[2].append(first + corner)
	var builder := ImporterMesh.new()
	var triangles := 0
	for kind: String in merged:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = merged[kind][0]
		arrays[Mesh.ARRAY_NORMAL] = merged[kind][1]
		arrays[Mesh.ARRAY_INDEX] = merged[kind][2]
		triangles += merged[kind][2].size() / 3
		builder.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, _look(kind, car, looks), kind, Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
	builder.generate_lods(60.0, 60.0, [])
	var instance := MeshInstance3D.new()
	instance.name = part
	instance.mesh = builder.get_mesh()
	instance.mesh.resource_name = part
	print("CARS   %s: %d triangles in %d surfaces (%s)" % [part, triangles, merged.size(), ", ".join(merged.keys())])
	return instance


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
	looks[kind] = material
	return material


func _add(root: Node, parent: Node, child: Node) -> void:
	parent.add_child(child)
	child.owner = root
