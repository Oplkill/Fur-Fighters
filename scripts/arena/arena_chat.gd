extends CanvasLayer
## Bounded arena chat with a scrollable history and optional local typing cues.

const Settings := preload("res://scripts/game_settings.gd")
const TYPE_SOUND := "res://generated/audio/samples/furfighters/sample_0122.wav"
const BACKSPACE_SOUND := "res://generated/audio/samples/furfighters/sample_0125.wav"
const FLOOD_MS := 1500
const MAX_LINES := 50

var _arena: PortArenaSession
var _root: Control
var _log_panel: PanelContainer
var _scroll: ScrollContainer
var _lines: VBoxContainer
var _entry: LineEdit
var _status: Label
var _last_send := -2000
var _previous_text := ""
var _hide_left := 5.0
var _menu_open := false
var _resizing := false


## Build the compact log and input widgets after the arena lobby enters the tree.
func _ready() -> void:
	layer = 8
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	_log_panel = PanelContainer.new()
	_log_panel.anchor_top = 1.0
	_log_panel.anchor_bottom = 1.0
	_log_panel.offset_left = 24.0
	_log_panel.offset_top = -290.0
	var saved_size: Vector2 = Settings.read().chat_size
	_log_panel.offset_right = 24.0 + saved_size.x
	_log_panel.offset_top = -110.0 - saved_size.y
	_log_panel.offset_bottom = -110.0
	_log_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_log_panel)
	_log_panel.hide()
	_scroll = ScrollContainer.new()
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_log_panel.add_child(_scroll)
	_lines = VBoxContainer.new()
	_lines.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_lines)
	_entry = LineEdit.new()
	_entry.anchor_top = 1.0
	_entry.anchor_bottom = 1.0
	_entry.offset_left = 24.0
	_entry.offset_top = -98.0
	_entry.offset_right = 880.0
	_entry.offset_bottom = -58.0
	_entry.max_length = 56
	_entry.text_changed.connect(_text_changed)
	_entry.text_submitted.connect(_submit)
	_root.add_child(_entry)
	_entry.hide()
	_status = Label.new()
	_status.anchor_top = 1.0
	_status.anchor_bottom = 1.0
	_status.offset_left = 24.0
	_status.offset_top = -52.0
	_status.offset_right = 880.0
	_status.offset_bottom = -22.0
	_status.add_theme_color_override("font_color", Color(1.0, 0.65, 0.3))
	_root.add_child(_status)
	_status.hide()


## Hide an idle log after five seconds, but never hide it while the user is typing.
func _process(delta: float) -> void:
	if _entry.visible or not _log_panel.visible:
		return
	_hide_left = maxf(0.0, _hide_left - delta)
	if _hide_left == 0.0:
		_log_panel.hide()


## Track the ESC menu for mouse resizing and wheel scrolling.
func set_menu_open(open: bool) -> void:
	_menu_open = open
	if not open and _resizing:
		_resizing = false
		_save_size()


## Connect the session's host-approved message stream.
func bind(arena: PortArenaSession) -> void:
	_arena = arena
	_arena.chat_message.connect(_receive)


## Toggle the input with the configured chat action and keep the world running.
func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"port_chat"):
		get_viewport().set_input_as_handled()
		if _entry.visible:
			_close()
		else:
			_open()
	elif _entry.visible and not _menu_open and event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		_close()
	elif _entry.visible and (event.is_action_pressed(&"ui_up") or event.is_action_pressed(&"ui_down")):
		get_viewport().set_input_as_handled()
		_scroll.scroll_vertical += -24 if event.is_action_pressed(&"ui_up") else 24
	elif _log_panel.visible and event is InputEventKey and event.pressed and not event.echo \
			and event.physical_keycode in [KEY_PAGEUP, KEY_PAGEDOWN]:
		get_viewport().set_input_as_handled()
		_scroll.scroll_vertical += -80 if event.physical_keycode == KEY_PAGEUP else 80
	elif _menu_open and event is InputEventMouseButton and event.pressed \
			and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		get_viewport().set_input_as_handled()
		_scroll.scroll_vertical += -24 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 24


