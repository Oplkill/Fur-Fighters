extends RefCounted
## Persist Godot audio, window, accessibility and input options in the user profile.

const PATH := "user://settings.cfg"
const VOLUMES := {&"Master": "master", &"Music": "music", &"Effects": "effects",
	&"Gunfire": "gunfire", &"Cinematic": "cinematic"}
const AUDIO_TOGGLES := {"mute_background": "PORT_SETTINGS_MUTE_BACKGROUND",
	"mute_equipment_return": "PORT_SETTINGS_MUTE_EQUIPMENT_RETURN",
	"chat_sounds": "PORT_SETTINGS_CHAT_SOUNDS"}
const EFFECT_TOGGLES := {"legacy_pistol_effects": "PORT_SETTINGS_LEGACY_PISTOL_EFFECTS",
	"fixed_crosshair": "PORT_SETTINGS_FIXED_CROSSHAIR",
	"blood": "PORT_SETTINGS_BLOOD", "gibbing": "PORT_SETTINGS_GIBBING",
	"death_orbit": "PORT_SETTINGS_DEATH_ORBIT"}
enum BulletStyle { SOFT, FULL }
const ACTIONS := [&"move_forward", &"move_back", &"move_left", &"move_right", &"jump",
	&"port_walk", &"port_fire", &"port_next_weapon", &"port_cycle_weapon_up", &"port_cycle_weapon_down",
	&"port_toggle_view", &"port_leave_activity", &"port_chat", &"port_pause", &"look_left", &"look_right", &"look_up", &"look_down"]

static var mute_equipment_return := false
static var legacy_pistol_effects := false
static var fixed_crosshair := false
static var blood := false
static var gibbing := false
static var death_orbit := true
static var follow_fov := 60.0
static var first_person_fov := 60.0
static var bullet_style := BulletStyle.FULL
static var _mute_background := false
static var _master_volume := 100.0


## Read the game settings data.
static func read() -> Dictionary:
	var file := ConfigFile.new()
	file.load(PATH)
	var levels: Dictionary = {}
	for field in VOLUMES.values():
		var fallback := float(file.get_value("audio", "effects", 100.0)) if field == "gunfire" else 100.0
		levels[field] = clampf(float(file.get_value("audio", field, fallback)), 0.0, 100.0)
	var bindings: Variant = file.get_value("controls", "bindings", {})
	var controller_bindings: Variant = file.get_value("controls", "controller_bindings", {})
	var arena_skins: Variant = file.get_value("arena", "skins", {})
	var chat_size: Variant = file.get_value("interface", "chat_size", Vector2(856.0, 250.0))
	return {
		"audio": levels,
		"mute_background": bool(file.get_value("audio", "mute_background", false)),
		"mute_equipment_return": bool(file.get_value("audio", "mute_equipment_return", false)),
		"chat_sounds": bool(file.get_value("audio", "chat_sounds", true)),
		"fullscreen": bool(file.get_value("video", "fullscreen", false)),
		"fov": clampf(float(file.get_value("video", "fov", 60.0)), 45.0, 110.0),
		"first_person_fov": clampf(float(file.get_value("video", "first_person_fov", 60.0)), 45.0, 110.0),
		"view_model": bool(file.get_value("video", "view_model", false)),
		"view_model_distance": clampi(int(file.get_value("video", "view_model_distance", 100)), 50, 160),
		"legacy_pistol_effects": bool(file.get_value("video", "legacy_pistol_effects", false)),
		"fixed_crosshair": bool(file.get_value("video", "fixed_crosshair", false)),
		"blood": bool(file.get_value("video", "blood", false)),
		"gibbing": bool(file.get_value("video", "gibbing", false)),
		"death_orbit": bool(file.get_value("video", "death_orbit", true)),
		"fps_limit": maxi(5, int(file.get_value("video", "fps_limit", 144))),
		"bullet_style": clampi(int(file.get_value("video", "bullet_style", BulletStyle.FULL)), 0, 1),
		"hud": clampf(float(file.get_value("interface", "hud_scale", 100.0)), 75.0, 160.0),
		"chat_size": Vector2(clampf(chat_size.x, 450.0, 1100.0), clampf(chat_size.y, 150.0, 600.0)) \
			if chat_size is Vector2 else Vector2(800.0, 250.0),
		"locale": String(file.get_value("interface", "locale", TranslationServer.get_locale())),
		"sensitivity": clampf(float(file.get_value("controls", "mouse_sensitivity", 100.0)), 25.0, 250.0),
		"controller_sensitivity": clampf(float(file.get_value("controls", "controller_sensitivity", 100.0)), 25.0, 250.0),
		"bindings": bindings if bindings is Dictionary else {},
		"controller_bindings": controller_bindings if controller_bindings is Dictionary else {},
		"arena": {
			"player_name": String(file.get_value("arena", "player_name", "")),
			"internet": bool(file.get_value("arena", "internet", false)),
			"relay_url": String(file.get_value("arena", "relay_url", "ws://127.0.0.1:9081/relay")),
			"address": String(file.get_value("arena", "address", "127.0.0.1")),
			"port": clampi(int(file.get_value("arena", "port", 31400)), 1024, 65535),
			"map": StringName(file.get_value("arena", "map", "")),
			"character": clampi(int(file.get_value("arena", "character", 0)), 0, 5),
			"duration": clampi(int(file.get_value("arena", "duration", 10)), 0, 60),
			"score_limit": clampi(int(file.get_value("arena", "score_limit", 10)), 0, 100),
			"rules": int(file.get_value("arena", "rules", 0)) & 7,
			"rebalance": bool(file.get_value("arena", "rebalance", true)),
			"allow_join_in_progress": bool(file.get_value("arena", "allow_join_in_progress", true)),
			"team_mode": bool(file.get_value("arena", "team_mode", false)),
			"match_mode": clampi(int(file.get_value("arena", "match_mode",
				1 if file.get_value("arena", "team_mode", false) else 0)), 0, 6),
			"modifiers": int(file.get_value("arena", "modifiers", 0)) & 0x1e0,
			"team": clampi(int(file.get_value("arena", "team", 0)), 0, 2),
			"shoulder": clampi(int(file.get_value("arena", "shoulder", 0)), -1, 1),
			"standard_hud": bool(file.get_value("arena", "standard_hud", false)),
			"skins": arena_skins if arena_skins is Dictionary else {},
		},
	}


