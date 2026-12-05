extends Node3D

signal model_import_result(error: String)
signal avatar_import_result(error: String)
signal avatar_changed(peer_id: int, asset: Dictionary)
signal model_cached(model_id: String, label: String)
signal model_cache_cleared
signal model_download(id: String, label: String, loaded: int, total: int)
signal prop_frozen(prop_name: String, holder: int)
signal tool_received(tool_id: String) # the host handed us a tool we picked up (E)

const Car := preload("res://car.gd")
const Items := preload("res://items.gd")
const Donut := preload("res://donut.gd")
const Furniture := preload("res://furniture_props.gd")
const Sfx := preload("res://sfx.gd")
const PropEffects := preload("res://prop_effects.gd")
const Obj := preload("res://obj_model.gd")
const Avatar := preload("res://avatar_model.gd")
const ResizeTool := preload("res://resize_tool.gd")
const SparringBot := preload("res://sparring_bot.gd")
const PropModels := preload("res://prop_models.gd")
const RagdollSkin := preload("res://ragdoll_skin.gd")
const Player := preload("res://player.gd")
const CORPSE_PREFIX := "corpse_" # a knocked-out player's ragdoll is the kind corpse_<peer ID>
const MODEL_CHUNK := 12 * 1024
const MODEL_CHUNKS_PER_TICK := 4
const MODEL_IDLE_TIMEOUT := 30000

## Physics objects you can spawn (Q menu) and grab (left mouse): crates, balls
## and a ragdoll dummy.
##
## How it works in multiplayer: the HOST runs the real physics for every prop.
## Everyone else gets copies that just follow the positions the host sends
## (20 times a second). When a guest spawns or grabs something, their game asks
## the host to do it. That way both screens always agree.

const KINDS := ["ragdoll", "crate", "ball", "resize_cube", "donut", "bomb", "sparring_bot"]
const INJURY_SPEED := 6.5
const PROP_GRAVITY_SCALE := 1.28
const IMPACT_SPEED := 3.0 # sudden speed loss (m/s in one physics frame) that makes a thud
const WELD_RANGE := 20.0
const BOMB_TRIGGER := 7.0 # sudden speed change (m/s in one physics frame) that sets a bomb off
const BOMB_ARM_TIME := 1000 # ms after spawning before a bomb can go off
const BLAST_RADIUS := 12.0
const BLAST_SPEED := 40.0 # how fast things right next to a bomb get thrown (m/s); less farther out
const SYNC_INTERVAL := 1.0 / 20.0
const POSE_REFRESH_FRAMES := 20
const POSE_PACKET_BYTES := 1180
const FOLLOW_SMOOTHING := 22.0 # how quickly copies glide to the host's positions

# Grab feel
const GRAB_STRENGTH := 17.0 # how hard the held point is pulled toward the crosshair
const GRAB_MAX_SPEED := 32.0
const GRAB_ROTATION_SPEED := 12.0
const GRAB_TIMEOUT := 0.5 # stop pulling while updates are missing
const MAX_PUSH_SPEED := 40.0 # fastest the Launcher can throw something (m/s)

var session_rules := preload("res://session_rules.gd").DEFAULTS.duplicate()
var combat: Node3D
var models := PropModels.new() # scanned prop meshes, shapes and materials, loaded when first spawned

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")

var _outgoing_upload := PackedByteArray()
var _outgoing_offset := 0
var _outgoing_avatar := false
var _outgoing_models := {}
var _peer_models := {}
var _model_cache := {}
var _model_uploads := {}
var _model_upload_times := {}
var _model_downloads := {}
var _avatar_models := {}
var _welds := {} # ordered prop-name pair -> joint on the host, null on guests
var _next_id := 1
var _sync_timer := 0.0
var _pose_frame := 0
var _sent_poses := {}
var _received_pose_frames := {}
var _grabs := {} # authoritative grabs, by peer ID
var _grab_serial := 0
var _targets := {} # (guests only) body -> [position, rotation] received from the host
var _occupants := {} # seat prop name -> peer ID, kept on every computer
var _drive_inputs := {} # (host only) car prop name -> [throttle, steer, brake, age]


func _ready() -> void:
	multiplayer.peer_disconnected.connect(func(peer_id: int) -> void:
		_grabs.erase(peer_id)
		if _model_uploads.has(peer_id):
			var upload: Dictionary = _model_uploads[peer_id]
			model_download.emit("upload_%d" % peer_id, upload.label, -1, upload.total)
		_model_uploads.erase(peer_id)
		_model_upload_times.erase(peer_id)
		_outgoing_models.erase(peer_id)
		_peer_models.erase(peer_id)
		_avatar_models.erase(peer_id)
		_prune_avatar_assets()
		if multiplayer.is_server():
			remove_player_body(peer_id)
			_exit_seat_as_host(peer_id)
	)


func _is_known_kind(kind: String) -> bool:
	return (KINDS.has(kind) or kind in ["car", "bot_ragdoll"] or Furniture.ITEMS.has(kind) or PropModels.DATA.has(kind)
			or Items.pickup_kinds().has(kind)
			or (kind.begins_with(CORPSE_PREFIX) and kind.trim_prefix(CORPSE_PREFIX).is_valid_int()))


func kind_of(prop_name: String) -> String:
	var prop := get_node_or_null(prop_name)
	return prop.get_meta("kind", "") if prop else ""


# ---------------------------------------------------------------------------
# Seats and driving
# ---------------------------------------------------------------------------

func seat_of_player(peer_id: int) -> String:
	var seat: Variant = _occupants.find_key(peer_id)
	return "" if seat == null else str(seat)


func car_chassis(car: String) -> RigidBody3D:
	var bodies := _bodies_of(get_node_or_null(car)) if has_node(car) else []
	return bodies[0] if bodies.size() > 0 else null


func request_enter_seat(seat: String) -> void:
	if multiplayer.is_server():
		_enter_seat_as_host(1, seat)
	else:
		_ask_host_to_enter.rpc_id(1, seat)


func request_exit_seat() -> void:
	if multiplayer.is_server():
		_exit_seat_as_host(1)
	else:
		_ask_host_to_exit.rpc_id(1)


# The driver calls this every physics frame while seated.
func send_drive_input(car: String, throttle: float, steer: float, brake: bool) -> void:
	if multiplayer.is_server():
		_set_drive_input(1, car, throttle, steer, brake)
	else:
		_drive_input.rpc_id(1, car, throttle, steer, brake)


@rpc("any_peer", "call_remote", "reliable")
func _ask_host_to_enter(seat: String) -> void:
	if multiplayer.is_server():
		_enter_seat_as_host(multiplayer.get_remote_sender_id(), seat)


