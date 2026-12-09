extends Node3D

## The flat test map: level ground that does not end. What things stand on is a plane with no
## edges. What you see is one sheet that stays under the camera; its grid is drawn from where
## each point is in the world (flat_ground.gdshader), so the lines stay put while it moves.
## The scene is written by tools/build_flat.gd.

const SEEN := 30000.0 # m: the ground is drawn this far whatever the view distance setting (it is one sheet)

@onready var sheet: MeshInstance3D = $GroundLook


func _ready() -> void:
	process_priority = 100 # after the players, whose script sets the camera's view distance every frame


func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	camera.far = maxf(camera.far, SEEN)
	var at := camera.global_position
	sheet.position = Vector3(snappedf(at.x, 1000.0), 0.0, snappedf(at.z, 1000.0))
