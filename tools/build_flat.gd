extends SceneTree

## Writes scenes/maps/flat.tscn, the flat test map: level ground with no edges, the Range's
## sky, and the two markers every map has.
## Run: godot --headless --path . --script res://tools/build_flat.gd

const Surfaces := preload("res://scripts/world/surfaces.gd")
const OUT := "res://scenes/maps/flat.tscn"


func _initialize() -> void:
	var world := Node3D.new()
	world.name = "World"
	world.set_script(load("res://scripts/world/flat.gd"))

	# The sky is the Range's, with copies of its own of what that scene keeps inside itself
	# (or this map would have to load the whole Range to get them).
	var range_world: Node = load("res://scenes/maps/range.scn").instantiate()
	var grid: StaticBody3D = range_world.get_node("TestGrid")
	var layer := grid.collision_layer
	var mask := grid.collision_mask
	var sky: Node = range_world.get_node("Atmosphere")
	range_world.remove_child(sky)
	range_world.free()
	world.add_child(sky)
	for node: Node in [sky] + sky.find_children("*", "", true, false):
		for property: Dictionary in node.get_property_list():
			if property.usage & PROPERTY_USAGE_STORAGE and property.type == TYPE_OBJECT:
				var held: Variant = node.get(property.name)
				if held is Resource and held.resource_path.contains("::"):
					node.set(property.name, held.duplicate(true))

	# What things stand on: a plane without edges, as grippy as a runway.
	var ground := StaticBody3D.new()
	ground.name = "FlatGround"
	ground.collision_layer = layer
	ground.collision_mask = mask
	ground.set_meta(&"surface", Surfaces.ASPHALT)
	var shape := CollisionShape3D.new()
	shape.name = "Plane"
	shape.shape = WorldBoundaryShape3D.new()
	ground.add_child(shape)
	world.add_child(ground)

	# What you see: one sheet, kept under the camera by flat.gd.
	var look := MeshInstance3D.new()
	look.name = "GroundLook"
	var sheet := PlaneMesh.new()
	sheet.size = Vector2.ONE * 2.0 * load("res://scripts/world/flat.gd").SEEN
	look.mesh = sheet
	var material := ShaderMaterial.new()
	material.shader = load("res://scripts/world/flat_ground.gdshader")
	look.material_override = material
	look.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	world.add_child(look)

	var spawn := Marker3D.new()
	spawn.name = "PlayerSpawn"
	spawn.position = Vector3(0.0, 0.1, 0.0)
	world.add_child(spawn)
	var starter := Marker3D.new()
	starter.name = "StarterProps"
	world.add_child(starter)

	for node: Node in world.find_children("*", "", true, false):
		node.owner = world
	var scene := PackedScene.new()
	assert(scene.pack(world) == OK)
	assert(ResourceSaver.save(scene, OUT) == OK)
	print("Wrote ", OUT)
	world.free()
	quit()
