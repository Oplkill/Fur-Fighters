extends Node3D
## Campaign session owner. Coordinates map entry, save slots, cutscenes, UI and player state.

## Requests return from the owning scene.
signal return_requested

const PLAYER := preload("res://scenes/player.tscn")
const FIRST_LEVEL := &"homew_hb"
const OPENING := &"homew_cs"
const Settings := preload("res://scripts/game_settings.gd")
const OptionsPanel := preload("res://scripts/options_panel.gd")
const CHARACTER_PROFILES := "res://generated/characters/profiles/"
const TokensHud := preload("res://scripts/interface/token_presentation.gd")
const CampaignHud := preload("res://scripts/interface/campaign_hud.gd")
const TokenGuide := preload("res://scripts/interface/token_guide.gd")
const TimeAttack := preload("res://scripts/time_attack.gd")
const GameplayPointer := preload("res://scripts/gameplay_pointer.gd")
const DebugMenu := preload("res://scripts/interface/debug_menu.gd")
const DebugOptions := preload("res://scripts/debug_options.gd")
const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const ArenaPreview := preload("res://scripts/arena/arena_preview.gd")
const LEVEL_DIRECTORY := "res://scenes/levels/"
const ARENA_DIRECTORY := "res://scenes/arenas/"
const CINEMATIC_DIRECTORY := "res://scenes/cinematics/"
const FilmSet := preload("res://scripts/arena/film_set.gd")
const DEATH_RECOVERY_SECONDS := 3.0
const DEATH_ORBIT_SPEED := 1.5

@onready var music: AudioStreamPlayer = $LevelMusic
@onready var hud: CampaignHud = $Interface/CampaignHud
@onready var token_guide: TokenGuide = $Interface/TokenGuide
@onready var power_counter: Label = $Interface/PowerCounter
@onready var hub_notice: Label = $Interface/HubNotice
@onready var countdowns: Control = $Interface/Countdowns
@onready var overlay: PanelContainer = $Interface/Overlay
@onready var pause_shade: ColorRect = $Interface/PauseShade
@onready var debug_menu: DebugMenu = $Interface/DebugMenu
@onready var message: Label = $Interface/Overlay/Content/Message
@onready var result_values: Label = $Interface/Overlay/Content/ResultValues
@onready var language: OptionButton = $Interface/Overlay/Content/Language
@onready var resume_button: Button = $Interface/Overlay/Content/Resume
@onready var options_button: Button = $Interface/Overlay/Content/Settings
@onready var hub_button: Button = $Interface/Overlay/Content/ReturnToHub
@onready var options: OptionsPanel = $Interface/Options
@onready var replay_notice: Label = $Interface/ReplayNotice
@onready var time_attack_clock: Label = $Interface/TimeAttackClock
@onready var record_initials: LineEdit = $Interface/Overlay/Content/RecordInitials

var current_level: PortLevelEntry
var player: PortCampaignPlayer
var progress := PortProgress.new()
var fresh_start := false
var allows_return := false
var replay: PortReplayRecord
var _elapsed := 0.0
var _music_fade := 0.0
var _results_left := 0.0
var _diagnostic := false
var _slot_ready := false
var _locales := PackedStringArray()
var _message_key: StringName
var _cinematic: Node
var _cinematic_section: StringName
var _wants_pointer := true
var _checkpoint_inventory: Dictionary = {}
var _checkpoint_pose: Transform3D
var _live_preview_level: StringName
var _hub_notice_left := 0.0
var _hide_player_hud := false
var _settings: Dictionary
var _countdown_labels: Dictionary[int, Label] = {}
var _replay_cursor := 0
var _replay_clock := 0.0
var _replay_buttons := 0
var _replay_finished := false
var _token_hud := TokensHud.new()
var _time_attack_failed := false
var _death_camera: PortFollowCamera
var _death_age := 0.0
var _death_heading := 0.0
var _debug := DebugOptions.new()
## Pages available in the campaign debug overlay.
enum DebugPage { ACTIONS, LEVELS, CHANGERS }

var _debug_page := DebugPage.ACTIONS
var _debug_was_paused := false
var _debug_rate := 1.0


## Initialize the campaign session after its scene children become available. Connect scene signals.
func _ready() -> void:
	$PerformanceOverlay.read_context = _performance_context
	get_window().focus_entered.connect(_capture_if_playing)
	hud.resized.connect(_position_gameplay_notices)
	debug_menu.chosen.connect(_choose_debug)
	if replay == null:
		_debug.read()
	_read_language()
	_settings = Settings.read()
	Settings.apply(_settings)
	_apply_interface_options(_settings)
	options_button.pressed.connect(_open_options)
	hub_button.pressed.connect(_return_to_hub)
	options.saved.connect(_apply_saved_options)
	options.closed.connect(_close_options)
	language.item_selected.connect(_choose_language)
	resume_button.pressed.connect(_resume_or_continue)
	record_initials.text_submitted.connect(func(_entered: String) -> void: _continue_results())
	$Interface/Overlay/Content/Quit.pressed.connect(_quit)
	if allows_return:
		$Interface/Overlay/Content/Quit.text = "PORT_RETURN_TITLE"
	if replay != null:
		_open_replay()
		return
	var request := _requested_level()
	_diagnostic = not request.is_empty()
	if _diagnostic:
		if load_level(request):
			_resume()
		else:
			_block(&"PORT_MISSING_LEVEL")
		return
	var save_error := ERR_FILE_NOT_FOUND if fresh_start else progress.load_profile()
	if save_error != OK and save_error != ERR_FILE_NOT_FOUND:
		_block(&"PORT_PROFILE_ERROR")
		return
	_slot_ready = true
	if save_error == OK:
		progress.health = 100
		progress.character_health.fill(100)
	if not progress.pending.is_empty():
		# Older slots saved during the opening still queue the tutorial.
		# Keep started levels and F2 previews on their original routes.
		if progress.level.is_empty() and progress.pending.size() == 2 \
				and progress.pending[0].section == &"intro" and progress.pending[0].get("key") == OPENING \
				and progress.pending[1].section == &"level" and progress.pending[1].get("key") == &"homew_l1":
			progress.pending[1].key = FIRST_LEVEL
		_advance_queue()
		return
	if save_error == ERR_FILE_NOT_FOUND:
		progress.pending.assign([
			{"section": &"intro", "key": OPENING},
			{"section": &"level", "key": FIRST_LEVEL},
		])
		_advance_queue()
		return
	var key := FIRST_LEVEL if progress.level.is_empty() else progress.level
	if load_level(key, false, true, saved_level_is_arena(key)):
		_resume()
	else:
		_block(&"PORT_MISSING_LEVEL")


## Provide the current scene and position for performance diagnostics.
func _performance_context() -> Dictionary:
	if is_instance_valid(player) and is_instance_valid(current_level):
		return {"level": current_level.level_key, "position": player.rescue_pose().origin}
	if is_instance_valid(_cinematic):
		var camera := get_viewport().get_camera_3d()
		return {"level": _cinematic.scene_file_path.get_file().get_basename(),
			"position": camera.global_position if camera != null else Vector3.ZERO}
	return {}


