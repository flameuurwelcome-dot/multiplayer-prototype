extends RefCounted

## Built-in chair and scanned prop scenes, including seat and blast settings.

const CHAIR_BODY_CENTER := Vector3(0, 0.45, 0)
const CHAIRS := {
	"chair_wood": {"label": "Painted Wood Chair", "scene": "res://scenes/props/chair_wood.tscn"},
	"chair_patio": {"label": "Plastic Patio Chair", "scene": "res://scenes/props/chair_patio.tscn"},
	"chair_lounge": {"label": "Leather Lounge Chair", "scene": "res://scenes/props/chair_lounge.tscn"},
	"chair_office": {"label": "Mesh Office Chair", "scene": "res://scenes/props/chair_office.tscn"},
}

const MODELS := {
	"wooden_crate": {"scene": "res://scenes/props/wooden_crate.scn"},
	"cardboard_box": {"scene": "res://scenes/props/cardboard_box.scn"},
	"barrel": {"scene": "res://scenes/props/barrel.scn", "blast": Vector2(10.0, 34.0)},
	"propane_tank": {"scene": "res://scenes/props/propane_tank.scn", "blast": Vector2(7.0, 26.0)},
	"trash_can": {"scene": "res://scenes/props/trash_can.scn"},
	"tyre": {"scene": "res://scenes/props/tyre.scn"},
	"football": {"scene": "res://scenes/props/football.scn"},
	"table": {"scene": "res://scenes/props/table.scn"},
	"sofa": {"scene": "res://scenes/props/sofa.scn"},
	"road_barrier": {"scene": "res://scenes/props/road_barrier.scn"},
	"floor_sign": {"scene": "res://scenes/props/floor_sign.scn"},
}


static func seat_pose(body: RigidBody3D) -> Dictionary:
	var marker := body.get_node("Seat") as Marker3D
	return {"seat": marker.position + CHAIR_BODY_CENTER, "recline": rad_to_deg(marker.rotation.x)}
