extends Node
## Lobby transport selector. Internet matches use one outbound connection per player.
## Reuse the directory connection for live listings, host latency and the selected game.

signal join_requested(directory: WebSocketPeer, row: int)

enum Transport { DIRECT, INTERNET }
enum Column { HOST, MAP, MODE, PLAYERS, PING }

const Rules := preload("res://scripts/arena/match_rules.gd")
const REFRESH_MS := 3000
const TIMEOUT_MS := 10000

var picker := OptionButton.new()
var _browse: Button
var _dialog := ConfirmationDialog.new()
var _rooms := Tree.new()
var _rows: Dictionary[int, TreeItem] = {}
var _hint := Label.new()
var _titles := {}
var _address: LineEdit
var _port: SpinBox
var _status: Label
var _direct: String
var _relay: String
var _query: WebSocketPeer
var _deadline := 0
var _next_request := 0
var _sample := 0
var _sent_at := 0
var _last_reply: Dictionary[int, int] = {}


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


## Keep the host, arena, localized mode, occupancy and latency aligned across refreshes.
func _build_dialog() -> void:
	_dialog.title = tr(&"PORT_NET_BROWSE")
	_dialog.ok_button_text = tr(&"PORT_ARENA_JOIN")
	_dialog.cancel_button_text = tr(&"PORT_ARENA_BACK")
	_dialog.dialog_hide_on_ok = false
	_dialog.confirmed.connect(_join_selection)
	_dialog.canceled.connect(cancel_query)

	var content := VBoxContainer.new()
	_dialog.add_child(content)
	content.add_child(_hint)
	content.add_child(_rooms)
	_rooms.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_rooms.columns = Column.size()
	_rooms.hide_root = true
	_rooms.select_mode = Tree.SELECT_ROW
	_rooms.column_titles_visible = true
	var titles := [&"PORT_NET_HOST", &"PORT_ARENA_MAP", &"PORT_ARENA_MODE", &"PORT_NET_PLAYERS", &"PORT_NET_PING"]
	var widths := [215, 265, 210, 100, 105]
	for column in Column.size():
		_rooms.set_column_title(column, tr(titles[column]))
		_rooms.set_column_custom_minimum_width(column, widths[column])
		_rooms.set_column_expand(column, true)
		_rooms.set_column_expand_ratio(column, widths[column])
	_rooms.item_selected.connect(func() -> void: _dialog.get_ok_button().disabled = false)
	_rooms.item_activated.connect(_join_selection)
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
	_dialog.popup_centered_clamped(Vector2i(960, 430))
	_rooms.grab_focus()
	_connect_directory()


## Retry transport failures while the directory is visible, including an initially empty list.
func _connect_directory() -> void:
	_clear_rows()
	_hint.text = tr(&"PORT_ARENA_CONNECTING")
	_query = PortArenaSession.RelayPeer.new_socket()
	_deadline = Time.get_ticks_msec() + TIMEOUT_MS
	_next_request = 0
	set_process(true)
	if _query.connect_to_url(_relay) != OK:
		_query_failed()


## One outstanding request per socket. Late probe replies cannot update a newer sample.
func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if not _dialog.visible:
		cancel_query()
		return
	if _query == null:
		if now >= _next_request:
			_connect_directory()
		return
	_query.poll()
	while _query != null and _query.get_available_packet_count() > 0:
		var response: Variant = JSON.parse_string(_query.get_packet().get_string_from_utf8())
		if not response is Dictionary:
			_query_failed()
			return
		match response.get("op", ""):
			"rooms":
				if not response.get("rooms") is Array or not _show_rooms(response.rooms):
					_query_failed()
					return
				_deadline = 0
			"pong":
				_show_ping(response, now)
			_:
				_query_failed(response.get("reason") == "version")
				return
	if _query.get_ready_state() == WebSocketPeer.STATE_CLOSED or (_deadline > 0 and now >= _deadline):
		_query_failed()
	elif _query.get_ready_state() == WebSocketPeer.STATE_OPEN and now >= _next_request and (
			_next_request == 0 or _deadline == 0):
		_sample += 1
		_sent_at = now
		_next_request = now + REFRESH_MS
		_deadline = now + TIMEOUT_MS
		_query.send_text(JSON.stringify({"op": "list", "version": PortArenaSession.PROTOCOL,
			"directory": PortArenaSession.DIRECTORY_VERSION, "sample": _sample}))


## Update existing items in place to keep selection, scroll position and double-click targets.
func _show_rooms(entries: Array) -> bool:
	var visible_rows := {}
	for entry in entries:
		if not entry is Dictionary or not entry.get("name") is String or not entry.get("map") is String:
			return false
		var row := int(entry.get("row", -1))
		var mode := int(entry.get("mode", -1))
		if row < 0 or visible_rows.has(row) or mode not in range(Rules.TITLES.size()):
			return false
		visible_rows[row] = true
		if not _rows.has(row):
			var item := _rooms.create_item(_rooms.get_root())
			item.set_metadata(Column.HOST, row)
			for column in Column.size():
				item.set_text_overrun_behavior(column, TextServer.OVERRUN_TRIM_ELLIPSIS)
			_rows[row] = item
		var current := _rows[row]
		current.set_text(Column.HOST, entry.name)
		current.set_text(Column.MAP, _titles.get(entry.map, entry.map))
		current.set_text(Column.MODE, tr(StringName("PORT_MODE_" + Rules.TITLES[mode])))
		current.set_text(Column.PLAYERS, "%d/%d" % [int(entry.get("players", 1)), PortArenaSession.MAX_PLAYERS])
		if _last_reply.get(row, -1) < _sample - 1:
			current.set_text(Column.PING, "—")
	for row in _rows.keys():
		if not visible_rows.has(row):
			_rows[row].free()
			_rows.erase(row)
			_last_reply.erase(row)
	_dialog.get_ok_button().disabled = _rooms.get_selected() == null
	_hint.text = tr(&"PORT_NET_EMPTY" if entries.is_empty() else &"PORT_NET_HINT")
	return true


## Elapsed time covers client → relay → host WebSocket → relay → client.
func _show_ping(response: Dictionary, now: int) -> void:
	var row := int(response.get("row", -1))
	if int(response.get("sample", -1)) == _sample and _rows.has(row):
		_last_reply[row] = _sample
		_rows[row].set_text(Column.PING, tr(&"PORT_NET_MS") % maxi(1, now - _sent_at))


## Hand off the live socket exactly once, using the stable row from the selected item.
func _join_selection() -> void:
	var selected := _rooms.get_selected()
	if selected == null or _query == null:
		return
	var row := int(selected.get_metadata(Column.HOST))
	var directory := _query
	_query = null
	set_process(false)
	_dialog.hide()
	join_requested.emit(directory, row)


func _clear_rows() -> void:
	_dialog.get_ok_button().disabled = true
	_rows.clear()
	_last_reply.clear()
	_rooms.clear()
	_rooms.create_item()


func _query_failed(incompatible := false) -> void:
	cancel_query()
	_clear_rows()
	_hint.text = tr(&"PORT_NET_VERSION" if incompatible else &"PORT_NET_RETRY")
	if not incompatible:
		_next_request = Time.get_ticks_msec() + REFRESH_MS
		set_process(true)


func cancel_query() -> void:
	set_process(false)
	if _query != null:
		_query.close()
		_query = null


func _exit_tree() -> void:
	cancel_query()