## Open replay. Update diagnostic and mouse mode.
func _open_replay() -> void:
	_diagnostic = true
	process_physics_priority = -20
	if not replay.valid():
		_finish_replay()
		return
	progress = replay.make_progress()
	if not load_level(replay.level):
		_finish_replay()
		return
	player.use_replay_controls()
	_update_hub_camera(false, false)
	replay_notice.show()
	_resume()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


## Run the campaign session update on the physics clock.
func _physics_process(delta: float) -> void:
	if replay == null or not is_instance_valid(player):
		return
	if player.health <= 0:
		_finish_replay()
		return
	_replay_clock += delta * 30.0
	while _replay_clock >= 1.0:
		_replay_clock -= 1.0
		if _replay_cursor >= replay.buttons.size() or replay.buttons[_replay_cursor] & 8:
			_finish_replay()
			return
		var buttons := replay.buttons[_replay_cursor]
		var mouse := Vector2(replay.mouse_x[_replay_cursor], replay.mouse_y[_replay_cursor])
		player.apply_replay_input(buttons, mouse)
		if buttons & 0x0200 and not _replay_buttons & 0x0200:
			player.apply_weapon_command(PortCampaignPlayer.CYCLE_WEAPON_UP)
		_replay_buttons = buttons
		_replay_cursor += 1


## Finish replay.
func _finish_replay() -> void:
	if _replay_finished:
		return
	_replay_finished = true
	set_physics_process(false)
	return_requested.emit()


## Open options. Update visibility.
func _open_options() -> void:
	overlay.hide()
	options.open(_settings)


## Close options. Update visibility.
func _close_options() -> void:
	overlay.show()
	options_button.grab_focus()


## Apply the interface options.
func _apply_interface_options(state: Dictionary) -> void:
	_settings = state
	var text_size := roundi(float(state.hud) * 0.16)
	for label: Label in [power_counter, hub_notice]:
		label.add_theme_font_size_override("font_size", text_size)
	for label in _countdown_labels.values():
		label.add_theme_font_size_override("font_size", roundi(text_size * 1.75))
	hud.set_hud_size(state.hud)
	_position_gameplay_notices()
	if is_instance_valid(player):
		player.apply_view_settings(state.fov, state.sensitivity, state.get("controller_sensitivity", 100.0),
			state.get("first_person_fov", 60.0), state.get("view_model", false),
			state.get("view_model_distance", 100.0))


## Update offset bottom and offset top.
func _position_gameplay_notices() -> void:
	if _settings.is_empty():
		return
	var text_size := roundi(float(_settings.hud) * 0.16)
	var hud_clearance := hud.bottom_clearance()
	power_counter.offset_bottom = -hud_clearance
	power_counter.offset_top = -hud_clearance - text_size - 6.0
	hub_notice.offset_bottom = power_counter.offset_top - 6.0
	hub_notice.offset_top = hub_notice.offset_bottom - text_size - 6.0


## Apply the saved options.
func _apply_saved_options(state: Dictionary) -> void:
	_apply_interface_options(state)
	var selected := _locales.find(TranslationServer.get_locale())
	if selected >= 0:
		language.select(selected)
	_refresh_translated_labels()


## Read the language.
func _read_language() -> void:
	_locales = TranslationServer.get_loaded_locales()
	_locales.sort()
	var settings := ConfigFile.new()
	if settings.load(Settings.PATH) == OK:
		var saved := str(settings.get_value("interface", "locale", ""))
		if saved in _locales:
			TranslationServer.set_locale(saved)
	for locale in _locales:
		language.add_item(TranslationServer.get_locale_name(locale))
	var locale := TranslationServer.get_locale()
	var index := _locales.find(locale)
	if index == -1:
		index = _locales.find(locale.get_slice("_", 0))
	language.select(_locales.find("en") if index == -1 else index)


## Choose language.
func _choose_language(index: int) -> void:
	if index < 0 or index >= _locales.size():
		return
	var settings := ConfigFile.new()
	settings.load(Settings.PATH)
	settings.set_value("interface", "locale", _locales[index])
	var result := settings.save(Settings.PATH)
	if result != OK:
		message.text = tr(&"PORT_PROFILE_ERROR")
		return
	TranslationServer.set_locale(_locales[index])
	_refresh_translated_labels()


## Refresh translated labels.
func _refresh_translated_labels() -> void:
	if not _message_key.is_empty():
		message.text = tr(_message_key)
	if current_level != null:
		_update_tokens()
		_update_rescues(current_level)
	if is_instance_valid(player):
		hud.refresh_player(player)


## Return the requested level from the current state.
func _requested_level() -> StringName:
	var args := OS.get_cmdline_user_args()
	var option := args.find("--level")
	if option >= 0 and option + 1 < args.size():
		return StringName(args[option + 1])
	return &""


## Report whether the saved level is arena condition is satisfied.
static func saved_level_is_arena(key: StringName) -> bool:
	if FilmSet.ENTRIES.has(key):
		return true
	return String(key).is_valid_identifier() and ResourceLoader.exists(
		"%s%s.tscn" % [ARENA_DIRECTORY, key], "PackedScene")


