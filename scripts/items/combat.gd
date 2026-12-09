extends Node3D

const FULL_HEALTH := 100
const Guns := preload("res://scripts/items/guns.gd")
const Items := preload("res://scripts/items/items.gd")
const RagdollSkin := preload("res://scripts/props/ragdoll_skin.gd")
const Sfx := preload("res://scripts/audio/sfx.gd")
const Effects := preload("res://scripts/props/prop_effects.gd")

var players: Node3D
var props: Node3D
@onready var hud: CanvasLayer = %Hud
var health := {}
var equipment := {}
var _owned_items := {}
var _next_shot := {}
var _next_blast := {} # peer ID -> when their Admin Gun may burst again (msec)
var _next_puff := {} # peer ID -> when their spray may show another impact (msec)
@onready var _status: Label = %Status
@onready var _meter: ProgressBar = %Meter
@onready var _downed: Label = %Downed
@onready var _flash: ColorRect = %Flash
var _flash_tween: Tween
@onready var _ammo: Label = %Ammo
@onready var _hitmarker: Label = %Hitmarker
var _hitmarker_tween: Tween


func _ready() -> void:
	hud.hide()
	# The pilot's readout is wider and taller than a gun's: let it grow away from the corner it sits in.
	_ammo.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_ammo.grow_vertical = Control.GROW_DIRECTION_BEGIN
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
	_next_blast.erase(peer_id)
	_next_puff.erase(peer_id)


func reset() -> void:
	health.clear()
	equipment.clear()
	_owned_items.clear()
	_next_shot.clear()
	_next_blast.clear()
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


# `id` is what goes in their hands: a gun, or one of the Multi-Tool's modes.
func _equip_as_host(peer_id: int, id: String) -> void:
	if not id.is_empty() and (Guns.held(id).is_empty() or not _owned_items.get(peer_id, []).has(Items.item_of(id))):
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
	if Items.item_of(equipment.get(peer_id, "")) == id:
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
	if capacity <= 0: # never runs dry
		_ammo.text = "%s\nUnlimited" % gun_name
		_ammo.modulate = Color.WHITE
		return
	var state := "Reloading" if reloading else ("Empty, press R" if rounds == 0 else gun_name)
	_ammo.text = "%s\n%d / %d" % [state, rounds, capacity]
	_ammo.modulate = Color("#ee7861") if rounds == 0 and not reloading else Color.WHITE


# While you drive, the same corner shows the gear, the rev counter and the speed.
func show_dash(gear: int, revs: float, speed: float) -> void:
	_ammo.visible = true
	_ammo.modulate = Color.WHITE
	_ammo.text = "%s   %d rpm\n%d km/h" % ["R" if gear < 0 else "N" if gear == 0 else str(gear), int(snappedf(revs, 100.0)), int(round(speed * 3.6))]


# While you fly: airspeed, height and climb; the engine, the throttle lever and the flaps; and
# a warning when the wing is about to stop lifting.
func show_flight(dash: Dictionary, lever: float) -> void:
	_ammo.visible = true
	if dash.has("jet"):
		_ammo.modulate = Color.WHITE
		var wheels := "gear down" if dash.gear > 0.995 else "" if dash.gear < 0.005 else "gear moving"
		var slowing := "brakes" if dash.brake and dash.grounded else "speed brakes" if dash.panels > 0.5 else ""
		_ammo.text = "%d km/h   Mach %.2f   %d m   %+d m/s\n%.1f g   %s%s%s" % [int(round(dash.airspeed * 3.6)), dash.mach, int(round(dash.height)),
				int(round(dash.climb)), dash.load, "AFTERBURNER" if dash.burn > 0.05 else "power %d%%" % int(round(dash.power * 100.0)),
				"   " + wheels if wheels != "" else "", "\n" + slowing if slowing != "" else ""]
		return
	var stalling: bool = dash.stall > 0.25 and not dash.grounded
	_ammo.modulate = Color("#ee7861") if stalling else Color.WHITE
	var flaps := int(round(dash.flap))
	_ammo.text = "%d km/h   %d m   %+.1f m/s\n%d rpm   throttle %d%%%s%s" % [int(round(dash.airspeed * 3.6)), int(round(dash.height)),
			snappedf(dash.climb, 0.1) + 0.0, int(snappedf(dash.rpm, 10.0)), int(round(lever * 100.0)),
			"   flaps %d" % flaps if flaps > 0 else "", "\nSTALL" if stalling else "\nbrakes" if dash.brake and dash.grounded else ""]


func _show_hitmarker(headshot: bool) -> void:
	if _hitmarker_tween:
		_hitmarker_tween.kill()
	_hitmarker.modulate = Color("#ff5a48") if headshot else Color.WHITE
	_hitmarker_tween = create_tween()
	_hitmarker_tween.tween_interval(0.05)
	_hitmarker_tween.tween_property(_hitmarker, "modulate:a", 0.0, 0.18)


# A shot leaves the muzzle (`origin`) along `direction`. The shooter has already added
# its own aim error and recoil; the host checks the muzzle is really where a gun could be.
func fire(origin: Vector3, direction: Vector3) -> void:
	if multiplayer.is_server():
		_fire_as_host(1, origin, direction)
	else:
		_ask_fire.rpc_id(1, origin, direction)


@rpc("any_peer", "call_remote", "reliable")
func _ask_fire(origin: Vector3, direction: Vector3) -> void:
	if multiplayer.is_server():
		_fire_as_host(multiplayer.get_remote_sender_id(), origin, direction)


# One tick of the Admin Gun: `rounds` bullets at once. `explosive` (right click) also
# bursts like a small bomb where the volley lands.
func spray(origin: Vector3, direction: Vector3, rounds: int, explosive: bool) -> void:
	if multiplayer.is_server():
		_fire_as_host(1, origin, direction, rounds, explosive)
	else:
		_ask_spray.rpc_id(1, origin, direction, rounds, explosive)


