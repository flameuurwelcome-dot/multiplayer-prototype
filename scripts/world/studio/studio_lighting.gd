extends Node3D

signal fixture_changed(index: int)
signal blackout_changed(active: bool)

const ADJUSTMENTS := {
	&"intensity": Vector2(0.0, INF),
	&"range": Vector2(0.1, INF),
	&"beam": Vector2(2.0, 178.0),
	&"edge": Vector2(0.0, INF),
	&"pan": Vector2(-180.0, 180.0),
	&"tilt": Vector2(-90.0, 90.0),
}

var fixture_names := PackedStringArray()
var control_position := Vector3.INF
var blackout := false
var _lights: Array[Array] = []
var _lenses: Array[StandardMaterial3D] = []
var _base: Array[Basis] = []
var _defaults: Array[Dictionary] = []
var _states: Array[Dictionary] = []
var _environment: Environment
var _lightmap: LightmapGI
var _default_bake: LightmapGIData
var _runtime_bake: LightmapGIData
var _bounce_energy := 0.0
var _live_gi := false
var _live_ssil := false


static func reserve_shadow_slots(viewport: Viewport, menu_preview := false) -> PackedInt32Array:
	var saved := PackedInt32Array()
	for quadrant in 4:
		saved.append(viewport.get_positional_shadow_atlas_quadrant_subdiv(quadrant))
		var layout := Viewport.SHADOW_ATLAS_QUADRANT_SUBDIV_4 if quadrant < 2 else Viewport.SHADOW_ATLAS_QUADRANT_SUBDIV_16
		viewport.set_positional_shadow_atlas_quadrant_subdiv(quadrant, Viewport.SHADOW_ATLAS_QUADRANT_SUBDIV_1 if menu_preview else layout)
	return saved


func register(light: SpotLight3D, caption: String, linked: Array[SpotLight3D], lens: StandardMaterial3D) -> void:
	var index := _lights.size()
	_lights.append([light] + linked)
	_lenses.append(lens)
	_base.append(light.basis)
	fixture_names.append(caption)
	var initial := {
		&"enabled": true, &"intensity": light.light_energy, &"color": light.light_color,
		&"range": light.spot_range, &"beam": light.spot_angle * 2.0,
		&"edge": light.spot_angle_attenuation, &"pan": 0.0, &"tilt": 0.0,
	}
	_defaults.append(initial)
	_states.append(initial.duplicate())
	_apply(index)


func set_environment(environment: Environment, lightmap: LightmapGI) -> void:
	_environment = environment
	_lightmap = lightmap
	_default_bake = lightmap.light_data
	_bounce_energy = environment.sdfgi_energy
	add_to_group("studio_lighting")
	_update_indirect_light()


func set_indirect_quality(gi: bool, ssil: bool) -> void:
	_live_gi = gi
	_live_ssil = ssil
	_update_indirect_light()


func set_runtime_bake(data: LightmapGIData) -> void:
	_runtime_bake = data
	_update_indirect_light()


func values(index: int) -> Dictionary:
	return _states[index].duplicate()


func request_change(index: int, field: StringName, value: Variant = null) -> void:
	if multiplayer.is_server():
		_commit(1, index, field, value)
	else:
		_change_from_peer.rpc_id(1, index, field, value)


@rpc("any_peer", "call_remote", "reliable")
func _change_from_peer(index: int, field: StringName, value: Variant) -> void:
	if multiplayer.is_server():
		_commit(multiplayer.get_remote_sender_id(), index, field, value)


func _commit(peer: int, index: int, field: StringName, value: Variant) -> void:
	var player := get_node_or_null("../../Players/%d" % peer) as CharacterBody3D
	if not player or player.health == 0 or player.global_position.distance_to(control_position) > 4.7:
		return
	if index == -1 and field == &"blackout" and value is bool:
		_set_blackout.rpc(value)
		return
	if index == -1 and field == &"reset":
		_replace_all.rpc(_defaults)
		_set_blackout.rpc(false)
		return
	if index < 0 or index >= _lights.size():
		return
	if field == &"reset":
		_replace_fixture.rpc(index, _defaults[index])
		return
	if ADJUSTMENTS.has(field) and (value is float or value is int) and is_finite(float(value)):
		var bounds: Vector2 = ADJUSTMENTS[field]
		value = clampf(float(value), bounds.x, bounds.y)
	elif field == &"enabled" and value is bool:
		pass
	elif field == &"color" and value is Color and Vector3(value.r, value.g, value.b).is_finite():
		value = Color(clampf(value.r, 0.0, 1.0), clampf(value.g, 0.0, 1.0), clampf(value.b, 0.0, 1.0))
	else:
		return
	var state := values(index)
	if state[field] != value:
		state[field] = value
		_replace_fixture.rpc(index, state)


func send_to(peer: int) -> void:
	_replace_all.rpc_id(peer, _states)
	_set_blackout.rpc_id(peer, blackout)


@rpc("authority", "call_local", "reliable")
func _set_blackout(active: bool) -> void:
	_runtime_bake = null
	blackout = active
	for index in _lights.size():
		_apply(index)
	_update_indirect_light()
	blackout_changed.emit(active)


@rpc("authority", "call_local", "reliable")
func _replace_all(states: Array) -> void:
	if states.size() != _states.size():
		return
	_runtime_bake = null
	for index in states.size():
		_states[index] = states[index].duplicate()
		_apply(index)
	_update_indirect_light()
	for index in states.size():
		fixture_changed.emit(index)


@rpc("authority", "call_local", "reliable")
func _replace_fixture(index: int, state: Dictionary) -> void:
	_runtime_bake = null
	_states[index] = state.duplicate()
	_apply(index)
	_update_indirect_light()
	fixture_changed.emit(index)


func _apply(index: int) -> void:
	var state := _states[index]
	var enabled: bool = state.enabled and not blackout
	var aim := Basis(Vector3.UP, deg_to_rad(state.pan)) * _base[index] * Basis(Vector3.RIGHT, deg_to_rad(state.tilt))
	for light: SpotLight3D in _lights[index]:
		light.visible = enabled
		light.light_energy = state.intensity
		light.light_color = state.color
		light.spot_range = state.range
		light.spot_angle = state.beam * 0.5
		light.spot_angle_attenuation = state.edge
		light.basis = aim
	_lenses[index].emission = state.color
	_lenses[index].emission_energy_multiplier = (sqrt(state.intensity) * 0.72) if enabled else 0.0


func _update_indirect_light() -> void:
	if not _environment:
		return
	var lit := not blackout and _states.any(func(state: Dictionary) -> bool:
		return state.enabled and state.intensity > 0.0 and state.color != Color.BLACK)
	# The bake belongs to the default rig and must disappear as soon as the rig changes.
	var data := _runtime_bake
	if not data and not blackout and _states == _defaults:
		data = _default_bake
	if _lightmap.light_data != data:
		_lightmap.light_data = data
	_environment.sdfgi_enabled = _live_gi and lit and not data
	_environment.ssil_enabled = _live_ssil and lit and not data
	_environment.sdfgi_energy = _bounce_energy if lit else 0.0
