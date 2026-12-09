extends Node3D

## Enables occlusion inside authored sectors while allowing VClip outside them.

var _occluders: Array[OccluderInstance3D] = []
var _occlusion_areas: Array[AABB] = []
var _last_camera := Vector3.INF
var _occlusion_active := false


func _enter_tree() -> void:
	process_priority = 80
	set_process(DisplayServer.get_name() != "headless")


func _ready() -> void:
	_collect_scene_occluders()


func _collect_scene_occluders() -> void:
	for node in find_children("*", "OccluderInstance3D"):
		_occluders.append(node)
	for section in get_children():
		if section.has_meta(&"occlusion_bounds"):
			_occlusion_areas.append(section.global_transform * section.get_meta(&"occlusion_bounds"))


func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if not camera or camera.global_position == _last_camera:
		return
	_last_camera = camera.global_position
	var enabled := false
	for area in _occlusion_areas:
		if area.has_point(_last_camera):
			enabled = true
			break
	if enabled:
		# VClip can put the camera inside a wall that is back-face culled.
		for occluder in _occluders:
			var size: Vector3 = occluder.occluder.size
			if AABB(-size * 0.5, size).grow(camera.near * 2.0).has_point(occluder.to_local(_last_camera)):
				enabled = false
				break
	if enabled != _occlusion_active:
		_occlusion_active = enabled
		RenderingServer.viewport_set_use_occlusion_culling(get_viewport().get_viewport_rid(), enabled)


func _exit_tree() -> void:
	if _occlusion_active:
		RenderingServer.viewport_set_use_occlusion_culling(get_viewport().get_viewport_rid(), false)
