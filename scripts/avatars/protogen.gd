extends RefCounted

## The secret protogen look (Graphics menu, at the very bottom): an original
## protogen-style robot built in code on top of the mannequin. Black visor with a
## glowing face, ears, neck fluff, a chest plate and a tail. The glow uses the
## player's own color. Every part is pinned to a mannequin bone, so it moves with
## the animations.
##
## Positions below are in the mannequin's own space (it faces +Z, feet at y = 0).

const SHELL := Color(0.93, 0.94, 0.96)
const SUIT := Color(0.13, 0.14, 0.17)
const FLUFF := Color(0.86, 0.87, 0.9)

# Visor (the black snout): an ellipsoid, center and half-sizes.
const VISOR_CENTER := Vector3(0.0, 1.70, 0.07)
const VISOR_SIZE := Vector3(0.15, 0.12, 0.155)


# Returns the nodes it added (free them to take the look off) and the meshes (for
# first-person shadow handling).
static func build(skeleton: Skeleton3D, model: Node3D, accent: Color) -> Dictionary:
	var shell := _material(SHELL, 0.35)
	var fluff := _material(FLUFF, 1.0)
	var visor := _material(Color(0.02, 0.02, 0.03), 0.1)
	visor.metallic = 0.6
	visor.clearcoat_enabled = true
	var led := StandardMaterial3D.new()
	led.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	led.albedo_color = accent.lerp(Color.WHITE, 0.25)
	led.emission_enabled = true
	led.emission = accent
	led.emission_energy_multiplier = 3.0
	var soft_led := led.duplicate()
	soft_led.albedo_color = accent.darkened(0.15)

	var to_skeleton := _model_to_skeleton(skeleton, model)
	var nodes := []
	var meshes := []
	var attach := func(bone_name: String) -> Node3D:
		var bone := skeleton.find_bone(bone_name)
		var attachment := BoneAttachment3D.new()
		attachment.bone_idx = bone
		skeleton.add_child(attachment)
		nodes.append(attachment)
		# A holder that undoes the bone's resting pose, so parts can be placed in model space.
		var holder := Node3D.new()
		holder.transform = skeleton.get_bone_global_rest(bone).affine_inverse() * to_skeleton
		attachment.add_child(holder)
		return holder
	var part := func(holder: Node3D, mesh: Mesh, material: Material, where: Transform3D) -> void:
		var instance := MeshInstance3D.new()
		instance.mesh = mesh
		instance.material_override = material
		instance.transform = where
		holder.add_child(instance)
		meshes.append(instance)

	# Head: a big black visor is the whole face, a smaller white shell wraps the back and
	# sides, white side plates frame the visor, LED face, tall ears.
	var head: Node3D = attach.call("DEF-head")
	part.call(head, _sphere(), shell, _blob(Vector3(0, 1.72, -0.045), Vector3(0.155, 0.16, 0.15)))
	part.call(head, _sphere(), visor, _blob(VISOR_CENTER, VISOR_SIZE))
	for side in [-1.0, 1.0]:
		# Side plates, with a small glowing disc on each.
		part.call(head, _sphere(), shell, _blob(Vector3(side * 0.135, 1.70, 0.0), Vector3(0.045, 0.095, 0.1)))
		part.call(head, _cylinder(0.035, 0.012), soft_led, Transform3D(Basis(Vector3.BACK, PI / 2.0), Vector3(side * 0.178, 1.70, 0.0)))
		# Eyes: a wide rounded bar tilted a little, like a friendly squint.
		part.call(head, _box(Vector3(0.055, 0.028, 0.008)), led, _on_visor(side * 0.062, 1.735, side * -0.18))
		# Cheek blush dots.
		part.call(head, _box(Vector3(0.015, 0.015, 0.008)), soft_led, _on_visor(side * 0.105, 1.69, 0.0))
		# Ears: white triangles with a glowing inside, tilted outward.
		var ear := Transform3D(Basis(Vector3.BACK, side * -0.25), Vector3(side * 0.09, 1.885, -0.05))
		part.call(head, _prism(Vector3(0.09, 0.16, 0.03)), shell, ear)
		part.call(head, _prism(Vector3(0.054, 0.1, 0.032)), soft_led, ear * Transform3D(Basis(), Vector3(0, -0.014, 0.003)))
	# Mouth: a little zigzag across the bottom of the visor.
	for i in 6:
		var x := -0.0625 + i * 0.025
		var y := 1.655 + (0.006 if i % 2 == 0 else -0.006)
		part.call(head, _box(Vector3(0.03, 0.008, 0.008)), led, _on_visor(x, y, 0.5 if i % 2 == 0 else -0.5))

	# Neck fluff.
	var neck: Node3D = attach.call("DEF-neck")
	part.call(neck, _sphere(), fluff, _blob(Vector3(0, 1.49, 0.01), Vector3(0.16, 0.075, 0.14)))

	# Chest plate with a light strip.
	var chest: Node3D = attach.call("DEF-spine.003")
	part.call(chest, _sphere(), shell, _blob(Vector3(0, 1.33, 0.06), Vector3(0.15, 0.13, 0.075)))
	part.call(chest, _box(Vector3(0.08, 0.014, 0.01)), led, Transform3D(Basis(), Vector3(0, 1.37, 0.133)))

	# Tail: fluffy balls getting smaller, with a glowing tip.
	var hips: Node3D = attach.call("DEF-hips")
	var tail := [[Vector3(0, 0.93, -0.16), 0.07], [Vector3(0, 0.88, -0.26), 0.075], [Vector3(0, 0.82, -0.36), 0.07],
			[Vector3(0, 0.77, -0.45), 0.06], [Vector3(0, 0.735, -0.53), 0.045]]
	for i in tail.size():
		var radius: float = tail[i][1]
		part.call(hips, _sphere(), soft_led if i == tail.size() - 1 else fluff,
				_blob(tail[i][0], Vector3(radius, radius, radius * 1.3)))

	return {"nodes": nodes, "meshes": meshes}


