extends Node

## Room codes + NAT traversal, so friends can join without port forwarding.
##
## How it works:
## 1. STUN: each game asks a public STUN server "what address do you see me as?"
##    That's your public IP + port, as the internet sees it through your router.
## 2. MQTT: the host waits on a public MQTT broker under its room code. The joiner
##    posts its addresses there, and the host answers with its own. (MQTT only
##    swaps these few addresses, no gameplay goes through it.)
## 3. Hole punching: both games now send UDP packets straight at each other's
##    public address. Each router sees outgoing traffic to the other player and
##    lets the replies back in, and the normal game connection goes through directly.
##
## Doesn't work on every network: "symmetric NAT" routers (some mobile hotspots,
## university/office networks) give a different port for every destination, and
## hole punching can't get through them. Joining by IP is still there as a backup.

const MqttClient := preload("res://scripts/network/mqtt_client.gd")

const BROKER_HOST := "broker.hivemq.com" # free public MQTT broker run by HiveMQ
const BROKER_PORT := 1883
const TOPIC_PREFIX := "flames-multiplayer-prototype/v1/"
const STUN_SERVERS := [["stun.l.google.com", 19302], ["stun1.l.google.com", 19302]]
const ROOM_CODE_LETTERS := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789" # no 0/O or 1/I mix-ups
const ROOM_CODE_LENGTH := 6

# A junk packet the game's networking safely ignores; only sent to open router paths.
const PUNCH_PACKET := [0x0F, 0xFE, 0x00, 0x00, 0x70, 0x75, 0x6E, 0x63, 0x68]

enum Role { NONE, HOST, GUEST }

var role := Role.NONE
var room_code := ""
var last_error := ""
var compatibility_error := ""
var is_joining := false # true while trying to connect (main.gd ignores failures then)

var _mqtt
var _my_id := ""
var _my_candidates: Array = [] # our addresses: [{ip, port, kind: "local"/"public"}]
var _my_public_ip := ""
var _host_peer: ENetMultiplayerPeer
var _stun_ip := ""
var _stun_port := 0
var _punch_targets: Array = []
var _punch_time_left := 0.0
var _punch_timer := 0.0
var _keepalive_timer := 0.0
var _welcome := {}
var _operation := 0
var _stun_socket: PacketPeerUDP


func _ready() -> void:
	_mqtt = MqttClient.new()
	add_child(_mqtt)
	_mqtt.message_received.connect(_on_message)
	_my_id = "p%08x" % (randi() & 0x7FFFFFFF)


func _process(delta: float) -> void:
	if role != Role.HOST or _host_peer == null or _host_peer.host == null:
		return
	# Answering a joiner: keep firing packets at their addresses for a few seconds.
	if _punch_time_left > 0.0:
		_punch_time_left -= delta
		_punch_timer -= delta
		if _punch_timer <= 0.0:
			_punch_timer = 0.1
			for target in _punch_targets:
				_host_peer.host.socket_send(str(target["ip"]), int(target["port"]), PackedByteArray(PUNCH_PACKET))
	# Every 20 s, poke the STUN server so our router keeps our public port open.
	_keepalive_timer -= delta
	if _keepalive_timer <= 0.0:
		_keepalive_timer = 20.0
		if not _stun_ip.is_empty():
			_host_peer.host.socket_send(_stun_ip, _stun_port, _stun_request(_random_bytes(12)))


# ---------------------------------------------------------------------------
# Hosting
# ---------------------------------------------------------------------------

# Probe the game port before the ENet listener binds it.
func find_public_address(port: int) -> Dictionary:
	return await _stun(port)


# Step 2 for the host, after the server is open. Returns the room code, or ""
# if the matchmaking server couldn't be reached (see last_error).
func open_room(peer: ENetMultiplayerPeer, port: int, public_address: Dictionary) -> String:
	close()
	role = Role.HOST
	_host_peer = peer
	_my_candidates = _local_candidates(port)
	_my_public_ip = str(public_address.get("ip", ""))
	if not public_address.is_empty():
		_my_candidates.append({"ip": public_address["ip"], "port": public_address["port"], "kind": "public"})
	if not await _connect_mqtt():
		return ""
	if role != Role.HOST:
		return "" # left the game while we were connecting
	room_code = _make_room_code()
	_mqtt.subscribe(_topic("host"))
	_keepalive_timer = 0.0
	return room_code


# ---------------------------------------------------------------------------
# Joining
# ---------------------------------------------------------------------------