## Write the supplied state to its destination.
static func write(state: Dictionary) -> Error:
	var file := ConfigFile.new()
	file.load(PATH)
	for field in VOLUMES.values():
		file.set_value("audio", field, state.audio[field])
	for field in AUDIO_TOGGLES:
		file.set_value("audio", field, state.get(field, true if field == "chat_sounds" else false))
	file.set_value("video", "fullscreen", state.fullscreen)
	file.set_value("video", "fov", state.fov)
	file.set_value("video", "first_person_fov", state.get("first_person_fov", 60.0))
	file.set_value("video", "view_model", state.get("view_model", false))
	file.set_value("video", "view_model_distance", clampi(int(state.get("view_model_distance", 100)), 50, 160))
	for field in EFFECT_TOGGLES:
		file.set_value("video", field, bool(state.get(field, field == "death_orbit")))
	file.set_value("video", "fps_limit", maxi(5, int(state.get("fps_limit", 144))))
	file.set_value("video", "bullet_style", clampi(int(state.get("bullet_style", BulletStyle.FULL)), 0, 1))
	file.set_value("interface", "hud_scale", state.hud)
	file.set_value("interface", "chat_size", state.get("chat_size", Vector2(856.0, 250.0)))
	var locale: String = state.get("locale", "")
	if locale in TranslationServer.get_loaded_locales():
		file.set_value("interface", "locale", locale)
	file.set_value("controls", "mouse_sensitivity", state.sensitivity)
	file.set_value("controls", "bindings", state.bindings)
	file.set_value("controls", "controller_sensitivity", state.get("controller_sensitivity", 100.0))
	file.set_value("controls", "controller_bindings", state.get("controller_bindings", {}))
	var arena: Dictionary = state.get("arena", {})
	if not arena.is_empty():
		file.set_value("arena", "player_name", arena.get("player_name", ""))
		file.set_value("arena", "internet", bool(arena.get("internet", false)))
		file.set_value("arena", "relay_url", arena.get("relay_url", "ws://127.0.0.1:9081/relay"))
		file.set_value("arena", "address", arena.get("address", "127.0.0.1"))
		file.set_value("arena", "port", clampi(int(arena.get("port", 31400)), 1024, 65535))
		file.set_value("arena", "map", String(arena.get("map", "")))
		file.set_value("arena", "character", clampi(int(arena.get("character", 0)), 0, 5))
		file.set_value("arena", "duration", clampi(int(arena.get("duration", 10)), 0, 60))
		file.set_value("arena", "score_limit", clampi(int(arena.get("score_limit", 10)), 0, 100))
		file.set_value("arena", "rules", int(arena.get("rules", 0)) & 7)
		file.set_value("arena", "rebalance", bool(arena.get("rebalance", true)))
		file.set_value("arena", "allow_join_in_progress", bool(arena.get("allow_join_in_progress", true)))
		file.set_value("arena", "team_mode", bool(arena.get("team_mode", false)))
		file.set_value("arena", "match_mode", int(arena.get("match_mode", 0)))
		file.set_value("arena", "modifiers", int(arena.get("modifiers", 0)) & 0x1e0)
		file.set_value("arena", "team", clampi(int(arena.get("team", 0)), 0, 2))
		file.set_value("arena", "shoulder", clampi(int(arena.get("shoulder", 0)), -1, 1))
		file.set_value("arena", "standard_hud", bool(arena.get("standard_hud", false)))
		if file.has_section_key("arena", "weapon_balance"):
			file.erase_section_key("arena", "weapon_balance")
		file.set_value("arena", "skins", arena.get("skins", {}))
	var pending := PATH + ".pending"
	var result := file.save(pending)
	if result != OK:
		return result
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(pending), ProjectSettings.globalize_path(PATH))


