extends "res://map_geometry.gd"

const DECKS := 5
const RISE := 4.25
const HALF_X := 67.0
const WELL_END := 24.0
const RAMP_X := 5.30
const SHADOW_SLOTS := [0, 2, 3, 4, 6]
const SHADOW_REFRESH := 0.15
const SHADOW_HANDOFF := 0.70

var _shadow_fixtures: Array[Light3D] = []
var _active_shadows: Array[Light3D] = []
var _shadow_limit := 0
var _shadow_range := 0.0
var _shadow_timer := 0.0
var _shadow_origin := Vector3.INF
var _old_atlas_size := 0
var _old_atlas_layout := PackedInt32Array()


@onready var player_spawn: Marker3D = $PlayerSpawn
@onready var starter_props: Marker3D = $StarterProps


func _ready() -> void:
	_collect_scene_occluders()
	for fixture in get_tree().get_nodes_in_group("garage_shadow_fixture"):
		if is_ancestor_of(fixture):
			_shadow_fixtures.append(fixture)
	var viewport := get_viewport()
	_old_atlas_size = viewport.positional_shadow_atlas_size
	# Give the small group of nearby casters equal-sized atlas tiles.
	for quadrant in 4:
		_old_atlas_layout.append(viewport.get_positional_shadow_atlas_quadrant_subdiv(quadrant))
		viewport.set_positional_shadow_atlas_quadrant_subdiv(quadrant, Viewport.SHADOW_ATLAS_QUADRANT_SUBDIV_4)


func _exit_tree() -> void:
	var viewport := get_viewport()
	if viewport:
		viewport.positional_shadow_atlas_size = _old_atlas_size
		for quadrant in _old_atlas_layout.size():
			viewport.set_positional_shadow_atlas_quadrant_subdiv(quadrant, _old_atlas_layout[quadrant])
	super._exit_tree()


func set_shadow_quality(level: int, distance: float, atlas_size: int) -> void:
	get_viewport().positional_shadow_atlas_size = mini(atlas_size, 4096)
	_shadow_limit = SHADOW_SLOTS[level]
	_shadow_range = distance
	_shadow_origin = Vector3.INF
	_shadow_timer = 0.0
	if _shadow_limit == 0:
		for lamp in _active_shadows:
			lamp.shadow_enabled = false
		_active_shadows.clear()


func _process(delta: float) -> void:
	super._process(delta)
	if _shadow_limit == 0:
		return
	_shadow_timer -= delta
	if _shadow_timer > 0.0:
		return
	var camera := get_viewport().get_camera_3d()
	if camera and _shadow_origin.distance_squared_to(camera.global_position) > 0.16:
		_update_nearby_shadows(camera.global_position)
	_shadow_timer = SHADOW_REFRESH


func _update_nearby_shadows(origin: Vector3) -> void:
	_shadow_origin = origin
	var candidates := []
	for lamp in _shadow_fixtures:
		var distance := origin.distance_to(lamp.global_position)
		if distance <= _shadow_range and distance < lamp.distance_fade_begin:
			# Keep an existing caster until another fixture is meaningfully closer.
			var rank := distance - SHADOW_HANDOFF if lamp.shadow_enabled else distance
			candidates.append([rank, lamp])
	candidates.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var selected: Array[Light3D] = []
	var space := get_world_3d().direct_space_state
	var ray := PhysicsRayQueryParameters3D.create(origin, origin)
	for candidate: Array in candidates:
		var lamp: Light3D = candidate[1]
		ray.to = lamp.global_position
		var obstruction := space.intersect_ray(ray)
		var collider: Variant = obstruction.get("collider")
		if collider is StaticBody3D and is_ancestor_of(collider):
			continue
		selected.append(lamp)
		if selected.size() == _shadow_limit:
			break
	for lamp in _active_shadows:
		if lamp not in selected:
			lamp.shadow_enabled = false
	for lamp in selected:
		if not lamp.shadow_enabled:
			lamp.shadow_enabled = true
	_active_shadows = selected