## Stage and bind the next level before replacing the live player and map. Restore the saved entry
## only when requested.
func load_level(key: StringName, from_checkpoint := false, restore_saved_pose := false,
		preview_arena := false) -> bool:
	if not String(key).is_valid_identifier():
		return false
	preview_arena = preview_arena or (from_checkpoint and current_level is ArenaPreview)
	var directory := ARENA_DIRECTORY if preview_arena else LEVEL_DIRECTORY
	var path := "%s%s.tscn" % [directory, key]
	var instance: Node
	if FilmSet.ENTRIES.has(key):
		preview_arena = true
		instance = FilmSet.create(key)
	else:
		if not ResourceLoader.exists(path):
			return false
		var packed := load(path) as PackedScene
		if packed != null:
			instance = packed.instantiate()
	if instance == null:
		return false
	if preview_arena:
		var arena := instance as PortArenaMap
		if arena == null or arena.spawns.is_empty() or arena.arena_key != key:
			instance.free()
			return false
		var preview := ArenaPreview.new()
		preview.stage(arena)
		instance = preview
	var level := instance as PortLevelEntry
	if level == null or level.player_entry == null or level.level_key != key:
		instance.free()
		return false
	var resuming := restore_saved_pose and not from_checkpoint and key == progress.level
	var live_preview := resuming and not _live_preview_level.is_empty() and key == _live_preview_level
	var variant := PortCharacterProfile.ModelVariant.STANDARD
	if key == progress.level and (resuming or from_checkpoint):
		variant = progress.character_variant
	var profile_path := "%d.tres" % progress.character_index
	if (key == &"angkr_l3" and variant == PortCharacterProfile.ModelVariant.TEMPLE) \
			or (key == &"space_bs" and variant == PortCharacterProfile.ModelVariant.SPACESUIT):
		profile_path = "variant_%d/%s" % [variant, profile_path]
	var profile := load(CHARACTER_PROFILES + profile_path) as PortCharacterProfile
	if profile == null:
		instance.free()
		return false
	var next_player := PLAYER.instantiate() as PortCampaignPlayer
	next_player.process_mode = Node.PROCESS_MODE_DISABLED
	add_child(next_player)
	if not next_player.apply_character(profile):
		remove_child(next_player)
		next_player.queue_free()
		instance.free()
		if is_instance_valid(player):
			player.view.make_current()
		return false
	var recover_boss := from_checkpoint and is_instance_valid(current_level) and current_level.level_key == key
	var recover_boss_intro := recover_boss and current_level.boss_intro_latched()
	var cabinet_checkpoint := current_level.detach_cabinet_checkpoint() if recover_boss else {}
	var boss_latches := PackedStringArray()
	if recover_boss and key == &"final_bs":
		boss_latches = current_level.boss_active_latches()
	var retained_powerups := player.powerups.live_state() if from_checkpoint and is_instance_valid(player) else Vector3i.ZERO
	_clear_death_camera()
	if is_instance_valid(current_level):
		remove_child(current_level)
		current_level.queue_free()
	if is_instance_valid(player):
		remove_child(player)
		player.queue_free()
	current_level = level
	_time_attack_failed = false
	level.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(level)
	player = next_player
	_hide_player_hud = false
	player.process_mode = Node.PROCESS_MODE_PAUSABLE
	player.view.make_current()
	player.character_health = progress.character_health.duplicate()
	player.health = 100 if from_checkpoint or progress.health <= 0 else progress.health
	if player.combat != null:
		if replay == null:
			player.combat.reticle_camera = player.view
		player.combat.restore_inventory(_checkpoint_inventory if from_checkpoint else progress.inventory)
	hud.bind_player(player)
	var start := level.player_entry.global_transform
	if from_checkpoint:
		start = _checkpoint_pose
	elif live_preview and (progress.has_resume_pose or progress.has_checkpoint_pose):
		start = progress.resume_pose if progress.has_resume_pose else progress.checkpoint_pose
	elif resuming:
		var saved: Dictionary = progress.changer_checkpoints.get(key, {})
		if not saved.is_empty():
			var changer := level.find_character_changer(saved.source_id)
			if changer != null:
				start = changer.global_transform * Transform3D(saved.pose)
				# On returning to a previously visited map the saved hero may
				# differ from the one offered by this sphere.
				changer.wait_for_departure()
	elif level.mode == PortLevelEntry.Mode.HUB and progress.return_poses.has(key):
		start = progress.return_poses[key]
	player.enter(start)
	if from_checkpoint:
		player.powerups.restore_live_state(retained_powerups)
	elif resuming:
		player.powerups.restore_live_state(progress.powerups)
	if not from_checkpoint:
		_checkpoint_pose = progress.checkpoint_pose if live_preview and progress.has_checkpoint_pose else start
		_checkpoint_inventory = player.combat.inventory_state() if player.combat != null else {}
	var collected: PackedStringArray = progress.collected.get(key, PackedStringArray())
	var children_removed: PackedStringArray = progress.children_removed.get(key, PackedStringArray())
	var hub_flags: PackedInt32Array = progress.hub_memory.get(key, PackedInt32Array())
	var completed := PackedStringArray()
	for finished_key in progress.completed:
		if progress.completed[finished_key]:
			completed.append(String(finished_key))
	level.hub_memory_written.connect(_record_hub_memory)
	level.hub_requirement_failed.connect(_show_hub_requirement)
	level.hub_camera_changed.connect(_update_hub_camera)
	_hub_notice_left = 0.0
	hub_notice.hide()
	level.bonus_recording = replay == null
	level.bonus_discovered.connect(_show_bonus_notice)
	level.bind_player(player, collected, progress.lifetime_tokens(), children_removed, progress.lifetime_rescues(),
		hub_flags, completed, recover_boss_intro, boss_latches)
	_apply_debug()
	level.restore_cabinet_checkpoint(cabinet_checkpoint)
	level.bind_quests(progress.quest_items, progress.spent_quests.get(key, PackedStringArray()), _record_quest)
	var unlocked := collected.size() >= 100 or bool(int(progress.imported_level(key).get("flags", 0)) & 0x10)
	level.bind_time_attack(unlocked and replay == null)
	if level.time_attack != null:
		level.time_attack.expired.connect(_show_time_attack_timeout)
		if resuming:
			level.time_attack.restore_ticks(progress.time_attack_ticks)
			_time_attack_failed = level.time_attack.ticks == 0
	level.token_collected.connect(_record_token)
	level.child_departed.connect(_record_rescue)
	level.character_changed.connect(_record_character_switch)
	_token_hud.reset(collected.size())
	_update_tokens()
	_update_rescues(level)
	level.exit_completed.connect(_complete_exit, CONNECT_DEFERRED)
	level.boss_ending_requested.connect(_complete_boss_ending.bind(level), CONNECT_DEFERRED)
	music.stop()
	music.stream = null
	if level.music != null:
		var stream := level.music.duplicate() as AudioStreamOggVorbis
		stream.loop = true
		music.stream = stream
		_music_fade = 0.0
		music.volume_db = -80.0
		if DisplayServer.get_name() != "headless":
			music.play()
	_elapsed = progress.elapsed_seconds if resuming else 0.0
	progress.level = key
	progress.visited[key] = true
	_live_preview_level = &""
	progress.resume_pose = start
	progress.has_resume_pose = true
	return true


## Record the token.
func _record_token(token: PortTokenPickup) -> void:
	var collected: PackedStringArray = progress.collected.get(current_level.level_key, PackedStringArray())
	if str(token.source_id) in collected:
		return
	collected.append(str(token.source_id))
	progress.collected[current_level.level_key] = collected
	_token_hud.collect(collected.size())
	hud.cue_pickup()
	_persist()


## Update the tokens.
func _update_tokens() -> void:
	hud.set_tokens(_token_hud.displayed, _token_hud.horizontal_shift(), _token_hud.angle)


## Record the rescue.
func _record_rescue(child: PortRescueChild, credited: bool) -> void:
	var key := current_level.level_key
	var id := String(child.source_id)
	var departed: PackedStringArray = progress.children_removed.get(key, PackedStringArray())
	if id in departed:
		return
	departed.append(id)
	progress.children_removed[key] = departed
	if credited:
		var rescued: PackedStringArray = progress.rescued.get(key, PackedStringArray())
		rescued.append(id)
		progress.rescued[key] = rescued
		_update_rescues(current_level)
		_persist()


