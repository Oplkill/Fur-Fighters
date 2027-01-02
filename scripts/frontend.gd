extends Control
## Title screen and save-slot owner. Starts campaign sessions, imports saves and opens the arena
## lobby.

const SESSION := preload("res://scenes/session.tscn")
const ARENA_LOBBY := preload("res://scenes/arena_lobby.tscn")
const REPLAYS: Array[PortReplayRecord] = [
	preload("res://generated/replays/demo_0.tres"),
	preload("res://generated/replays/demo_1.tres"),
	preload("res://generated/replays/demo_2.tres"),
]
const DEMO_IDLE_SECONDS := 18000.0 / 60.0
const DEMO_FADE_SECONDS := 40.0 / 60.0
const SLOT_COUNT := 20
const SLOT_DIRECTORY := "user://profiles/"
const CAMPAIGN_LEVELS := "res://scenes/levels/"
const Settings := preload("res://scripts/game_settings.gd")
const OptionsPanel := preload("res://scripts/options_panel.gd")
const HudModel := preload("res://scripts/interface/hud_model.gd")

@onready var menu: Control = $Menu
@onready var slots: ItemList = $Menu/Center/Panel/Content/Slots
@onready var play: Button = $Menu/Center/Panel/Content/Actions/Play
@onready var restart: Button = $Menu/Center/Panel/Content/Actions/Restart
@onready var import_button: Button = $Menu/Center/Panel/Content/Actions/Import
@onready var confirmation: ConfirmationDialog = $ReplaceProfile
@onready var import_file: FileDialog = $ImportFile
@onready var import_preview: ConfirmationDialog = $ImportPreview
@onready var import_slots: OptionButton = $ImportPreview/Slots
@onready var notice: AcceptDialog = $Notice
@onready var options: OptionsPanel = $Options
@onready var options_button: Button = $Menu/Center/Panel/Content/Settings
@onready var title_backdrop: Node3D = $Menu/FrontView/Viewport/TitleBackdrop
@onready var title_music: AudioStreamPlayer = $TitleMusic
@onready var preview: HudModel = $Menu/Showcase/Frame/Content/Character
@onready var preview_name: Label = $Menu/Showcase/Frame/Content/Name

var _active_session: Node
var _paths := PackedStringArray()
var _level_names: Dictionary
var _replacement := ""
var _import_target := ""
var _importer: PortLegacySaveImport
var _import_entries: Array[Dictionary] = []
var _demo_index := 0
var _demo_idle := 0.0


## Connect menu controls and window events. Open a direct level session when requested by the launch
## arguments.
func _ready() -> void:
	Settings.apply(Settings.read())
	var navigation: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://generated/navigation.json"))
	if navigation is Dictionary:
		_level_names = navigation.get("levels", {})
	get_tree().auto_accept_quit = false
	get_window().close_requested.connect(_close_game)
	get_window().focus_entered.connect(Settings.apply_audio_focus.bind(true))
	get_window().focus_exited.connect(Settings.apply_audio_focus.bind(false))
	menu.visibility_changed.connect(_sync_title_presentation)
	resized.connect(_layout_menu)
	_layout_menu()
	_sync_title_presentation()
	var arguments := OS.get_cmdline_user_args()
	var diagnostic := arguments.find("--level")
	if diagnostic >= 0 and diagnostic + 1 < arguments.size():
		_launch(PortProgress.PATH, false, false)
		return
	slots.item_selected.connect(_select)
	slots.item_activated.connect(func(_index: int) -> void: _play_selected())
	play.pressed.connect(_play_selected)
	restart.pressed.connect(_confirm_restart)
	confirmation.confirmed.connect(_restart_selected)
	import_button.pressed.connect(_open_import)
	import_file.file_selected.connect(_preview_import)
	import_preview.confirmed.connect(_finish_import)
	$Menu/Center/Panel/Content/Actions/Quit.pressed.connect(_close_game)
	$Menu/Center/Panel/Content/Arena.pressed.connect(_open_arena)
	options_button.pressed.connect(func() -> void:
		menu.hide()
		options.open(Settings.read())
	)
	options.closed.connect(func() -> void:
		menu.show()
		_refresh()
		options_button.grab_focus()
	)
	_refresh()


## Show the character showcase only when enough width remains for the save-slot panel.
func _layout_menu() -> void:
	var wide := size.x >= 1120.0
	$Menu/Center.anchor_left = 0.43 if wide else 0.0
	$Menu/Showcase.visible = wide


## Run the title backdrop and music only while the menu owns presentation.
func _sync_title_presentation() -> void:
	var active := menu.is_visible_in_tree() and DisplayServer.get_name() != "headless"
	title_backdrop.set_process(active)
	if active and not title_music.playing:
		var track := title_music.stream.duplicate() as AudioStreamOggVorbis
		track.loop = true
		title_music.stream = track
		title_music.play()
	elif not active:
		title_music.stop()


