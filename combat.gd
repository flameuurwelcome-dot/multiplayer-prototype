extends Node3D

const FULL_HEALTH := 100
const HUD_THEME := preload("res://interface_theme.tres")
const Blasters := preload("res://blasters.gd")
const Items := preload("res://items.gd")
const Sfx := preload("res://sfx.gd")
const Effects := preload("res://prop_effects.gd")

var players: Node3D
var props: Node3D
var hud: CanvasLayer
var health := {}
var equipment := {}
var _owned_items := {}
var _next_shot := {}
var _tracer := CylinderMesh.new()
var _tracer_materials := {}
var _status: Label
var _meter: ProgressBar
var _downed: Label
var _flash: ColorRect
var _flash_tween: Tween


func _ready() -> void:
	_tracer.top_radius = 0.010
	_tracer.bottom_radius = 0.025
	_tracer.height = 1.0
	_tracer.radial_segments = 6
	_tracer.rings = 0
	hud = CanvasLayer.new()
	hud.layer = 4
	add_child(hud)
	hud.hide()

	_flash = ColorRect.new()
	_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flash.color = Color("#cb3b211c")
	_flash.modulate.a = 0.0
	hud.add_child(_flash)
	_flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var box := VBoxContainer.new()
	box.theme = HUD_THEME
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(box)
	box.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	box.offset_left = 24
	box.offset_right = 114
	box.offset_top = -69
	box.offset_bottom = -24
	_status = Label.new()
	_status.theme_type_variation = &"TechnicalLabel"
	_status.add_theme_font_size_override("font_size", 22)
	_status.add_theme_color_override("font_outline_color", Color("#161d20"))
	_status.add_theme_constant_override("outline_size", 4)
	box.add_child(_status)
	_meter = ProgressBar.new()
	_meter.custom_minimum_size.y = 4
	_meter.show_percentage = false
	_meter.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var track := StyleBoxFlat.new()
	track.bg_color = Color("#172024bc")
	_meter.add_theme_stylebox_override("background", track)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color.WHITE
	_meter.add_theme_stylebox_override("fill", fill)
	box.add_child(_meter)

	_downed = Label.new()
	_downed.theme = HUD_THEME
	_downed.theme_type_variation = &"TechnicalLabel"
	_downed.text = "Knocked out\nPress E or Space to respawn"
	_downed.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_downed.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_downed.add_theme_constant_override("outline_size", 7)
	_downed.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(_downed)
	_downed.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_update_hud(FULL_HEALTH)


func player_added(peer_id: int) -> void:
	if multiplayer.is_server():
		_owned_items[peer_id] = Items.LOADOUT.duplicate()
	var hp := int(health.get_or_add(peer_id, FULL_HEALTH))
	players.get_node(str(peer_id)).set_player_health(hp, false)
	players.get_node(str(peer_id)).set_blaster(equipment.get(peer_id, ""))
	if peer_id == multiplayer.get_unique_id():
		_update_hud(hp)


func player_removed(peer_id: int) -> void:
	health.erase(peer_id)
	equipment.erase(peer_id)
	_owned_items.erase(peer_id)
	_next_shot.erase(peer_id)


func reset() -> void:
	health.clear()
	equipment.clear()
	_owned_items.clear()
	_next_shot.clear()
	if _flash_tween:
		_flash_tween.kill()
	_flash.modulate.a = 0.0
	hud.hide()
	_update_hud(FULL_HEALTH)


func send_state_to(peer_id: int) -> void:
	for id: int in health:
		_apply_health.rpc_id(peer_id, id, health[id], false)
	for id: int in equipment:
		_apply_equipped.rpc_id(peer_id, id, equipment[id])


func is_player(body: Object) -> bool:
	return is_instance_valid(body) and body is CharacterBody3D and body.get_parent() == players


func is_local_downed() -> bool:
	return health.get(multiplayer.get_unique_id(), FULL_HEALTH) == 0


func damage(target: CharacterBody3D, amount: int, kick := Vector3.ZERO) -> bool:
	if not multiplayer.is_server() or amount <= 0 or not is_instance_valid(target):
		return false
	if target.is_in_group(&"sparring_bots"):
		return target.take_hit(amount, kick)
	if not is_player(target) or target.vclip:
		return false
	var peer_id := target.get_multiplayer_authority()
	var old := int(health.get(peer_id, FULL_HEALTH))
	if old <= 0:
		return false
	var next := maxi(old - amount, 0)
	if next == 0:
		props.release_player(peer_id)
	_apply_health.rpc(peer_id, next, false, kick)
	return true