@rpc("any_peer", "call_remote", "unreliable")
func _ask_spray(origin: Vector3, direction: Vector3, rounds: int, explosive: bool) -> void:
	if multiplayer.is_server():
		_fire_as_host(multiplayer.get_remote_sender_id(), origin, direction, rounds, explosive)


# Where the bullets start: the muzzle the shooter reported, if a gun held by this player
# could be there and nothing solid is between it and their eye. Otherwise the eye.
func _muzzle_as_host(player: CharacterBody3D, origin: Vector3) -> Vector3:
	var eye: Vector3 = player.gun_eye()
	if not origin.is_finite() or origin.distance_to(eye) > 3.0:
		return eye
	var query := PhysicsRayQueryParameters3D.create(eye, origin, player.collision_mask, [player.get_rid()])
	return eye if not get_world_3d().direct_space_state.intersect_ray(query).is_empty() else origin


# How much a hit counts: the head takes more, and for some guns the legs take less.
# Returns [damage multiplier, hit the head].
func _hit_zone(actor: CharacterBody3D, travel: Vector3, finish: Vector3, spec: Dictionary) -> Array:
	var feet := actor.global_position.y
	var head: Vector3 = actor.head_point() if actor.has_method("head_point") else actor.global_position + Vector3.UP * 1.62
	# The bullet stops on the body's capsule; carry it on a little and see how near the head it passes.
	var along := clampf((head - finish).dot(travel), 0.0, 0.6)
	if (finish + travel * along).distance_to(head) < 0.155:
		return [float(spec.get("head", 2.0)), true]
	if finish.y - feet < (head.y - feet) * 0.46:
		return [float(spec.get("legs", 1.0)), false]
	return [1.0, false]


# Shotguns spread their pellets around `direction` here, and so does a spray. Hits push
# props, hurt bots (and players when the session allows it).
func _fire_as_host(peer_id: int, origin: Vector3, direction: Vector3, rounds := 1, explosive := false) -> void:
	var id: String = equipment.get(peer_id, "")
	var player := players.get_node_or_null(str(peer_id)) as CharacterBody3D
	var now := Time.get_ticks_msec()
	if not Guns.DATA.has(id) or player == null or player.health == 0 or player.vclip or not direction.is_finite() or not direction.is_normalized():
		return
	if now < int(_next_shot.get(peer_id, 0)) or not props.seat_of_player(peer_id).is_empty():
		return
	var spec: Dictionary = Guns.DATA[id]
	var spraying := spec.has("rate")
	_next_shot[peer_id] = now + int(spec.wait) - (0 if spraying else 15) # Allow packet jitter without changing the firing cadence.
	var bullets: int = clampi(rounds, 1, 8) if spraying else int(spec.pellets)
	var scatter: float = float(spec.hip_spread) if spraying else float(spec.choke)
	var start := _muzzle_as_host(player, origin)
	var side := direction.cross(Vector3.UP).normalized() if absf(direction.y) < 0.99 else Vector3.RIGHT
	var up := side.cross(direction).normalized()
	var endpoints := PackedVector3Array()
	var impacts := PackedVector3Array()
	var normals := PackedVector3Array()
	var kinds := PackedByteArray()
	var damage_by_actor := {}
	var headshot := false
	var landed := false # the volley hit something
	var landed_at := Vector3.ZERO
	var space := get_world_3d().direct_space_state
	for index: int in bullets:
		var travel := direction
		if scatter > 0.0:
			var offset := Vector2.from_angle(randf() * TAU) * sqrt(randf()) * scatter
			travel = (direction + side * offset.x + up * offset.y).normalized()
		var finish: Vector3 = start + travel * Guns.reach(start, travel, float(spec.distance))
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
				props.shot_as_host(prop, finish)
			elif body is CharacterBody3D:
				kind = Guns.Surface.ACTOR
				var actor := body as CharacterBody3D
				if actor.is_in_group(&"sparring_bots") or props.session_rules.pvp:
					var zone := _hit_zone(actor, travel, finish, spec)
					headshot = headshot or zone[1]
					damage_by_actor[actor] = int(damage_by_actor.get(actor, 0)) + roundi(float(spec.damage) * float(zone[0]))
			if not landed:
				landed = true
				landed_at = finish + hit.normal * 0.15
			# A spray shows an impact about twenty times a second: nobody can tell 200 puffs,
			# holes and cracks a second apart.
			if not spraying or (impacts.is_empty() and now >= int(_next_puff.get(peer_id, 0))):
				if spraying:
					_next_puff[peer_id] = now + 45
				impacts.append(finish)
				normals.append(hit.normal)
				kinds.append(kind)
		endpoints.append(finish)
	var hurt := 0
	for actor: CharacterBody3D in damage_by_actor:
		if damage(actor, damage_by_actor[actor], direction * (1.2 if bullets > 1 and not spraying else 0.65)):
			hurt = 2 if headshot else 1
	if explosive and spec.has("blast") and landed and now >= int(_next_blast.get(peer_id, 0)):
		_next_blast[peer_id] = now + int(spec.blast_wait)
		props.blast_as_host(landed_at, spec.blast, 0.7, peer_id)
	_show_shot.rpc(peer_id, id, start, endpoints, impacts, normals, kinds, hurt)


@rpc("authority", "call_local", "unreliable")
func _show_shot(peer_id: int, id: String, start: Vector3, endpoints: PackedVector3Array, impacts: PackedVector3Array,
		normals: PackedVector3Array, kinds: PackedByteArray, hurt: int) -> void:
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
	if mine and hurt > 0:
		_show_hitmarker(hurt > 1)