@rpc("any_peer", "call_remote", "reliable")
func _ask_host_to_exit() -> void:
	if multiplayer.is_server():
		_exit_seat_as_host(multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _drive_input(car: String, throttle: float, steer: float, brake: bool) -> void:
	if multiplayer.is_server():
		_set_drive_input(multiplayer.get_remote_sender_id(), car, throttle, steer, brake)


func _enter_seat_as_host(peer_id: int, seat: String) -> void:
	if not _valid_prop_name(seat) or _occupants.has(seat) or seat_of_player(peer_id) != "":
		return
	var kind := kind_of(seat)
	if kind != "car" and not Furniture.ITEMS.has(kind):
		return
	var player = get_node_or_null("../Players/%d" % peer_id)
	var body := get_prop_body(seat, 0)
	if not player or player.health == 0 or not body:
		return
	var distance := body.global_position.distance_to(player.global_position + Vector3.UP)
	# The player's ray can hit the bumper well before it reaches the chassis center.
	if not is_finite(distance) or distance > player.INTERACT_RANGE + (2.5 if kind == "car" else 0.75):
		return
	if kind != "car" and body.global_basis.y.dot(Vector3.UP) < 0.65:
		return
	_grabs.erase(peer_id)
	_set_seat_as_host(seat, peer_id)


func _exit_seat_as_host(peer_id: int) -> void:
	var seat := seat_of_player(peer_id)
	if seat != "":
		_set_seat_as_host(seat, 0)


func release_player(peer_id: int) -> void:
	_grabs.erase(peer_id)
	_exit_seat_as_host(peer_id)


func _set_drive_input(peer_id: int, car: String, throttle: float, steer: float, brake: bool) -> void:
	if _occupants.get(car, 0) != peer_id or kind_of(car) != "car" or not is_finite(throttle) or not is_finite(steer):
		return
	_drive_inputs[car] = [clampf(throttle, -1.0, 1.0), clampf(steer, -1.0, 1.0), brake, 0.0]


func _set_seat_as_host(seat: String, peer_id: int) -> void:
	_drive_inputs.erase(seat)
	_set_seat_occupant.rpc(seat, peer_id)


@rpc("authority", "call_local", "reliable")
func _set_seat_occupant(seat: String, peer_id: int) -> void:
	if peer_id == 0:
		_occupants.erase(seat)
	else:
		_occupants[seat] = peer_id


# Host only: run every car's motors. Nobody driving = handbrake on.
func _drive_cars(delta: float) -> void:
	for prop in get_children():
		if prop.get_meta("kind", "") != "car":
			continue
		var input: Array = _drive_inputs.get(prop.name, [0.0, 0.0, true, 0.0])
		input[3] += delta
		if input[3] > 0.3: # driver stopped sending (lag or left): stop the car
			input = [0.0, 0.0, true, input[3]]
		if _drive_inputs.has(prop.name):
			_drive_inputs[prop.name] = input
		Car.apply_drive(prop, input[0], input[1], input[2], not _occupants.has(prop.name), delta)


# ---------------------------------------------------------------------------
# Picking up tools (E) - see items.gd
# ---------------------------------------------------------------------------

func request_pickup(prop_name: String) -> void:
	if multiplayer.is_server():
		_pickup_as_host(1, prop_name)
	else:
		_ask_host_to_pickup.rpc_id(1, prop_name)


@rpc("any_peer", "call_remote", "reliable")
func _ask_host_to_pickup(prop_name: String) -> void:
	if multiplayer.is_server():
		_pickup_as_host(multiplayer.get_remote_sender_id(), prop_name)


func _pickup_as_host(peer_id: int, prop_name: String) -> void:
	var tool_id := Items.tool_of_pickup(kind_of(prop_name))
	if tool_id.is_empty():
		return
	var player := combat.players.get_node_or_null(str(peer_id)) as Node3D
	var pickup := get_prop_body(prop_name, 0)
	if not player or not pickup or pickup.global_position.distance_to(player.global_position + Vector3.UP) > player.INTERACT_RANGE + 0.6:
		return
	if not combat.grant_item(peer_id, tool_id):
		return
	_remove_as_host(prop_name) # first come, first served
	if peer_id == 1:
		tool_received.emit(tool_id)
	else:
		_give_tool.rpc_id(peer_id, tool_id)


@rpc("authority", "call_remote", "reliable")
func _give_tool(tool_id: String) -> void:
	tool_received.emit(tool_id)


# Host only, when a game starts.
func spawn_starting_props(offset := Vector3.ZERO) -> void:
	request_spawn("car", Transform3D(Basis(Vector3.UP, PI * 0.75), Vector3(9.0, 0.05, 9.0) + offset))
	request_spawn("donut", Transform3D(Basis(), Vector3(-6.0, 0.05, 6.0) + offset))


# ---------------------------------------------------------------------------
# Spawning and removing
# ---------------------------------------------------------------------------

func can_spawn(peer_id: int) -> bool:
	return peer_id == 1 or session_rules.guest_spawn


func can_clear(peer_id: int) -> bool:
	return peer_id == 1 or session_rules.guest_clear


func request_spawn(kind: String, where: Transform3D, bomb_settings := Vector2.ZERO) -> void:
	if multiplayer.is_server():
		_spawn_as_host(kind, where, 1, bomb_settings)
	else:
		_ask_host_to_spawn.rpc_id(1, kind, where, bomb_settings)


func request_import(data: PackedByteArray, options: Dictionary, where: Transform3D) -> void:
	var avatar := _is_avatar(options)
	if multiplayer.is_server():
		_report_import(_import_as_host(data, options, where, 1), avatar)
		return
	if data.is_empty() or (not avatar and data.size() > Obj.MAX_BYTES):
		_report_import(Avatar.FILE_ERROR if avatar else Obj.FILE_SIZE_ERROR, avatar)
		return
	if not _outgoing_upload.is_empty():
		_report_import("Another model is still uploading.", avatar)
		return
	_outgoing_upload = data.duplicate()
	_outgoing_offset = 0
	_outgoing_avatar = avatar
	_begin_model_upload.rpc_id(1, data.size(), options, where)


func request_avatar(data: PackedByteArray, label: String, turn: int) -> void:
	request_import(data, {"avatar": true, "label": label, "turn": turn}, Transform3D.IDENTITY)


func request_default_avatar() -> void:
	if multiplayer.is_server():
		_select_avatar(1, "")
	else:
		_ask_default_avatar.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func _ask_default_avatar() -> void:
	if multiplayer.is_server():
		_select_avatar(multiplayer.get_remote_sender_id(), "")


func avatar_for(peer_id: int) -> Dictionary:
	return _model_cache.get(_avatar_models.get(peer_id, ""), {})


func _report_import(error: String, avatar: bool) -> void:
	if avatar:
		avatar_import_result.emit(error)
	else:
		model_import_result.emit(error)


@rpc("any_peer", "call_remote", "reliable")
func _begin_model_upload(total: int, options: Dictionary, where: Transform3D) -> void:
	if not multiplayer.is_server():
		return
	var peer_id := multiplayer.get_remote_sender_id()
	var now := Time.get_ticks_msec()
	if _model_uploads.has(peer_id) or now < int(_model_upload_times.get(peer_id, 0)):
		_model_import_reply.rpc_id(peer_id, "Wait a moment before importing another model.")
		return
	_model_upload_times[peer_id] = now + 700
	var error := _import_error(total, options, where, peer_id)
	if not error.is_empty():
		_model_import_reply.rpc_id(peer_id, error)
		return
	var label := Obj.file_label(options.label)
	_model_uploads[peer_id] = {"total": total, "options": options, "where": where, "data": PackedByteArray(), "label": label, "expires": now + MODEL_IDLE_TIMEOUT}
	model_download.emit("upload_%d" % peer_id, label, 0, total)


@rpc("any_peer", "call_remote", "reliable")
func _upload_model_chunk(chunk: PackedByteArray) -> void:
	if not multiplayer.is_server():
		return
	var peer_id := multiplayer.get_remote_sender_id()
	if not _model_uploads.has(peer_id):
		return
	var upload: Dictionary = _model_uploads[peer_id]
	var data: PackedByteArray = upload.data
	var id := "upload_%d" % peer_id
	if not _append_model_chunk(data, chunk, upload.total):
		_model_uploads.erase(peer_id)
		model_download.emit(id, upload.label, -1, upload.total)
		_model_import_reply.rpc_id(peer_id, "Invalid model transfer.")
		return
	upload.data = data
	upload.expires = Time.get_ticks_msec() + MODEL_IDLE_TIMEOUT
	if data.size() < upload.total:
		model_download.emit(id, upload.label, data.size(), upload.total)
		return
	_model_uploads.erase(peer_id)
	var error := _import_as_host(data, upload.options, upload.where, peer_id)
	model_download.emit(id, upload.label, data.size() if error.is_empty() else -1, upload.total)
	_model_import_reply.rpc_id(peer_id, error)


@rpc("authority", "call_remote", "reliable")
func _model_import_reply(error: String) -> void:
	_outgoing_upload = PackedByteArray()
	_report_import(error, _outgoing_avatar)


func _append_model_chunk(data: PackedByteArray, chunk: PackedByteArray, total: int) -> bool:
	if chunk.is_empty() or chunk.size() != mini(MODEL_CHUNK, total - data.size()):
		return false
	data.append_array(chunk)
	return true


func _import_error(total: int, options: Dictionary, where: Transform3D, peer_id: int) -> String:
	if _is_avatar(options):
		if not _valid_model_options(options) or total <= 0:
			return Avatar.FILE_ERROR
		return "" if get_node_or_null("../Players/%d" % peer_id) else "Join a match before sharing a player model."
	if not can_spawn(peer_id):
		return "Only the host can import or spawn props in this match."
	if total <= 0 or total > Obj.MAX_BYTES:
		return Obj.FILE_SIZE_ERROR
	if not _valid_model_options(options):
		return "The size or physics values are out of range."
	var player := get_node_or_null("../Players/%d" % peer_id) as Node3D
	if not player or not where.is_finite() or player.global_position.distance_to(where.origin) > 23.0:
		return "Choose a spawn point closer to your player."
	return ""


func _valid_model_options(options: Dictionary) -> bool:
	if _is_avatar(options):
		return options.get("label") is String and options.get("turn") is int and options.turn in [0, 1, 2, 3]
	if not options.get("label") is String or not options.get("size") is Vector3 or not options.get("physics") is Vector3:
		return false
	if not options.get("convex") is bool or not options.get("frozen") is bool:
		return false
	var dimensions: Vector3 = options.size
	var values: Vector3 = options.physics
	return dimensions.is_finite() and dimensions[dimensions.min_axis_index()] >= Obj.MIN_DIMENSION - 0.000001 \
			and values.is_finite() and values.x > 0.0 \
			and values.y >= 0.0 and values.y <= 1.0 and values.z >= 0.0 and values.z <= 1.0


func _import_as_host(data: PackedByteArray, options: Dictionary, where: Transform3D, creator: int) -> String:
	var error := _import_error(data.size(), options, where, creator)
	if not error.is_empty():
		return error
	var avatar := _is_avatar(options)
	var clean := {"label": Obj.file_label(options.label)}
	if avatar:
		clean.merge({"avatar": true, "turn": options.turn})
	else:
		data = Obj.geometry_bytes(data)
		clean.merge({"size": options.size, "physics": options.physics, "convex": options.convex, "frozen": options.frozen})
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(data)
	hash.update(var_to_bytes(clean))
	var model_id := hash.finish().hex_encode()
	if not _model_cache.has(model_id):
		error = _cache_model(model_id, data, clean)
		if not error.is_empty():
			return error
	if avatar:
		_select_avatar(creator, model_id)
	else:
		_spawn_cached_model(model_id, where, creator)
	return ""


func _cache_model(model_id: String, data: PackedByteArray, options: Dictionary) -> String:
	if _is_avatar(options):
		var rig := Avatar.parse(data)
		if rig.has("error"):
			return rig.error
		_model_cache[model_id] = {"data": data, "options": options, "rig": rig}
		return ""
	var model := Obj.parse(data)
	if model.has("error"):
		return model.error
	_model_cache[model_id] = {
		"data": data, "options": options,
		"mesh": Obj.make_mesh(model, options.size),
		"shape": Obj.make_shape(model, options.size, options.convex),
	}
	model_cached.emit(model_id, options.label)
	return ""


func _is_avatar(options: Dictionary) -> bool:
	return options.get("avatar") is bool and options.avatar


func _select_avatar(peer_id: int, model_id: String) -> void:
	if _avatar_models.get(peer_id, "") == model_id:
		return
	_apply_avatar(peer_id, model_id)
	for remote_id: int in multiplayer.get_peers():
		if model_id.is_empty():
			_apply_avatar.rpc_id(remote_id, peer_id, model_id)
		else:
			_queue_model_for(remote_id, model_id)
			_outgoing_models.get_or_add(remote_id, []).append({"avatar_peer": peer_id, "avatar_id": model_id})
	_prune_avatar_assets()


@rpc("authority", "call_remote", "reliable")
func _apply_avatar(peer_id: int, model_id: String) -> void:
	if model_id.is_empty():
		_avatar_models.erase(peer_id)
	elif _model_cache.has(model_id) and _is_avatar(_model_cache[model_id].options):
		_avatar_models[peer_id] = model_id
	else:
		return
	avatar_changed.emit(peer_id, avatar_for(peer_id))
	_prune_avatar_assets()


func _prune_avatar_assets() -> void:
	if not multiplayer.is_server():
		return
	var selected := _avatar_models.values()
	for id: String in _model_cache.keys():
		if not _is_avatar(_model_cache[id].options) or id in selected:
			continue
		var queued := false
		for queue: Array in _outgoing_models.values():
			for job: Dictionary in queue:
				if job.get("model") == id:
					queued = true
					break
		if not queued:
			_model_cache.erase(id)
			for peer: int in _peer_models:
				if _peer_models[peer].erase(id):
					_purge_avatar_copy.rpc_id(peer, id)


@rpc("authority", "call_remote", "reliable")
func _purge_avatar_copy(model_id: String) -> void:
	if _model_cache.has(model_id) and _is_avatar(_model_cache[model_id].options):
		_model_cache.erase(model_id)


func request_cached_model(model_id: String, where: Transform3D) -> void:
	if multiplayer.is_server():
		_spawn_cached_model(model_id, where, 1)
	else:
		_ask_host_for_cached_model.rpc_id(1, model_id, where)


@rpc("any_peer", "call_remote", "reliable")
func _ask_host_for_cached_model(model_id: String, where: Transform3D) -> void:
	if multiplayer.is_server():
		_spawn_cached_model(model_id, where, multiplayer.get_remote_sender_id())


func _spawn_cached_model(model_id: String, where: Transform3D, creator: int) -> void:
	if not _model_cache.has(model_id):
		return
	var asset: Dictionary = _model_cache[model_id]
	if _is_avatar(asset.options) or not _import_error(asset.data.size(), asset.options, where, creator).is_empty():
		return
	var prop_name := "prop_%d" % _next_id
	_next_id += 1
	var facing := Basis(Vector3.UP, atan2(where.basis.z.x, where.basis.z.z))
	_create(prop_name, "obj", Transform3D(facing, where.origin), true, asset, asset.options)
	var prop := get_node(prop_name)
	prop.set_meta("creator", creator)
	prop.set_meta("model_id", model_id)
	for id in multiplayer.get_peers():
		_queue_model_for(id, model_id)
		_outgoing_models.get_or_add(id, []).append({"prop": prop_name})


func _queue_model_for(peer_id: int, model_id: String) -> void:
	var models: Dictionary = _peer_models.get_or_add(peer_id, {})
	if models.has(model_id):
		return
	models[model_id] = true
	_outgoing_models.get_or_add(peer_id, []).append({"model": model_id, "offset": 0})


func _send_model_chunks() -> void:
	if not multiplayer.is_server():
		for i in MODEL_CHUNKS_PER_TICK:
			if _outgoing_offset >= _outgoing_upload.size():
				break
			_upload_model_chunk.rpc_id(1, _outgoing_upload.slice(_outgoing_offset, _outgoing_offset + MODEL_CHUNK))
			_outgoing_offset += MODEL_CHUNK
		return
	var completed := false
	for peer_id in _outgoing_models.keys():
		var queue: Array = _outgoing_models[peer_id]
		for i in MODEL_CHUNKS_PER_TICK:
			if queue.is_empty():
				break
			var job: Dictionary = queue.front()
			if job.has("avatar_peer"):
				if _avatar_models.get(job.avatar_peer) == job.avatar_id:
					_apply_avatar.rpc_id(peer_id, job.avatar_peer, job.avatar_id)
				queue.pop_front()
				continue
			if job.has("prop"):
				var prop := get_node_or_null(job.prop)
				if prop:
					_spawn_model_copy.rpc_id(peer_id, job.prop, prop.get_meta("model_id"), _capture_prop_pose(prop))
				queue.pop_front()
				continue
			var asset: Dictionary = _model_cache[job.model]
			var data: PackedByteArray = asset.data
			if job.offset == 0:
				_begin_model_download.rpc_id(peer_id, job.model, data.size(), asset.options)
			_download_model_chunk.rpc_id(peer_id, job.model, data.slice(job.offset, job.offset + MODEL_CHUNK))
			job.offset += MODEL_CHUNK
			if job.offset >= data.size():
				queue.pop_front()
				completed = true
		if queue.is_empty():
			_outgoing_models.erase(peer_id)
	if completed:
		_prune_avatar_assets()


@rpc("authority", "call_remote", "reliable")
func _begin_model_download(model_id: String, total: int, options: Dictionary) -> void:
	if _model_cache.has(model_id) or not _valid_model_options(options) or total <= 0:
		return
	if not _is_avatar(options) and total > Obj.MAX_BYTES:
		return
	_model_downloads[model_id] = {"total": total, "options": options, "data": PackedByteArray()}
	model_download.emit(model_id, options.label, 0, total)


@rpc("authority", "call_remote", "reliable")
func _download_model_chunk(model_id: String, chunk: PackedByteArray) -> void:
	if not _model_downloads.has(model_id):
		return
	var download: Dictionary = _model_downloads[model_id]
	var data: PackedByteArray = download.data
	var options: Dictionary = download.options
	if not _append_model_chunk(data, chunk, download.total):
		_model_downloads.erase(model_id)
		model_download.emit(model_id, options.label, -1, download.total)
		return
	download.data = data
	if data.size() < download.total:
		model_download.emit(model_id, options.label, data.size(), download.total)
		return
	_model_downloads.erase(model_id)
	var error := _cache_model(model_id, data, options)
	model_download.emit(model_id, options.label, data.size() if error.is_empty() else -1, download.total)


@rpc("authority", "call_remote", "reliable")
func _spawn_model_copy(prop_name: String, model_id: String, pose: Array) -> void:
	if not _valid_prop_name(prop_name) or has_node(prop_name) or pose.size() != 2 or not _model_cache.has(model_id):
		return
	var asset: Dictionary = _model_cache[model_id]
	_create(prop_name, "obj", Transform3D.IDENTITY, false, asset, asset.options)
	_update_prop_pose(get_node(prop_name), pose)


func can_weld(prop_name: String) -> bool:
	var kind := kind_of(prop_name)
	return ((kind in ["crate", "resize_cube", "ball", "donut", "obj"] or Furniture.ITEMS.has(kind) or PropModels.DATA.has(kind))
			and is_instance_valid(get_prop_body(prop_name, 0)))


func request_weld(a: String, b := "") -> void:
	if multiplayer.is_server():
		_weld_as_host(1, a, b)
	else:
		_ask_host_to_weld.rpc_id(1, a, b)


@rpc("any_peer", "call_remote", "reliable")
func _ask_host_to_weld(a: String, b: String) -> void:
	if multiplayer.is_server():
		_weld_as_host(multiplayer.get_remote_sender_id(), a, b)


func _weld_as_host(peer_id: int, a: String, b: String) -> void:
	var player := get_node_or_null("../Players/%d" % peer_id) as Node3D
	if not player or not _valid_prop_name(a) or not can_weld(a):
		return
	var body_a := get_prop_body(a, 0)
	if player.global_position.distance_to(body_a.global_position) > WELD_RANGE + 8.0:
		return
	if b.is_empty():
		_remove_welds_for(a)
		_set_copy_weld.rpc(a, "", false)
		return
	if not _valid_prop_name(b) or not can_weld(b) or b in _weld_group(a):
		return
	var body_b := get_prop_body(b, 0)
	if player.global_position.distance_to(body_b.global_position) > WELD_RANGE + 8.0:
		return
	var joint := Generic6DOFJoint3D.new()
	for axis in 3:
		for param in [Generic6DOFJoint3D.PARAM_LINEAR_LOWER_LIMIT, Generic6DOFJoint3D.PARAM_LINEAR_UPPER_LIMIT,
				Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT]:
			match axis:
				0: joint.set_param_x(param, 0.0)
				1: joint.set_param_y(param, 0.0)
				2: joint.set_param_z(param, 0.0)
	body_a.get_parent().add_child(joint)
	joint.global_position = (body_a.global_position + body_b.global_position) * 0.5
	joint.node_a = body_a.get_path()
	joint.node_b = body_b.get_path()
	_welds[[a, b]] = joint
	_set_copy_weld.rpc(a, b, true)
	_play_sound.rpc("weld", body_a.global_position.lerp(body_b.global_position, 0.5), 0.6)


@rpc("authority", "call_remote", "reliable")
func _set_copy_weld(a: String, b: String, linked: bool) -> void:
	if linked:
		_welds[[a, b]] = null
	else:
		_remove_welds_for(a)


func _valid_prop_name(prop_name: String) -> bool:
	return prop_name.begins_with("prop_") and prop_name.length() <= 16 and prop_name.substr(5).is_valid_int()


func _weld_group(prop_name: String) -> Array[String]:
	var group: Array[String] = [prop_name]
	var index := 0
	while index < group.size():
		var current := group[index]
		index += 1
		for pair: Array in _welds:
			if current in pair:
				var other: String = pair[1] if pair[0] == current else pair[0]
				if other not in group:
					group.append(other)
	return group


func _remove_welds_for(prop_name: String) -> void:
	for pair: Array in _welds.keys():
		if prop_name not in pair:
			continue
		var joint: Joint3D = _welds[pair]
		if is_instance_valid(joint):
			joint.get_parent().remove_child(joint)
			joint.queue_free()
		_welds.erase(pair)


func request_resize(prop_name: String, axis: int, side: int, size: float) -> void:
	if multiplayer.is_server():
		_resize_as_host(1, prop_name, axis, side, size)
	else:
		_ask_host_to_resize.rpc_id(1, prop_name, axis, side, size)


@rpc("any_peer", "call_remote", "reliable")
func _ask_host_to_resize(prop_name: String, axis: int, side: int, size: float) -> void:
	if multiplayer.is_server():
		_resize_as_host(multiplayer.get_remote_sender_id(), prop_name, axis, side, size)


func _resize_as_host(peer_id: int, prop_name: String, axis: int, side: int, size: float) -> void:
	if axis < 0 or axis > 2 or absi(side) != 1 or not is_finite(size) or kind_of(prop_name) != "resize_cube":
		return
	var body := get_prop_body(prop_name, 0)
	var player := get_parent().get_node_or_null("Players/%d" % peer_id) as Node3D
	if not player or not body:
		return
	var dimensions := _cube_size(body)
	var local_player := body.to_local(player.global_position)
	var half := dimensions * 0.5
	if local_player.distance_squared_to(local_player.clamp(-half, half)) > 26.0 * 26.0:
		return
	var next_size := maxf(size, ResizeTool.MIN_SIZE)
	if is_equal_approx(dimensions[axis], next_size):
		return
	var offset := body.global_basis[axis] * side * (next_size - dimensions[axis]) * 0.5
	dimensions[axis] = next_size
	var transform_before := body.global_transform
	transform_before.origin += offset
	if not dimensions.is_finite() or not transform_before.is_finite():
		return
	_set_cube_size(body, dimensions)
	body.global_transform = transform_before
	PhysicsServer3D.body_set_state(body.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, transform_before)
	body.reset_physics_interpolation()


func _cube_size(body: RigidBody3D) -> Vector3:
	return ((body.get_child(0) as CollisionShape3D).shape as BoxShape3D).size


func _set_cube_size(body: RigidBody3D, dimensions: Vector3) -> void:
	((body.get_child(0) as CollisionShape3D).shape as BoxShape3D).size = dimensions
	((body.get_child(1) as MeshInstance3D).mesh as BoxMesh).size = dimensions


func request_undo() -> void:
	if multiplayer.is_server():
		_undo_as_host(1)
	else:
		_ask_host_to_undo.rpc_id(1)


func request_clear() -> void:
	if multiplayer.is_server():
		_clear_as_host()
	else:
		_ask_host_to_clear.rpc_id(1)


func has_prop(prop_name: String) -> bool:
	return has_node(prop_name)


# Tools (see inventory.gd): these ask the host, who does it for everyone.

# Remover: delete one prop.
func request_remove(prop_name: String) -> void:
	if multiplayer.is_server():
		_remove_as_host(prop_name)
	else:
		_ask_host_to_remove.rpc_id(1, prop_name)


# Hands / Launcher: change how fast a prop is moving (every part of it, so ragdolls fly whole).
func request_push(prop_name: String, velocity_change: Vector3) -> void:
	if multiplayer.is_server():
		_push_as_host(prop_name, velocity_change)
	else:
		_ask_host_to_push.rpc_id(1, prop_name, velocity_change)


func get_prop_body(prop_name: String, part: int) -> RigidBody3D:
	var prop := get_node_or_null(prop_name)
	if not prop or prop.get_parent() != self:
		return null
	var bodies := _bodies_of(prop)
	return bodies[part] if part >= 0 and part < bodies.size() else null


@rpc("any_peer", "call_remote", "reliable")
func _ask_host_to_remove(prop_name: String) -> void:
	if multiplayer.is_server():
		_remove_as_host(prop_name)


@rpc("any_peer", "call_remote", "reliable")
func _ask_host_to_push(prop_name: String, velocity_change: Vector3) -> void:
	if multiplayer.is_server():
		_push_as_host(prop_name, velocity_change)


func _remove_as_host(prop_name: String) -> void:
	var prop := get_node_or_null(prop_name)
	if prop == null:
		return
	_sound_as_host("zap", prop, 0.7)
	_remove(prop)
	_remove_copy.rpc(prop_name)


func _push_as_host(prop_name: String, velocity_change: Vector3) -> void:
	var prop := get_node_or_null(prop_name)
	if prop == null:
		return
	if prop.get_meta("kind", "") == "sparring_bot":
		prop.get_node("Bot").stagger(velocity_change)
		return
	_set_frozen_as_host(prop_name, false)
	velocity_change = velocity_change.limit_length(MAX_PUSH_SPEED)
	_sound_as_host("whoosh", prop, velocity_change.length() / MAX_PUSH_SPEED)
	prop.set_meta("pushed_until", Time.get_ticks_msec() + 150) # a bomb goes off when it lands, not when thrown
	for body in _bodies_of(prop):
		body.sleeping = false
		body.apply_central_impulse(velocity_change * body.mass)


func _set_frozen_as_host(prop_name: String, frozen: bool) -> void:
	for member in _weld_group(prop_name):
		_set_body_frozen_as_host(member, frozen)


func _set_body_frozen_as_host(prop_name: String, frozen: bool) -> void:
	var prop := get_node_or_null(prop_name)
	if prop == null or prop.get_meta("frozen", false) == frozen:
		return
	prop.set_meta("frozen", frozen)
	for body: RigidBody3D in _bodies_of(prop):
		var pose := body.global_transform
		body.freeze = frozen
		if frozen:
			body.linear_velocity = Vector3.ZERO
			body.angular_velocity = Vector3.ZERO
			PhysicsServer3D.body_set_state(body.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, pose)
			body.reset_physics_interpolation()
	if frozen:
		for peer_id in _grabs.keys():
			if _grabs[peer_id]["prop"] == prop_name:
				_grabs.erase(peer_id)


@rpc("any_peer", "call_remote", "reliable")
func _ask_host_to_spawn(kind: String, where: Transform3D, bomb_settings: Vector2) -> void:
	if multiplayer.is_server():
		_spawn_as_host(kind, where, multiplayer.get_remote_sender_id(), bomb_settings)


@rpc("any_peer", "call_remote", "reliable")
func _ask_host_to_undo() -> void:
	if multiplayer.is_server():
		_undo_as_host(multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "reliable")
func _ask_host_to_clear() -> void:
	if multiplayer.is_server() and can_clear(multiplayer.get_remote_sender_id()):
		_clear_as_host()


func _spawn_as_host(kind: String, where: Transform3D, creator: int, bomb_settings := Vector2.ZERO) -> Node3D:
	if not can_spawn(creator):
		return null
	return _spawn_prop(kind, where, creator, bomb_settings)


# `stance` (RagdollSkin.capture) starts a ragdoll in the pose its character was in.
func _spawn_prop(kind: String, where: Transform3D, creator: int, bomb_settings := Vector2.ZERO,
		stance: Array[Transform3D] = []) -> Node3D:
	if not _is_known_kind(kind) or not where.is_finite():
		return null
	var prop_name := "prop_%d" % _next_id
	_next_id += 1
	_create(prop_name, kind, where, true)
	var prop := get_node(prop_name) as Node3D
	prop.set_meta("creator", creator)
	if not stance.is_empty() and prop.has_node("Skin"):
		prop.get_node("Skin").start_from(stance)
	var custom := Vector2.ZERO
	if kind == "bomb" and bomb_settings != Vector2.ZERO and bomb_settings.is_finite():
		custom = bomb_settings.max(Vector2.ZERO)
		prop.set_meta("bomb_settings", custom)
	_create_copy.rpc(prop_name, kind, where, _capture_prop_pose(prop), custom)
	return prop


func _undo_as_host(creator: int) -> void:
	for i in range(get_child_count() - 1, -1, -1):
		var prop := get_child(i)
		if prop.get_meta("creator", 0) == creator:
			_remove_as_host(prop.name)
			return


func _clear_as_host() -> void:
	_remove_all()
	_grabs.clear()
	_remove_all_copies.rpc()


# A new player joined: send them everything that already exists.
func send_everything_to(peer_id: int) -> void:
	for model_id: String in _model_cache:
		if not _is_avatar(_model_cache[model_id].options):
			_queue_model_for(peer_id, model_id)
	for wearer: int in _avatar_models:
		var model_id: String = _avatar_models[wearer]
		_queue_model_for(peer_id, model_id)
		_outgoing_models.get_or_add(peer_id, []).append({"avatar_peer": wearer, "avatar_id": model_id})
	for prop in get_children():
		if prop.get_meta("kind") == "obj":
			_outgoing_models.get_or_add(peer_id, []).append({"prop": String(prop.name)})
		else:
			_create_copy.rpc_id(peer_id, prop.name, prop.get_meta("kind"), prop.global_transform,
					_capture_prop_pose(prop), prop.get_meta("bomb_settings", Vector2.ZERO))
	for seat in _occupants:
		_set_seat_occupant.rpc_id(peer_id, seat, _occupants[seat])
	for pair: Array in _welds:
		_set_copy_weld.rpc_id(peer_id, pair[0], pair[1], true)


@rpc("authority", "call_remote", "reliable")
func _create_copy(prop_name: String, kind: String, where: Transform3D, pose: Array, bomb_settings: Vector2) -> void:
	if not has_node(prop_name):
		_create(prop_name, kind, where, false)
		var prop := get_node(prop_name)
		if kind == "bomb" and bomb_settings != Vector2.ZERO:
			prop.set_meta("bomb_settings", bomb_settings)
		_update_prop_pose(prop, pose)


@rpc("authority", "call_remote", "reliable")
func _remove_all_copies() -> void:
	_remove_all()


@rpc("authority", "call_remote", "reliable")
func _remove_copy(prop_name: String) -> void:
	_remove_welds_for(prop_name)
	var prop := get_node_or_null(prop_name)
	if prop:
		_remove(prop)


# Used when leaving a game.
func clear_local() -> void:
	_outgoing_upload = PackedByteArray()
	_outgoing_models.clear()
	_model_uploads.clear()
	_model_upload_times.clear()
	_model_downloads.clear()
	_peer_models.clear()
	_model_cache.clear()
	_avatar_models.clear()
	model_cache_cleared.emit()
	_remove_all()
	_grabs.clear()


func _remove_all() -> void:
	for prop in get_children():
		_remove(prop)
	_targets.clear()
	_welds.clear()


func _remove(prop: Node) -> void:
	_remove_welds_for(prop.name)
	_sent_poses.erase(prop.name)
	_received_pose_frames.erase(prop.name)
	_occupants.erase(prop.name)
	_drive_inputs.erase(prop.name)
	for body in _bodies_of(prop):
		_targets.erase(body)
	remove_child(prop)
	prop.queue_free()


# ---------------------------------------------------------------------------
# Grabbing (the player's script calls these)
# ---------------------------------------------------------------------------

func begin_grab(prop_name: String, part: int, local_point: Vector3, target: Vector3) -> void:
	_grab_serial += 1
	if multiplayer.is_server():
		_begin_grab(1, _grab_serial, prop_name, part, local_point, target)
	else:
		_grab_begin.rpc_id(1, _grab_serial, prop_name, part, local_point, target)


func update_grab(target: Vector3, rotation := Quaternion(0, 0, 0, 0)) -> void:
	if multiplayer.is_server():
		_set_grab_target(1, _grab_serial, target, rotation)
	else:
		_grab_update.rpc_id(1, _grab_serial, target, rotation)


func end_grab(freeze_prop := false) -> void:
	if multiplayer.is_server():
		_end_grab(1, _grab_serial, freeze_prop)
	else:
		_grab_end.rpc_id(1, _grab_serial, freeze_prop)


@rpc("any_peer", "call_remote", "reliable")
func _grab_begin(serial: int, prop_name: String, part: int, local_point: Vector3, target: Vector3) -> void:
	if multiplayer.is_server():
		_begin_grab(multiplayer.get_remote_sender_id(), serial, prop_name, part, local_point, target)


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _grab_update(serial: int, target: Vector3, rotation: Quaternion) -> void:
	if multiplayer.is_server():
		_set_grab_target(multiplayer.get_remote_sender_id(), serial, target, rotation)


@rpc("any_peer", "call_remote", "reliable")
func _grab_end(serial: int, freeze_prop: bool) -> void:
	if multiplayer.is_server():
		_end_grab(multiplayer.get_remote_sender_id(), serial, freeze_prop)


func _begin_grab(peer_id: int, serial: int, prop_name: String, part: int, local_point: Vector3, target: Vector3) -> void:
	var prop := get_node_or_null(prop_name)
	if not prop or prop.get_parent() != self or not local_point.is_finite() or not target.is_finite():
		return
	var bodies := _bodies_of(prop)
	if part < 0 or part >= bodies.size():
		return
	_set_frozen_as_host(prop_name, false)
	_grabs[peer_id] = {
		"serial": serial, "prop": prop_name, "part": part, "local_point": local_point,
		"target": target, "rotation": Quaternion(0, 0, 0, 0), "age": 0.0,
	}


func _set_grab_target(peer_id: int, serial: int, target: Vector3, rotation: Quaternion) -> void:
	var grab: Dictionary = _grabs.get(peer_id, {})
	if grab.get("serial") != serial or not target.is_finite() or not rotation.is_finite():
		return
	grab["target"] = target
	grab["rotation"] = rotation
	grab["age"] = 0.0


func _end_grab(peer_id: int, serial: int, freeze_prop: bool) -> void:
	var grab: Dictionary = _grabs.get(peer_id, {})
	if grab.get("serial") != serial:
		return
	_grabs.erase(peer_id)
	if not freeze_prop:
		return
	var prop := get_node_or_null(grab["prop"])
	if not prop:
		return
	var bodies := _bodies_of(prop)
	var part: int = grab["part"]
	if part < 0 or part >= bodies.size():
		return
	var point: Vector3 = bodies[part].to_global(grab["local_point"])
	_set_frozen_as_host(grab["prop"], true)
	_notify_prop_frozen.rpc(grab["prop"], peer_id, point)


@rpc("authority", "call_local", "reliable")
func _notify_prop_frozen(prop_name: String, holder: int, point: Vector3) -> void:
	prop_frozen.emit(prop_name, holder)
	PropEffects.burst(self, point, 24, [Color("#e1f8ff"), Color("#69bbff"), Color("#3d8dff00")])
	var prop := get_node_or_null(prop_name)
	if not prop:
		return

	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.43, 0.64, 0.82, 1.0])
	gradient.colors = PackedColorArray([Color.TRANSPARENT, Color.TRANSPARENT, Color("#93dcff"), Color(0.2, 0.62, 1.0, 0.35), Color.TRANSPARENT])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.width = 64
	texture.height = 64
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.5)
	texture.fill_to = Vector2(1.0, 0.5)

	var ripple := Sprite3D.new()
	ripple.texture = texture
	ripple.pixel_size = 0.006
	ripple.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	prop.add_child(ripple)
	ripple.global_position = point
	ripple.scale = Vector3.ONE * 0.45
	var fade := ripple.create_tween().set_parallel()
	fade.tween_property(ripple, "scale", Vector3.ONE * 1.5, 0.36).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	fade.tween_property(ripple, "modulate:a", 0.0, 0.36)
	fade.chain().tween_callback(ripple.queue_free)


