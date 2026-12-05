extends Node3D

const FULL_HEALTH := 100
const HUD_THEME := preload("res://interface_theme.tres")
const Guns := preload("res://guns.gd")
const Items := preload("res://items.gd")
const RagdollSkin := preload("res://ragdoll_skin.gd")
const Sfx := preload("res://sfx.gd")
const Effects := preload("res://prop_effects.gd")

var players: Node3D
var props: Node3D
var hud: CanvasLayer
var health := {}
var equipment := {}
var _owned_items := {}
var _next_shot := {}
var _status: Label
var _meter: ProgressBar
var _downed: Label
var _flash: ColorRect
var _flash_tween: Tween
var _ammo: Label
var _hitmarker: Label
var _hitmarker_tween: Tween


func _ready() -> void:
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

	_ammo = Label.new()
	_ammo.theme = HUD_THEME
	_ammo.theme_type_variation = &"TechnicalLabel"
	_ammo.add_theme_font_size_override("font_size", 22)
	_ammo.add_theme_color_override("font_outline_color", Color("#161d20"))
	_ammo.add_theme_constant_override("outline_size", 4)
	_ammo.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_ammo.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_ammo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(_ammo)
	_ammo.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	_ammo.offset_left = -260
	_ammo.offset_top = -90
	_ammo.offset_right = -24
	_ammo.offset_bottom = -24
	_ammo.hide()

	_hitmarker = Label.new()
	_hitmarker.text = "×"
	_hitmarker.add_theme_font_size_override("font_size", 30)
	_hitmarker.add_theme_color_override("font_color", Color(1.0, 0.9, 0.85))
	_hitmarker.add_theme_color_override("font_outline_color", Color(0.4, 0.05, 0.03))
	_hitmarker.add_theme_constant_override("outline_size", 6)
	_hitmarker.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hitmarker.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hitmarker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hitmarker.modulate.a = 0.0
	hud.add_child(_hitmarker)
	_hitmarker.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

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
	players.get_node(str(peer_id)).set_gun(equipment.get(peer_id, ""))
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
	show_ammo("", 0, 0, false)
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
		var seated: bool = not props.seat_of_player(peer_id).is_empty()
		props.release_player(peer_id)
		if not seated: # the body drops as a ragdoll where the player stood
			props.drop_player_body(peer_id, Transform3D(Basis(Vector3.UP, target.body_pivot.rotation.y), target.global_position),
					kick * 2.5, RagdollSkin.capture(target.footstep_skeleton))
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
		props.remove_player_body(peer_id)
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
	if not id.is_empty() and (Guns.held(id).is_empty() or not _owned_items.get(peer_id, []).has(id)):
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
		player.set_gun(id)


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
	if not player or player.health == 0 or not props.seat_of_player(peer_id).is_empty():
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


# The ammo counter at the bottom right (your own gun only).
func show_ammo(gun_name: String, rounds: int, capacity: int, reloading: bool) -> void:
	_ammo.visible = not gun_name.is_empty()
	if gun_name.is_empty():
		return
	var state := "Reloading" if reloading else ("Empty, press R" if rounds == 0 else gun_name)
	_ammo.text = "%s\n%d / %d" % [state, rounds, capacity]
	_ammo.modulate = Color("#ee7861") if rounds == 0 and not reloading else Color.WHITE


func _show_hitmarker() -> void:
	if _hitmarker_tween:
		_hitmarker_tween.kill()
	_hitmarker.modulate.a = 1.0
	_hitmarker_tween = create_tween()
	_hitmarker_tween.tween_interval(0.05)
	_hitmarker_tween.tween_property(_hitmarker, "modulate:a", 0.0, 0.18)


func fire(direction: Vector3) -> void:
	if multiplayer.is_server():
		_fire_as_host(1, direction)
	else:
		_ask_fire.rpc_id(1, direction)


@rpc("any_peer", "call_remote", "reliable")
func _ask_fire(direction: Vector3) -> void:
	if multiplayer.is_server():
		_fire_as_host(multiplayer.get_remote_sender_id(), direction)


