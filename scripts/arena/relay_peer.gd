extends MultiplayerPeerExtension
## Player-hosted star topology over outbound WebSockets. The relay assigns IDs
## and replaces destination IDs with source IDs before forwarding Godot packets.

signal admitted
signal failed(reason: String)

const HEADER := 6
const MAX_BYTES := 262144
const TIMEOUT_MS := 15000

var socket: WebSocketPeer
var _hello: Dictionary
var _authority := false
var _id := 0
var _deadline := 0
var _status := MultiplayerPeer.CONNECTION_DISCONNECTED
var _refusing := false
var _target := 0
var _channel := 0
var _mode := MultiplayerPeer.TRANSFER_MODE_RELIABLE
var _map_updates := false
var _packets: Array[PackedByteArray] = []
var _departures: Array[int] = []
var round_trip_ms := -1.0
var _last_ping := -2000
const PING_MODE := 3  # Reserved for relay traffic, outside MultiplayerPeer.TransferMode.


## Configure buffers before connecting. A guest keeps this socket from browsing through gameplay.
static func new_socket() -> WebSocketPeer:
	var peer := WebSocketPeer.new()
	peer.inbound_buffer_size = MAX_BYTES * 4
	peer.outbound_buffer_size = MAX_BYTES * 4
	peer.max_queued_packets = 512
	return peer


## Open a host connection or take ownership of the guest's directory connection.
func open(endpoint: String, request: Dictionary, directory: WebSocketPeer = null) -> Error:
	_authority = request.op == "create"
	_id = 1 if _authority else 0
	_hello = request
	var result := OK
	if _authority:
		socket = new_socket()
		result = socket.connect_to_url(endpoint)
	elif directory != null and directory.get_ready_state() == WebSocketPeer.STATE_OPEN:
		socket = directory
	else:
		return ERR_CONNECTION_ERROR
	if result == OK:
		_status = MultiplayerPeer.CONNECTION_CONNECTING
		_deadline = Time.get_ticks_msec() + TIMEOUT_MS
	return result


## Keep control frames ordered with game traffic. Godot polls this from SceneMultiplayer.
func _poll() -> void:
	if _status == MultiplayerPeer.CONNECTION_DISCONNECTED:
		return
	# SceneMultiplayer reads queued frames after poll returns. Deliver departures
	# one poll later so the last input still has a connected sender.
	for peer in _departures:
		peer_disconnected.emit(peer)
	_departures.clear()
	socket.poll()
	if socket.get_ready_state() == WebSocketPeer.STATE_OPEN and not _hello.is_empty():
		socket.send_text(JSON.stringify(_hello))
		_hello.clear()
	while socket.get_available_packet_count() > 0:
		var frame := socket.get_packet()
		if socket.was_string_packet():
			var message: Variant = JSON.parse_string(frame.get_string_from_utf8())
			if message is Dictionary:
				_control(message)
		elif _status == MultiplayerPeer.CONNECTION_CONNECTED and frame.size() > HEADER:
			if frame[5] == PING_MODE:
				_handle_ping(frame)
			else:
				_packets.append(frame)
	if not _authority and _status == MultiplayerPeer.CONNECTION_CONNECTED and Time.get_ticks_msec() - _last_ping >= 2000:
		_last_ping = Time.get_ticks_msec()
		_send_ping(1, _last_ping)
	if socket.get_ready_state() == WebSocketPeer.STATE_CLOSED or (
			_status == MultiplayerPeer.CONNECTION_CONNECTING and Time.get_ticks_msec() >= _deadline):
		_fail("disconnected")


## Keep the public mode in sync without forwarding private lobby state.
func publish_mode(mode: int) -> void:
	if _authority and _status == MultiplayerPeer.CONNECTION_CONNECTED:
		socket.send_text(JSON.stringify({"op": "mode", "mode": mode}))


func publish_map(key: StringName) -> void:
	if _authority and _map_updates and _status == MultiplayerPeer.CONNECTION_CONNECTED:
		socket.send_text(JSON.stringify({"op": "map", "map": String(key)}))


## Measure the full route to the player hosting the match, including both relay legs.
func _send_ping(target: int, timestamp: int) -> void:
	var frame := PackedByteArray()
	frame.resize(HEADER + 8)
	frame.encode_s32(0, target)
	frame[5] = PING_MODE
	frame.encode_s64(HEADER, timestamp)
	socket.put_packet(frame)


