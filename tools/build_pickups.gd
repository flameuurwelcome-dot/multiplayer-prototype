extends SceneTree

## Rebuilds the pickup scenes (scenes/props/pickup_<item>.tscn) from the gun models:
##   godot --headless --script res://tools/build_pickups.gd
## Each is the model lying on its side in a box-shaped rigid body with its pick-up label.
## The scenes only point at the models, so run this again after adding a gun.

const Guns := preload("res://scripts/items/guns.gd")
const Items := preload("res://scripts/items/items.gd")
const MASS := {"tool": 1.6, "sniper": 4.5}


func _init() -> void:
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.02, 0.03, 0.05)
	glass.metallic = 0.6
	glass.roughness = 0.08
	for item: String in Items.DROPPABLE + Guns.IDS:
		var id: String = Items.MODE_IDS[0] if item == "tool" else item
		var box := Guns.bounds_of(id)

		var body := RigidBody3D.new()
		body.name = "body"
		body.transform = Transform3D(Basis(Vector3.BACK, -PI / 2.0), Vector3(0.0, 0.15, 0.0))
		body.mass = MASS.get(item, 2.2)
		body.gravity_scale = 1.28
		body.continuous_cd = true
		body.contact_monitor = true
		body.max_contacts_reported = 4

		var collision := CollisionShape3D.new()
		collision.name = "Collision"
		collision.shape = BoxShape3D.new()
		collision.shape.size = box.size
		_add(body, collision)

		var model: Node3D = Guns.held(id).scene.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
		model.position = -box.get_center()
		_add(body, model)
		body.set_editable_instance(model, true)
		for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
			if mesh.name.begins_with("Glow"):
				mesh.material_override = Guns.glow_material(Items.TOOLS[item].color)
			elif mesh.name.begins_with("Glass"):
				mesh.material_override = glass
			else:
				mesh.material_override = Guns.material_for(id)

		var label := Label3D.new()
		label.name = "PickupPrompt"
		label.position = Vector3(-0.5, 0.0, 0.0)
		label.visibility_range_end = 8.0
		label.pixel_size = 0.004
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.text = "%s\n[E] pick up" % Items.TOOLS[item].name
		label.font_size = 40
		label.outline_size = 10
		_add(body, label)

		var scene := PackedScene.new()
		scene.pack(body)
		var path := "res://scenes/props/pickup_%s.tscn" % item
		print("PICKUP ", path, " ", box.size, " ", error_string(ResourceSaver.save(scene, path)))
		body.free()
	quit()


func _add(body: Node, child: Node) -> void:
	body.add_child(child)
	child.owner = body