# A spot on the visor's surface, facing outward, turned by `spin` in the visor's plane.
static func _on_visor(x: float, y: float, spin: float) -> Transform3D:
	var local := Vector3(x, y - VISOR_CENTER.y, 0.0) / VISOR_SIZE
	var depth := sqrt(maxf(1.0 - local.x * local.x - local.y * local.y, 0.0))
	var point := VISOR_CENTER + Vector3(x, y - VISOR_CENTER.y, depth * VISOR_SIZE.z + 0.003)
	var normal := Vector3(local.x / VISOR_SIZE.x, local.y / VISOR_SIZE.y, depth / VISOR_SIZE.z).normalized()
	return Transform3D(Basis.looking_at(-normal, Vector3.UP) * Basis(Vector3.BACK, spin), point)


static func _model_to_skeleton(skeleton: Skeleton3D, model: Node3D) -> Transform3D:
	var skeleton_in_model := Transform3D()
	var node: Node = skeleton
	while node and node != model:
		if node is Node3D:
			skeleton_in_model = (node as Node3D).transform * skeleton_in_model
		node = node.get_parent()
	return skeleton_in_model.affine_inverse()


static func _blob(center: Vector3, half_size: Vector3) -> Transform3D:
	return Transform3D(Basis.from_scale(half_size), center)


static func _sphere() -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = 1.0
	mesh.height = 2.0
	mesh.radial_segments = 24
	mesh.rings = 12
	return mesh


static func _cylinder(radius: float, height: float) -> CylinderMesh:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	return mesh


static func _box(size: Vector3) -> BoxMesh:
	var mesh := BoxMesh.new()
	mesh.size = size
	return mesh


static func _prism(size: Vector3) -> PrismMesh:
	var mesh := PrismMesh.new()
	mesh.size = size
	return mesh


static func _material(color: Color, roughness: float) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = roughness
	return material