## Record the quest. Update text and hub notice left.
func _record_quest(actor: PortQuestActor, count: int, collected: bool, spent: bool) -> void:
	if actor.item_id >= 0:
		progress.quest_items[actor.item_id] = count
	if spent:
		var key := current_level.level_key
		var records: PackedStringArray = progress.spent_quests.get(key, PackedStringArray())
		if String(actor.source_id) not in records:
			records.append(String(actor.source_id))
		progress.spent_quests[key] = records
	if collected:
		var item := current_level.quest_item_name(actor.item_id, TranslationServer.get_locale())
		if not item.is_empty():
			hub_notice.text = tr(&"PORT_QUEST_COLLECTED").format({"item": item})
			hub_notice.show()
			_hub_notice_left = 4.0


## Update the rescues.
func _update_rescues(level: PortLevelEntry) -> void:
	hud.set_rescues(progress.level_rescues(level.level_key), level.rescue_count())


## Record the character switch. Update checkpoint pose, resume pose, and has resume pose.
func _record_character_switch(changer: PortCharacterChanger) -> void:
	_checkpoint_pose = player.checkpoint_pose()
	if not changer.source_id.is_empty():
		progress.changer_checkpoints[current_level.level_key] = {
			"source_id": changer.source_id,
			"pose": changer.global_transform.affine_inverse() * _checkpoint_pose,
		}
	progress.resume_pose = _checkpoint_pose
	progress.has_resume_pose = true
	hud.set_health(player.character_index, player.health)
	if player.combat != null:
		_checkpoint_inventory = player.combat.inventory_state()
	_persist()


## Record the hub memory.
func _record_hub_memory(pid: int) -> void:
	var key := current_level.level_key
	var records: PackedInt32Array = progress.hub_memory.get(key, PackedInt32Array())
	if pid in records:
		return
	records.append(pid)
	progress.hub_memory[key] = records


## Show the hub requirement. Update text and hub notice left.
func _show_hub_requirement(required: int, babies: bool) -> void:
	var key := &"PORT_HUB_RESCUES" if babies else &"PORT_HUB_TOKENS"
	hub_notice.text = tr(key).format({"required": required})
	_hub_notice_left = 3.0
	hub_notice.show()


## Show the bonus notice. Update text and hub notice left.
func _show_bonus_notice(key: StringName) -> void:
	hub_notice.text = tr(key)
	_hub_notice_left = 3.0
	hub_notice.show()


## Update the hub camera. Update visibility.
func _update_hub_camera(active: bool, hide_hud: bool) -> void:
	_hide_player_hud = replay != null or (active and hide_hud)
	if _hide_player_hud:
		hud.hide()


## Advance the death camera. Update death heading, death camera, and fov.
func _advance_death_camera(delta: float) -> void:
	if replay != null or _time_attack_failed or get_tree().paused or not is_instance_valid(player) \
			or not is_instance_valid(current_level) or player.health > 0:
		return
	var focus := player.defeat_focus()
	if _death_camera == null:
		var active_view := get_viewport().get_camera_3d()
		if active_view == null:
			active_view = player.view
		var offset := active_view.global_position - focus
		_death_heading = atan2(offset.x, offset.z)
		_death_camera = PortFollowCamera.new()
		_death_camera.fov = player.view.fov
		_death_camera.near = player.view.near
		_death_camera.far = player.view.far
		add_child(_death_camera)
		_death_camera.make_current()
	_death_age += delta / maxf(Engine.time_scale, 0.001)
	_death_camera.orbit_defeat(focus, _death_heading + _death_age * DEATH_ORBIT_SPEED)
	if _death_age >= DEATH_RECOVERY_SECONDS:
		_recover_player()


## Clear the death camera. Update death camera and death age.
func _clear_death_camera() -> void:
	if is_instance_valid(_death_camera):
		_death_camera.clear_current(false)
		_death_camera.queue_free()
		_death_camera = null
	_death_age = 0.0


## Perform the recover player step for the campaign session.
func _recover_player() -> void:
	if not is_instance_valid(player) or current_level == null:
		return
	if not _time_attack_failed and (player.health > 0 or _death_age < DEATH_RECOVERY_SECONDS):
		return
	var elapsed := _elapsed
	if not load_level(current_level.level_key, true):
		_block(&"PORT_MISSING_LEVEL")
		return
	_elapsed = elapsed
	_resume()


## Complete exit. Release owned nodes.
func _complete_exit(portal: PortCampaignExit) -> void:
	if not is_instance_valid(portal) or not progress.pending.is_empty():
		return
	if replay != null:
		_finish_replay()
		return
	var path := "res://scenes/levels/%s.tscn" % portal.destination
	if not ResourceLoader.exists(path):
		_block(&"PORT_MISSING_DESTINATION")
		return
	var next_scene := load(path) as PackedScene
	if next_scene == null:
		_block(&"PORT_MISSING_DESTINATION")
		return
	var next_node := next_scene.instantiate()
	var destination := next_node as PortLevelEntry
	if destination == null:
		next_node.free()
		_block(&"PORT_MISSING_DESTINATION")
		return
	var first_hub_entry := destination.mode == PortLevelEntry.Mode.HUB and not progress.visited.has(portal.destination)
	if current_level.mode == PortLevelEntry.Mode.LEVEL:
		var level_key := current_level.level_key
		var collected: PackedStringArray = progress.collected.get(level_key, PackedStringArray())
		var results := {"section": &"results", "elapsed": _elapsed,
			"tokens": collected.size(), "total_tokens": current_level.tokens.size(),
			"rescues": progress.level_rescues(level_key)}
		var timer := current_level.time_attack
		if timer != null and timer.ticks > 0:
			_record_time_attack(results, level_key, timer)
		progress.pending.append(results)
	if first_hub_entry and not destination.intro_key.is_empty() \
			and (destination.intro_key != OPENING or not progress.homew_intro_seen):
		progress.pending.append({"section": &"intro", "key": destination.intro_key})
	progress.pending.append({"section": &"level", "key": portal.destination})
	progress.return_poses[current_level.level_key] = portal.port_return_pose(current_level.player_entry.global_transform)
	progress.completed[current_level.level_key] = true
	destination.free()
	if not _persist():
		return
	_advance_queue()


## Complete boss ending.
func _complete_boss_ending(sender: PortLevelEntry) -> void:
	if not is_instance_valid(sender) or sender != current_level or sender.level_key != &"final_bs" or not progress.pending.is_empty():
		return
	progress.completed[&"final_bs"] = true
	progress.pending.assign([
		{"section": &"intro", "key": &"homew_bs"},
		{"section": &"credits", "argument": 1},
		{"section": &"level", "key": &"homew_hb"},
	])
	if _persist():
		_advance_queue()