# Tries to join a room. Returns "" on success (main.gd's connected_to_server
# handler takes it from there) or a message explaining what went wrong.
func join_room(code: String) -> String:
	close()
	role = Role.GUEST
	is_joining = true
	room_code = code
	var local_port := randi_range(20000, 60000)

	var public_address: Dictionary = await _stun(local_port)
	if role != Role.GUEST:
		return "Cancelled."
	_my_candidates = _local_candidates(local_port)
	if not public_address.is_empty():
		_my_candidates.append({"ip": public_address["ip"], "port": public_address["port"], "kind": "public"})

	if not await _connect_mqtt():
		return _join_failed("Couldn't reach the matchmaking server (%s)." % last_error)
	_mqtt.subscribe(_topic("guest/" + _my_id))

	# Knock on the host's door until it answers (or we give up).
	_welcome = {}
	var waited := 0.0
	var resend_in := 0.0
	while _welcome.is_empty() and waited < 12.0:
		if role != Role.GUEST:
			return "Cancelled."
		if resend_in <= 0.0:
			resend_in = 1.5
			_mqtt.publish(_topic("host"), JSON.stringify({
				"type": "hello", "from": _my_id, "candidates": _my_candidates}))
		await get_tree().create_timer(0.1).timeout
		waited += 0.1
		resend_in -= 0.1
	if _welcome.is_empty():
		return _join_failed("No room found with code %s. Check the code and that the host is still in the game." % code)

	# Try the host's addresses one at a time. On the same network, local addresses
	# first; otherwise the public (hole-punched) address first.
	var host_candidates: Array = _welcome.get("candidates", [])
	var my_public_ip := str(public_address.get("ip", ""))
	var same_network := not my_public_ip.is_empty() and my_public_ip == str(_welcome.get("public_ip", ""))
	for candidate in _order_candidates(host_candidates, same_network):
		if role != Role.GUEST:
			return "Cancelled."
		var peer := ENetMultiplayerPeer.new()
		if peer.create_client(str(candidate["ip"]), int(candidate["port"]), 0, 0, 0, local_port) != OK:
			continue
		multiplayer.multiplayer_peer = peer
		var limit := 6.0 if candidate.get("kind", "") == "public" else 2.5
		var t := 0.0
		while t < limit and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTING:
			await get_tree().create_timer(0.1).timeout
			t += 0.1
		if peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
			var auth_deadline := Time.get_ticks_msec() + int((multiplayer as SceneMultiplayer).auth_timeout * 1000.0)
			while not multiplayer.get_peers().has(1) and compatibility_error.is_empty():
				if role != Role.GUEST or peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED or Time.get_ticks_msec() >= auth_deadline:
					break
				await get_tree().process_frame
			if role != Role.GUEST:
				return "Cancelled."
			if multiplayer.get_peers().has(1):
				is_joining = false
				_mqtt.disconnect_from_broker()
				return ""
		peer.close()
		multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
		if not compatibility_error.is_empty():
			return _join_failed(compatibility_error)
	return _join_failed("Found the room but couldn't connect directly. One of your networks probably blocks peer-to-peer (common on phone hotspots, school or work Wi-Fi). Backup plan: the host forwards port 7777 UDP and you join by IP.")


func _join_failed(message: String) -> String:
	close()
	return message


# Stops everything (leaving a game, or giving up on a join).
func close() -> void:
	_operation += 1
	if _stun_socket:
		_stun_socket.close()
		_stun_socket = null
	compatibility_error = ""
	role = Role.NONE
	is_joining = false
	room_code = ""
	_host_peer = null
	_punch_targets.clear()
	_punch_time_left = 0.0
	if _mqtt:
		_mqtt.disconnect_from_broker()


# ---------------------------------------------------------------------------
# Matchmaking messages
# ---------------------------------------------------------------------------

func _on_message(_topic_name: String, payload: String) -> void:
	var data = JSON.parse_string(payload)
	if typeof(data) != TYPE_DICTIONARY:
		return
	var kind := str(data.get("type", ""))

	if role == Role.HOST and kind == "hello":
		# Someone wants in: send them our addresses and start punching toward theirs.
		var guest_id := str(data.get("from", ""))
		if guest_id.is_empty():
			return
		_mqtt.publish(_topic("guest/" + guest_id), JSON.stringify({
			"type": "welcome", "candidates": _my_candidates, "public_ip": _my_public_ip}))
		for candidate in data.get("candidates", []):
			if typeof(candidate) == TYPE_DICTIONARY and not _punch_targets.has(candidate):
				_punch_targets.append(candidate)
		_punch_time_left = 10.0
		_punch_timer = 0.0

	elif role == Role.GUEST and kind == "welcome" and _welcome.is_empty():
		_welcome = data


func _connect_mqtt() -> bool:
	var operation := _operation
	var ip := await resolve_address(get_tree(), BROKER_HOST)
	if operation != _operation:
		return false
	if ip.is_empty():
		last_error = "Couldn't look up the matchmaking server."
		return false
	_mqtt.connect_to_broker(ip, BROKER_PORT, _my_id)
	while operation == _operation and _mqtt.is_busy_connecting():
		await get_tree().process_frame
	if operation != _operation:
		return false
	if not _mqtt.is_connected_to_broker():
		last_error = _mqtt.last_error
		return false
	return true


func _topic(suffix: String) -> String:
	return TOPIC_PREFIX + room_code + "/" + suffix


