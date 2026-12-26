extends Node
## Lobby transport selector. Internet matches use one outbound connection per player.
## A short-lived second connection fetches the directory before joining a room.

enum Transport { DIRECT, INTERNET }

var picker := OptionButton.new()
var code := LineEdit.new()
var password := LineEdit.new()
var _label := Label.new()
var _fields := HBoxContainer.new()
var _browse := Button.new()
var _rooms := PopupMenu.new()
var _invite := Button.new()
var _address: LineEdit
var _port: SpinBox
var _status: Label
var _direct: String
var _relay: String
var _query: WebSocketPeer
var _deadline := 0
var _sent := false


## Use the site's public origin for Web. The local preview runs on two loopback ports.
static func web_endpoint() -> String:
	var location = JavaScriptBridge.get_interface("location")
	var scheme := "wss://" if location.protocol == "https:" else "ws://"
	var host := String(location.host)
	if host in ["127.0.0.1:9080", "localhost:9080"] and scheme == "ws://":
		host = host.trim_suffix(":9080") + ":9081"
	return scheme + host + "/relay"


## Replace two direct connection rows in place to fit the lobby on small screens.
func setup(address: LineEdit, port: SpinBox, status: Label, saved: Dictionary) -> void:
	_address = address
	_port = port
	_status = status
	_direct = saved.address
	_relay = web_endpoint() if OS.has_feature("web") else saved.relay_url
	var grid := address.get_parent()
	grid.get_node("AddressLabel").hide()
	picker.add_item(tr(&"PORT_NET_DIRECT"))
	picker.add_item(tr(&"PORT_NET_INTERNET"))
	grid.add_child(picker)
	grid.move_child(picker, address.get_index())
	picker.disabled = OS.has_feature("web")
	picker.item_selected.connect(_select)
	_label.text = "PORT_NET_ROOM"
	grid.add_child(_label)
	grid.move_child(_label, port.get_index() + 1)
	grid.add_child(_fields)
	grid.move_child(_fields, _label.get_index() + 1)
	code.max_length = 8
	code.placeholder_text = "PORT_NET_CODE"
	code.custom_minimum_size.x = 128
	password.custom_minimum_size.x = 240
	password.max_length = 64
	password.secret = true
	password.placeholder_text = "PORT_NET_PASSWORD"
	password.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_browse.text = "PORT_NET_BROWSE"
	_browse.pressed.connect(_list_rooms)
	_fields.add_child(code)
	_fields.add_child(password)
	_fields.add_child(_browse)
	_fields.add_child(_rooms)
	_rooms.index_pressed.connect(_choose)
	var content := grid.get_parent()
	content.add_child(_invite)
	content.move_child(_invite, status.get_index())
	_invite.pressed.connect(func() -> void: DisplayServer.clipboard_set(code.text))
	_invite.hide()
	_select(Transport.INTERNET if picker.disabled or saved.internet else Transport.DIRECT)
	set_process(false)


## Retain both addresses while switching transport. Passwords never enter settings.
func _select(index: int) -> void:
	cancel_query()
	picker.select(index)
	var online := internet()
	_port.visible = not online
	_port.get_parent().get_node("PortLabel").visible = not online
	_label.visible = online
	_fields.visible = online
	_address.text = _relay if online else _direct
	_address.editable = not picker.disabled
	_address.placeholder_text = "wss://example.org/relay" if online else "127.0.0.1"
	if not _address.text_changed.is_connected(_address_changed):
		_address.text_changed.connect(_address_changed)


func _address_changed(value: String) -> void:
	cancel_query()
	if internet():
		_relay = value.strip_edges()
	else:
		_direct = value.strip_edges()


func internet() -> bool:
	return picker.selected == Transport.INTERNET


func endpoint() -> String:
	return _relay if internet() else ""


func valid() -> bool:
	if not internet() or _relay.begins_with("ws://") or _relay.begins_with("wss://"):
		return true
	_status.text = tr(&"PORT_NET_URL")
	return false


func save_into(settings: Dictionary) -> void:
	settings.address = _direct
	settings.relay_url = _relay
	settings.internet = internet()


## Keep the assigned code visible independently of status and readiness messages.
func admitted(value: String) -> void:
	code.text = value
	_invite.text = tr(&"PORT_NET_COPY") % value
	_invite.show()


func disconnected(error: String) -> void:
	_invite.hide()
	match error:
		"denied": _status.text = tr(&"PORT_NET_DENIED")
		"version": _status.text = tr(&"PORT_NET_VERSION")
		"full": _status.text = tr(&"PORT_NET_FULL")
		_: _status.text = tr(&"PORT_ARENA_DISCONNECTED")


## Browse only compatible public rooms. A protected room requires its code.
func _list_rooms() -> void:
	if not valid():
		return
	_query = WebSocketPeer.new()
	_query.inbound_buffer_size = 262144
	_sent = false
	_deadline = Time.get_ticks_msec() + 10000
	if _query.connect_to_url(_relay) != OK:
		_query_failed()
		return
	_status.text = tr(&"PORT_ARENA_CONNECTING")
	_browse.disabled = true
	set_process(true)


func _process(_delta: float) -> void:
	_query.poll()
	if _query.get_ready_state() == WebSocketPeer.STATE_OPEN and not _sent:
		_query.send_text(JSON.stringify({"op": "list", "version": PortArenaSession.PROTOCOL}))
		_sent = true
	if _query.get_available_packet_count() > 0:
		var response: Variant = JSON.parse_string(_query.get_packet().get_string_from_utf8())
		cancel_query()
		if response is Dictionary and response.get("rooms") is Array:
			_show_rooms(response.rooms)
		else:
			_query_failed()
	elif _query.get_ready_state() == WebSocketPeer.STATE_CLOSED or Time.get_ticks_msec() >= _deadline:
		_query_failed()


func _show_rooms(entries: Array) -> void:
	_rooms.clear()
	for entry in entries:
		if entry is Dictionary and entry.get("code") is String:
			_rooms.add_item("%s  ·  %s  ·  %s  (%d)" % [entry.code, entry.get("name", ""),
				entry.get("map", ""), int(entry.get("players", 0))])
			_rooms.set_item_metadata(_rooms.item_count - 1, entry.code)
	if _rooms.item_count == 0:
		_status.text = tr(&"PORT_NET_EMPTY")
		return
	_status.text = ""
	_rooms.popup_centered(Vector2i(520, mini(420, 45 * _rooms.item_count)))


func _choose(index: int) -> void:
	code.text = _rooms.get_item_metadata(index)
	password.clear()
	code.grab_focus()


func _query_failed() -> void:
	cancel_query()
	_status.text = tr(&"PORT_ARENA_JOIN_FAILED")


func cancel_query() -> void:
	set_process(false)
	if _query != null:
		_query.close()
		_query = null
		_status.text = ""
	_browse.disabled = false