## Record the time attack.
func _record_time_attack(results: Dictionary, key: StringName, timer: TimeAttack) -> void:
	var records := progress.time_records.get(key, []) as Array
	if records.is_empty():
		records = TimeAttack.default_records(timer.native_level_id)
		var imported: PackedByteArray = progress.imported_level(key).get("timed_results", PackedByteArray())
		if imported.size() == 24:
			for index in records.size():
				var offset := index * 8
				var ticks := imported.decode_s32(offset)
				if ticks >= 0:
					records[index] = {"ticks": ticks, "initials": imported.slice(offset + 4, offset + 7).get_string_from_ascii()}
	var rank := TimeAttack.rank_record(records, timer.ticks)
	progress.time_records[key] = records
	if rank >= 0:
		var flags := int(progress.imported_level(key).get("flags", 0))
		var native_medal := 3 if flags & 0x100 else (2 if flags & 0x200 else int(bool(flags & 0x400)))
		progress.time_medals[key] = maxi(int(progress.time_medals.get(key, native_medal)), 3 - rank)
	results.merge({"time_attack": timer.ticks, "rank": rank, "level_key": key})


## Advance the queue. Update text and results left.
func _advance_queue() -> void:
	if progress.pending.is_empty():
		return
	var entry := progress.pending[0]
	match entry.section:
		&"results":
			if entry.has("time_attack"):
				_show_time_attack_results(entry)
				return
			_block(&"PORT_RESULTS_TITLE")
			var rows := PackedStringArray([tr(&"PORT_RESULTS").format({"seconds": int(entry.get("elapsed", 0))})])
			if entry.has("total_tokens") and int(entry.total_tokens) > 0:
				rows.append(tr(&"PORT_TOKENS").format({"count": int(entry.tokens), "total": int(entry.total_tokens)}))
			if entry.has("rescues"):
				rows.append(tr(&"PORT_RESCUES").format({"count": int(entry.rescues)}))
			result_values.text = "\n".join(rows)
			result_values.show()
			resume_button.text = &"PORT_CONTINUE"
			resume_button.show()
			resume_button.grab_focus()
			# The source menu grants a 60-unit reading window to a completed result.
			_results_left = 60.0 / 30.0
		&"intro":
			_open_intro(StringName(entry.key))
		&"preview":
			_open_intro(StringName(entry.key), &"preview")
		&"credits":
			if int(entry.get("argument", 1)) == 1:
				_open_intro(&"credits", &"credits")
			else:
				_block(&"PORT_PENDING_INTRO")
		&"level":
			var key := StringName(entry.key)
			var level_changed := key != progress.level
			if not load_level(key, false, entry.get("restore_pose", false),
					entry.get("preview_arena", false)):
				_block(&"PORT_MISSING_DESTINATION")
				return
			progress.pending.pop_front()
			if not level_changed or _persist():
				_resume()


## Show the time attack timeout. Update time attack failed and text.
func _show_time_attack_timeout() -> void:
	_time_attack_failed = true
	_block(&"PORT_TIME_ATTACK_EXPIRED")
	resume_button.text = &"PORT_RETRY"
	resume_button.show()
	resume_button.grab_focus()


## Show the time attack results. Update text, visible, and results left.
func _show_time_attack_results(entry: Dictionary) -> void:
	_block(&"PORT_TIME_ATTACK_TITLE")
	var display := tr(&"PORT_TIME_LEFT").format({"time": TimeAttack.time_text(entry.time_attack)})
	var rows: Array = progress.time_records.get(StringName(entry.level_key), [])
	for index in rows.size():
		var score: Dictionary = rows[index]
		display += "\n%d  %s  %s" % [index + 1, score.initials, TimeAttack.time_text(score.ticks)]
	result_values.text = display
	result_values.show()
	resume_button.text = &"PORT_CONTINUE"
	resume_button.show()
	record_initials.visible = int(entry.rank) >= 0
	record_initials.text = "AAA"
	if record_initials.visible:
		record_initials.grab_focus()
		record_initials.select_all()
	else:
		resume_button.grab_focus()
		_results_left = 2.0


## Open intro. Update cinematic, cinematic section, and process mode.
func _open_intro(key: StringName, section: StringName = &"intro") -> void:
	if not String(key).is_valid_identifier():
		_block(&"PORT_PENDING_INTRO")
		return
	var path := "%s%s.tscn" % [CINEMATIC_DIRECTORY, key]
	if not ResourceLoader.exists(path):
		_block(&"PORT_PENDING_INTRO")
		return
	var packed := load(path) as PackedScene
	if packed == null:
		_block(&"PORT_PENDING_INTRO")
		return
	var director := packed.instantiate()
	if not director.has_method(&"configure") or not director.has_method(&"begin"):
		director.free()
		_block(&"PORT_PENDING_INTRO")
		return
	_cinematic = director
	_cinematic_section = section
	director.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(director)
	director.connect(&"finished", _intro_done.bind(director), CONNECT_DEFERRED)
	director.connect(&"skipped", _intro_done.bind(director), CONNECT_DEFERRED)
	director.connect(&"playback_fault", _intro_fault.bind(director), CONNECT_DEFERRED)
	var error: Error = director.call(&"configure", TranslationServer.get_locale(), progress.character_index)
	if error != OK:
		_intro_fault(error_string(error), director)
		return
	_clear_death_camera()
	if is_instance_valid(player):
		remove_child(player)
		player.queue_free()
		player = null
	if is_instance_valid(current_level):
		remove_child(current_level)
		current_level.queue_free()
		current_level = null
	music.stop()
	hud.hide()
	hub_notice.hide()
	overlay.hide()
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	director.call(&"begin")


## Perform the intro done step for the campaign session.
func _intro_done(sender: Node) -> void:
	if not is_instance_valid(sender) or sender != _cinematic or progress.pending.is_empty() \
			or progress.pending[0].section != _cinematic_section:
		return
	if _cinematic_section == &"intro" and progress.pending[0].get("key") == OPENING:
		progress.homew_intro_seen = true
	_close_intro()
	progress.pending.pop_front()
	_advance_queue()


## Perform the intro fault step for the campaign session.
func _intro_fault(detail: String, sender: Node) -> void:
	if not is_instance_valid(sender) or sender != _cinematic:
		return
	push_error(detail)
	_close_intro()
	_block(&"PORT_PENDING_INTRO")


## Close intro. Update cinematic and cinematic section.
func _close_intro() -> void:
	if is_instance_valid(_cinematic):
		remove_child(_cinematic)
		_cinematic.queue_free()
	_cinematic = null
	_cinematic_section = &""


## Write the active campaign slot and report a save error through the session UI.
func _persist() -> bool:
	if not _slot_ready:
		return true
	_snapshot_player()
	var error := progress.save_profile()
	if error == OK:
		return true
	push_error("Could not save campaign slot %s: %s" % [progress.profile_path(), error_string(error)])
	_block(&"PORT_PROFILE_ERROR")
	return false


