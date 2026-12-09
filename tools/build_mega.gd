extends SceneTree

## Writes scenes/maps/mega.tscn, the Mega Map's scene: only the Range's sky. Everything
## else is built by mega.gd when the map loads.
## Run: godot --headless --path . --script res://tools/build_mega.gd

const OUT := "res://scenes/maps/mega.tscn"
const HAZE := 0.00011


func _initialize() -> void:
	var world := Node3D.new()
	world.name = "World"
	world.set_script(load("res://scripts/world/mega/mega.gd"))

	# The sky is the Range's, with copies of its own of what that scene keeps inside itself
	# (or this map would have to load the whole Range to get them).
	var range_world: Node = load("res://scenes/maps/range.scn").instantiate()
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

	# Thinner haze than the Range's: this map is seen from 12 km away, not 600 m.
	var air: WorldEnvironment = sky.get_node("WorldEnvironment")
	air.environment.fog_density = HAZE
	air.set_meta(&"base_fog_density", HAZE)

	for node: Node in world.find_children("*", "", true, false):
		node.owner = world
	var scene := PackedScene.new()
	assert(scene.pack(world) == OK)
	assert(ResourceSaver.save(scene, OUT) == OK)
	print("Wrote ", OUT)
	world.free()
	quit()
