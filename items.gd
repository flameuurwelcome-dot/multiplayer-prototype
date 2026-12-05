extends RefCounted

const Blasters := preload("res://blasters.gd")

## The tools you can carry in your hotbar, and the pickups that lie around the world.
## A pickup is a small physics prop (props.gd kind "pickup_<tool id>"): you can knock it
## around like any other prop, and press E on it to put the tool in your hotbar.
## G drops the tool you're holding back into the world as a pickup.

# id -> display name, hotbar slot (0 = key 1), color of the pickup
const TOOLS := {
	"hands": {"name": "Hands", "slot": 0, "color": Color(0.8, 0.8, 0.8)},
	"gravity": {"name": "Gravity Gun", "slot": 1, "color": Color(1.0, 0.55, 0.15)},
	"launcher": {"name": "Launcher", "slot": 2, "color": Color(0.2, 0.6, 1.0)},
	"resizer": {"name": "Cube Resizer", "slot": 4, "color": Color(0.20, 0.90, 0.72)},
	"remover": {"name": "Remover", "slot": 3, "color": Color(0.95, 0.25, 0.25)},
	"welder": {"name": "Welder", "slot": 5, "color": Color(0.98, 0.8, 0.28)},
	"pulse": {"name": "Pulse Blaster", "slot": 6, "color": Color("#79e1ff")},
	"scatter": {"name": "Scatter Blaster", "slot": 7, "color": Color("#ffb665")},
	"repeater": {"name": "Repeater", "slot": 8, "color": Color("#bfa8ff")},
}
const DROPPABLE := ["gravity", "launcher", "remover", "resizer", "welder"] # Hands can't be dropped
const LOADOUT := ["hands"] + DROPPABLE + Blasters.IDS
const PICKUP_PREFIX := "pickup_"


static func pickup_kinds() -> Array:
	return (DROPPABLE + Blasters.IDS).map(func(id: String) -> String: return PICKUP_PREFIX + id)


static func tool_of_pickup(kind: String) -> String:
	return kind.trim_prefix(PICKUP_PREFIX) if kind.begins_with(PICKUP_PREFIX) else ""


# A chunky little gun shape: body, barrel and a glowing tip in the tool's color.
static func build_pickup(prop: Node3D, kind: String, where: Transform3D, simulate: bool, make_body: Callable) -> Array:
	var tool_id := tool_of_pickup(kind)
	var info: Dictionary = TOOLS[tool_id]
	var is_blaster := Blasters.DATA.has(tool_id)
	var size: Vector3 = Blasters.DATA[tool_id].bounds * Blasters.MODEL_SCALE if is_blaster else Vector3(0.18, 0.22, 0.6)
	var shape := BoxShape3D.new()
	shape.size = size
	var mesh := BoxMesh.new()
	mesh.size = size
	var body: RigidBody3D = make_body.call(prop, "body", where * Transform3D(Basis(), Vector3(0, 0.15, 0)),
			shape, mesh, Color(0.2, 0.21, 0.23), 3.0, simulate)

	if is_blaster:
		body.get_child(1).hide()
		body.add_child(Blasters.model_for(tool_id))
	else:
		_add_tool_mesh(body, info.color)

	var label := Label3D.new()
	label.text = "%s\n[E] pick up" % info["name"]
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.font_size = 40
	label.pixel_size = 0.004
	label.outline_size = 10
	label.no_depth_test = false
	label.visibility_range_end = 8.0 # only shows when you're close
	label.position = Vector3(0, 0.5, 0)
	body.add_child(label)
	return [body]


static func _add_tool_mesh(body: RigidBody3D, color: Color) -> void:
	var barrel := MeshInstance3D.new()
	var barrel_mesh := CylinderMesh.new()
	barrel_mesh.top_radius = 0.05
	barrel_mesh.bottom_radius = 0.07
	barrel_mesh.height = 0.35
	barrel.mesh = barrel_mesh
	barrel.rotation.x = PI / 2.0
	barrel.position = Vector3(0, 0.04, -0.42)
	var glow := StandardMaterial3D.new()
	glow.albedo_color = color
	glow.emission_enabled = true
	glow.emission = color
	glow.emission_energy_multiplier = 1.5
	barrel.material_override = glow
	body.add_child(barrel)

	var grip := MeshInstance3D.new()
	grip.mesh = BoxMesh.new()
	grip.mesh.size = Vector3(0.12, 0.22, 0.12)
	grip.position = Vector3(0, -0.18, 0.15)
	grip.rotation.x = 0.3
	grip.material_override = glow
	body.add_child(grip)
