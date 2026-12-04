extends RefCounted

const IDS := ["pulse", "scatter", "repeater"]
const MODEL_SCALE := 0.72
const DATA := {
	"pulse": {
		"model": preload("res://assets/blasters/pulse.glb"), "color": Color("#79e1ff"),
		"wait": 270, "charge": 27, "distance": 95.0, "rays": 1, "spread": 0.0,
		"grip": Vector3(0, -0.12, 0.10), "tip": Vector3(0, 0.06, -0.26),
		"bounds": Vector3(0.16, 0.31, 0.42),
	},
	"scatter": {
		"model": preload("res://assets/blasters/scatter.glb"), "color": Color("#ffb665"),
		"wait": 680, "charge": 11, "distance": 31.0, "rays": 6, "spread": 0.075,
		"grip": Vector3(0, -0.11, 0.13), "tip": Vector3(0, 0.09, -0.32),
		"bounds": Vector3(0.18, 0.34, 0.64),
	},
	"repeater": {
		"model": preload("res://assets/blasters/repeater.glb"), "color": Color("#bfa8ff"),
		"wait": 115, "charge": 9, "distance": 72.0, "rays": 1, "spread": 0.012,
		"grip": Vector3(0, -0.11, 0.17), "tip": Vector3(0, 0.08, -0.454),
		"bounds": Vector3(0.18, 0.45, 0.91),
	},
}


static func model_for(id: String) -> Node3D:
	var visual: Node3D = DATA[id].model.instantiate()
	visual.scale = Vector3.ONE * MODEL_SCALE
	return visual
