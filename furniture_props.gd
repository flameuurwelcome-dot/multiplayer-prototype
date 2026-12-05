extends RefCounted

const BODY_CENTER := Vector3(0, 0.45, 0)
const ITEMS := {
	"chair_wood": {"label": "Painted Wood Chair", "scene": "res://scenes/props/chair_wood.tscn"},
	"chair_patio": {"label": "Plastic Patio Chair", "scene": "res://scenes/props/chair_patio.tscn"},
	"chair_lounge": {"label": "Leather Lounge Chair", "scene": "res://scenes/props/chair_lounge.tscn"},
	"chair_office": {"label": "Mesh Office Chair", "scene": "res://scenes/props/chair_office.tscn"},
}


static func seat_pose(body: RigidBody3D) -> Dictionary:
	var marker := body.get_node("Seat") as Marker3D
	return {"seat": marker.position + BODY_CENTER, "recline": rad_to_deg(marker.rotation.x)}