## Update resume pose and has resume pose.
func _remember_resume_pose() -> void:
	# Keep a safe position in memory for the return from a live F2 preview.
	if not is_instance_valid(player) or not player.is_inside_tree() or not player.debug_can_move() \
			or not player.view.is_current() or _debug.flight == DebugOptions.FlightMode.NOCLIP:
		return
	if not player.is_swimming() and (not player.is_on_floor() or not player.get_platform_velocity().is_zero_approx()):
		return
	var pose := player.checkpoint_pose()
	if pose.is_finite():
		progress.resume_pose = pose
		progress.has_resume_pose = true


## Copy the live character, equipment and progress into the current campaign slot model.
func _snapshot_player() -> void:
	if not is_instance_valid(player) or not is_instance_valid(current_level) or current_level.level_key != progress.level:
		return
	_remember_resume_pose()
	progress.checkpoint_pose = _checkpoint_pose
	progress.has_checkpoint_pose = true
	progress.elapsed_seconds = _elapsed
	progress.time_attack_ticks = current_level.time_attack.ticks if current_level.time_attack != null else -1
	if player.health <= 0:
		return
	progress.health = player.health
	progress.character_index = player.character_index
	progress.character_variant = player.character_variant
	progress.character_health = player.character_health.duplicate()
	progress.character_health[player.character_index] = player.health
	progress.powerups = player.powerups.live_state()
	if player.combat != null:
		progress.inventory = player.combat.inventory_state()


## Return the campaign profile path from the current state.
func campaign_profile_path() -> String:
	return "" if _diagnostic else progress.profile_path()


## Both the pause menu and the main window flush the same live session.
func prepare_to_close() -> bool:
	return _persist()


## Perform the quit step for the campaign session.
func _quit() -> void:
	if prepare_to_close():
		if allows_return:
			return_requested.emit()
		else:
			preload("res://scripts/audio_shutdown.gd").quit(self)


## Update the campaign session once per rendered frame. Update visibility.
func _process(delta: float) -> void:
	_update_debug_rate()
	_advance_death_camera(delta)
	pause_shade.visible = overlay.visible or options.visible or debug_menu.visible
	_advance_gameplay_hud(delta)
	_update_countdowns()
	_update_power_hud()
	if _hub_notice_left > 0.0 and not get_tree().paused:
		_hub_notice_left = maxf(0.0, _hub_notice_left - delta)
		if _hub_notice_left == 0.0:
			hub_notice.hide()
	if _results_left > 0.0:
		_results_left = maxf(_results_left - delta, 0.0)
		if _results_left == 0.0:
			_continue_results()
	elif player != null and not get_tree().paused:
		_elapsed += delta
		if music.playing:
			_music_fade = minf(1.0, _music_fade + delta * 90.0 / 255.0)
			var ambience := current_level.ambient_music_gain() if is_instance_valid(current_level) else 1.0
			music.volume_db = linear_to_db(maxf(0.0001, _music_fade * 0.8 * ambience))
	if _slot_ready and not get_tree().paused and is_instance_valid(player):
		_remember_resume_pose()


## Advance the gameplay HUD. Update visible and text.
func _advance_gameplay_hud(delta: float) -> void:
	var playing := is_instance_valid(current_level) and is_instance_valid(player) and not get_tree().paused
	if playing:
		_token_hud.advance(delta)
		_update_tokens()
		hud.advance(delta)
	var visible_hud := playing and player.health > 0 and not _hide_player_hud and not overlay.visible
	hud.visible = visible_hud
	hud.show_celebration(visible_hud and _token_hud.celebrating())
	var timer: TimeAttack = current_level.time_attack if visible_hud else null
	time_attack_clock.visible = timer != null and timer.ticks >= 0
	if time_attack_clock.visible:
		time_attack_clock.text = TimeAttack.time_text(timer.ticks)
	_update_token_guide(visible_hud)


## Update the token guide. Update visibility.
func _update_token_guide(visible_hud: bool) -> void:
	if not _debug.token_guide or not visible_hud or replay != null or current_level is ArenaPreview \
			or not player.debug_can_move() or not player.view.is_current():
		token_guide.hide()
		return
	var origin := player.rescue_pose().origin
	var target := current_level.nearest_uncollected_token(origin)
	if target == null:
		token_guide.hide()
		return
	token_guide.point_towards(target.global_position - origin,
		player.view.get_camera_transform().basis, time_attack_clock.visible)


## Update the power HUD. Update text and visible.
func _update_power_hud() -> void:
	if not hud.visible:
		power_counter.hide()
		return
	var state := player.powerups.live_state()
	var active := PackedStringArray()
	if state.y > 0:
		active.append(tr(&"PORT_DISGUISE").format({"seconds": ceili(state.y / 30.0)}))
	power_counter.text = "  ·  ".join(active)
	power_counter.visible = not active.is_empty()


## Update the countdowns. Update visible, anchor left, and anchor right.
func _update_countdowns() -> void:
	var active := replay == null and is_instance_valid(current_level) and not get_tree().paused
	countdowns.visible = active
	if not active:
		return
	var seconds := current_level.countdown_seconds()
	for slot in seconds:
		if not _countdown_labels.has(slot):
			var label := Label.new()
			label.anchor_left = slot / 640.0
			label.anchor_right = label.anchor_left
			label.offset_left = -30.0
			label.offset_right = 30.0
			label.offset_top = 40.0
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			label.add_theme_color_override("font_outline_color", Color.BLACK)
			label.add_theme_constant_override("outline_size", 6)
			label.add_theme_font_size_override("font_size", roundi(float(_settings.hud) * 0.28))
			countdowns.add_child(label)
			_countdown_labels[slot] = label
		_countdown_labels[slot].text = str(seconds[slot])
	for slot in _countdown_labels:
		_countdown_labels[slot].visible = seconds.has(slot)


## Update mouse mode, message key, and text.
func _block(key: StringName) -> void:
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_message_key = key
	message.text = tr(key)
	result_values.hide()
	record_initials.hide()
	language.hide()
	resume_button.hide()
	options_button.hide()
	hub_button.hide()
	overlay.show()


## Handle input that was left unconsumed by GUI controls.
func _unhandled_input(event: InputEvent) -> void:
	if replay != null:
		if event.is_action_pressed(&"ui_accept") or event.is_action_pressed(&"ui_cancel"):
			get_viewport().set_input_as_handled()
			_finish_replay()
		return
	if debug_menu.visible:
		return
	if options.visible:
		return
	if event.is_pressed() and not event.is_echo() and not get_tree().paused:
		var line := Dialogue.active_for(self)
		if line != null and line.accepts_skip(event):
			get_viewport().set_input_as_handled()
			line.request_skip()
			return
	if _time_attack_failed and event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		return
	if is_instance_valid(_cinematic):
		if event.is_action_pressed(&"ui_cancel") and _cinematic.has_method(&"request_skip"):
			get_viewport().set_input_as_handled()
			_cinematic.call(&"request_skip")
		return
	if _results_left > 0.0 and event.is_action_pressed(&"ui_accept"):
		get_viewport().set_input_as_handled()
		_continue_results()
		return
	if player == null or not progress.pending.is_empty() or not resume_button.visible and overlay.visible:
		return
	if event.is_action_pressed(&"port_pause") or (overlay.visible and event.is_action_pressed(&"ui_cancel")):
		get_viewport().set_input_as_handled()
		if overlay.visible:
			_resume()
		else:
			_pause()
	elif event.is_action_pressed(&"port_toggle_pointer") and not overlay.visible:
		get_viewport().set_input_as_handled()
		_wants_pointer = Input.mouse_mode != Input.MOUSE_MODE_CAPTURED
		if _wants_pointer:
			_capture_if_playing()
		else:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


