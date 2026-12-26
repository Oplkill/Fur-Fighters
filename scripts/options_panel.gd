extends PanelContainer
## Edit the shared audio, video and input settings from the title or pause menu.

const Settings := preload("res://scripts/game_settings.gd")
const ControlsPage := preload("res://scripts/interface/control_bindings_page.gd")

## Reports the result after a save attempt.
signal saved(state: Dictionary)
## Emitted when the panel closes and control returns to its caller.
signal closed

var _configuration: Dictionary
var _ranges: Dictionary[String, HSlider] = {}
var _fullscreen: CheckBox
var _view_model: CheckBox
var _language: OptionButton
var _bullet_style: OptionButton
var _fps_limit: SpinBox
var _locales := PackedStringArray()
var _audio_toggles: Dictionary[String, CheckBox] = {}
var _effect_toggles: Dictionary[String, CheckBox] = {}
var _settings_page: ScrollContainer
var _controls: ControlsPage
var _controls_button: Button
var _status: Label


## Initialize the options panel after its scene children become available. Connect scene signals.
func _ready() -> void:
	var margin := MarginContainer.new()
	for edge in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + edge, 4)
	add_child(margin)
	var pages := VBoxContainer.new()
	margin.add_child(pages)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	pages.add_child(scroll)
	_settings_page = scroll
	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 8)
	scroll.add_child(content)
	var title := Label.new()
	title.text = "PORT_SETTINGS"
	title.add_theme_font_size_override("font_size", 24)
	content.add_child(title)
	var table := GridContainer.new()
	table.columns = 2
	table.add_theme_constant_override("h_separation", 24)
	content.add_child(table)
	for field: String in Settings.VOLUMES.values():
		_add_range(table, field, "PORT_SETTINGS_" + field.to_upper(), 0.0, 100.0)
	_add_range(table, "sensitivity", "PORT_SETTINGS_SENSITIVITY", 25.0, 250.0)
	_add_range(table, "controller_sensitivity", "PORT_SETTINGS_CONTROLLER_SENSITIVITY", 25.0, 250.0)
	_add_range(table, "fov", "PORT_SETTINGS_FOV", 45.0, 110.0)
	_add_range(table, "first_person_fov", "PORT_SETTINGS_FIRST_PERSON_FOV", 45.0, 110.0)
	_add_range(table, "view_model_distance", "PORT_SETTINGS_WEAPON_DISTANCE", 50.0, 160.0)
	_add_range(table, "hud", "PORT_SETTINGS_HUD", 75.0, 160.0)
	var fps_label := Label.new()
	fps_label.text = "PORT_SETTINGS_FPS_LIMIT"
	table.add_child(fps_label)
	_fps_limit = SpinBox.new()
	_fps_limit.min_value = 5
	_fps_limit.max_value = 1000
	_fps_limit.allow_greater = true
	_fps_limit.step = 1
	table.add_child(_fps_limit)
	var bullet_label := Label.new()
	bullet_label.text = "PORT_SETTINGS_BULLET_STYLE"
	table.add_child(bullet_label)
	_bullet_style = OptionButton.new()
	_bullet_style.add_item("PORT_SETTINGS_BULLET_SOFT")
	_bullet_style.add_item("PORT_SETTINGS_BULLET_FULL")
	table.add_child(_bullet_style)
	var label := Label.new()
	label.text = "PORT_SETTINGS_LANGUAGE"
	table.add_child(label)
	_language = OptionButton.new()
	table.add_child(_language)
	for code: String in Settings.AUDIO_TOGGLES:
		var toggle := CheckBox.new()
		toggle.text = Settings.AUDIO_TOGGLES[code]
		content.add_child(toggle)
		_audio_toggles[code] = toggle
	_fullscreen = CheckBox.new()
	_fullscreen.text = "PORT_SETTINGS_FULLSCREEN"
	content.add_child(_fullscreen)
	_view_model = CheckBox.new()
	_view_model.text = "PORT_SETTINGS_VIEW_MODEL"
	content.add_child(_view_model)
	for code: String in Settings.EFFECT_TOGGLES:
		var toggle := CheckBox.new()
		toggle.text = Settings.EFFECT_TOGGLES[code]
		content.add_child(toggle)
		_effect_toggles[code] = toggle
	_controls_button = _button(content, "PORT_SETTINGS_CONTROLS", _open_controls)
	_status = Label.new()
	content.add_child(_status)
	var footer := HBoxContainer.new()
	footer.alignment = BoxContainer.ALIGNMENT_END
	content.add_child(footer)
	var config_button := _button(footer, "PORT_SETTINGS_OPEN_FOLDER", _open_config_folder)
	config_button.tooltip_text = ProjectSettings.globalize_path(Settings.PATH)
	_button(footer, "PORT_SETTINGS_CANCEL", cancel)
	_button(footer, "PORT_SETTINGS_APPLY", _commit).theme_type_variation = &"ActionButton"
	_controls = ControlsPage.new()
	_controls.back_requested.connect(_close_controls)
	_controls.apply_requested.connect(_commit)
	pages.add_child(_controls)
	hide()


