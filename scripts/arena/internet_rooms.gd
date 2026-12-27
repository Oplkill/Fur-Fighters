extends Node
## Lobby transport selector. Internet matches use one outbound connection per player.
## The same connection carries the room list, the selected row and subsequent game traffic.

signal join_requested(directory: WebSocketPeer, row: int)

enum Transport { DIRECT, INTERNET }

var picker := OptionButton.new()
var _browse: Button
var _dialog := ConfirmationDialog.new()
var _rooms := ItemList.new()
var _hint := Label.new()
var _refresh: Button
var _titles := {}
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
func setup(address: LineEdit, port: SpinBox, status: Label, saved: Dictionary,
		browse_button: Button, maps: OptionButton) -> void:
	_browse = browse_button
	for index in maps.item_count:
		_titles[str(maps.get_item_metadata(index))] = maps.get_item_text(index)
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
	_build_dialog()
	_select(Transport.INTERNET if picker.disabled or saved.internet else Transport.DIRECT)
	set_process(false)


## A single click selects a row. Godot emits item_activated on double-click or Enter.
func _build_dialog() -> void:
	_dialog.title = tr(&"PORT_NET_BROWSE")
	_dialog.ok_button_text = tr(&"PORT_ARENA_JOIN")
	_dialog.cancel_button_text = tr(&"PORT_ARENA_BACK")
	_dialog.dialog_hide_on_ok = false
	_dialog.confirmed.connect(_join_selection)
	_dialog.canceled.connect(cancel_query)
	_refresh = _dialog.add_button(tr(&"PORT_NET_REFRESH"), true, "refresh")
	_dialog.custom_action.connect(func(_action: StringName) -> void: _request_rooms())
	var content := VBoxContainer.new()
	_dialog.add_child(content)
	content.add_child(_hint)
	content.add_child(_rooms)
	_rooms.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_rooms.item_selected.connect(func(_index: int) -> void: _dialog.get_ok_button().disabled = false)
	_rooms.item_activated.connect(_activate)
	add_child(_dialog)


## Retain both addresses while switching transport.
func _select(index: int) -> void:
	cancel_query()
	picker.select(index)
	var online := internet()
	_port.visible = not online
	_port.get_parent().get_node("PortLabel").visible = not online
	_browse.text = "PORT_NET_BROWSE" if online else "PORT_ARENA_JOIN"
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


## Let the player reopen the directory after a stale selection or a disconnect.
func disconnected(error: String) -> void:
	match error:
		"not_found": _status.text = tr(&"PORT_NET_NOT_FOUND")
		"version": _status.text = tr(&"PORT_NET_VERSION")
		"full": _status.text = tr(&"PORT_NET_FULL")
		_: _status.text = tr(&"PORT_ARENA_DISCONNECTED")


## Open a modal list so a selection cannot race with a transport change.
func browse() -> void:
	if not valid() or _dialog.visible:
		return
	_status.text = ""
	_dialog.popup_centered_clamped(Vector2i(660, 400))
	_request_rooms()


## Refresh replaces the snapshot and clears its selection before connecting again.
func _request_rooms() -> void:
	cancel_query()
	_rooms.clear()
	_dialog.get_ok_button().disabled = true
	_refresh.disabled = true
	_hint.text = tr(&"PORT_ARENA_CONNECTING")
	_query = PortArenaSession.RelayPeer.new_socket()
	_sent = false
	_deadline = Time.get_ticks_msec() + 10000
	if _query.connect_to_url(_relay) != OK:
		_query_failed()
		return
	set_process(true)


## Poll even after the list arrives to notice a server restart or an expired selection.
func _process(_delta: float) -> void:
	_query.poll()
	if _query.get_ready_state() == WebSocketPeer.STATE_OPEN and not _sent:
		_query.send_text(JSON.stringify({"op": "list", "version": PortArenaSession.PROTOCOL,
			"directory": PortArenaSession.DIRECTORY_VERSION}))
		_sent = true
	if _query.get_available_packet_count() > 0:
		var response: Variant = JSON.parse_string(_query.get_packet().get_string_from_utf8())
		if response is Dictionary and response.get("op") == "rooms" and response.get("rooms") is Array:
			_show_rooms(response.rooms)
		elif response is Dictionary and response.get("reason") == "version":
			_query_failed(&"PORT_NET_VERSION")
		else:
			_query_failed()
	elif _query.get_ready_state() == WebSocketPeer.STATE_CLOSED or (
			_deadline > 0 and Time.get_ticks_msec() >= _deadline):
		_query_failed()


## Preserve server order. Each row addresses the original room even if another host leaves.
func _show_rooms(entries: Array) -> void:
	_deadline = 0
	_refresh.disabled = false
	if entries.is_empty():
		_query_failed(&"PORT_NET_EMPTY")
		return
	for entry in entries:
		if not entry is Dictionary or not entry.get("name") is String or not entry.get("map") is String:
			_query_failed()
			return
		var title: String = _titles.get(entry.map, entry.map)
		_rooms.add_item("%s   ·   %s   ·   %d/%d" % [entry.name, title,
			int(entry.get("players", 1)), PortArenaSession.MAX_PLAYERS])
	_hint.text = tr(&"PORT_NET_HINT")
	_rooms.grab_focus()


func _join_selection() -> void:
	var selected := _rooms.get_selected_items()
	if not selected.is_empty():
		_activate(selected[0])


## Transfer the connection exactly once. Closing the dialog must not disconnect gameplay.
func _activate(index: int) -> void:
	if _query == null or index < 0 or index >= _rooms.item_count:
		return
	var directory := _query
	_query = null
	set_process(false)
	_dialog.hide()
	join_requested.emit(directory, index)


func _query_failed(message := &"PORT_ARENA_JOIN_FAILED") -> void:
	cancel_query()
	_rooms.clear()
	_dialog.get_ok_button().disabled = true
	_refresh.disabled = false
	_hint.text = tr(message)


func cancel_query() -> void:
	set_process(false)
	if _query != null:
		_query.close()
		_query = null


func _exit_tree() -> void:
	cancel_query()