# Host only: pull every held object toward where its holder is aiming.
func _apply_grabs(delta: float) -> void:
	for peer_id in _grabs.keys():
		var grab: Dictionary = _grabs[peer_id]
		grab["age"] += delta
		var prop := get_node_or_null(str(grab["prop"]))
		var bodies := _bodies_of(prop) if prop else []
		var part: int = grab["part"]
		if part < 0 or part >= bodies.size():
			_grabs.erase(peer_id)
			continue
		if grab["age"] > GRAB_TIMEOUT:
			continue
		var body: RigidBody3D = bodies[part]
		body.sleeping = false
		# Hold up the weight of the whole thing (a ragdoll's other parts hang off this one),
		# so it stays at the crosshair instead of sagging.
		var ragdoll: bool = prop.get_meta("kind") in ["ragdoll", "bot_ragdoll"]
		var lift_per_kg := Vector3.UP * _gravity * body.gravity_scale * delta
		if ragdoll:
			# Support the limbs directly so the head joint isn't carrying the whole weight.
			var remaining_mass := 0.0
			for limb: RigidBody3D in bodies:
				limb.apply_central_impulse(lift_per_kg * limb.mass * 0.75)
				remaining_mass += limb.mass * 0.25
			body.apply_central_impulse(lift_per_kg * remaining_mass)
		else:
			var total_mass := 0.0
			for part_body: RigidBody3D in bodies:
				total_mass += part_body.mass
			body.apply_central_impulse(lift_per_kg * total_mass)
		var offset: Vector3 = body.global_transform.basis * grab["local_point"]
		var held_point := body.global_position + offset
		var strength := 10.0 if ragdoll else GRAB_STRENGTH
		var wanted_velocity: Vector3 = (grab["target"] - held_point) * strength
		wanted_velocity = wanted_velocity.limit_length(18.0 if ragdoll else GRAB_MAX_SPEED)
		var point_velocity := body.linear_velocity + body.angular_velocity.cross(offset)
		# Push at the exact held point, so things swing naturally (ragdoll limbs dangle).
		var velocity_error := wanted_velocity - point_velocity
		if ragdoll:
			velocity_error = velocity_error.limit_length(9.0)
		body.apply_impulse(velocity_error * body.mass * 0.25, offset)
		var rotation: Quaternion = grab["rotation"]
		if rotation.is_normalized():
			var error := (rotation * body.global_basis.get_rotation_quaternion().inverse()).normalized()
			if error.w < 0.0:
				error = -error
			var angle := error.get_angle()
			var angular_target := error.get_axis() * minf(angle * GRAB_ROTATION_SPEED, GRAB_ROTATION_SPEED) if angle > 0.001 else Vector3.ZERO
			body.angular_velocity = body.angular_velocity.lerp(angular_target, 1.0 - exp(-9.0 * delta)) if ragdoll else angular_target
		else:
			body.angular_velocity *= 0.9 # calm down spinning