func request_respawn() -> void:
	if multiplayer.is_server():
		_respawn_as_host(1)
	else:
		_ask_respawn.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func _ask_respawn() -> void:
	if multiplayer.is_server():
		_respawn_as_host(multiplayer.get_remote_sender_id())


func _respawn_as_host(peer_id: int) -> void:
	if players.has_node(str(peer_id)):
		props.release_player(peer_id)
		_owned_items[peer_id] = Items.LOADOUT.duplicate()
		if equipment.has(peer_id):
			_apply_equipped.rpc(peer_id, "")
		_apply_health.rpc(peer_id, FULL_HEALTH, true)


@rpc("authority", "call_local", "reliable")
func _apply_health(peer_id: int, hp: int, respawned: bool, kick := Vector3.ZERO) -> void:
	var damaged := hp < int(health.get(peer_id, FULL_HEALTH))
	health[peer_id] = hp
	var player := players.get_node_or_null(str(peer_id))
	if player:
		player.set_player_health(hp, respawned)
		if damaged and kick != Vector3.ZERO:
			player.apply_blast_kick(kick)
	if peer_id == multiplayer.get_unique_id():
		_update_hud(hp)
		if _flash_tween:
			_flash_tween.kill()
		_flash.modulate.a = 1.0 if damaged else 0.0
		if damaged:
			_flash_tween = create_tween()
			_flash_tween.tween_property(_flash, "modulate:a", 0.0, 0.28)


func _update_hud(hp: int) -> void:
	_status.text = "%d HP" % hp
	_meter.value = hp
	_meter.modulate = Color("#82b9a6") if hp > 30 else Color("#ee7861")
	_downed.visible = hp == 0


func grant_item(peer_id: int, id: String) -> bool:
	if not _owned_items.has(peer_id) or health.get(peer_id, 0) == 0 or not Items.TOOLS.has(id):
		return false
	var owned: Array = _owned_items[peer_id]
	if owned.has(id):
		return false
	owned.append(id)
	return true


func equip(id: String) -> void:
	if multiplayer.is_server():
		_equip_as_host(1, id)
	else:
		_ask_equip.rpc_id(1, id)


@rpc("any_peer", "call_remote", "reliable")
func _ask_equip(id: String) -> void:
	if multiplayer.is_server():
		_equip_as_host(multiplayer.get_remote_sender_id(), id)


func _equip_as_host(peer_id: int, id: String) -> void:
	if not id.is_empty() and (not Blasters.DATA.has(id) or not _owned_items.get(peer_id, []).has(id)):
		return
	_apply_equipped.rpc(peer_id, id)


@rpc("authority", "call_local", "reliable")
func _apply_equipped(peer_id: int, id: String) -> void:
	if id.is_empty():
		equipment.erase(peer_id)
	else:
		equipment[peer_id] = id
	var player := players.get_node_or_null(str(peer_id))
	if player:
		player.set_blaster(id)


func request_drop_item(id: String) -> void:
	if multiplayer.is_server():
		_drop_as_host(1, id)
	else:
		_ask_drop_item.rpc_id(1, id)


@rpc("any_peer", "call_remote", "reliable")
func _ask_drop_item(id: String) -> void:
	if multiplayer.is_server():
		_drop_as_host(multiplayer.get_remote_sender_id(), id)