## Apply the supplied state for the game settings.
static func apply(state: Dictionary) -> void:
	var locale: String = state.get("locale", "")
	if locale in TranslationServer.get_loaded_locales():
		TranslationServer.set_locale(locale)
	mute_equipment_return = bool(state.get("mute_equipment_return", false))
	legacy_pistol_effects = bool(state.get("legacy_pistol_effects", false))
	fixed_crosshair = bool(state.get("fixed_crosshair", false))
	blood = bool(state.get("blood", false))
	gibbing = bool(state.get("gibbing", false))
	death_orbit = bool(state.get("death_orbit", true))
	follow_fov = clampf(float(state.get("fov", 60.0)), 45.0, 110.0)
	first_person_fov = clampf(float(state.get("first_person_fov", 60.0)), 45.0, 110.0)
	Engine.max_fps = maxi(5, int(state.get("fps_limit", 144)))
	# At 5 rendered FPS, sixty physics ticks need twelve steps per rendered frame.
	# The default eight-step ceiling would otherwise slow gameplay below 7.5 FPS.
	Engine.max_physics_steps_per_frame = maxi(Engine.max_physics_steps_per_frame,
		ceili(float(Engine.physics_ticks_per_second) / Engine.max_fps) + 1)
	bullet_style = clampi(int(state.get("bullet_style", BulletStyle.FULL)), 0, 1)
	_mute_background = bool(state.get("mute_background", false))
	_master_volume = float(state.audio.master)
	for bus in VOLUMES:
		var index := AudioServer.get_bus_index(bus)
		if index >= 0:
			var percentage := float(state.audio[VOLUMES[bus]]) / 100.0
			AudioServer.set_bus_mute(index, percentage == 0.0)
			AudioServer.set_bus_volume_db(index, linear_to_db(maxf(0.0001, percentage)))
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if state.fullscreen else DisplayServer.WINDOW_MODE_WINDOWED)
		apply_audio_focus(DisplayServer.window_is_focused())
	var controller: Dictionary = state.get("controller_bindings", {})
	for action in ACTIONS:
		_apply_binding(action, state.bindings.get(String(action), {}), controller.get(String(action), {}))


## Apply the audio focus.
static func apply_audio_focus(focused: bool) -> void:
	AudioServer.set_bus_mute(0, _master_volume == 0.0 or (_mute_background and not focused))


## Return [code]null[/code] when [code]not encoded is Dictionary[/code].
static func binding_event(encoded: Variant) -> InputEvent:
	if not encoded is Dictionary:
		return null
	var value := int(encoded.get("value", -1))
	match encoded.get("type", ""):
		"key":
			if value > 0 and value < (1 << 25):
				var key := InputEventKey.new()
				key.physical_keycode = value as Key
				return key
		"mouse":
			if value in range(1, 10):
				var mouse := InputEventMouseButton.new()
				mouse.button_index = value as MouseButton
				return mouse
		"controller_button":
			if value in range(JOY_BUTTON_MAX):
				var button := InputEventJoypadButton.new()
				button.device = -1
				button.button_index = value as JoyButton
				return button
		"controller_axis":
			if value in range(JOY_AXIS_MAX):
				var axis := InputEventJoypadMotion.new()
				axis.device = -1
				axis.axis = value as JoyAxis
				axis.axis_value = -1.0 if float(encoded.get("direction", 1.0)) < 0.0 else 1.0
				return axis
	return null


## Apply the binding.
static func _apply_binding(action: StringName, desktop_encoded: Variant, controller_encoded: Variant) -> void:
	var desktop := binding_event(desktop_encoded)
	var controller := binding_event(controller_encoded)
	var stock: Array = ProjectSettings.get_setting("input/" + String(action)).events
	InputMap.action_erase_events(action)
	for old: InputEvent in stock:
		var from_controller := old is InputEventJoypadButton or old is InputEventJoypadMotion
		if (from_controller and controller == null) or (not from_controller and desktop == null):
			InputMap.action_add_event(action, old)
	if desktop != null:
		InputMap.action_add_event(action, desktop)
	if controller != null:
		InputMap.action_add_event(action, controller)