# ---------------------------------------------------------------------------
# Keeping everyone's copies in sync
# ---------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if not multiplayer.has_multiplayer_peer():
		return
	if multiplayer.is_server():
		for peer_id in _model_uploads.keys():
			var upload: Dictionary = _model_uploads[peer_id]
			if Time.get_ticks_msec() >= upload.expires:
				_model_uploads.erase(peer_id)
				model_download.emit("upload_%d" % peer_id, upload.label, -1, upload.total)
				_model_import_reply.rpc_id(peer_id, "The model upload timed out. Try again.")
				_model_import_reply.rpc_id(peer_id, "Model transfer timed out.")
		_apply_grabs(delta)
		_drive_cars(delta)
		_remove_fallen()
		_detect_impacts()
		_sync_timer -= delta
		if _sync_timer <= 0.0 and get_child_count() > 0:
			_sync_timer = SYNC_INTERVAL
			_send_positions()
	else:
		var t := clampf(delta * FOLLOW_SMOOTHING, 0.0, 1.0)
		for body in _targets.keys():
			if not is_instance_valid(body):
				_targets.erase(body)
				continue
			var goal: Array = _targets[body]
			body.global_position = body.global_position.lerp(goal[0], t)
			body.quaternion = body.quaternion.slerp(goal[1], t)
		for prop in get_children():
			if prop.get_meta("kind", "") == "car":
				Car.animate_copy(prop, delta)
	_send_model_chunks()