## Update mouse mode, message key, and text.
func _pause() -> void:
	get_tree().paused = true
	if is_instance_valid(player) and player.combat != null:
		player.combat.hide_reticle()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_message_key = &"PORT_PAUSED"
	message.text = tr(_message_key)
	result_values.hide()
	resume_button.text = &"PORT_RESUME"
	language.show()
	resume_button.show()
	options_button.show()
	hub_button.show()
	hub_button.disabled = _current_level_hub().is_empty()
	overlay.show()
	resume_button.grab_focus()


## Resolve the campaign hub for the current regular level or boss encounter.
func _current_level_hub() -> StringName:
	if not is_instance_valid(current_level) or current_level.mode not in [PortLevelEntry.Mode.LEVEL, PortLevelEntry.Mode.BOSS]:
		return &""
	var key := StringName(String(current_level.level_key).get_slice("_", 0) + "_hb")
	return key if ResourceLoader.exists("%s%s.tscn" % [LEVEL_DIRECTORY, key], "PackedScene") else &""


## Snapshot the player, enter the associated hub and commit the same campaign slot.
func _return_to_hub() -> void:
	var hub := _current_level_hub()
	if hub.is_empty() or not progress.pending.is_empty():
		return
	_snapshot_player()
	if not load_level(hub):
		_block(&"PORT_MISSING_LEVEL")
		return
	if _persist():
		_resume()


## Perform the resume or continue step for the campaign session.
func _resume_or_continue() -> void:
	if _time_attack_failed:
		_recover_player.call_deferred()
	elif not progress.pending.is_empty() and progress.pending[0].section == &"results":
		_continue_results()
	else:
		_resume()


## Update text and results left.
func _continue_results() -> void:
	if progress.pending.is_empty() or progress.pending[0].section != &"results":
		return
	var entry := progress.pending[0]
	if entry.has("rank") and int(entry.rank) >= 0:
		var initials := record_initials.text.strip_edges().to_upper()
		if RegEx.create_from_string("^[A-Z]{3}$").search(initials) == null:
			record_initials.grab_focus()
			message.text = tr(&"PORT_TIME_ATTACK_INITIALS")
			return
		progress.time_records[StringName(entry.level_key)][int(entry.rank)].initials = initials
	record_initials.hide()
	_results_left = 0.0
	progress.pending.pop_front()
	_advance_queue()


## Update visibility.
func _resume() -> void:
	if _time_attack_failed:
		_show_time_attack_timeout()
		return
	get_tree().paused = false
	overlay.hide()
	_wants_pointer = true
	_capture_if_playing()


## Capture if playing.
func _capture_if_playing() -> void:
	if not GameplayPointer.capture_disabled and replay == null and _wants_pointer \
			and is_instance_valid(player) and not overlay.visible \
			and not get_tree().paused and get_window().has_focus() and DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## Release resources and restore state when the campaign session leaves the scene tree.
func _exit_tree() -> void:
	if _slot_ready:
		_snapshot_player()
		var error := progress.save_profile()
		if error != OK:
			push_error("Could not flush campaign slot %s: %s" % [progress.profile_path(), error_string(error)])
	Dialogue.fast_playback_enabled = false
	_set_debug_rate(1.0)
	if is_instance_valid(music):
		music.stop()
		music.stream = null


## Handle input events used by the campaign session. Sample player input and consume handled input.
func _input(event: InputEvent) -> void:
	if replay != null or not event is InputEventKey or not event.pressed or event.echo:
		return
	if event.physical_keycode == KEY_F2 and not options.visible:
		get_viewport().set_input_as_handled()
		if debug_menu.visible:
			_close_debug()
		else:
			_debug_was_paused = get_tree().paused
			get_tree().paused = true
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			if is_instance_valid(player) and player.combat != null:
				player.combat.hide_reticle()
			debug_menu.show()
			_debug_page = DebugPage.ACTIONS
			_refresh_debug()
	elif debug_menu.visible and event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		if _debug_page == DebugPage.ACTIONS:
			_close_debug()
		else:
			_debug_page = DebugPage.ACTIONS
			_refresh_debug()


## Close debug. Update visibility.
func _close_debug() -> void:
	debug_menu.hide()
	get_tree().paused = _debug_was_paused
	_capture_if_playing()


## Return the debug toggle label for the supplied arguments.
func _debug_toggle_label(key: StringName, enabled: bool) -> String:
	return "%s   %s" % [tr(key), tr(&"PORT_DEBUG_ON" if enabled else &"PORT_DEBUG_OFF")]


## Rebuild the current debug page from the scene, player and debug preferences.
func _refresh_debug(message := "") -> void:
	var entries: Array = []
	var heading := &"PORT_DEBUG_TITLE"
	if _debug_page == DebugPage.LEVELS:
		heading = &"PORT_DEBUG_LEVEL"
		entries.append([tr(&"PORT_ARENA_BACK"), &"back", true])
		entries.append_array(_debug_destinations())
	elif _debug_page == DebugPage.CHANGERS:
		heading = &"PORT_DEBUG_SPHERE"
		entries.append([tr(&"PORT_ARENA_BACK"), &"back", true])
		if is_instance_valid(current_level):
			for changer in current_level._changers:
				if changer.target != null:
					var character := tr(StringName("PORT_CHAR_%d" % changer.target.character_index))
					entries.append(["%s  ·  %s" % [character, changer.source_id], changer, true])
	else:
		var has_player := is_instance_valid(player)
		var modes := [&"PORT_DEBUG_OFF", &"PORT_DEBUG_FLY_PHYSICS", &"PORT_DEBUG_FLY_NOCLIP"]
		entries = [
			[_debug_toggle_label(&"PORT_DEBUG_INVULNERABLE", _debug.invulnerable), &"invulnerable", true],
			[_debug_toggle_label(&"PORT_DEBUG_AMMO", _debug.infinite_ammo), &"infinite_ammo", true],
			[tr(&"PORT_DEBUG_ARSENAL"), &"arsenal", has_player and player.combat != null],
			[_debug_toggle_label(&"PORT_DEBUG_REQUIREMENTS", _debug.ignore_requirements), &"requirements", true],
			["%s   %s" % [tr(&"PORT_DEBUG_FLY"), tr(modes[_debug.flight])], &"flight", true],
			[_debug_toggle_label(&"PORT_DEBUG_FAST", _debug.fast_dialogs), &"fast_dialogs", true],
			[_debug_toggle_label(&"PORT_DEBUG_TOKEN_GUIDE", _debug.token_guide), &"token_guide", true],
			[tr(&"PORT_DEBUG_WIN"), &"win", has_player and player.health > 0 \
				and is_instance_valid(current_level) and current_level.debug_minigame_win().is_valid()],
			[tr(&"PORT_DEBUG_LEVEL"), &"levels", true],
			[tr(&"PORT_DEBUG_SPHERE"), &"changers", has_player and is_instance_valid(current_level)],
		]
	debug_menu.populate(heading, entries, message)


