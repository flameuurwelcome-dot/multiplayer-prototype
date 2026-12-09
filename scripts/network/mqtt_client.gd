extends Node

## A tiny MQTT 3.1.1 client: just enough to connect to a public broker, subscribe
## to topics, publish messages and receive them. Used only for matchmaking
## (swapping addresses), never for gameplay traffic.
##
## MQTT basics: a "broker" is a server that passes messages along. Anyone can
## "publish" a message to a "topic" (a name like "game/ROOM12/host"), and everyone
## "subscribed" to that topic gets a copy.

const KEEPALIVE_SECONDS := 30
const CONNECT_TIMEOUT := 8.0

enum State { IDLE, CONNECTING, WAITING_FOR_ACCEPT, CONNECTED }

signal message_received(topic: String, payload: String)

var state := State.IDLE
var last_error := ""

var _tcp := StreamPeerTCP.new()
var _client_id := ""
var _buffer := PackedByteArray()
var _outbound := PackedByteArray()
var _next_packet_id := 1
var _ping_timer := 0.0
var _connect_timer := 0.0


func connect_to_broker(ip: String, port: int, client_id: String) -> void:
	disconnect_from_broker()
	_client_id = client_id
	if _tcp.connect_to_host(ip, port) != OK:
		_fail("couldn't start connecting to %s" % ip)
		return
	state = State.CONNECTING
	_connect_timer = 0.0


func is_connected_to_broker() -> bool:
	return state == State.CONNECTED


func is_busy_connecting() -> bool:
	return state == State.CONNECTING or state == State.WAITING_FOR_ACCEPT


func subscribe(topic: String) -> void:
	var body := _u16(_next_packet_id)
	_next_packet_id = _next_packet_id % 65535 + 1
	body.append_array(_mqtt_string(topic))
	body.append(0) # QoS 0
	_send_packet(0x82, body)


func publish(topic: String, payload: String) -> void:
	var body := _mqtt_string(topic)
	body.append_array(payload.to_utf8_buffer())
	_send_packet(0x30, body)


func disconnect_from_broker() -> void:
	if state == State.CONNECTED:
		_send_packet(0xE0, PackedByteArray()) # polite goodbye
		_tcp.put_partial_data(_outbound)
	_tcp.disconnect_from_host()
	state = State.IDLE
	_buffer.clear()
	_outbound.clear()


func _process(delta: float) -> void:
	if state == State.IDLE:
		return
	_tcp.poll()
	var status := _tcp.get_status()
	if status == StreamPeerTCP.STATUS_ERROR or (status == StreamPeerTCP.STATUS_NONE and state != State.CONNECTING):
		_fail("lost connection to the matchmaking server")
		return

	if state == State.CONNECTING:
		_connect_timer += delta
		if status == StreamPeerTCP.STATUS_CONNECTED:
			_send_connect()
			state = State.WAITING_FOR_ACCEPT
		elif _connect_timer > CONNECT_TIMEOUT:
			_fail("the matchmaking server didn't answer")
		return

	if not _outbound.is_empty():
		var sent := _tcp.put_partial_data(_outbound)
		if sent[0] != OK:
			_fail("couldn't send data to the matchmaking server")
			return
		_outbound = _outbound.slice(sent[1])

	var available := _tcp.get_available_bytes()
	if available > 0:
		var result := _tcp.get_partial_data(available)
		if result[0] == OK:
			_buffer.append_array(result[1])
	_read_packets()

	if state == State.WAITING_FOR_ACCEPT:
		_connect_timer += delta
		if _connect_timer > CONNECT_TIMEOUT:
			_fail("the matchmaking server didn't accept the connection")
	elif state == State.CONNECTED:
		_ping_timer += delta
		if _ping_timer > KEEPALIVE_SECONDS * 0.5:
			_ping_timer = 0.0
			_send_packet(0xC0, PackedByteArray()) # PINGREQ: "still here"


func _fail(reason: String) -> void:
	last_error = reason
	_tcp.disconnect_from_host()
	state = State.IDLE
	_buffer.clear()
	_outbound.clear()


# ---------------------------------------------------------------------------
# Reading packets from the broker
# ---------------------------------------------------------------------------

func _read_packets() -> void:
	while _buffer.size() >= 2:
		# Bytes 1-4 hold the packet length, 7 bits per byte.
		var length := 0
		var multiplier := 1
		var index := 1
		var length_complete := false
		while index < _buffer.size() and index <= 4:
			var byte := _buffer[index]
			length += (byte & 0x7F) * multiplier
			multiplier *= 128
			index += 1
			if (byte & 0x80) == 0:
				length_complete = true
				break
		if not length_complete or _buffer.size() < index + length:
			return # the rest hasn't arrived yet
		var packet_type := _buffer[0] >> 4
		var flags := _buffer[0] & 0x0F
		var body := _buffer.slice(index, index + length)
		_buffer = _buffer.slice(index + length)
		_handle_packet(packet_type, flags, body)


func _handle_packet(packet_type: int, flags: int, body: PackedByteArray) -> void:
	match packet_type:
		2: # CONNACK: the broker's answer to our CONNECT
			if body.size() >= 2 and body[1] == 0:
				state = State.CONNECTED
				_ping_timer = 0.0
			else:
				_fail("the matchmaking server refused the connection")
		3: # PUBLISH: a message on a topic we subscribed to
			if body.size() < 2:
				return
			var topic_length := (body[0] << 8) | body[1]
			var topic := body.slice(2, 2 + topic_length).get_string_from_utf8()
			var payload_start := 2 + topic_length
			if ((flags >> 1) & 0x03) > 0:
				payload_start += 2 # QoS 1/2 messages carry an id (we only ask for QoS 0)
			var payload := body.slice(payload_start).get_string_from_utf8()
			message_received.emit(topic, payload)
		_:
			pass # SUBACK, PINGRESP etc. need no action


# ---------------------------------------------------------------------------
# Writing packets to the broker
# ---------------------------------------------------------------------------

func _send_connect() -> void:
	var body := _mqtt_string("MQTT")
	body.append(4) # protocol level 4 = MQTT 3.1.1
	body.append(0x02) # "clean session": don't remember us between connections
	body.append_array(_u16(KEEPALIVE_SECONDS))
	body.append_array(_mqtt_string(_client_id))
	_send_packet(0x10, body)


func _send_packet(first_byte: int, body: PackedByteArray) -> void:
	var packet := PackedByteArray([first_byte])
	var length := body.size()
	while true:
		var byte := length & 0x7F
		length = length >> 7
		if length > 0:
			byte = byte | 0x80
		packet.append(byte)
		if length == 0:
			break
	packet.append_array(body)
	_outbound.append_array(packet)


func _u16(value: int) -> PackedByteArray:
	return PackedByteArray([(value >> 8) & 0xFF, value & 0xFF])


func _mqtt_string(text: String) -> PackedByteArray:
	var bytes := text.to_utf8_buffer()
	var out := _u16(bytes.size())
	out.append_array(bytes)
	return out