func _capture_prop_pose(prop: Node) -> Array:
	if prop.get_meta("kind", "") == "sparring_bot":
		return prop.get_node("Bot").capture_pose()
	var pose := []
	for body: RigidBody3D in _bodies_of(prop):
		pose.append(body.global_position)
		pose.append(body.global_basis.get_rotation_quaternion())
	if prop.get_meta("kind", "") == "resize_cube":
		pose.append(_cube_size(_bodies_of(prop)[0]))
	elif prop.get_meta("kind", "") == "car":
		pose.append(Car.wheel_state(prop))
	return pose


func _send_positions() -> void:
	if multiplayer.get_peers().is_empty():
		return
	_pose_frame += 1
	var states := []
	var bytes := 0
	for prop in get_children():
		var pose := _capture_prop_pose(prop)
		var previous: Array = _sent_poses.get(prop.name, [])
		# Stagger refreshes so a dropped final pose is repaired without a burst.
		var fixed_refresh := _pose_frame % POSE_REFRESH_FRAMES == int(prop.get_meta("pose_slot"))
		if previous.is_empty() or previous[0] != pose:
			_sent_poses[prop.name] = [pose, _pose_frame + 2]
		elif not fixed_refresh and _pose_frame > previous[1]:
			continue
		var state := [prop.name, pose]
		var size := var_to_bytes(state).size()
		if not states.is_empty() and bytes + size > POSE_PACKET_BYTES:
			_receive_positions.rpc(_pose_frame, states)
			states = []
			bytes = 0
		states.append(state)
		bytes += size
	if not states.is_empty():
		_receive_positions.rpc(_pose_frame, states)


