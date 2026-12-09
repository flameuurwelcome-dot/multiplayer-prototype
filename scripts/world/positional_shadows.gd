extends Node

## Allocates the nearest visible fixtures and crossfades their shadow opacity during a handoff.
const Fixtures := preload("res://scripts/world/baked_fixture_shadows.gd")
const SLOTS := [0, 2, 4, 4, 6]
const OVERLAP := 2
const REFRESH := 0.10
const FADE_IN := 0.19
const FADE_OUT := 0.29

var _fixtures: Dictionary[Light3D, Array] = {} # original opacity, caster mask, native cutoff
var _desired: Dictionary[Light3D, float] = {}
var _opacity: Dictionary[Light3D, float] = {}
var _moving_shadow_lights: Dictionary[Light3D, Array] = {}
var _limit := 0
var _distance := 0.0
var _timer := 0.0
var _atlas_size := 0
var _atlas_layout := PackedInt32Array()
var _track_occlusion := false
@onready var _world := get_parent() as Node3D


func _ready() -> void:
	_track_occlusion = _world.is_in_group("garage_lighting") or _world.get_meta(&"shadow_occlusion", false)
	add_to_group("positional_shadows")
	for light in _world.find_children("*", "Light3D", true, false):
		_register(light)
	get_tree().node_added.connect(_register)
	get_tree().node_removed.connect(_forget)
	var viewport := get_viewport()
	_atlas_size = viewport.positional_shadow_atlas_size
	for quadrant in 4:
		_atlas_layout.append(viewport.get_positional_shadow_atlas_quadrant_subdiv(quadrant))
		# A baked fixture can use two tiles. Reserve room on all quadrants for handoffs.
		viewport.set_positional_shadow_atlas_quadrant_subdiv(quadrant, Viewport.SHADOW_ATLAS_QUADRANT_SUBDIV_4)
	set_process(DisplayServer.get_name() != "headless")


func _exit_tree() -> void:
	var viewport := get_viewport()
	if viewport:
		viewport.positional_shadow_atlas_size = _atlas_size
		for quadrant in _atlas_layout.size():
			viewport.set_positional_shadow_atlas_quadrant_subdiv(quadrant, _atlas_layout[quadrant])


func configure(level: int, distance: float, atlas_size: int) -> void:
	var cap := int(_world.get_meta(&"shadow_atlas_cap", 4096 if _world is Fixtures else 8192))
	get_viewport().positional_shadow_atlas_size = mini(atlas_size, cap)
	_limit = 0 if level == 0 else clampi(int(_world.get_meta(&"shadow_budget", SLOTS[level])), 1, 6)
	_distance = float(_world.get_meta(&"shadow_fade_distance", distance))
	_timer = 0.0
	if _limit == 0:
		_desired.clear()
		for lamp in _opacity.keys():
			_release(lamp)


func is_transitioning(lamp: Light3D) -> bool:
	return _opacity.has(lamp)


func refresh_bake_modes() -> void:
	for lamp in _opacity.keys():
		var weight := _opacity[lamp]
		_release(lamp)
		_acquire(lamp)
		_apply(lamp, weight)


func retire(lamp: Light3D) -> void:
	_desired.erase(lamp)
	lamp.set_meta(&"shadow_retiring", true)
	_timer = 0.0


func _register(node: Node) -> void:
	if not (node is SpotLight3D or node is OmniLight3D) or not _world.is_ancestor_of(node):
		return
	var lamp := node as Light3D
	if lamp.get_meta(&"shadow_helper", false) or lamp.is_editor_only() or lamp.light_negative:
		return
	_fixtures[lamp] = [lamp.shadow_opacity, lamp.shadow_caster_mask, lamp.distance_fade_shadow]
	lamp.shadow_enabled = false
	_timer = 0.0


func _forget(node: Node) -> void:
	if node is Light3D:
		_fixtures.erase(node)
		_desired.erase(node)
		_opacity.erase(node)
		_moving_shadow_lights.erase(node)


func _process(delta: float) -> void:
	if _limit == 0:
		return
	_timer -= delta
	if _timer <= 0.0:
		_timer = REFRESH
		var camera := get_viewport().get_camera_3d()
		if camera:
			select(camera.global_position)
	advance(delta)