func _handle_ping(frame: PackedByteArray) -> void:
	if frame.size() != HEADER + 8:
		return
	var timestamp := frame.decode_s64(HEADER)
	if _authority:
		_send_ping(frame.decode_s32(0), timestamp)
	elif timestamp == _last_ping:
		round_trip_ms = float(Time.get_ticks_msec() - timestamp)


## Announce only the authority to guests. Guests cannot send RPCs to each other.
func _control(message: Dictionary) -> void:
	var peer := int(message.get("id", 0))
	match message.get("op", ""):
		"welcome":
			if _status != MultiplayerPeer.CONNECTION_CONNECTING or peer <= 0 or (peer == 1) != _authority:
				_fail("invalid")
				return
			_id = peer
			_map_updates = bool(message.get("map_updates", false))
			_status = MultiplayerPeer.CONNECTION_CONNECTED
			admitted.emit()
			if not _authority:
				peer_connected.emit(1)
		"add":
			if _authority and peer > 1:
				peer_connected.emit(peer)
		"remove":
			if _authority and peer > 1:
				_departures.append(peer)
		"error":
			_fail(message.get("reason", "disconnected"))


## Preserve the lobby error when closing an unsuccessful handshake.
func _fail(reason: String) -> void:
	if _status != MultiplayerPeer.CONNECTION_DISCONNECTED:
		_close()
		failed.emit(reason)


## Send binary game data separately from JSON room control messages.
func _put_packet_script(payload: PackedByteArray) -> Error:
	if _status != MultiplayerPeer.CONNECTION_CONNECTED:
		return ERR_UNCONFIGURED
	if payload.size() > _get_max_packet_size():
		return ERR_OUT_OF_MEMORY
	if _mode != MultiplayerPeer.TRANSFER_MODE_RELIABLE and socket.get_current_outbound_buffered_amount() > 65536:
		return OK
	var frame := PackedByteArray()
	frame.resize(HEADER)
	frame.encode_s32(0, _target if _authority else 1)
	frame[4] = _channel
	frame[5] = _mode
	frame.append_array(payload)
	return socket.put_packet(frame)


## Packet metadata describes the next unread frame, not the previous one.
func _get_packet_script() -> PackedByteArray:
	return _packets.pop_front().slice(HEADER) if not _packets.is_empty() else PackedByteArray()


func _get_packet_peer() -> int:
	return _packets[0].decode_s32(0) if not _packets.is_empty() else 0


func _get_packet_channel() -> int:
	return _packets[0][4] if not _packets.is_empty() else 0


func _get_packet_mode() -> MultiplayerPeer.TransferMode:
	return (_packets[0][5] as MultiplayerPeer.TransferMode) if not _packets.is_empty() else MultiplayerPeer.TRANSFER_MODE_RELIABLE


func _get_available_packet_count() -> int:
	return _packets.size()


func _get_max_packet_size() -> int:
	return MAX_BYTES - HEADER


func _get_connection_status() -> MultiplayerPeer.ConnectionStatus:
	return _status


func _get_unique_id() -> int:
	return _id


func _is_server() -> bool:
	return _authority


func _is_server_relay_supported() -> bool:
	return false


func _set_target_peer(peer: int) -> void:
	_target = peer


func _set_transfer_channel(channel: int) -> void:
	_channel = channel


func _get_transfer_channel() -> int:
	return _channel


func _set_transfer_mode(mode: MultiplayerPeer.TransferMode) -> void:
	_mode = mode


func _get_transfer_mode() -> MultiplayerPeer.TransferMode:
	return _mode


func _set_refuse_new_connections(value: bool) -> void:
	_refusing = value
	if _authority and _status == MultiplayerPeer.CONNECTION_CONNECTED:
		socket.send_text(JSON.stringify({"op": "locked", "value": value}))


func _is_refusing_new_connections() -> bool:
	return _refusing


func _disconnect_peer(peer: int, _force: bool) -> void:
	if _authority and peer > 1:
		socket.send_text(JSON.stringify({"op": "kick", "id": peer}))
	elif peer == 1:
		_close()


func _close() -> void:
	_status = MultiplayerPeer.CONNECTION_DISCONNECTED
	_packets.clear()
	_departures.clear()
	_hello.clear()
	socket.close()
