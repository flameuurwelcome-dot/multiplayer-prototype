extends "res://scripts/world/map_geometry.gd"

const DECKS := 5
const RISE := 4.25
const HALF_X := 67.0
const WELL_END := 24.0
const RAMP_X := 5.30
const SHADOW_SLOTS := [0, 2, 3, 4, 6]
const SHADOW_REFRESH := 0.15
const SHADOW_HANDOFF := 0.70
const STRUCTURE_LAYER := 1 << 18
const MOVING_LAYER := 1
const BAKED_SHADOW_STRENGTH := 0.62
const Sfx := preload("res://scripts/audio/sfx.gd")

var _shadow_fixtures: Array[Light3D] = []
var _active_shadows: Array[Light3D] = []
var _moving_shadow_lights: Dictionary[Light3D, Array] = {}
var _shadow_limit := 0
var _shadow_range := 0.0
var _shadow_timer := 0.0
var _shadow_origin := Vector3.INF
var _old_atlas_size := 0
var _old_atlas_layout := PackedInt32Array()


@onready var player_spawn: Marker3D = $PlayerSpawn
@onready var starter_props: Marker3D = $StarterProps


func _ready() -> void:
	Sfx.set_garage_reverb(true)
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
	Sfx.set_garage_reverb(false)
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
			_set_fixture_shadows(lamp, false)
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
			_set_fixture_shadows(lamp, false)
	for lamp in selected:
		if not lamp.shadow_enabled:
			_set_fixture_shadows(lamp, true)
	_active_shadows = selected


func _set_fixture_shadows(lamp: Light3D, enabled: bool) -> void:
	lamp.shadow_enabled = enabled
	if not enabled:
		for light: Light3D in _moving_shadow_lights.get(lamp, []):
			lamp.remove_child(light)
			light.queue_free()
		_moving_shadow_lights.erase(lamp)
		return
	lamp.shadow_caster_mask = STRUCTURE_LAYER
	# The positive light must also see movers as receivers so Godot invalidates its cached shadow map.
	var pair := []
	for subtract: bool in [false, true]:
		var light := lamp.duplicate(0) as Light3D
		light.transform = Transform3D.IDENTITY
		light.light_bake_mode = Light3D.BAKE_DISABLED
		light.light_cull_mask = STRUCTURE_LAYER | MOVING_LAYER
		light.shadow_caster_mask = MOVING_LAYER
		light.light_specular = 0.0
		light.light_volumetric_fog_energy = 0.0
		light.light_energy *= BAKED_SHADOW_STRENGTH
		light.light_negative = subtract
		light.shadow_enabled = not subtract
		pair.append(light)
	for light: Light3D in pair:
		lamp.add_child(light)
	_moving_shadow_lights[lamp] = pair