@rpc("authority", "call_remote", "unreliable")
func _receive_positions(frame: int, states: Array) -> void:
	for state in states:
		var prop := get_node_or_null(str(state[0]))
		# Packets can contain different props, so order each prop independently.
		if prop and frame > int(_received_pose_frames.get(prop.name, 0)):
			_received_pose_frames[prop.name] = frame
			_update_prop_pose(prop, state[1])


func _update_prop_pose(prop: Node, pose: Array) -> void:
	if prop.get_meta("kind", "") == "sparring_bot":
		if pose.size() == 4:
			prop.get_node("Bot").receive_pose(pose)
		return
	var bodies := _bodies_of(prop)
	var resized: bool = prop.get_meta("kind", "") == "resize_cube" and pose.size() == 3 and _cube_size(bodies[0]) != pose[2]
	if resized:
		_set_cube_size(bodies[0], pose[2])
	if prop.get_meta("kind", "") == "car" and pose.size() == 3 and pose[2] is Array:
		prop.set_meta("wheel_state", pose[2])
	for i in mini(bodies.size(), pose.size() >> 1):
		var body: RigidBody3D = bodies[i]
		var goal := [pose[i * 2], pose[i * 2 + 1]]
		if resized or not _targets.has(body):
			body.global_position = goal[0]
			body.quaternion = goal[1]
			body.reset_physics_interpolation()
		_targets[body] = goal


# Sounds: the host hears every bump (it runs the physics) and tells everyone to play it.
func _detect_impacts() -> void:
	var now := Time.get_ticks_msec()
	var ground := get_parent().get_node_or_null("World")
	if ground and not ground.has_method("height_at"):
		ground = null
	for prop in get_children():
		if prop.get_parent() != self:
			continue # blown up earlier in this loop
		var kind: String = prop.get_meta("kind")
		var explosive := is_explosive(prop)
		for body: RigidBody3D in _bodies_of(prop):
			if not explosive and body.freeze:
				if body.has_meta("last_velocity"):
					body.remove_meta("last_velocity")
					body.remove_meta("last_spin")
				continue
			var sleeping := not explosive and body.sleeping
			var tunneled := ground != null and not body.freeze and not body.sleeping and _catch_tunneling(body, ground)
			if sleeping and not body.has_meta("last_velocity"):
				continue
			var velocity := Vector3.ZERO if body.freeze else body.linear_velocity # freezing isn't a hit
			var before: Vector3 = body.get_meta("last_velocity", velocity)
			var spin: Vector3 = body.get_meta("last_spin", Vector3.ZERO)
			if sleeping:
				body.remove_meta("last_velocity")
				body.remove_meta("last_spin")
			else:
				body.set_meta("last_velocity", velocity)
				body.set_meta("last_spin", Vector3.ZERO if body.freeze else body.angular_velocity)
			if session_rules.impact_damage and not body.freeze and body.get_contact_count() > 0 and (not before.is_zero_approx() or not spin.is_zero_approx()):
				_damage_from_contacts(prop, body, before, spin, now)
			var hit := (before - velocity).length()
			# Bombs: a hard smack against something sets them off (not just waving one around
			# on the Gravity Gun, and not the Launcher/Hands push itself). A blast nearby sets
			# them off a moment later.
			if kind != "bomb" and now >= int(prop.get_meta("blast_fuse", 1 << 62)):
				_explode_as_host(prop) # a barrel or gas tank that was shot or caught in a blast
				break
			if kind == "bomb" and now >= int(prop.get_meta("armed_at", 0)):
				# Held on the Gravity Gun, only a sudden stop counts (yanking it up doesn't).
				var stopped := before.length() - velocity.length() > BOMB_TRIGGER * 0.8
				var smacked := (body.get_contact_count() > 0 or tunneled) and now >= int(prop.get_meta("pushed_until", 0)) \
						and (stopped if _is_held(prop.name) else hit > BOMB_TRIGGER)
				if smacked or now >= int(prop.get_meta("blast_fuse", 1 << 62)):
					_explode_as_host(prop)
					break
			if now < int(prop.get_meta("next_sound", 0)) or hit <= IMPACT_SPEED:
				continue
			if velocity.length() >= before.length() - 0.5 or body.get_contact_count() == 0:
				continue
			var is_ball := kind == "ball"
			prop.set_meta("next_sound", now + (120 if is_ball else 200))
			_play_sound.rpc("ball_impact" if is_ball else "impact", body.global_position, clampf(hit / 12.0, 0.15, 1.0))


# The Range ground is a thin height map, so a prop moving fast enough can pass right through
# it in one physics step (continuous collision doesn't catch that). Put it back where it last
# was above the ground and bounce it off. Returns true when that happened (it hit the ground).
func _catch_tunneling(body: RigidBody3D, ground: Node) -> bool:
	var spot := body.global_position
	var floor_height: float = ground.height_at(spot.x, spot.z)
	if spot.y >= floor_height:
		body.set_meta("above_ground", spot)
		return false
	if spot.y > floor_height - 0.05 or not body.has_meta("above_ground"):
		return false
	body.global_position = body.get_meta("above_ground")
	var velocity := body.linear_velocity
	body.linear_velocity = Vector3(velocity.x * 0.6, absf(velocity.y) * 0.25, velocity.z * 0.6)
	return true


func _damage_from_contacts(prop: Node, body: RigidBody3D, before: Vector3, spin: Vector3, now: int) -> void:
	var state := PhysicsServer3D.body_get_direct_state(body.get_rid())
	if state == null or combat == null:
		return
	var recent: Dictionary = prop.get_meta("injured", {})
	for i in state.get_contact_count():
		var actor := state.get_contact_collider_object(i) as CharacterBody3D
		if not is_instance_valid(actor) or not (combat.is_player(actor) or actor.is_in_group(&"sparring_bots")):
			continue
		var id := actor.get_instance_id()
		if now < int(recent.get(id, 0)):
			continue
		var hit_pos := state.get_contact_local_position(i)
		var toward_actor := -state.get_contact_local_normal(i)
		var motion := before + spin.cross(hit_pos - body.global_position)
		var closing_speed := motion.dot(toward_actor)
		if closing_speed <= INJURY_SPEED:
			continue
		var damage := maxi(1, roundi((closing_speed - INJURY_SPEED) * (1.7 + sqrt(body.mass) * 0.42)))
		if combat.damage(actor, damage, motion.limit_length(13.0) * 0.43):
			for old: int in recent.keys():
				if recent[old] <= now:
					recent.erase(old)
			recent[id] = now + 260
			prop.set_meta("injured", recent)


func is_explosive(prop: Node) -> bool:
	var kind: String = prop.get_meta("kind", "")
	return kind == "bomb" or PropModels.DATA.get(kind, {}).has("blast")


# Host only: a bullet hit this prop. Bombs, barrels and gas tanks go off.
func shot_as_host(body: RigidBody3D) -> void:
	var prop := get_node_or_null(str(body.get_meta("prop_name", "")))
	if prop and is_explosive(prop) and not prop.has_meta("blast_fuse"):
		prop.set_meta("blast_fuse", Time.get_ticks_msec() + 40)
		body.sleeping = false


func _is_held(prop_name: StringName) -> bool:
	for grab: Dictionary in _grabs.values():
		if str(grab["prop"]) == prop_name:
			return true
	return false