func select(origin: Vector3) -> void:
	var ranked := []
	for lamp in _fixtures:
		if (not lamp.is_visible_in_tree() or lamp.light_energy <= 0.001 or lamp.light_cull_mask == 0
				or lamp.get_meta(&"shadow_policy", "auto") == "off" or lamp.get_meta(&"shadow_retiring", false)):
			continue
		var meters := lamp.global_position.distance_to(origin)
		var score := meters - float(lamp.get_meta(&"shadow_priority", 0.0))
		if _desired.has(lamp):
			score -= clampf(meters * 0.035, 0.8, 3.0)
		if lamp.get_meta(&"shadow_policy", "auto") == "always":
			score -= 100000.0
		ranked.append([score, meters, lamp])
	ranked.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	if _track_occlusion and ranked.size() > _limit:
		var space := _world.get_world_3d().direct_space_state
		for i in mini(ranked.size(), _limit * 5):
			var lamp: Light3D = ranked[i][2]
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, lamp.global_position, 1))
			var collider: Variant = hit.get("collider")
			if (collider is StaticBody3D and _world.is_ancestor_of(collider)
					and lamp.global_position.distance_squared_to(hit.position) > 0.25):
				ranked[i][0] += 11.0
		ranked.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	_desired.clear()
	if ranked.is_empty():
		return
	var farthest := float(ranked[0][1])
	# The nearest still gets a slot well outside the preferred graphics distance.
	var fade_start := maxf(farthest, _distance * 0.72)
	var fade_end := maxf(fade_start + 8.0, _distance)
	for i in mini(ranked.size(), _limit):
		var lamp: Light3D = ranked[i][2]
		var weight := 1.0
		if ranked.size() > _limit and lamp.get_meta(&"shadow_policy", "auto") != "always":
			weight = lerpf(1.0, 0.20, smoothstep(fade_start, fade_end, ranked[i][1]))
		_desired[lamp] = weight


func advance(delta: float) -> void:
	for lamp in _opacity.keys():
		var target: float = _desired.get(lamp, 0.0)
		var weight := move_toward(_opacity[lamp], target, delta / (FADE_IN if target > _opacity[lamp] else FADE_OUT))
		if weight == 0.0 and target == 0.0:
			_release(lamp)
		elif weight != _opacity[lamp]:
			_apply(lamp, weight)
	for lamp in _desired:
		if _opacity.size() >= _limit + OVERLAP:
			break
		if not _opacity.has(lamp):
			_acquire(lamp)
			_apply(lamp, minf(_desired[lamp], delta / FADE_IN))


func _acquire(lamp: Light3D) -> void:
	# Leave light falloff as authored. The scheduler now controls the shadow cutoff.
	lamp.distance_fade_shadow = maxf(lamp.distance_fade_shadow, lamp.distance_fade_begin + lamp.distance_fade_length)
	var wide: bool = lamp is SpotLight3D and lamp.spot_angle >= 90.0
	lamp.shadow_enabled = not wide
	if lamp.get_meta(&"baked_static_shadows", false):
		lamp.shadow_caster_mask = Fixtures.MOVING_LAYER
	elif lamp.light_bake_mode == Light3D.BAKE_STATIC and _world.has_node("LightmapGI"):
		lamp.shadow_caster_mask = Fixtures.STRUCTURE_LAYER
		_moving_shadow_lights[lamp] = Fixtures.add_moving_shadow_pair(lamp, Fixtures.BAKED_SHADOW_STRENGTH)
	elif wide:
		# Godot cannot shadow a cone this wide. Keep the authored light and shadow its forward lobe.
		_moving_shadow_lights[lamp] = Fixtures.add_moving_shadow_pair(
				lamp, Fixtures.BAKED_SHADOW_STRENGTH, lamp.shadow_caster_mask, lamp.light_cull_mask)
	elif lamp.has_meta(&"shadow_receiver_mask"):
		_moving_shadow_lights[lamp] = Fixtures.add_moving_shadow_pair(lamp, Fixtures.BAKED_SHADOW_STRENGTH,
				Fixtures.MOVING_LAYER, int(lamp.get_meta(&"shadow_receiver_mask")))


func _apply(lamp: Light3D, weight: float) -> void:
	_opacity[lamp] = weight
	lamp.shadow_opacity = _fixtures[lamp][0] * weight
	var pair: Array = _moving_shadow_lights.get(lamp, [])
	if not pair.is_empty():
		pair[0].shadow_opacity = lamp.shadow_opacity


func _release(lamp: Light3D) -> void:
	_opacity.erase(lamp)
	lamp.shadow_enabled = false
	lamp.shadow_opacity = _fixtures[lamp][0]
	lamp.shadow_caster_mask = Fixtures.MOVING_LAYER if lamp.get_meta(&"baked_static_shadows", false) else int(_fixtures[lamp][1])
	lamp.distance_fade_shadow = _fixtures[lamp][2]
	for light: Light3D in _moving_shadow_lights.get(lamp, []):
		light.hide()
		light.queue_free()
	_moving_shadow_lights.erase(lamp)