## Resize the log from its lower-right corner while the ESC menu is open.
func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and _resizing:
		get_viewport().set_input_as_handled()
		var next: Vector2 = _log_panel.size + event.relative
		next.x = clampf(next.x, 450.0, 1100.0)
		next.y = clampf(next.y, 150.0, 600.0)
		_log_panel.offset_right = _log_panel.offset_left + next.x
		_log_panel.offset_top = _log_panel.offset_bottom - next.y
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed and _menu_open and _log_panel.visible:
			var rect := _log_panel.get_global_rect()
			var handle := Rect2(rect.end - Vector2(24.0, 24.0), Vector2(24.0, 24.0))
			if handle.has_point(event.position):
				_resizing = true
				get_viewport().set_input_as_handled()
		elif not event.pressed and _resizing:
			_resizing = false
			_save_size()
			get_viewport().set_input_as_handled()


## Persist the resized chat log in the shared config.
func _save_size() -> void:
	var state := Settings.read()
	state.chat_size = _log_panel.size
	Settings.write(state)


## Open the editor without pausing the round.
func _open() -> void:
	_entry.clear()
	_previous_text = ""
	_entry.placeholder_text = tr(&"PORT_CHAT_ENTER")
	_status.hide()
	_entry.show()
	_log_panel.visible = _lines.get_child_count() > 0
	_hide_left = 5.0
	_log_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_entry.grab_focus()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_arena.set_input_suspended(true)


## Close the editor and restore gameplay input.
func _close() -> void:
	_entry.hide()
	_status.hide()
	_hide_left = 5.0
	_log_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_arena.set_input_suspended(false)
	_arena._capture_pointer()


## Submit a non-empty message if the local 1.5-second interval has elapsed.
func _submit(text: String) -> void:
	var clean := text.strip_edges().left(56)
	if clean.is_empty():
		_close()
		return
	var now := Time.get_ticks_msec()
	if now - _last_send < FLOOD_MS:
		_status.text = tr(&"PORT_CHAT_FLOOD")
		_status.show()
		return
	_last_send = now
	_arena.send_chat(clean)
	_close()


## Play a distinct cue for added and removed characters.
func _text_changed(text: String) -> void:
	if not _entry.visible or not Settings.read().chat_sounds:
		_previous_text = text
		return
	_play(BACKSPACE_SOUND if text.length() < _previous_text.length() else TYPE_SOUND)
	_previous_text = text


## Append one label and cap the retained history.
func _receive(player_name: String, text: String, spectator: bool) -> void:
	var label := Label.new()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.text = "%s%s: %s" % [player_name, " (%s)" % tr(&"PORT_CHAT_SPECTATOR") if spectator else "", text]
	_lines.add_child(label)
	_log_panel.show()
	_hide_left = 5.0
	while _lines.get_child_count() > MAX_LINES:
		var old := _lines.get_child(0)
		_lines.remove_child(old)
		old.queue_free()
	_scroll_to_end.call_deferred()


## Follow newly received messages unless the user scrolls the open log.
func _scroll_to_end() -> void:
	await get_tree().process_frame
	if not is_instance_valid(_scroll):
		return
	_scroll.scroll_vertical = int(_scroll.get_v_scroll_bar().max_value)
	await get_tree().process_frame
	if is_instance_valid(_scroll):
		_scroll.scroll_vertical = int(_scroll.get_v_scroll_bar().max_value)


## Play a local typing cue on the Effects bus.
func _play(path: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var voice := AudioStreamPlayer.new()
	voice.bus = &"Effects"
	voice.stream = load(path) as AudioStreamWAV
	add_child(voice)
	voice.finished.connect(voice.queue_free)
	voice.play()