# Host only: the bomb goes, and everything nearby is thrown away from it
# (harder the closer it is). Other bombs caught in it go off too, a frame later.
func _explode_as_host(bomb: Node) -> void:
	var blast: Vector2 = bomb.get_meta("bomb_settings", Vector2(BLAST_RADIUS, BLAST_SPEED))
	var center: Vector3 = _bodies_of(bomb)[0].global_position
	_remove(bomb)
	_remove_copy.rpc(bomb.name)
	_play_explosion.rpc(center, clampf(sqrt(blast.x / BLAST_RADIUS), 0.65, 2.75))
	for child in get_node("../Players").get_children():
		var player := child as CharacterBody3D
		var offset := player.global_position + Vector3.UP * 0.8 - center
		var distance := offset.length()
		if distance >= blast.x:
			continue
		var speed := blast.y * 0.62 * (1.0 - distance / blast.x)
		var direction := offset.normalized()
		direction.y = maxf(direction.y, 0.32)
		var kick := direction.normalized() * speed
		combat.damage(player, roundi(speed * 1.6))
		var owner := player.get_multiplayer_authority()
		if owner == 1:
			player.apply_blast_kick(kick)
		else:
			_receive_player_blast.rpc_id(owner, kick)
	for prop in get_children():
		var bot := prop.get_node_or_null("Bot") as CharacterBody3D if prop.get_meta("kind", "") == "sparring_bot" else null
		if bot:
			var bot_offset := bot.global_position + Vector3.UP * 0.9 - center
			var bot_speed := blast.y * (1.0 - bot_offset.length() / maxf(blast.x, 0.01))
			if bot_speed > 0.0:
				combat.damage(bot, roundi(bot_speed * 1.6), (bot_offset.normalized() + Vector3.UP * 0.3) * bot_speed)
		var near := _bodies_of(prop).filter(func(body: RigidBody3D) -> bool:
			return body.global_position.distance_to(center) < blast.x)
		if near.is_empty():
			continue
		if is_explosive(prop) and not prop.has_meta("blast_fuse"):
			prop.set_meta("blast_fuse", Time.get_ticks_msec() + 120) # chain reaction
		_set_frozen_as_host(prop.name, false) # frozen things get blown loose too
		# Every part of a prop gets the same kick, so ragdolls fly whole instead of being torn apart.
		var middle := Vector3.ZERO
		for body: RigidBody3D in near:
			middle += body.global_position / near.size()
		var offset := middle - center
		var strength := blast.y * (1.0 - offset.length() / blast.x)
		var direction := ((offset.normalized() if offset.length() > 0.05 else Vector3.UP) + Vector3.UP * 0.35).normalized()
		var spin := Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)) * minf(strength, 90.0) * 0.15
		for body: RigidBody3D in _bodies_of(prop):
			body.sleeping = false
			var launched := body.linear_velocity + direction * strength
			if launched.is_finite():
				body.linear_velocity = launched
			body.angular_velocity += spin


@rpc("authority", "call_remote", "reliable")
func _receive_player_blast(kick: Vector3) -> void:
	var player := get_node_or_null("../Players/%d" % multiplayer.get_unique_id()) as CharacterBody3D
	if player:
		player.apply_blast_kick(kick)


@rpc("authority", "call_local", "reliable")
func _play_explosion(where: Vector3, effect_scale: float) -> void:
	Sfx.play(self, "boom", where, 1.0)
	PropEffects.blast(self, where, effect_scale)

func _sound_as_host(sound: String, prop: Node, strength: float) -> void:
	var bodies := _bodies_of(prop)
	if bodies.size() > 0:
		_play_sound.rpc(sound, bodies[0].global_position, strength)


@rpc("authority", "call_local", "unreliable")
func _play_sound(sound: String, where: Vector3, strength: float) -> void:
	if sound == "weld":
		Sfx.play(self, "zap", where, strength)
		PropEffects.burst(self, where, 18, [Color("#fff0b1"), Color("#ffad47"), Color("#ff873100")])
	else:
		Sfx.play(self, sound, where, strength)
		if sound == "impact" and strength >= 0.45:
			PropEffects.burst(self, where, roundi(9.0 * strength) + 4,
					[Color("#c1af947f"), Color("#9e907775"), Color("#978d7e00")], true)


func _remove_fallen() -> void:
	for prop in get_children():
		var bodies := _bodies_of(prop)
		var bot := prop.get_node_or_null("Bot") as Node3D if prop.get_meta("kind", "") == "sparring_bot" else null
		if (bot and bot.global_position.y < -50.0) or (bodies.size() > 0 and bodies[0].global_position.y < -50.0):
			_remove(prop)
			_remove_copy.rpc(prop.name)


# The ragdoll a knocked-out player left behind, or null.
func player_body(peer_id: int) -> Node3D:
	var kind := CORPSE_PREFIX + str(peer_id)
	for prop in get_children():
		if prop.get_meta("kind", "") == kind:
			return prop
	return null


# Host only: a knocked-out player drops as a ragdoll in their color until they respawn.
func drop_player_body(peer_id: int, where: Transform3D, kick: Vector3, stance: Array[Transform3D]) -> void:
	remove_player_body(peer_id)
	var fallen := _spawn_prop(CORPSE_PREFIX + str(peer_id), where, 0, Vector2.ZERO, stance)
	if fallen and kick.is_finite():
		for body: RigidBody3D in _bodies_of(fallen):
			body.linear_velocity = kick


func remove_player_body(peer_id: int) -> void:
	var fallen := player_body(peer_id)
	if fallen:
		_remove(fallen)
		_remove_copy.rpc(fallen.name)


func _replace_defeated_bot(bot_prop: Node3D, where: Transform3D, kick: Vector3) -> void:
	if not is_instance_valid(bot_prop) or bot_prop.get_parent() != self:
		return
	var creator := int(bot_prop.get_meta("creator", 1))
	var prop_name := String(bot_prop.name)
	var stance := RagdollSkin.capture(bot_prop.find_child("Skeleton3D", true, false) as Skeleton3D)
	_remove(bot_prop)
	_remove_copy.rpc(prop_name)
	var corpse := _spawn_prop("bot_ragdoll", where, creator, Vector2.ZERO, stance) if can_spawn(creator) else null
	if corpse:
		for body: RigidBody3D in _bodies_of(corpse):
			body.linear_velocity = kick


# ---------------------------------------------------------------------------
# Building props
# ---------------------------------------------------------------------------

# Every prop keeps a list of its physics bodies (1 for a crate, 11 for a ragdoll).
func _bodies_of(prop: Node) -> Array:
	return prop.get_meta("bodies", [])


func _create(prop_name: String, kind: String, where: Transform3D, simulate: bool,
		model := {}, options := {}) -> void:
	var prop := Node3D.new()
	prop.name = prop_name
	prop.set_meta("kind", kind)
	prop.set_meta("pose_slot", int(prop_name.trim_prefix("prop_")) % POSE_REFRESH_FRAMES)
	add_child(prop)
	var bodies := []
	match kind:
		"obj":
			var dimensions: Vector3 = options.size
			var values: Vector3 = options.physics
			var spawn := where.translated(Vector3.UP * dimensions.y * 0.5)
			var body := _make_body(prop, "body", spawn, model.shape, model.mesh, Color("#9babbe"), values.x, simulate)
			var material := PhysicsMaterial.new()
			material.friction = values.y
			material.bounce = values.z
			body.physics_material_override = material
			prop.set_meta("obj_options", options)
			if simulate and options.frozen:
				prop.set_meta("frozen", true)
				body.freeze = true
			bodies.append(body)
		"resize_cube":
			var size := Vector3.ONE
			bodies.append(_make_body(prop, "body", where * Transform3D(Basis(), Vector3.UP * 0.5),
					_box_shape(size), _box_mesh(size), Color("#327e87"), 10.0, simulate))
		"crate":
			var crate := _make_body(prop, "body", where * Transform3D(Basis(), Vector3(0, 0.4, 0)),
					_box_shape(Vector3.ONE * PropModels.CRATE_SIZE), models.crate_mesh(), Color.WHITE, 10.0, simulate)
			(crate.get_child(1) as MeshInstance3D).material_override = null # the mesh has its own two woods
			bodies.append(crate)
		"ball":
			var sphere_shape := SphereShape3D.new()
			sphere_shape.radius = 0.35
			var sphere_mesh := SphereMesh.new()
			sphere_mesh.radius = 0.35
			sphere_mesh.height = 0.7
			var ball := _make_body(prop, "body", where * Transform3D(Basis(), Vector3(0, 0.35, 0)),
					sphere_shape, sphere_mesh, Color(0.9, 0.2, 0.2), 3.0, simulate)
			var rubber := (ball.get_child(1) as MeshInstance3D).material_override as StandardMaterial3D
			rubber.roughness = 0.3
			rubber.clearcoat_enabled = true
			rubber.clearcoat_roughness = 0.25
			var bouncy := PhysicsMaterial.new()
			bouncy.bounce = 0.6
			ball.physics_material_override = bouncy
			bodies.append(ball)
		"ragdoll", "bot_ragdoll":
			bodies = _build_ragdoll(prop, where, simulate)
		_ when kind.begins_with(CORPSE_PREFIX):
			bodies = _build_ragdoll(prop, where, simulate)
		"sparring_bot":
			var bot := SparringBot.new()
			bot.name = "Bot"
			bot.combat = combat
			bot.simulate = simulate
			bot.position = where.origin
			bot.rotation.y = where.basis.get_euler().y
			bot.set_meta("prop_kind", kind)
			bot.set_meta("prop_name", prop_name)
			bot.set_meta("part", 0)
			prop.add_child(bot)
			if simulate:
				bot.defeated.connect(func(pose: Transform3D, kick: Vector3) -> void:
					_replace_defeated_bot.call_deferred(prop, pose, kick)
				)
		"car":
			bodies = Car.build(prop, where, simulate)
		"donut":
			bodies = Donut.build(prop, where, simulate, _make_body)
		"bomb":
			bodies.append(_build_bomb(prop, where, simulate))
		_:
			if Furniture.ITEMS.has(kind):
				bodies.append(Furniture.build(prop, kind, where, simulate, _make_body))
			elif PropModels.DATA.has(kind):
				bodies = models.build(prop, kind, where, simulate, _make_body)
			elif Items.pickup_kinds().has(kind):
				bodies = Items.build_pickup(prop, kind, where, simulate, _make_body)
	for i in bodies.size():
		bodies[i].set_meta("prop_kind", kind)
		bodies[i].set_meta("prop_name", prop_name)
		bodies[i].set_meta("part", i)
	for visual: GeometryInstance3D in prop.find_children("*", "GeometryInstance3D", true, false):
		visual.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
	prop.set_meta("bodies", bodies)