## Track title idle time, then fade the menu into the next recorded attract replay.
func _process(delta: float) -> void:
	var dialog_open := confirmation.visible or import_file.visible or import_preview.visible or notice.visible
	if DisplayServer.get_name() == "headless" or not menu.visible or not get_window().has_focus() or dialog_open:
		_reset_demo_idle()
		return
	_demo_idle += delta
	menu.modulate.a = 1.0 - clampf((_demo_idle - DEMO_IDLE_SECONDS) / DEMO_FADE_SECONDS, 0.0, 1.0)
	if _demo_idle >= DEMO_IDLE_SECONDS + DEMO_FADE_SECONDS:
		_launch_next_demo()


## Reset the attract replay idle timer on input while the menu is visible.
func _input(event: InputEvent) -> void:
	if menu.visible and (event.is_pressed() or event is InputEventMouseMotion):
		_reset_demo_idle()


## Reset the demo idle. Update demo idle and a.
func _reset_demo_idle() -> void:
	_demo_idle = 0.0
	menu.modulate.a = 1.0


## Launch next demo. Update replay, demo index, and active session.
func _launch_next_demo() -> void:
	if is_instance_valid(_active_session):
		return
	var session := SESSION.instantiate()
	session.replay = REPLAYS[_demo_index]
	_demo_index = (_demo_index + 1) % REPLAYS.size()
	session.return_requested.connect(_show_title, CONNECT_DEFERRED)
	_active_session = session
	menu.hide()
	add_child(session)


## Rebuild the save-slot list from disk and refresh the selected profile actions.
func _refresh(preferred_path := "") -> void:
	var remembered := preferred_path if not preferred_path.is_empty() else _selected_path()
	_paths.clear()
	slots.clear()
	if FileAccess.file_exists(PortProgress.PATH):
		_add_profile(tr(&"PORT_LEGACY_PROFILE"), PortProgress.PATH)
	for index in range(1, SLOT_COUNT + 1):
		var title := tr(&"PORT_SLOT").format({"number": index})
		_add_profile(title, SLOT_DIRECTORY + "slot_%02d.cfg" % index)
	_add_debug_profiles()
	var selected := _paths.find(remembered)
	if selected < 0:
		selected = _latest_saved_slot()
	slots.select(selected)
	slots.ensure_current_is_visible()
	_select(selected)
	slots.grab_focus()


## Add debug profiles.
func _add_debug_profiles() -> void:
	if not DirAccess.dir_exists_absolute(PortProgress.DEBUG_DIRECTORY):
		return
	var names := DirAccess.get_files_at(PortProgress.DEBUG_DIRECTORY)
	names.reverse()
	var number := 1
	for filename in names:
		if not filename.begins_with("campaign_") or filename.get_extension() != "cfg":
			continue
		var title := tr(&"PORT_DEBUG_PROFILE").format({"number": number})
		if _add_profile(title, PortProgress.DEBUG_DIRECTORY + filename, true):
			number += 1


## Add a profile. Return [code]false[/code] when [code]not has_level and not
## SESSION.saved_level_is_arena(previous.level)[/code].
func _add_profile(title: String, path: String, debug_profile := false) -> bool:
	var status := ""
	var character := 0
	var readable := false
	if FileAccess.file_exists(path):
		var previous := PortProgress.new(path)
		if previous.load_profile() == OK:
			if debug_profile and previous.pending.is_empty():
				var has_level := String(previous.level).is_valid_identifier() and ResourceLoader.exists(
					"%s%s.tscn" % [CAMPAIGN_LEVELS, previous.level], "PackedScene")
				if not has_level and not SESSION.saved_level_is_arena(previous.level):
					return false
			readable = true
			var map_title: String = _level_names.get(previous.level, {}).get("settings", {}).get(
				"title", String(previous.level).capitalize())
			status = "%s  ·  %s" % [map_title, tr(&"PORT_SLOT_LEVEL_PROGRESS").format({
				"tokens": previous.collected.get(previous.level, PackedStringArray()).size(),
				"rescues": previous.level_rescues(previous.level),
			})]
			character = previous.character_index
		else:
			status = tr(&"PORT_SLOT_UNREADABLE")
	else:
		status = tr(&"PORT_SLOT_EMPTY")
	if debug_profile and not readable:
		return false
	var row := slots.add_item("%s  ·  %s" % [title, status])
	slots.set_item_metadata(row, {"character": character, "readable": readable})
	_paths.append(path)
	return true