## Open the options panel.
func open(state: Dictionary) -> void:
	_configuration = state.duplicate(true)
	_status.text = ""
	_controls.hide()
	_settings_page.show()
	for field: String in Settings.VOLUMES.values():
		_ranges[field].value = float(_configuration.audio[field])
	for field: String in ["sensitivity", "controller_sensitivity", "fov", "first_person_fov", "view_model_distance", "hud"]:
		_ranges[field].value = float(_configuration[field])
	_fullscreen.set_pressed_no_signal(_configuration.fullscreen)
	_view_model.set_pressed_no_signal(_configuration.view_model)
	_bullet_style.select(_configuration.get("bullet_style", Settings.BulletStyle.FULL))
	_fps_limit.value = _configuration.get("fps_limit", 144)
	_locales = TranslationServer.get_loaded_locales()
	_locales.sort()
	_language.clear()
	for locale in _locales:
		_language.add_item(TranslationServer.get_locale_name(locale))
	var current: String = _configuration.get("locale", TranslationServer.get_locale())
	var language_index := _locales.find(current)
	if language_index < 0:
		language_index = _locales.find(current.get_slice("_", 0))
	_language.select(maxi(0, language_index))
	_language.disabled = _locales.size() < 2
	for code in _audio_toggles:
		_audio_toggles[code].set_pressed_no_signal(_configuration.get(code, false))
	for code in _effect_toggles:
		_effect_toggles[code].set_pressed_no_signal(_configuration.get(code, code == "death_orbit"))
	show()
	_fullscreen.grab_focus()


## Cancel the options panel.
func cancel() -> void:
	_controls.hide()
	hide()
	closed.emit()


## Add a range. Update text, X, and min value.
func _add_range(table: GridContainer, code: String, label: String, low: float, high: float) -> void:
	var title := Label.new()
	title.text = label
	table.add_child(title)
	var row := HBoxContainer.new()
	table.add_child(row)
	var slider := HSlider.new()
	slider.custom_minimum_size.x = 210.0
	slider.min_value = low
	slider.max_value = high
	slider.step = 1.0
	row.add_child(slider)
	var value := Label.new()
	value.custom_minimum_size.x = 37.0
	value.text = str(roundi(low))
	row.add_child(value)
	slider.value_changed.connect(func(number: float) -> void: value.text = str(roundi(number)))
	_ranges[code] = slider


## Return the button for the supplied arguments.
func _button(parent: Node, key: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = key
	button.pressed.connect(callback)
	parent.add_child(button)
	return button


## Open controls. Update visibility.
func _open_controls() -> void:
	_settings_page.hide()
	_controls.open(_configuration)


## Close controls. Update visibility.
func _close_controls() -> void:
	_controls.hide()
	_settings_page.show()
	_controls_button.grab_focus()


## Handle input events used by the options panel. Sample player input and consume handled input.
func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if _controls.visible:
		if _controls.handle_input(event):
			get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		cancel()


## Create the editable config when needed and reveal its containing folder.
func _open_config_folder() -> void:
	var folder := ProjectSettings.globalize_path(Settings.PATH.get_base_dir())
	var result := DirAccess.make_dir_recursive_absolute(folder)
	if result == OK and not FileAccess.file_exists(Settings.PATH):
		result = Settings.write(Settings.read())
	if result == OK:
		preload("res://scripts/arena/bot_identity.gd").names()
	if result == OK:
		result = OS.shell_open(folder)
	_status.text = "" if result == OK else tr(&"PORT_SETTINGS_FOLDER_ERROR")


## Update fullscreen, locale, and text.
func _commit() -> void:
	_fps_limit.apply()
	for field: String in Settings.VOLUMES.values():
		_configuration.audio[field] = _ranges[field].value
	for field: String in ["sensitivity", "controller_sensitivity", "fov", "first_person_fov", "view_model_distance", "hud"]:
		_configuration[field] = _ranges[field].value
	_configuration.fullscreen = _fullscreen.button_pressed
	_configuration.view_model = _view_model.button_pressed
	_configuration.bullet_style = _bullet_style.selected
	_configuration.fps_limit = maxi(5, int(_fps_limit.value))
	if _language.selected in range(_locales.size()):
		_configuration.locale = _locales[_language.selected]
	for code in _audio_toggles:
		_configuration[code] = _audio_toggles[code].button_pressed
	for code in _effect_toggles:
		_configuration[code] = _effect_toggles[code].button_pressed
	if Settings.write(_configuration) != OK:
		_status.text = tr(&"PORT_PROFILE_ERROR")
		_close_controls()
		return
	Settings.apply(_configuration)
	saved.emit(_configuration)
	cancel()
