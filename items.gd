extends RefCounted

const Guns := preload("res://guns.gd")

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
	"pistol": {"name": "Pistol", "slot": 6, "color": Color("#c9ccd1")},
	"shotgun": {"name": "Shotgun", "slot": 7, "color": Color("#b88452")},
	"rifle": {"name": "Rifle", "slot": 8, "color": Color("#9aa19a")},
}
const DROPPABLE := ["gravity", "launcher", "remover", "resizer", "welder"] # Hands can't be dropped
const LOADOUT := ["hands"] + DROPPABLE + Guns.IDS
const PICKUP_PREFIX := "pickup_"


static func pickup_kinds() -> Array:
	return (DROPPABLE + Guns.IDS).map(func(id: String) -> String: return PICKUP_PREFIX + id)


static func tool_of_pickup(kind: String) -> String:
	return kind.trim_prefix(PICKUP_PREFIX) if kind.begins_with(PICKUP_PREFIX) else ""


# The tool or gun itself, lying on its side, with a box around it to knock about.
static func build_pickup(prop: Node3D, kind: String, where: Transform3D, simulate: bool, make_body: Callable) -> Array:
	var tool_id := tool_of_pickup(kind)
	var info: Dictionary = TOOLS[tool_id]
	var spec := Guns.held(tool_id)
	var box := Guns.bounds_of(tool_id)
	var shape := BoxShape3D.new()
	shape.size = box.size
	var mesh := BoxMesh.new()
	mesh.size = box.size
	var lying := Basis(Vector3.FORWARD, PI / 2.0)
	var body: RigidBody3D = make_body.call(prop, "body", where * Transform3D(lying, Vector3(0, 0.15, 0)),
			shape, mesh, Color(0.2, 0.21, 0.23), 2.2 if Guns.DATA.has(tool_id) else 1.6, simulate)
	body.get_child(1).hide()
	var model: Node3D = spec.scene.instantiate()
	for part: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		part.material_override = Guns.glow_material(info.color) if part.name == "Glow" else Guns.material_for(spec.get("model", tool_id))
	model.position = -box.get_center()
	body.add_child(model)

	var label := Label3D.new()
	label.text = "%s\n[E] pick up" % info["name"]
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.font_size = 40
	label.pixel_size = 0.004
	label.outline_size = 10
	label.no_depth_test = false
	label.visibility_range_end = 8.0 # only shows when you're close
	label.position = lying.inverse() * Vector3(0, 0.5, 0)
	body.add_child(label)
	return [body]