## Return the debug destinations from the current state.
func _debug_destinations() -> Array:
	var navigation: Variant = JSON.parse_string(FileAccess.get_file_as_string(
		"res://generated/navigation.json"))
	var levels: Dictionary = navigation.get("levels", {}) if navigation is Dictionary else {}
	var entries: Array = []
	var groups := {
		LEVEL_DIRECTORY: &"PORT_DEBUG_CAMPAIGN_MAPS",
		ARENA_DIRECTORY: &"PORT_DEBUG_ARENA_MAPS",
		CINEMATIC_DIRECTORY: &"PORT_DEBUG_MOVIES",
	}
	for directory: String in groups:
		var destinations: Array[Dictionary] = []
		for filename in ResourceLoader.list_directory(directory):
			if not filename.ends_with(".tscn"):
				continue
			var key := filename.get_basename()
			var record: Dictionary = levels.get(key, {})
			var id: Variant = record.get("level_id")
			var title: String = record.get("settings", {}).get("title", key)
			if key == "credits":
				title = tr(&"PORT_DEBUG_CREDITS")
			destinations.append({"key": StringName(key), "directory": directory,
				"id": int(id) if id != null else 65535, "title": title})
		if destinations.is_empty():
			continue
		destinations.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return a.id < b.id if a.id != b.id else String(a.key) < String(b.key))
		entries.append([tr(groups[directory]), null, false])
		for destination in destinations:
			entries.append(["%s  ·  %s" % [destination.title, destination.key], destination, true])
	entries.append([tr(&"PORT_DEBUG_FILM_SETS"), null, false])
	for key in FilmSet.ENTRIES:
		var title: String = levels.get(key, {}).get("settings", {}).get("title", key)
		entries.append(["%s  ·  %s" % [title, key], {"key": key, "directory": CINEMATIC_DIRECTORY, "explore": true}, true])
	return entries


## Dispatch a debug action or select a destination from the current debug page.
func _choose_debug(action: Variant) -> void:
	if action is StringName and action == &"back":
		_debug_page = DebugPage.ACTIONS
	elif _debug_page == DebugPage.LEVELS:
		if action is Dictionary:
			_debug_travel(action.key, action.directory, action.get("explore", false))
		return
	elif _debug_page == DebugPage.CHANGERS:
		if action is PortCharacterChanger and player.debug_can_move() and progress.pending.is_empty():
			player.place_authored_pose(action.global_transform)
			player.view.reset_follow()
			_checkpoint_pose = player.checkpoint_pose()
			progress.resume_pose = _checkpoint_pose
			progress.has_resume_pose = true
			_close_debug()
		else:
			_refresh_debug(tr(&"PORT_DEBUG_BUSY"))
		return
	else:
		match action:
			&"levels", &"changers":
				_debug_page = DebugPage.LEVELS if action == &"levels" else DebugPage.CHANGERS
				_refresh_debug()
				return
			&"invulnerable": _debug.invulnerable = not _debug.invulnerable
			&"infinite_ammo": _debug.infinite_ammo = not _debug.infinite_ammo
			&"requirements": _debug.ignore_requirements = not _debug.ignore_requirements
			&"flight":
				_debug.flight = ((_debug.flight + 1) % DebugOptions.FlightMode.size()) as DebugOptions.FlightMode
			&"fast_dialogs": _debug.fast_dialogs = not _debug.fast_dialogs
			&"token_guide": _debug.token_guide = not _debug.token_guide
			&"arsenal":
				player.combat.debug_fill_arsenal()
			&"win":
				var win := current_level.debug_minigame_win()
				if win.is_valid():
					_close_debug()
					win.call_deferred()
				return
		_debug.save()
		_apply_debug()
	_refresh_debug()


## Resolve and open a selected debug destination, applying the campaign save rules for that scene
## type.
func _debug_travel(key: StringName, directory: String, explore := false) -> void:
	if not String(key).is_valid_identifier() or not ResourceLoader.exists("%s%s.tscn" % [directory, key], "PackedScene"):
		_refresh_debug(tr(&"PORT_MISSING_LEVEL"))
		return
	_snapshot_player()
	if directory == CINEMATIC_DIRECTORY and not explore:
		if progress.pending.is_empty() and is_instance_valid(current_level):
			_live_preview_level = current_level.level_key
			progress.pending.append({"section": &"level", "key": current_level.level_key,
				"restore_pose": true, "preview_arena": current_level is ArenaPreview})
		elif not progress.pending.is_empty() and progress.pending[0].section == &"preview":
			progress.pending.pop_front()
		progress.pending.push_front({"section": &"preview", "key": key})
		_close_intro()
		_close_debug()
		_advance_queue()
		return
	var level_changed := key != progress.level
	if not load_level(key, false, false, directory == ARENA_DIRECTORY):
		_refresh_debug(tr(&"PORT_MISSING_LEVEL"))
		return
	progress.pending.clear()
	_close_intro()
	_close_debug()
	if not level_changed or _persist():
		_resume()


## Apply the debug. Update debug invulnerable, debug flight, and debug ignore requirements.
func _apply_debug() -> void:
	if replay != null or not is_instance_valid(player):
		return
	player.debug_invulnerable = _debug.invulnerable
	player.debug_flight = _debug.flight
	current_level.debug_ignore_requirements = _debug.ignore_requirements
	if player.combat != null:
		player.combat.debug_infinite_ammo = _debug.infinite_ammo


## Update the debug rate.
func _update_debug_rate() -> void:
	var fast := _debug.fast_dialogs and replay == null and not get_tree().paused
	Dialogue.fast_playback_enabled = fast
	var cinematic := is_instance_valid(_cinematic) and _cinematic_section != &"credits"
	var controlled_dialogue := is_instance_valid(player) and player._minigame_locks.is_empty() \
		and player.debug_dialogue_running()
	_set_debug_rate(3.0 if fast and (cinematic or controlled_dialogue) else 1.0)


## Set the debug rate. Update debug rate, time scale, and playback speed scale.
func _set_debug_rate(rate: float) -> void:
	if _debug_rate == rate:
		return
	_debug_rate = rate
	Engine.time_scale = rate
	AudioServer.playback_speed_scale = rate