func _make_room_code() -> String:
	var code := ""
	for i in ROOM_CODE_LENGTH:
		code += ROOM_CODE_LETTERS[randi() % ROOM_CODE_LETTERS.length()]
	return code


# ---------------------------------------------------------------------------
# Addresses
# ---------------------------------------------------------------------------

static func resolve_address(tree: SceneTree, hostname: String, type := IP.TYPE_IPV4) -> String:
	var query := IP.resolve_hostname_queue_item(hostname, type)
	if query == IP.RESOLVER_INVALID_ID:
		return ""
	var deadline := Time.get_ticks_msec() + 5000
	while IP.get_resolve_item_status(query) == IP.RESOLVER_STATUS_WAITING and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	var address := IP.get_resolve_item_address(query) if IP.get_resolve_item_status(query) == IP.RESOLVER_STATUS_DONE else ""
	IP.erase_resolve_item(query)
	return address

func _local_candidates(port: int) -> Array:
	var list := []
	for address in IP.get_local_addresses():
		if address.count(".") == 3 and not address.begins_with("127.") and not address.begins_with("169.254."):
			list.append({"ip": address, "port": port, "kind": "local"})
	return list


func _order_candidates(candidates: Array, same_network: bool) -> Array:
	var local := []
	var public := []
	for candidate in candidates:
		if typeof(candidate) != TYPE_DICTIONARY:
			continue
		if candidate.get("kind", "") == "public":
			public.append(candidate)
		elif str(candidate.get("ip", "")).begins_with("192.168."):
			local.push_front(candidate) # home Wi-Fi addresses are the likeliest
		else:
			local.append(candidate)
	return local + public if same_network else public + local


# ---------------------------------------------------------------------------
# STUN: "what's my public address?"
# ---------------------------------------------------------------------------

# Sends a STUN request from `local_port` and returns {"ip", "port", "kind"}
# as the outside world sees it, or {} if no server answered.
func _stun(local_port: int) -> Dictionary:
	var operation := _operation
	_stun_ip = ""
	for server in STUN_SERVERS:
		var ip := await resolve_address(get_tree(), server[0])
		if operation != _operation:
			return {}
		if ip.is_empty():
			continue
		var udp := PacketPeerUDP.new()
		if udp.bind(local_port) != OK:
			return {}
		_stun_socket = udp
		udp.set_dest_address(ip, server[1])
		var transaction := _random_bytes(12)
		var result := {}
		for attempt in 3:
			udp.put_packet(_stun_request(transaction))
			var waited := 0.0
			while waited < 0.6 and result.is_empty():
				await get_tree().create_timer(0.05).timeout
				if operation != _operation:
					return {}
				waited += 0.05
				while udp.get_available_packet_count() > 0 and result.is_empty():
					result = _parse_stun_response(udp.get_packet(), transaction)
			if not result.is_empty():
				break
		udp.close()
		_stun_socket = null
		if not result.is_empty():
			_stun_ip = ip
			_stun_port = server[1]
			_my_public_ip = result["ip"]
			return result
	return {}


func _stun_request(transaction: PackedByteArray) -> PackedByteArray:
	# Binding Request, no attributes, "magic cookie" 0x2112A442, then a random id
	var request := PackedByteArray([0x00, 0x01, 0x00, 0x00, 0x21, 0x12, 0xA4, 0x42])
	request.append_array(transaction)
	return request


func _parse_stun_response(data: PackedByteArray, transaction: PackedByteArray) -> Dictionary:
	if data.size() < 20 or data[0] != 0x01 or data[1] != 0x01:
		return {} # not a Binding Success Response
	if data.slice(8, 20) != transaction:
		return {} # an answer to someone else's question
	var pos := 20
	while pos + 4 <= data.size():
		var attr_type := (data[pos] << 8) | data[pos + 1]
		var attr_length := (data[pos + 2] << 8) | data[pos + 3]
		var value := data.slice(pos + 4, pos + 4 + attr_length)
		# 0x0020 = XOR-MAPPED-ADDRESS, 0x0001 = MAPPED-ADDRESS (older servers); 0x01 = IPv4
		if (attr_type == 0x0020 or attr_type == 0x0001) and value.size() >= 8 and value[1] == 0x01:
			var port := (value[2] << 8) | value[3]
			var ip_bytes := value.slice(4, 8)
			if attr_type == 0x0020:
				port = port ^ 0x2112
				var cookie := [0x21, 0x12, 0xA4, 0x42]
				for i in 4:
					ip_bytes[i] = ip_bytes[i] ^ cookie[i]
			return {"ip": "%d.%d.%d.%d" % [ip_bytes[0], ip_bytes[1], ip_bytes[2], ip_bytes[3]],
					"port": port, "kind": "public"}
		pos += 4 + attr_length
		pos += (4 - attr_length % 4) % 4 # attributes are padded to 4 bytes
	return {}


func _random_bytes(count: int) -> PackedByteArray:
	var bytes := PackedByteArray()
	for i in count:
		bytes.append(randi() % 256)
	return bytes