# The shooter has already added its own aim error to `direction`; shotguns spread
# their pellets around it here. Hits push props, hurt bots (and players when the
# session allows it); a hit high on the body counts double.
func _fire_as_host(peer_id: int, direction: Vector3) -> void:
	var id: String = equipment.get(peer_id, "")
	var player := players.get_node_or_null(str(peer_id)) as CharacterBody3D
	var now := Time.get_ticks_msec()
	if not Guns.DATA.has(id) or player == null or player.health == 0 or player.vclip or not direction.is_finite() or not direction.is_normalized():
		return
	if now < int(_next_shot.get(peer_id, 0)) or not props.seat_of_player(peer_id).is_empty():
		return
	var spec: Dictionary = Guns.DATA[id]
	_next_shot[peer_id] = now + int(spec.wait) - 15 # Allow packet jitter without changing the firing cadence.
	var start: Vector3 = player.gun_eye()
	var side := direction.cross(Vector3.UP).normalized() if absf(direction.y) < 0.99 else Vector3.RIGHT
	var up := side.cross(direction).normalized()
	var endpoints := PackedVector3Array()
	var impacts := PackedVector3Array()
	var normals := PackedVector3Array()
	var kinds := PackedByteArray()
	var damage_by_actor := {}
	var space := get_world_3d().direct_space_state
	for index: int in spec.pellets:
		var travel := direction
		if float(spec.choke) > 0.0:
			var offset := Vector2.from_angle(randf() * TAU) * sqrt(randf()) * float(spec.choke)
			travel = (direction + side * offset.x + up * offset.y).normalized()
		var finish: Vector3 = start + travel * float(spec.distance)
		var query := PhysicsRayQueryParameters3D.create(start, finish, player.collision_mask, [player.get_rid()])
		var hit := space.intersect_ray(query)
		if not hit.is_empty():
			finish = hit.position
			var body: Object = hit.collider # Terrain3D ground is not a CollisionObject3D
			var kind := Guns.Surface.GROUND
			if body is RigidBody3D:
				kind = Guns.Surface.PROP
				var prop := body as RigidBody3D
				if not prop.freeze:
					prop.apply_impulse(travel * float(spec.force), finish - prop.global_position)
				props.shot_as_host(prop)
			elif body is CharacterBody3D:
				kind = Guns.Surface.ACTOR
				var actor := body as CharacterBody3D
				if actor.is_in_group(&"sparring_bots") or props.session_rules.pvp:
					var amount := int(spec.damage) * (2 if finish.y - actor.global_position.y > 1.45 else 1)
					damage_by_actor[actor] = int(damage_by_actor.get(actor, 0)) + amount
			impacts.append(finish)
			normals.append(hit.normal)
			kinds.append(kind)
		endpoints.append(finish)
	var hurt := false
	for actor: CharacterBody3D in damage_by_actor:
		hurt = damage(actor, damage_by_actor[actor], direction * (1.2 if spec.pellets > 1 else 0.65)) or hurt
	_show_shot.rpc(peer_id, id, start, endpoints, impacts, normals, kinds, hurt)


@rpc("authority", "call_local", "unreliable")
func _show_shot(peer_id: int, id: String, start: Vector3, endpoints: PackedVector3Array, impacts: PackedVector3Array,
		normals: PackedVector3Array, kinds: PackedByteArray, hurt: bool) -> void:
	if not Guns.DATA.has(id):
		return
	var player := players.get_node_or_null(str(peer_id))
	var mine := peer_id == multiplayer.get_unique_id()
	var origin: Vector3 = player.gun_muzzle(start) if player else start
	if player and not mine:
		player.show_remote_shot(id) # your own shots already flashed and banged when you clicked
	elif not player:
		Sfx.play(self, Guns.DATA[id].sound, start)
	for finish in endpoints:
		Guns.tracer(self, origin, finish, Guns.DATA[id].tracer)
	for index in impacts.size():
		Guns.impact(self, impacts[index], normals[index] if index < normals.size() else Vector3.UP,
				kinds[index] if index < kinds.size() else 0, index == 0)
	if mine and hurt:
		_show_hitmarker()