func _make_body(prop: Node3D, part_name: String, where: Transform3D, shape: Shape3D, mesh: Mesh,
		color: Color, mass: float, simulate: bool, texture: Texture2D = null) -> RigidBody3D:
	var body := RigidBody3D.new()
	body.name = part_name
	body.mass = mass
	# The outdoor ground is a thin height map: without this, thin parts (ragdoll shins)
	# can slip through it and get stuck underneath.
	body.continuous_cd = true
	if simulate:
		body.gravity_scale = PROP_GRAVITY_SCALE
		body.max_contacts_reported = 4
		body.contact_monitor = true
	else:
		# Guests' copies don't run physics; they just follow the host.
		body.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		body.freeze = true
	if shape:
		var collision := CollisionShape3D.new()
		collision.shape = shape
		body.add_child(collision)
	if mesh:
		var visual := MeshInstance3D.new()
		visual.mesh = mesh
		var material := StandardMaterial3D.new()
		material.albedo_color = color
		material.albedo_texture = texture
		visual.material_override = material
		body.add_child(visual)
	prop.add_child(body)
	body.global_transform = where
	return body


# A round black bomb with a fuse and a glowing tip.
func _build_bomb(prop: Node3D, where: Transform3D, simulate: bool) -> RigidBody3D:
	var shape := SphereShape3D.new()
	shape.radius = 0.28
	var mesh := SphereMesh.new()
	mesh.radius = 0.28
	mesh.height = 0.56
	var bomb := _make_body(prop, "body", where * Transform3D(Basis(), Vector3(0, 0.28, 0)),
			shape, mesh, Color(0.08, 0.08, 0.09), 5.0, simulate)
	var iron := (bomb.get_child(1) as MeshInstance3D).material_override as StandardMaterial3D
	iron.metallic = 0.75
	iron.roughness = 0.36
	var cap := MeshInstance3D.new()
	var cap_mesh := CylinderMesh.new()
	cap_mesh.top_radius = 0.08
	cap_mesh.bottom_radius = 0.09
	cap_mesh.height = 0.1
	cap.mesh = cap_mesh
	cap.position = Vector3(0, 0.29, 0)
	var metal := StandardMaterial3D.new()
	metal.albedo_color = Color(0.35, 0.35, 0.37)
	metal.metallic = 0.8
	metal.roughness = 0.35
	cap.material_override = metal
	bomb.add_child(cap)
	var fuse := MeshInstance3D.new()
	var fuse_mesh := CylinderMesh.new()
	fuse_mesh.top_radius = 0.015
	fuse_mesh.bottom_radius = 0.015
	fuse_mesh.height = 0.16
	fuse.mesh = fuse_mesh
	fuse.position = Vector3(0.02, 0.41, 0)
	fuse.rotation.z = -0.3
	var rope := StandardMaterial3D.new()
	rope.albedo_color = Color(0.75, 0.65, 0.45)
	fuse.material_override = rope
	bomb.add_child(fuse)
	var spark := MeshInstance3D.new()
	var spark_mesh := SphereMesh.new()
	spark_mesh.radius = 0.03
	spark_mesh.height = 0.06
	spark.mesh = spark_mesh
	spark.position = Vector3(0.045, 0.49, 0)
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.albedo_color = Color(3.0, 1.4, 0.35) # bright enough to bloom
	spark.material_override = glow
	bomb.add_child(spark)
	if simulate:
		bomb.contact_monitor = true # it only goes off when it hits something
		bomb.max_contacts_reported = 4
		prop.set_meta("armed_at", Time.get_ticks_msec() + BOMB_ARM_TIME)
	return bomb


func _box_shape(size: Vector3) -> BoxShape3D:
	var shape := BoxShape3D.new()
	shape.size = size
	return shape


func _box_mesh(size: Vector3) -> BoxMesh:
	var mesh := BoxMesh.new()
	mesh.size = size
	return mesh


func _capsule(radius: float, height: float) -> Array:
	var shape := CapsuleShape3D.new()
	shape.radius = radius
	shape.height = height
	var mesh := CapsuleMesh.new()
	mesh.radius = radius
	mesh.height = height
	return [shape, mesh]


# A jointed dummy: 11 simple shapes held together by joints, drawn as the mannequin
# (ragdoll_skin.gd). Positions are in meters from the feet, standing upright with the arms
# hanging down, and follow the mannequin's own joints.
func _build_ragdoll(prop: Node3D, where: Transform3D, simulate: bool) -> Array:
	var kind: String = prop.get_meta("kind")
	var skin := Color(0.93, 0.79, 0.35)
	if kind == "bot_ragdoll":
		skin = SparringBot.SHELL
	elif kind.begins_with(CORPSE_PREFIX):
		skin = Player.color_for(int(kind.trim_prefix(CORPSE_PREFIX)))
	var parts := {}

	var add := func(part_name: String, center: Vector3, shape: Shape3D, mass: float) -> void:
		parts[part_name] = _make_body(prop, part_name, where * Transform3D(Basis(), center), shape, null, skin, mass, simulate)

	add.call("pelvis", Vector3(0, 0.96, 0), _box_shape(Vector3(0.3, 0.2, 0.2)), 8.0)
	add.call("chest", Vector3(0, 1.27, 0), _box_shape(Vector3(0.34, 0.42, 0.22)), 12.0)
	var head_shape := SphereShape3D.new()
	head_shape.radius = 0.115
	add.call("head", Vector3(0, 1.655, 0), head_shape, 4.0)
	for side in [-1.0, 1.0]:
		var s := "L" if side < 0.0 else "R"
		add.call("upper_arm_" + s, Vector3(0.2 * side, 1.304, 0), _capsule(0.05, 0.3)[0], 3.0)
		add.call("lower_arm_" + s, Vector3(0.2 * side, 0.987, 0), _capsule(0.045, 0.36)[0], 2.0)
		add.call("upper_leg_" + s, Vector3(0.089 * side, 0.732, 0), _capsule(0.075, 0.42)[0], 6.0)
		add.call("lower_leg_" + s, Vector3(0.089 * side, 0.282, 0), _capsule(0.06, 0.5)[0], 4.0)

	if simulate:
		# Joints: where two parts connect and how far they can bend (degrees).
		# The joint's X axis points along the limb; the "swing" is the cone it can move in.
		var up := Basis(Vector3.BACK, PI / 2.0) # X axis pointing up
		var down := Basis(Vector3.BACK, -PI / 2.0) # X axis pointing down
		_joint(prop, parts["pelvis"], parts["chest"], where * Transform3D(up, Vector3(0, 1.06, 0)), 25.0, 20.0)
		_joint(prop, parts["chest"], parts["head"], where * Transform3D(up, Vector3(0, 1.54, 0)), 40.0, 40.0)
		for s in ["L", "R"]:
			var side := -1.0 if s == "L" else 1.0
			_joint(prop, parts["chest"], parts["upper_arm_" + s], where * Transform3D(down, Vector3(0.2 * side, 1.441, 0)), 85.0, 30.0)
			_joint(prop, parts["upper_arm_" + s], parts["lower_arm_" + s], where * Transform3D(down, Vector3(0.2 * side, 1.167, 0)), 70.0, 10.0)
			_joint(prop, parts["pelvis"], parts["upper_leg_" + s], where * Transform3D(down, Vector3(0.089 * side, 0.932, 0)), 60.0, 15.0)
			_joint(prop, parts["upper_leg_" + s], parts["lower_leg_" + s], where * Transform3D(down, Vector3(0.089 * side, 0.532, 0)), 70.0, 5.0)

	# Fixed order, so the host and the guests agree on which part is which.
	var order := ["pelvis", "chest", "head", "upper_arm_L", "lower_arm_L", "upper_leg_L", "lower_leg_L",
			"upper_arm_R", "lower_arm_R", "upper_leg_R", "lower_leg_R"]
	var bodies := []
	for part_name in order:
		bodies.append(parts[part_name])
	# Keep world collisions, but let joints move without the dummy's parts fighting each other.
	for i in bodies.size():
		var limb: RigidBody3D = bodies[i]
		limb.angular_damp = 1.15
		for j in range(i):
			limb.add_collision_exception_with(bodies[j])
			bodies[j].add_collision_exception_with(limb)
	var look := RagdollSkin.new()
	look.name = "Skin"
	prop.add_child(look)
	look.setup(bodies, where, skin)
	return bodies


func _joint(prop: Node3D, a: RigidBody3D, b: RigidBody3D, where: Transform3D, swing_degrees: float, twist_degrees: float) -> void:
	var joint := ConeTwistJoint3D.new()
	prop.add_child(joint)
	joint.global_transform = where
	joint.set_param(ConeTwistJoint3D.PARAM_SWING_SPAN, deg_to_rad(swing_degrees))
	joint.set_param(ConeTwistJoint3D.PARAM_TWIST_SPAN, deg_to_rad(twist_degrees))
	joint.node_a = joint.get_path_to(a)
	joint.node_b = joint.get_path_to(b)
