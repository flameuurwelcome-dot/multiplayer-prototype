extends RefCounted

const BODY_CENTER := Vector3(0, 0.45, 0)

# Box positions are relative to the base of the model. The optional third value is an Euler rotation in degrees.
const ITEMS := {
	"chair_wood": {
		"label": "Painted Wood Chair",
		"scene": preload("res://assets/furniture/chair_wood.glb"),
		"mass": 8.0,
		"seat": Vector3(0, 0.46, 0.115),
		"recline": 8.0,
		"boxes": [
			[Vector3(0, 0.435, -0.005), Vector3(0.40, 0.055, 0.46)],
			[Vector3(-0.181, 0.22, -0.22), Vector3(0.05, 0.44, 0.05)],
			[Vector3(0.181, 0.22, -0.22), Vector3(0.05, 0.44, 0.05)],
			[Vector3(-0.164, 0.22, 0.195), Vector3(0.052, 0.44, 0.05)],
			[Vector3(0.164, 0.22, 0.195), Vector3(0.052, 0.44, 0.05)],
			[Vector3(0, 0.70, 0.221), Vector3(0.35, 0.51, 0.056), Vector3(3, 0, 0)],
		],
	},
	"chair_patio": {
		"label": "Plastic Patio Chair",
		"scene": preload("res://assets/furniture/chair_patio.glb"),
		"mass": 4.0,
		"seat": Vector3(0, 0.47, 0.10),
		"recline": 14.0,
		"boxes": [
			[Vector3(0, 0.447, -0.043), Vector3(0.49, 0.055, 0.48)],
			[Vector3(-0.232, 0.22, -0.261), Vector3(0.063, 0.44, 0.065), Vector3(6, 0, -6)],
			[Vector3(0.232, 0.22, -0.261), Vector3(0.063, 0.44, 0.065), Vector3(6, 0, 6)],
			[Vector3(-0.228, 0.22, 0.227), Vector3(0.063, 0.44, 0.065), Vector3(-9, 0, -7)],
			[Vector3(0.228, 0.22, 0.227), Vector3(0.063, 0.44, 0.065), Vector3(-9, 0, 7)],
			[Vector3(0, 0.655, 0.244), Vector3(0.48, 0.45, 0.073), Vector3(12, 0, 0)],
			[Vector3(-0.28, 0.645, 0), Vector3(0.065, 0.055, 0.39)],
			[Vector3(0.28, 0.645, 0), Vector3(0.065, 0.055, 0.39)],
		],
	},
	"chair_lounge": {
		"label": "Leather Lounge Chair",
		"scene": preload("res://assets/furniture/chair_lounge.glb"),
		"mass": 22.0,
		"seat": Vector3(0, 0.50, -0.135),
		"recline": 39.0,
		"boxes": [
			[Vector3(0, 0.44, -0.245), Vector3(0.65, 0.16, 0.65), Vector3(16, 0, 0)],
			[Vector3(0, 0.806, 0.26), Vector3(0.66, 0.76, 0.14), Vector3(39, 0, 0)],
			[Vector3(-0.39, 0.65, -0.16), Vector3(0.18, 0.10, 0.49)],
			[Vector3(0.39, 0.65, -0.16), Vector3(0.18, 0.10, 0.49)],
			[Vector3(0, 0.19, 0), Vector3(0.14, 0.34, 0.16)],
			[Vector3(0, 0.036, 0), Vector3(0.072, 0.072, 0.83)],
			[Vector3(0, 0.036, 0), Vector3(0.072, 0.072, 0.83), Vector3(0, 60, 0)],
			[Vector3(0, 0.036, 0), Vector3(0.072, 0.072, 0.83), Vector3(0, 120, 0)],
		],
	},
	"chair_office": {
		"label": "Mesh Office Chair",
		"scene": preload("res://assets/furniture/chair_office.glb"),
		"mass": 12.0,
		"seat": Vector3(0, 0.47, 0.085),
		"recline": 12.0,
		"boxes": [
			[Vector3(0, 0.43, -0.067), Vector3(0.50, 0.095, 0.49)],
			[Vector3(0, 0.813, 0.268), Vector3(0.42, 0.58, 0.08), Vector3(13, 0, 0)],
			[Vector3(0, 0.22, -0.055), Vector3(0.10, 0.35, 0.105)],
			[Vector3(0, 0.037, 0.127), Vector3(0.073, 0.074, 0.385)],
			[Vector3(-0.151, 0.037, -0.004), Vector3(0.073, 0.074, 0.348), Vector3(0, -71, 0)],
			[Vector3(0.151, 0.037, -0.004), Vector3(0.073, 0.074, 0.348), Vector3(0, 71, 0)],
			[Vector3(-0.094, 0.037, -0.179), Vector3(0.073, 0.074, 0.34), Vector3(0, 37, 0)],
			[Vector3(0.094, 0.037, -0.179), Vector3(0.073, 0.074, 0.34), Vector3(0, -37, 0)],
		],
	},
}

static func build(prop: Node3D, kind: String, where: Transform3D, simulate: bool, make_body: Callable) -> RigidBody3D:
	var item: Dictionary = ITEMS[kind]
	var body: RigidBody3D = make_body.call(prop, "body", where.translated_local(BODY_CENTER),
			null, null, Color.WHITE, item.mass, simulate)
	var visual: Node3D = item.scene.instantiate()
	visual.position = -BODY_CENTER
	body.add_child(visual)
	for box: Array in item.boxes:
		var collider := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = box[1]
		collider.shape = shape
		collider.position = box[0] - BODY_CENTER
		if box.size() > 2:
			collider.rotation_degrees = box[2]
		body.add_child(collider)
	return body