func _drop_as_host(peer_id: int, id: String) -> void:
	var player := players.get_node_or_null(str(peer_id)) as CharacterBody3D
	if id == "hands" or not _owned_items.get(peer_id, []).has(id):
		return
	if not player or player.health == 0 or not props.car_of_driver(peer_id).is_empty():
		return
	var yaw: float = player.cam_yaw.rotation.y if player.is_multiplayer_authority() else player.target_look.x
	if not is_finite(yaw) or not player.global_position.is_finite():
		return
	var aim := Basis(Vector3.UP, yaw)
	var origin := player.global_position + Vector3.UP * (0.82 if player.crouched else 1.16)
	var location := origin - aim.z * 1.15
	var query := PhysicsRayQueryParameters3D.create(origin, location, player.collision_mask, [player.get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		location = hit.position + hit.normal * 0.34
	if not props._spawn_prop(Items.PICKUP_PREFIX + id, Transform3D(aim, location), peer_id):
		return
	_owned_items[peer_id].erase(id)
	if equipment.get(peer_id, "") == id:
		_apply_equipped.rpc(peer_id, "")
	if peer_id == 1:
		_remove_local_item(id)
	else:
		_remove_local_item.rpc_id(peer_id, id)


@rpc("authority", "call_remote", "reliable")
func _remove_local_item(id: String) -> void:
	var player := players.get_node_or_null(str(multiplayer.get_unique_id()))
	if player:
		player.inventory.remove_tool(id)


func fire(direction: Vector3) -> void:
	if multiplayer.is_server():
		_fire_as_host(1, direction)
	else:
		_ask_fire.rpc_id(1, direction)


@rpc("any_peer", "call_remote", "reliable")
func _ask_fire(direction: Vector3) -> void:
	if multiplayer.is_server():
		_fire_as_host(multiplayer.get_remote_sender_id(), direction)


func _fire_as_host(peer_id: int, direction: Vector3) -> void:
	var id: String = equipment.get(peer_id, "")
	var player := players.get_node_or_null(str(peer_id)) as CharacterBody3D
	var now := Time.get_ticks_msec()
	if not Blasters.DATA.has(id) or player == null or player.health == 0 or player.vclip or not direction.is_finite() or not direction.is_normalized():
		return
	if now < int(_next_shot.get(peer_id, 0)) or not props.car_of_driver(peer_id).is_empty():
		return
	var spec: Dictionary = Blasters.DATA[id]
	_next_shot[peer_id] = now + int(spec.wait) - 8 # Allow packet jitter without changing the firing cadence.
	var start: Vector3 = player.blaster_eye()
	var side := direction.cross(Vector3.UP).normalized() if absf(direction.y) < 0.99 else Vector3.RIGHT
	var up := side.cross(direction).normalized()
	var endpoints := PackedVector3Array()
	var impacts := PackedVector3Array()
	var damage_by_actor := {}
	for index: int in spec.rays:
		var spread := Vector2.from_angle(TAU * index / float(spec.rays) + randf_range(-0.22, 0.22)) * randf_range(0.27, 1.0) * float(spec.spread)
		var travel := (direction + side * spread.x + up * spread.y).normalized()
		var finish: Vector3 = start + travel * spec.distance
		var query := PhysicsRayQueryParameters3D.create(start, finish, player.collision_mask, [player.get_rid()])
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			finish = hit.position
			impacts.append(finish)
			var body: CollisionObject3D = hit.collider
			if body is RigidBody3D and not body.freeze:
				body.apply_impulse(travel * float(spec.charge) * 0.25, finish - body.global_position)
			elif body is CharacterBody3D and (body.is_in_group(&"sparring_bots") or props.session_rules.pvp):
				damage_by_actor[body] = int(damage_by_actor.get(body, 0)) + int(spec.charge)
		endpoints.append(finish)
	for actor: CharacterBody3D in damage_by_actor:
		damage(actor, damage_by_actor[actor], direction * 0.65)
	_show_shot.rpc(peer_id, id, start, endpoints, impacts)


@rpc("authority", "call_local", "unreliable")
func _show_shot(peer_id: int, id: String, start: Vector3, endpoints: PackedVector3Array, impacts: PackedVector3Array) -> void:
	var player := players.get_node_or_null(str(peer_id))
	var origin: Vector3 = player.blaster_muzzle(id, start) if player else start
	var color: Color = Blasters.DATA[id].color
	Sfx.play(self, id, origin)
	Effects.burst(self, origin, 5, [Color.WHITE, color, Color(color, 0.0)])
	if not _tracer_materials.has(id):
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = color * 1.5
		_tracer_materials[id] = material
	for finish in endpoints:
		var travel := finish - origin
		if travel.length_squared() < 0.0025:
			continue
		var axis := travel.normalized()
		var side := axis.cross(Vector3.UP if absf(axis.y) < 0.99 else Vector3.RIGHT).normalized()
		var trace := MeshInstance3D.new()
		trace.mesh = _tracer
		trace.material_override = _tracer_materials[id]
		trace.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(trace)
		trace.global_transform = Transform3D(Basis(side, axis * travel.length(), side.cross(axis)), origin + travel * 0.5)
		var fade := trace.create_tween()
		fade.tween_property(trace, "transparency", 1.0, 0.13)
		fade.tween_callback(trace.queue_free)
	for where in impacts:
		Effects.burst(self, where, 3, [Color.WHITE, color, Color(color, 0.0)], true)