## Return the latest saved slot from the current state.
func _latest_saved_slot() -> int:
	var newest := 0
	var timestamp := -1
	var newest_is_debug := true
	for index in _paths.size():
		if not slots.get_item_metadata(index).readable:
			continue
		var is_debug := _paths[index].begins_with(PortProgress.DEBUG_DIRECTORY)
		if not newest_is_debug and is_debug:
			continue
		var modified := FileAccess.get_modified_time(_paths[index])
		if modified > timestamp or (newest_is_debug and not is_debug):
			newest = index
			timestamp = modified
			newest_is_debug = is_debug
	return newest


## Update text and disabled.
func _select(index: int) -> void:
	var saved := FileAccess.file_exists(_paths[index])
	play.text = "PORT_CONTINUE" if saved else "PORT_NEW_CAMPAIGN"
	restart.disabled = not saved or not _paths[index].begins_with(SLOT_DIRECTORY)
	import_button.disabled = saved
	var character := int(slots.get_item_metadata(index).character)
	var profile := load("res://generated/characters/profiles/%d.tres" % character) as PortCharacterProfile
	if profile != null:
		preview.display(profile.model, Vector3(0, -25, 0), 0.22)
		preview.play(&"idle")
	preview_name.text = StringName("PORT_CHAR_%d" % character)


## Return the selected path from the current state.
func _selected_path() -> String:
	var selected := slots.get_selected_items()
	return "" if selected.is_empty() or selected[0] >= _paths.size() else _paths[selected[0]]


## Play the selected.
func _play_selected() -> void:
	var path := _selected_path()
	if not path.is_empty():
		_launch(path, not FileAccess.file_exists(path))


## Update replacement and dialog text.
func _confirm_restart() -> void:
	_replacement = _selected_path()
	if _replacement.begins_with(SLOT_DIRECTORY) and FileAccess.file_exists(_replacement):
		confirmation.dialog_text = tr(&"PORT_CONFIRM_RESTART")
		confirmation.popup_centered()


## Restart selected.
func _restart_selected() -> void:
	if not _replacement.is_empty():
		_launch(_replacement, true)
		_replacement = ""


## Open import.
func _open_import() -> void:
	_import_target = _selected_path()
	if not _import_target.is_empty() and not FileAccess.file_exists(_import_target):
		import_file.popup_centered_ratio(0.68)


## Update importer and import entries.
func _preview_import(path: String) -> void:
	_importer = PortLegacySaveImport.new()
	_import_entries = _importer.inspect(path)
	if _import_entries.is_empty():
		_show_import_error()
		return
	import_slots.clear()
	for entry in _import_entries:
		var label := str(entry.name)
		if label.is_empty():
			label = tr(&"PORT_SLOT").format({"number": entry.slot})
		import_slots.add_item("%s  ·  %s" % [label, String(entry.level).capitalize()])
	import_slots.select(0)
	import_preview.popup_centered()


## Finish import.
func _finish_import() -> void:
	var selected := import_slots.selected
	if selected < 0 or selected >= _import_entries.size() or _importer == null:
		return
	if _importer.save_entry(_import_entries[selected], _import_target) != OK:
		_show_import_error()
		return
	_refresh()


## Show the import error.
func _show_import_error() -> void:
	notice.dialog_text = tr(&"PORT_IMPORT_ERROR")
	notice.popup_centered()


## Open arena. Update visibility and connect scene signals.
func _open_arena() -> void:
	if is_instance_valid(_active_session):
		return
	var lobby := ARENA_LOBBY.instantiate()
	lobby.return_requested.connect(_show_title, CONNECT_DEFERRED)
	_active_session = lobby
	menu.hide()
	add_child(lobby)


## Update progress, fresh start, and allows return.
func _launch(path: String, fresh: bool, allow_return := true) -> void:
	if is_instance_valid(_active_session):
		return
	var session := SESSION.instantiate()
	session.progress = PortProgress.new(path)
	session.fresh_start = fresh
	session.allows_return = allow_return
	session.return_requested.connect(_show_title, CONNECT_DEFERRED)
	_active_session = session
	menu.hide()
	add_child(session)


## Show the title. Update active session and mouse mode.
func _show_title() -> void:
	var preferred_path := ""
	if is_instance_valid(_active_session):
		if _active_session.has_method(&"campaign_profile_path"):
			preferred_path = _active_session.campaign_profile_path()
		remove_child(_active_session)
		_active_session.queue_free()
		_active_session = null
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_reset_demo_idle()
	menu.show()
	_refresh(preferred_path)


## Give the active campaign session a chance to save before quitting.
func _close_game() -> void:
	if is_instance_valid(_active_session) and _active_session.has_method(&"prepare_to_close") \
			and not _active_session.prepare_to_close():
		return
	preload("res://scripts/audio_shutdown.gd").quit(self)
