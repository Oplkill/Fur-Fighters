extends VBoxContainer
## Edit bindings in the parent settings draft. Only the parent applies the draft.

const Settings := preload("res://scripts/game_settings.gd")
const DESKTOP := &"bindings"
const CONTROLLER := &"controller_bindings"

## Requests back from the owning scene.
signal back_requested
## Save through the owning settings panel, including its other pending changes.
signal apply_requested

var _draft: Dictionary
var _desktop_buttons: Dictionary[StringName, Button] = {}
var _controller_buttons: Dictionary[StringName, Button] = {}
var _actions: Dictionary[StringName, Label] = {}
var _capture_action: StringName
var _capture_field: StringName
var _instructions: Label
var _back: Button


## Initialize the control bindings page after its scene children become available. Connect scene
## signals.
func _ready() -> void:
	add_theme_constant_override("separation", 8)
	var title := Label.new()
	title.text = "PORT_SETTINGS_CONTROLS"
	title.add_theme_font_size_override("font_size", 24)
	add_child(title)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.y = 340.0
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	add_child(scroll)
	var table := GridContainer.new()
	table.columns = 3
	table.add_theme_constant_override("h_separation", 12)
	table.add_theme_constant_override("v_separation", 4)
	table.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(table)
	for heading: String in ["PORT_SETTINGS_CONTROL_ACTION", "PORT_SETTINGS_CONTROL_DESKTOP", "PORT_SETTINGS_CONTROL_GAMEPAD"]:
		var label := Label.new()
		label.text = heading
		table.add_child(label)
	for action: StringName in Settings.ACTIONS:
		var label := Label.new()
		label.text = "PORT_BIND_" + String(action).to_upper()
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		table.add_child(label)
		_actions[action] = label
		_desktop_buttons[action] = _binding_button(table, action, DESKTOP)
		_controller_buttons[action] = _binding_button(table, action, CONTROLLER)

	_instructions = Label.new()
	_instructions.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_instructions.custom_minimum_size.y = 42.0
	add_child(_instructions)
	var footer := HBoxContainer.new()
	footer.alignment = BoxContainer.ALIGNMENT_END
	add_child(footer)
	var defaults := Button.new()
	defaults.text = "PORT_SETTINGS_DEFAULT_KEYS"
	defaults.pressed.connect(_reset_defaults)
	footer.add_child(defaults)
	_back = Button.new()
	_back.text = "PORT_SETTINGS_CONTROL_BACK"
	_back.pressed.connect(back_requested.emit)
	footer.add_child(_back)
	var apply := Button.new()
	apply.text = "PORT_SETTINGS_APPLY"
	apply.theme_type_variation = &"ActionButton"
	apply.pressed.connect(apply_requested.emit)
	footer.add_child(apply)
	hide()


## Open the control bindings page.
func open(draft: Dictionary) -> void:
	_draft = draft
	_capture_action = &""
	_refresh_buttons()
	show()
	_desktop_buttons[Settings.ACTIONS[0]].grab_focus()


## Handle input. Sample player input.
func handle_input(event: InputEvent) -> bool:
	if _capture_action.is_empty():
		if event.is_action_pressed(&"ui_cancel"):
			back_requested.emit()
			return true
		return false

	if event is InputEventKey and event.pressed and event.physical_keycode == KEY_ESCAPE:
		_finish_capture()
		return true

	var binding: Dictionary = {}
	if _capture_field == DESKTOP:
		if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode != 0:
			binding = {"type": "key", "value": int(event.physical_keycode)}
		elif event is InputEventMouseButton and event.pressed and event.button_index in range(1, 10):
			binding = {"type": "mouse", "value": int(event.button_index)}
	elif event is InputEventJoypadButton and event.pressed:
		binding = {"type": "controller_button", "value": int(event.button_index)}
	elif event is InputEventJoypadMotion and absf(event.axis_value) >= 0.75:
		binding = {"type": "controller_axis", "value": int(event.axis), "direction": signf(event.axis_value)}
	if not binding.is_empty():
		_draft[_capture_field][String(_capture_action)] = binding
		_finish_capture()
	return true


## Return the binding button for the supplied arguments.
func _binding_button(table: GridContainer, action: StringName, field: StringName) -> Button:
	var button := Button.new()
	button.custom_minimum_size.x = 144.0
	button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	button.pressed.connect(_start_capture.bind(action, field))
	table.add_child(button)
	return button


## Start the capture. Update capture action, capture field, and text.
func _start_capture(action: StringName, field: StringName) -> void:
	_capture_action = action
	_capture_field = field
	var prompt := &"PORT_SETTINGS_CAPTURE_DESKTOP" if field == DESKTOP else &"PORT_SETTINGS_CAPTURE_GAMEPAD"
	_instructions.text = tr(prompt).format({"action": tr(_actions[action].text)})


## Finish capture.
func _finish_capture() -> void:
	_capture_action = &""
	_refresh_buttons()


## Reset the defaults.
func _reset_defaults() -> void:
	_draft[DESKTOP] = {}
	_draft[CONTROLLER] = {}
	_finish_capture()


## Refresh buttons. Update text and tooltip text.
func _refresh_buttons() -> void:
	for action: StringName in Settings.ACTIONS:
		for field: StringName in [DESKTOP, CONTROLLER]:
			var button := _desktop_buttons[action] if field == DESKTOP else _controller_buttons[action]
			var label := _bindings(action, field)
			button.text = label
			button.tooltip_text = label
	_instructions.text = "PORT_SETTINGS_CONTROLS_HINT"


## Return the bindings for the supplied arguments.
func _bindings(action: StringName, field: StringName) -> String:
	var custom := Settings.binding_event(_draft[field].get(String(action)))
	if custom != null:
		return _binding_text(custom)
	var names := PackedStringArray()
	for event: InputEvent in ProjectSettings.get_setting("input/" + String(action)).events:
		var belongs_to_controller := event is InputEventJoypadButton or event is InputEventJoypadMotion
		if belongs_to_controller == (field == CONTROLLER):
			names.append(_binding_text(event))
	return " / ".join(names) if not names.is_empty() else "—"


## Return the binding text for the supplied arguments.
func _binding_text(event: InputEvent) -> String:
	if event is InputEventKey:
		return OS.get_keycode_string(event.physical_keycode)
	if event is InputEventMouseButton:
		return tr(&"PORT_SETTINGS_MOUSE_KEY").format({"number": int(event.button_index)})
	if event is InputEventJoypadButton:
		return tr(&"PORT_SETTINGS_CONTROLLER_BUTTON").format({"number": int(event.button_index)})
	if event is InputEventJoypadMotion:
		return tr(&"PORT_SETTINGS_CONTROLLER_AXIS").format(
			{"number": int(event.axis), "direction": "+" if event.axis_value > 0.0 else "−"})
	return event.as_text()
