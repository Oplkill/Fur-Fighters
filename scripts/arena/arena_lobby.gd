extends Control
## Arena setup, connection status, lobby roster and round score display.

const Settings := preload("res://scripts/game_settings.gd")
const OptionsPanel := preload("res://scripts/options_panel.gd")
const Cast := preload("res://scripts/arena/cast_catalog.gd")
const Rules := preload("res://scripts/arena/match_rules.gd")
const StandardHud := preload("res://scripts/interface/campaign_hud.gd")
const STANDARD_HUD_SCENE := preload("res://scenes/interface/campaign_hud.tscn")

## Requests return from the owning scene.
signal return_requested

@onready var arena: PortArenaSession = $Arena
@onready var panel: CenterContainer = $Center
@onready var options: GridContainer = $Center/Panel/Content/Options
@onready var name_entry: LineEdit = $Center/Panel/Content/Options/Name
@onready var address: LineEdit = $Center/Panel/Content/Options/Address
@onready var port: SpinBox = $Center/Panel/Content/Options/Port
@onready var map: OptionButton = $Center/Panel/Content/Options/Map
@onready var character: OptionButton = $Center/Panel/Content/Options/Character
@onready var character_button: Button = $Center/Panel/Content/Options/CharacterButton
@onready var character_menu: PanelContainer = $Overlay/CharacterMenu
@onready var character_shade: ColorRect = $Overlay/CharacterShade
@onready var character_list: ItemList = $Overlay/CharacterMenu/Content/Body/Characters/List
@onready var skin_list: ItemList = $Overlay/CharacterMenu/Content/Body/Skins/List
@onready var character_preview = $Overlay/CharacterMenu/Content/Body/Preview/Model
@onready var character_preview_name: Label = $Overlay/CharacterMenu/Content/Body/Preview/Name
@onready var duration: SpinBox = $Center/Panel/Content/Options/Duration
@onready var score_limit: SpinBox = $Center/Panel/Content/Options/ScoreLimit
@onready var mode: HBoxContainer = $Center/Panel/Content/Connection
@onready var status: Label = $Center/Panel/Content/Status
@onready var roster_list: ItemList = $Center/Panel/Content/Roster
@onready var ready_box: CheckButton = $Center/Panel/Content/Round/Ready
@onready var start: Button = $Center/Panel/Content/Round/Start
@onready var scoreboard: Label = $Overlay/Board/Score
@onready var health_label: Label = $Overlay/Health
@onready var ammo_label: Label = $Overlay/Ammo
@onready var pause_shade: ColorRect = $Overlay/PauseShade
@onready var pause_menu: PanelContainer = $Overlay/PauseMenu
@onready var settings_panel: OptionsPanel = $Overlay/Options
@onready var bots_menu: PanelContainer = $Overlay/BotsMenu
@onready var bot_list: ItemList = $Overlay/BotsMenu/Content/List
@onready var bot_name: LineEdit = $Overlay/BotsMenu/Content/Fields/Name
@onready var bot_character: OptionButton = $Overlay/BotsMenu/Content/Fields/Character
@onready var bot_skin: OptionButton = $Overlay/BotsMenu/Content/Fields/Skin
@onready var bot_skill: OptionButton = $Overlay/BotsMenu/Content/Fields/Skill
@onready var bot_preview = $Overlay/BotsMenu/Content/Model

var _score_rows := VBoxContainer.new()
var _internet := preload("res://scripts/arena/internet_rooms.gd").new()
var _selected_bot := 0
var _selected_skins: Dictionary = {}
var _victory_panel: VBoxContainer
var _victory_title: Label
var _victory_hint: Label
var _game_mode: OptionButton
var _camera_style := OptionButton.new()
var _category := OptionButton.new()
var _modifiers := MenuButton.new()
var _team: OptionButton
var _bot_team: OptionButton
var _rebalance: CheckBox
var _room_map := OptionButton.new()
var _room_map_row := HBoxContainer.new()
var _allow_join: CheckBox
var _live_allow_join: CheckBox
var _hud_style := OptionButton.new()
var _standard_hud: StandardHud
var _hud_player: PortCampaignPlayer
var _hud_scale := 100.0
var _live_team_row := HBoxContainer.new()
var _live_team_label := Label.new()
var _live_team := OptionButton.new()


## Initialize the arena lobby after its scene children become available. Connect scene signals and
## read the resource catalog.
func _ready() -> void:
	scoreboard.get_parent().add_child(_score_rows)
	_score_rows.add_theme_constant_override("separation", 0)
	scoreboard.reparent(_score_rows)
	$PerformanceOverlay.read_context = _performance_context
	$Chat.bind(arena)
	_victory_panel = VBoxContainer.new()
	$Overlay.add_child(_victory_panel)
	_victory_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_victory_panel.offset_top = 40
	_victory_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_victory_title = Label.new()
	_victory_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_victory_title.add_theme_font_size_override("font_size", 34)
	_victory_panel.add_child(_victory_title)
	_victory_hint = Label.new()
	_victory_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_victory_panel.add_child(_victory_hint)
	_victory_panel.hide()
	PortArenaSession.Catalog.refresh()
	for entry in PortArenaSession.Catalog.entries():
		map.add_item(entry.title)
		map.set_item_metadata(map.item_count - 1, entry.id)
	for index in 6:
		character.add_item(tr(StringName("PORT_CHAR_%d" % index)))
		bot_character.add_item(tr(StringName("PORT_CHAR_%d" % index)))
	for skill in 3:
		bot_skill.add_item(tr([&"PORT_ARENA_BOT_EASY", &"PORT_ARENA_BOT_NORMAL", &"PORT_ARENA_BOT_HARD"][skill]))
	bot_skill.select(1)
	if map.item_count > 0:
		map.select(0)
	character.select(0)
	var settings := Settings.read()
	var saved: Dictionary = settings.arena
	_build_camera_picker(saved.shoulder)
	_build_hud_picker(saved.standard_hud, settings.hud)
	_build_room_options(saved)
	_build_live_team_picker()
	if not saved.player_name.is_empty():
		name_entry.text = saved.player_name
	add_child(_internet)
	_internet.setup(address, port, status, saved, $Center/Panel/Content/Connection/Join, map)
	_internet.join_requested.connect(_join_selected)
	port.value = saved.port
	duration.value = saved.duration
	score_limit.value = saved.score_limit
	for index in map.item_count:
		if map.get_item_metadata(index) == saved.map:
			map.select(index)
			break
	character.select(saved.character)
	for key in saved.skins:
		var index := int(key)
		if index in range(6):
			_selected_skins[index] = PortAddons.skin_entry(index, StringName(saved.skins[key])).id
	_refresh_character_button()
	$Center/Panel/Content/Connection/Host.pressed.connect(_host)
	$Center/Panel/Content/Connection/Join.pressed.connect(_join)
	$Center/Panel/Content/Connection/Back.pressed.connect(func() -> void: return_requested.emit())
	$Center/Panel/Content/Round/Leave.pressed.connect(func() -> void: return_requested.emit())
	character_button.pressed.connect(_open_character_menu)
	character_list.item_selected.connect(_menu_character)
	for key in [&"PORT_CAST_HERO", &"PORT_CAST_ENEMY", &"PORT_CAST_NPC"]:
		_category.add_item(tr(key))
	_category.tooltip_text = tr(&"PORT_CAST_HINT")
	var skins := skin_list.get_parent()
	skins.get_node("Title").hide()
	skins.add_child(_category)
	skins.move_child(_category, 0)
	_category.item_selected.connect(func(_index: int) -> void: _refresh_character_menu(false))
	skin_list.item_selected.connect(_menu_skin)
	$Overlay/CharacterMenu/Content/Back.pressed.connect(_close_character_menu)
	ready_box.toggled.connect(arena.set_ready)
	start.pressed.connect(arena.request_start)
	arena.roster_changed.connect(_update_roster)
	arena.phase_changed.connect(_update_phase)
	arena.round_changed.connect(_update_round)
	arena.disconnected.connect(_on_disconnected)
	$Overlay/PauseMenu/Content/Resume.pressed.connect(_resume)
	$Overlay/PauseMenu/Content/Settings.pressed.connect(_open_options)
	$Overlay/PauseMenu/Content/Bots.pressed.connect(_open_bots)
	$Overlay/PauseMenu/Content/Spectate.pressed.connect(_spectate)
	$Overlay/PauseMenu/Content/Leave.pressed.connect(_leave_match)
	$Overlay/BotsMenu/Content/Actions/Add.pressed.connect(_add_bot)
	$Overlay/BotsMenu/Content/Actions/Apply.pressed.connect(_update_bot)
	$Overlay/BotsMenu/Content/Actions/Remove.pressed.connect(_remove_bot)
	$Overlay/BotsMenu/Content/Back.pressed.connect(_close_bots)
	bot_list.item_selected.connect(_select_bot)
	bot_character.item_selected.connect(_refresh_bot_skin_options)
	bot_skin.item_selected.connect(_refresh_bot_preview)
	settings_panel.saved.connect(_apply_saved_options)
	settings_panel.closed.connect(_close_options)
	name_entry.text_changed.connect(_save_preferences)
	address.text_changed.connect(_save_preferences)
	port.value_changed.connect(_save_preferences)
	map.item_selected.connect(_save_preferences)
	character.item_selected.connect(_select_character)
	duration.value_changed.connect(_save_preferences)
	score_limit.value_changed.connect(_save_preferences)


## Camera choice belongs to this player and survives rematches and spectator re-entry.
func _build_camera_picker(side: int) -> void:
	var menu := pause_menu.get_node("Content")
	menu.add_child(_camera_style)
	menu.move_child(_camera_style, menu.get_node("Settings").get_index())
	for key in ["PORT_CAMERA_CHASE", "PORT_CAMERA_LEFT", "PORT_CAMERA_RIGHT"]:
		_camera_style.add_item(key)
	_camera_style.select([0, -1, 1].find(side))
	_camera_style.item_selected.connect(_choose_camera)
	arena.local_player_spawned.connect(_apply_camera)


## Encode the selected menu row as a signed horizontal offset.
func _camera_side() -> int:
	return [0, -1, 1][_camera_style.selected]


## Preserve the peer's own host preferences when adjusting a client camera.
func _choose_camera(_index: int) -> void:
	var state := Settings.read()
	state.arena.shoulder = _camera_side()
	Settings.write(state)
	if is_instance_valid(arena.local_player):
		_apply_camera(arena.local_player)
		arena.local_player.first_person = false
		if arena.local_player.health > 0:
			arena.local_player.presentation.visible = true


## Restore third-person framing when a new local avatar appears.
func _apply_camera(player: PortCampaignPlayer) -> void:
	player.view.shoulder = _camera_side()


## A local presentation preference, never a room rule or a host-controlled option.
func _build_hud_picker(standard: bool, hud_scale: float) -> void:
	_apply_hud_scale(hud_scale)
	var menu := pause_menu.get_node("Content")
	menu.add_child(_hud_style)
	menu.move_child(_hud_style, menu.get_node("Settings").get_index())
	for key in ["PORT_ARENA_HUD_MINIMAL", "PORT_ARENA_HUD_STANDARD"]:
		_hud_style.add_item(key)
	_hud_style.select(1 if standard else 0)
	_hud_style.item_selected.connect(_choose_hud)


## Share the saved HUD percentage while retaining each style's corner alignment.
func _apply_hud_scale(percent: float) -> void:
	_hud_scale = clampf(percent, 75.0, 160.0)
	if _standard_hud != null:
		_standard_hud.set_hud_size(_hud_scale)
	var factor := _hud_scale / 100.0
	for label: Label in [health_label, ammo_label]:
		label.add_theme_font_size_override("font_size", roundi(28.0 * factor))
		label.add_theme_constant_override("outline_size", roundi(6.0 * factor))
		label.offset_top = -72.0 * factor
		label.offset_bottom = -24.0 * factor
	health_label.offset_left = 24.0 * factor
	health_label.offset_right = 250.0 * factor
	ammo_label.offset_left = -280.0 * factor
	ammo_label.offset_right = -24.0 * factor


func _choose_hud(index: int) -> void:
	var state := Settings.read()
	state.arena.standard_hud = index == 1
	Settings.write(state)
	_update_player_status()


## Instantiate the existing single-player presentation only when actually requested.
func _ensure_standard_hud() -> void:
	if _standard_hud != null:
		return
	_standard_hud = STANDARD_HUD_SCENE.instantiate() as StandardHud
	_standard_hud.hide()
	$Overlay.add_child(_standard_hud)
	$Overlay.move_child(_standard_hud, 0)
	_standard_hud.objectives.hide()
	_standard_hud.show_celebration(false)
	_standard_hud.set_hud_size(_hud_scale)


## Poll the local actor, not camera targets; retired spectator bodies must not send cues.
func _follow_hud_player(player: PortCampaignPlayer) -> void:
	if _hud_player == player:
		return
	if is_instance_valid(_hud_player) and _hud_player.combat != null:
		var cue := _standard_hud.cue_pickup
		if _hud_player.combat.weapon_acquired.is_connected(cue):
			_hud_player.combat.weapon_acquired.disconnect(cue)
	_hud_player = player
	if is_instance_valid(player):
		_standard_hud.reset_presentation()
		if player.combat != null:
			player.combat.weapon_acquired.connect(_standard_hud.cue_pickup)


## Open a room using the selected arena, player entry and equipment rules.
func _host() -> void:
	if map.selected < 0 or not _internet.valid():
		return
	_save_preferences()
	var result := arena.host(map.get_item_metadata(map.selected), int(port.value), name_entry.text,
		character.selected, int(duration.value) * 60, int(score_limit.value), "*", _rules(),
		_selected_skins.get(character.selected, &""), _team.selected,
		_internet.endpoint(), _allow_join.button_pressed)
	if result == OK:
		_enter_room(&"PORT_ARENA_WAITING")
	else:
		status.text = tr(&"PORT_ARENA_HOST_FAILED")


## Direct players use the address field. Online players choose from the public directory.
func _join() -> void:
	if _internet.internet():
		_internet.browse()
	else:
		_join_selected()


## Join exactly the row returned on the open directory connection.
func _join_selected(directory: WebSocketPeer = null, row := -1) -> void:
	_save_preferences()
	var result := arena.join(address.text, int(port.value), name_entry.text, character.selected,
		_selected_skins.get(character.selected, &""), _team.selected, directory, row)
	if result == OK:
		_enter_room(&"PORT_ARENA_CONNECTING")
	else:
		status.text = tr(&"PORT_ARENA_JOIN_FAILED")


## Preserve the lobby identity and most recently selected arena.
func _save_preferences(_changed: Variant = null) -> void:
	var state := Settings.read()
	state.arena = {
		"player_name": name_entry.text,
		"port": int(port.value),
		"map": map.get_item_metadata(map.selected) if map.selected >= 0 else &"",
		"character": character.selected,
		"duration": int(duration.value),
		"score_limit": int(score_limit.value),
		"rules": _rules(),
		"rebalance": _rebalance.button_pressed,
		"allow_join_in_progress": _allow_join.button_pressed,
		"team_mode": _game_mode.selected == Rules.Mode.TEAM,
		"match_mode": _game_mode.selected,
		"modifiers": _rules() & Rules.MODIFIERS,
		"shoulder": _camera_side(),
		"standard_hud": _hud_style.selected == 1,
		"team": _team.selected,
		"skins": _selected_skins.duplicate(),
	}
	_internet.save_into(state.arena)
	Settings.write(state)


## Update the selected character and its compatible skin list.
func _select_character(index: int) -> void:
	_selected_skins[index] = PortAddons.skin_entry(index, _selected_skins.get(index, &"")).id
	_save_preferences()
	_refresh_character_button()
	if character_menu.visible:
		_refresh_character_menu()


## Open the 3D character and skin picker.
func _open_character_menu() -> void:
	character_shade.show()
	character_menu.show()
	_refresh_character_menu()


## Close the character picker.
func _close_character_menu() -> void:
	character_menu.hide()
	character_shade.hide()


## Refresh character and skin choices without emitting selection signals.
func _refresh_character_menu(follow_selection := true) -> void:
	if character_list.item_count == 0:
		for index in 6:
			character_list.add_item(tr(StringName("PORT_CHAR_%d" % index)))
	character_list.select(character.selected)
	skin_list.clear()
	var selected: StringName = PortAddons.skin_entry(character.selected, _selected_skins.get(character.selected, &"")).id
	if follow_selection:
		_category.select(PortAddons.skin_entry(character.selected, selected).get("category", 0))
	for entry: Dictionary in PortAddons.skins_for(character.selected):
		if int(entry.get("category", 0)) != _category.selected:
			continue
		var row := skin_list.add_item(Cast.title(entry))
		skin_list.set_item_metadata(row, entry.id)
		if entry.id == selected:
			skin_list.select(row)
	_refresh_character_preview()


## Update the live 3D model to match the current character and texture.
func _refresh_character_preview() -> void:
	var selected: StringName = _selected_skins.get(character.selected, &"")
	var profile := PortAddons.profile_for(character.selected, selected)
	if profile == null:
		return
	_preview_model(character_preview, profile, character.selected, selected)
	var entry := PortAddons.skin_entry(character.selected, selected)
	character_preview_name.text = "%s · %s" % [tr(StringName("PORT_CHAR_%d" % character.selected)), Cast.title(entry)]


## Share the selected model and costume between player and bot previews.
func _preview_model(preview, profile: PortCharacterProfile, index: int, skin: StringName) -> void:
	var entry := PortAddons.skin_entry(index, skin)
	var cast: bool = entry.kind == "cast"
	var scene := (load(entry.path) as PackedScene) if cast else profile.model
	preview.display(scene, Vector3(0, -25, 0), 0.22, false, null, 0.0, true)
	PortNativeMaterials.apply(preview._model)
	if cast:
		Cast.show_group(preview._model, entry.group)
	else:
		PortAddons.apply_skin(preview._model, index, entry.id)
	preview.set_preview_unshaded()
	preview.play(&"clip_00" if cast else &"idle")


## Show the current selection on the lobby button.
func _refresh_character_button() -> void:
	var entry := PortAddons.skin_entry(character.selected, _selected_skins.get(character.selected, &""))
	character_button.text = "%s · %s" % [tr(StringName("PORT_CHAR_%d" % character.selected)), Cast.title(entry)]


## Change the character from the picker.
func _menu_character(index: int) -> void:
	character.select(index)
	_select_character(index)


## Apply a compatible skin from the picker.
func _menu_skin(index: int) -> void:
	_selected_skins[character.selected] = skin_list.get_item_metadata(index)
	_save_preferences()
	_refresh_character_button()
	_refresh_character_preview()


## Switch from the connection form to the lobby roster and round controls.
func _enter_room(label: StringName) -> void:
	_internet.cancel_query()
	_close_character_menu()
	options.hide()
	mode.hide()
	status.text = tr(label)
	roster_list.show()
	$Center/Panel/Content/Round.show()
	_update_roster(arena.roster)


## Combine the checked equipment rules into the lobby bitmask.
func _rules() -> int:
	var flags := 0
	if _rebalance.button_pressed:
		flags |= PortArenaSession.EquipmentRule.REBALANCE
	var popup := _modifiers.get_popup()
	for index in popup.item_count:
		if popup.is_item_checked(index):
			flags |= popup.get_item_id(index)
	return Rules.encode(_game_mode.selected, flags)


## Refresh the count and read-only client view without sending another lobby change.
func _display_modifiers(flags: int) -> void:
	var popup := _modifiers.get_popup()
	var count := 0
	for index in popup.item_count:
		var enabled := bool(flags & popup.get_item_id(index))
		popup.set_item_checked(index, enabled)
		count += int(enabled)
	_modifiers.text = "%s (%d)" % [tr(&"PORT_MODIFIERS"), count]
	_team.disabled = _game_mode.selected not in [Rules.Mode.TEAM, Rules.Mode.CTF]
	_game_mode.tooltip_text = _game_mode.get_popup().get_item_tooltip(_game_mode.selected)
	var limit_label: Label = $Center/Panel/Content/Options/ScoreLimitLabel
	limit_label.text = "PORT_ARENA_SCORE_LIMIT"
	if _game_mode.selected == Rules.Mode.SURVIVAL:
		limit_label.text = "PORT_WAVE_LIMIT"
	elif _game_mode.selected == Rules.Mode.CTF:
		limit_label.text = "PORT_CAPTURE_LIMIT"
	score_limit.visible = _game_mode.selected != Rules.Mode.INFECTION
	limit_label.visible = score_limit.visible


func _build_room_options(saved: Dictionary) -> void:
	var table := VBoxContainer.new()
	var content := $Center/Panel/Content
	content.add_child(table)
	content.move_child(table, content.get_node("Connection").get_index())
	var choices := HBoxContainer.new()
	choices.add_theme_constant_override("separation", 10)
	table.add_child(choices)
	var label := Label.new()
	table.add_child(_room_map_row)
	var map_label := Label.new()
	map_label.text = "PORT_ARENA_MAP"
	_room_map_row.add_child(map_label)
	_room_map_row.add_child(_room_map)
	_room_map.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for index in map.item_count:
		_room_map.add_item(map.get_item_text(index))
		_room_map.set_item_metadata(index, map.get_item_metadata(index))
	_room_map_row.hide()
	_room_map.item_selected.connect(func(index: int) -> void:
		if arena.is_host():
			map.select(index)
			_save_preferences()
			arena.select_map(_room_map.get_item_metadata(index)))
	label.text = "PORT_ARENA_MODE"
	choices.add_child(label)
	_game_mode = OptionButton.new()
	for key in Rules.TITLES:
		_game_mode.add_item(tr(StringName("PORT_MODE_" + key)))
		_game_mode.get_popup().set_item_tooltip(_game_mode.item_count - 1, tr(StringName("PORT_MODE_HELP_" + key)))
	_game_mode.select(saved.match_mode)
	_game_mode.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	choices.add_child(_game_mode)
	label = Label.new()
	label.text = "PORT_ARENA_TEAM"
	choices.add_child(label)
	_team = _team_picker()
	_team.select(int(saved.get("team", 0)))
	choices.add_child(_team)
	_rebalance = CheckBox.new()
	_rebalance.text = "PORT_ARENA_REBALANCE"
	_rebalance.set_pressed_no_signal(saved.get("rebalance", true))
	var toggles := HBoxContainer.new()
	table.add_child(toggles)
	_rebalance.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	toggles.add_child(_rebalance)
	toggles.add_child(_modifiers)
	_allow_join = CheckBox.new()
	_allow_join.text = "PORT_ARENA_ALLOW_LIVE_JOIN"
	_allow_join.set_pressed_no_signal(saved.get("allow_join_in_progress", true))
	table.add_child(_allow_join)
	_live_allow_join = CheckBox.new()
	_live_allow_join.text = "PORT_ARENA_ALLOW_LIVE_JOIN"
	_live_allow_join.set_pressed_no_signal(_allow_join.button_pressed)
	var pause_content := $Overlay/PauseMenu/Content
	pause_content.add_child(_live_allow_join)
	pause_content.move_child(_live_allow_join, pause_content.get_node("Bots").get_index())
	_live_allow_join.hide()
	_allow_join.toggled.connect(_join_policy_changed)
	_live_allow_join.toggled.connect(_join_policy_changed)
	var popup := _modifiers.get_popup()
	popup.hide_on_checkable_item_selection = false
	popup.add_check_item(tr(&"PORT_ARENA_AMMO_X5"), PortArenaSession.EquipmentRule.AMMO_X5)
	popup.add_check_item(tr(&"PORT_ARENA_KEEP_EQUIPMENT"), PortArenaSession.EquipmentRule.KEEP)
	popup.add_check_item(tr(&"PORT_ARENA_FAST_RETURN"), PortArenaSession.EquipmentRule.FAST_RETURN)
	for key in Rules.Modifier:
		popup.add_check_item(tr(StringName("PORT_MOD_" + key)), Rules.Modifier[key])
	popup.index_pressed.connect(func(index: int) -> void:
		popup.set_item_checked(index, not popup.is_item_checked(index))
		_room_rules_changed(index))
	_display_modifiers(saved.modifiers | saved.rules)
	label = Label.new()
	label.text = "PORT_ARENA_TEAM"
	$Overlay/BotsMenu/Content/Fields.add_child(label)
	_bot_team = _team_picker()
	$Overlay/BotsMenu/Content/Fields.add_child(_bot_team)
	_game_mode.item_selected.connect(_room_rules_changed)
	_rebalance.toggled.connect(_room_rules_changed)
	_team.item_selected.connect(func(team: int) -> void:
		_save_preferences()
		arena.set_team(team))


func _team_picker() -> OptionButton:
	var picker := OptionButton.new()
	for key in ["PORT_ARENA_TEAM_AUTO", "PORT_ARENA_TEAM_RED", "PORT_ARENA_TEAM_BLUE"]:
		picker.add_item(key)
	return picker


func _build_live_team_picker() -> void:
	var menu := pause_menu.get_node("Content")
	menu.add_child(_live_team_row)
	menu.move_child(_live_team_row, menu.get_node("Spectate").get_index())
	_live_team_row.add_child(_live_team_label)
	_live_team_row.add_child(_live_team)
	_live_team_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_live_team_label.tooltip_text = tr(&"PORT_ARENA_SWITCH_TEAM_HINT")
	for key in ["PORT_ARENA_TEAM_RED", "PORT_ARENA_TEAM_BLUE"]:
		_live_team.add_item(key)
	_live_team.tooltip_text = tr(&"PORT_ARENA_SWITCH_TEAM_HINT")
	_live_team.item_selected.connect(func(index: int) -> void: arena.set_team(index + 1))
	_live_team_row.hide()


func _update_live_team_picker() -> void:
	var id := arena.multiplayer.get_unique_id()
	_live_team_row.visible = arena.can_switch_team(id)
	if not _live_team_row.visible:
		return
	var remaining := ceili(arena.team_switch_remaining(id))
	_live_team.disabled = remaining > 0 or not arena.connected()
	_live_team.select(int(arena.roster[id].team) - 1)
	_live_team_label.text = tr(&"PORT_ARENA_SWITCH_TEAM_WAIT").format({"seconds": remaining}) \
		if remaining > 0 else tr(&"PORT_ARENA_TEAM")


func _join_policy_changed(enabled: bool) -> void:
	if arena._peer != null and not arena.is_host():
		return
	_allow_join.set_pressed_no_signal(enabled)
	_live_allow_join.set_pressed_no_signal(enabled)
	_save_preferences()
	arena.set_allow_join_in_progress(enabled)


func _room_rules_changed(_value: Variant) -> void:
	_display_modifiers(_rules())
	_save_preferences()
	arena.configure_room(_game_mode.selected == Rules.Mode.TEAM, _rebalance.button_pressed, _rules())


## Refresh the player list and gate the host start button on participant readiness.
func _update_roster(roster: Dictionary) -> void:
	_room_map_row.visible = arena._peer != null
	_room_map.disabled = not arena.is_host() or arena.phase not in [PortArenaSession.Phase.LOBBY, PortArenaSession.Phase.RESULTS]
	for index in _room_map.item_count:
		if _room_map.get_item_metadata(index) == arena._arena_key:
			_room_map.select(index)
	roster_list.clear()
	var all_ready := not roster.is_empty()
	for peer in roster:
		var item: Dictionary = roster[peer]
		var readiness := tr(&"PORT_ARENA_READY") if item.ready else tr(&"PORT_ARENA_WAITING")
		if not item.get("map_ok", true):
			readiness = tr(&"PORT_ARENA_ADDON_REQUIRED")
		var team := int(item.get("team", 0))
		var title := "%s  ·  %s" % [item.name, readiness]
		if arena.team_mode():
			title += "  ·  " + arena.team_name(team)
		var row := roster_list.add_item(title)
		if arena.team_mode():
			roster_list.set_item_custom_fg_color(row, PortArenaSession.TeamColors.color(team))
		all_ready = all_ready and bool(item.ready) and bool(item.get("map_ok", true))
	start.visible = arena.is_host()
	start.disabled = not all_ready or not arena.connected()
	var allocation := arena.multiplayer.get_unique_id()
	ready_box.disabled = not roster.has(allocation) or not roster.get(allocation, {}).get("map_ok", true)
	if roster.has(allocation):
		ready_box.set_pressed_no_signal(roster[allocation].ready)
		_team.select(int(roster[allocation].get("team", 0)))
	var connected := arena._peer != null
	_game_mode.disabled = connected and not arena.is_host()
	_rebalance.disabled = _game_mode.disabled
	_allow_join.disabled = _game_mode.disabled
	_live_allow_join.visible = arena.is_host()
	if connected:
		_allow_join.set_pressed_no_signal(arena.allow_join_in_progress)
		_live_allow_join.set_pressed_no_signal(arena.allow_join_in_progress)
		_game_mode.select(Rules.mode(arena._rules))
		_display_modifiers(arena._rules)
		for index in _modifiers.get_popup().item_count:
			_modifiers.get_popup().set_item_disabled(index, not arena.is_host())
		_rebalance.set_pressed_no_signal(bool(arena._rules & PortArenaSession.EquipmentRule.REBALANCE))
	if arena.phase == PortArenaSession.Phase.LOBBY and not roster.is_empty():
		status.text = tr(&"PORT_ARENA_WAITING")
	if Rules.mode(arena._rules) == Rules.Mode.SURVIVAL and roster.size() >= PortArenaSession.MAX_PLAYERS:
		start.disabled = true
		status.text = tr(&"PORT_ZOMBIE_SLOT")
	if bots_menu.visible:
		_refresh_bots()


## Both HUD styles follow the local authoritative/replicated health and inventory.
func _process(delta: float) -> void:
	_update_player_status()
	_update_live_team_picker()
	if _standard_hud != null and _standard_hud.visible:
		_standard_hud.advance(delta)
	# Keep the setup form usable at the project's 1280x720 logical resolution.
	status.visible = not status.text.is_empty()
	$Center/Panel/Content.add_theme_constant_override("separation", 6 if options.visible else 12)
	options.add_theme_constant_override("v_separation", 4 if options.visible else 8)
	if arena.phase == PortArenaSession.Phase.VICTORY:
		_victory_title.text = arena.result_message()
		var remaining := arena.victory_skip_remaining()
		_victory_hint.text = tr(&"PORT_ARENA_VICTORY_WAIT").format({"seconds": remaining}) if remaining > 0 \
			else tr(&"PORT_ARENA_VICTORY_CONTINUE").format({"seconds": maxi(0, ceili(arena.VICTORY_TIMEOUT - arena._victory_elapsed))})


func _update_player_status() -> void:
	var player := arena.local_player
	var show_status := arena.phase == PortArenaSession.Phase.PLAYING and is_instance_valid(player) \
		and not arena.is_spectator()
	var standard := _hud_style.selected == 1
	health_label.visible = show_status and not standard
	ammo_label.visible = show_status and not standard
	if show_status and standard:
		_ensure_standard_hud()
	if _standard_hud != null:
		_standard_hud.visible = show_status and standard
		_follow_hud_player(player if show_status and standard else null)
	if show_status:
		var combat := player.combat
		var instagib := Rules.mode(arena._rules) == Rules.Mode.INSTAGIB and combat != null
		if standard:
			_standard_hud.set_combat_available(combat != null)
			_standard_hud.refresh_player(player)
		health_label.text = str(player.health)
		if instagib:
			var rounds := "%.1f" % (ceilf(combat.instagib_reload * 10.0) / 10.0) if combat.instagib_reload > 0.000001 else "∞"
			if standard:
				_standard_hud.rounds_value.text = rounds
			else:
				ammo_label.text = rounds
		elif combat != null:
			ammo_label.text = str(combat.rounds_for(combat.selected_weapon))
		else:
			ammo_label.text = ""


## Supply the current arena key and local player position for performance diagnostics.
func _performance_context() -> Dictionary:
	var player := arena.local_player
	if arena.phase != PortArenaSession.Phase.PLAYING or not is_instance_valid(player):
		return {}
	return {"level": arena._map.arena_key, "position": player.rescue_pose().origin,
		"ping_ms": arena.round_trip_time()}


## Open the arena menu while leaving the authoritative network session running.
func _pause() -> void:
	$Overlay/PauseMenu/Content/Leave.text = "PORT_ARENA_BACK_LOBBY" if arena.is_host() else "PORT_ARENA_LEAVE"
	$Chat.set_menu_open(true)
	arena.set_input_suspended(true)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	$Overlay/PauseMenu/Content/Bots.visible = arena.is_host()
	$Overlay/PauseMenu/Content/Spectate.text = &"PORT_ARENA_LEAVE_SPECTATOR" if arena.is_spectator() else &"PORT_ARENA_SPECTATE"
	pause_shade.show()
	pause_menu.show()
	$Overlay/PauseMenu/Content/Resume.grab_focus()


## Close the arena menu and restore local controls.
func _resume() -> void:
	$Chat.set_menu_open(false)
	settings_panel.hide()
	bots_menu.hide()
	pause_menu.hide()
	pause_shade.hide()
	arena.set_input_suspended(false)
	arena._capture_pointer()


func _leave_match() -> void:
	if arena.is_host():
		arena.return_room_to_lobby()
	else:
		return_requested.emit()


## Toggle local spectator view and return to the running round.
func _spectate() -> void:
	arena.set_spectator(not arena.is_spectator())
	_resume()


## Open shared game settings from the arena menu.
func _open_options() -> void:
	pause_menu.hide()
	settings_panel.open(Settings.read())


## Return from shared settings to the arena menu.
func _close_options() -> void:
	if arena.phase == PortArenaSession.Phase.PLAYING:
		pause_menu.show()
		$Overlay/PauseMenu/Content/Settings.grab_focus()


## Apply view changes without replacing the networked player.
func _apply_saved_options(state: Dictionary) -> void:
	_apply_hud_scale(state.hud)
	if is_instance_valid(arena.local_player):
		arena.local_player.apply_view_settings(state.fov, state.sensitivity, state.controller_sensitivity,
			state.first_person_fov, state.view_model, state.view_model_distance)


## Open host-only bot management without stopping the round.
func _open_bots() -> void:
	if not arena.is_host():
		return
	PortArenaSession.BotIdentity.names()
	pause_menu.hide()
	bots_menu.show()
	_refresh_bots()
	if _selected_bot == 0:
		_refresh_bot_skin_options(bot_character.selected)
	bot_name.grab_focus()


## Return from bot management to the arena menu.
func _close_bots() -> void:
	bots_menu.hide()
	pause_menu.show()
	$Overlay/PauseMenu/Content/Bots.grab_focus()


## Rebuild the bot list and retain the current selection.
func _refresh_bots() -> void:
	var keep_random_name := bot_name.text.strip_edges().is_empty()
	var ids: Array[int] = []
	for id in arena.roster:
		if arena.roster[id].get("bot", false) and not arena.roster[id].get("managed", false):
			ids.append(id)
	ids.sort()
	bot_list.clear()
	var selected_row := -1
	for id in ids:
		var title := String(arena.roster[id].name)
		var side := arena.objectives.side_for(id) if arena.objectives != null else 0
		if side != 0:
			title += " · " + arena.team_name(side)
		var row := bot_list.add_item(title)
		if side != 0:
			bot_list.set_item_custom_fg_color(row, PortArenaSession.TeamColors.color(side).lightened(0.3))
		bot_list.set_item_metadata(row, id)
		if id == _selected_bot:
			selected_row = row
	if selected_row < 0 and not ids.is_empty():
		_selected_bot = ids[0]
		selected_row = 0
	if selected_row >= 0:
		bot_list.select(selected_row)
		_select_bot(selected_row)
		if keep_random_name:
			bot_name.clear()
	else:
		_selected_bot = 0
		$Overlay/BotsMenu/Content/Actions/Apply.disabled = true
		$Overlay/BotsMenu/Content/Actions/Remove.disabled = true
	$Overlay/BotsMenu/Content/Actions/Add.disabled = arena.roster.size() >= PortArenaSession.MAX_PLAYERS


## Load the selected bot into the editor fields.
func _select_bot(index: int) -> void:
	_selected_bot = int(bot_list.get_item_metadata(index))
	var entry: Dictionary = arena.roster[_selected_bot]
	bot_name.text = entry.name
	bot_character.select(int(entry.character))
	_refresh_bot_skin_options(int(entry.character), StringName(entry.get("skin", "")))
	bot_skill.select(int(entry.get("skill", 1)))
	_bot_team.select(int(entry.get("team", 0)))
	$Overlay/BotsMenu/Content/Actions/Apply.disabled = false
	$Overlay/BotsMenu/Content/Actions/Remove.disabled = false


## Add a bot using the current editor fields.
func _add_bot() -> void:
	var skin: StringName = bot_skin.get_item_metadata(bot_skin.selected) if bot_skin.selected >= 0 else &""
	var chosen_team := _bot_team.selected
	var random_identity := bot_name.text.strip_edges().is_empty() and skin == PortAddons.DEFAULT_SKIN
	var id := arena.add_bot(bot_name.text, bot_character.selected, bot_skill.selected, skin, _bot_team.selected)
	if id != 0:
		_selected_bot = id
		_refresh_bots()
		_bot_team.select(chosen_team)
		# The generated outfit shown in the roster must not lock the next random Add.
		if random_identity:
			_refresh_bot_skin_options(bot_character.selected)


## Apply the editor fields to the selected live bot.
func _update_bot() -> void:
	if _selected_bot != 0:
		var skin: StringName = bot_skin.get_item_metadata(bot_skin.selected) if bot_skin.selected >= 0 else &""
		arena.update_bot(_selected_bot, bot_name.text, bot_character.selected, bot_skill.selected, skin, _bot_team.selected)


## Populate skins compatible with the bot's selected character.
func _refresh_bot_skin_options(character_index: int, selected := &"") -> void:
	bot_skin.clear()
	var current: StringName = PortAddons.skin_entry(character_index, selected).id
	for entry: Dictionary in PortAddons.skins_for(character_index):
		bot_skin.add_item(Cast.title(entry))
		bot_skin.set_item_metadata(bot_skin.item_count - 1, entry.id)
		if entry.id == current:
			bot_skin.select(bot_skin.item_count - 1)
	_refresh_bot_preview()


## Show the bot's pending character and skin before adding or applying them.
func _refresh_bot_preview(_index := 0) -> void:
	if bot_character.selected < 0:
		return
	var selected: StringName = bot_skin.get_item_metadata(bot_skin.selected) if bot_skin.selected >= 0 else &""
	var profile := PortAddons.profile_for(bot_character.selected, selected)
	if profile == null:
		return
	_preview_model(bot_preview, profile, bot_character.selected, selected)


## Remove the selected bot from the live round.
func _remove_bot() -> void:
	if _selected_bot != 0 and arena.remove_bot(_selected_bot):
		_selected_bot = 0
		_refresh_bots()


## Switch visibility between the in-round overlay and the lobby panel.
func _update_phase(phase: int) -> void:
	var playing := phase == PortArenaSession.Phase.PLAYING
	var victory := phase == PortArenaSession.Phase.VICTORY
	panel.visible = not playing and not victory
	$Backdrop.visible = not playing and not victory
	_victory_panel.visible = victory
	$Overlay/Board.visible = playing
	if not playing:
		$Chat.set_menu_open(false)
		$Chat._close()
		settings_panel.hide()
		bots_menu.hide()
		pause_menu.hide()
		pause_shade.hide()
		character_menu.hide()
		character_shade.hide()
		arena.set_input_suspended(false)
		start.text = "PORT_ARENA_REMATCH"


## Refresh the clock and scores, then show the winner or tie in the results phase.
func _update_round(seconds: int, scores: Dictionary, winner: int) -> void:
	var lines := PackedStringArray()
	lines.append(tr(&"PORT_ARENA_TIME_UNLIMITED") if seconds < 0 else tr(&"PORT_ARENA_TIME").format({"seconds": seconds}))
	if arena.objectives != null:
		var objective := arena.objectives.summary()
		if not objective.is_empty():
			lines.append(objective)
	scoreboard.text = "\n".join(lines)
	var sides: Array[int] = []
	if arena.team_mode() and arena._round != null:
		for team in [1, 2]:
			lines.append("%s: %d" % [arena.team_name(team), int(arena._round.team_scores.get(team, 0))])
			sides.append(team)
	for peer in scores:
		if arena.roster.has(peer):
			var side := arena.objectives.side_for(peer) if arena.objectives != null else 0
			var prefix := ("[" + arena.team_name(side) + "] ") if side != 0 else ""
			lines.append("%s%s  %d" % [prefix, arena.roster[peer].name, scores[peer]])
			sides.append(side)
	_refresh_score_rows(lines, sides)
	_update_player_status()
	if arena.phase in [PortArenaSession.Phase.VICTORY, PortArenaSession.Phase.RESULTS]:
		status.text = arena.result_message()
		roster_list.clear()
		for i in range(1, lines.size()):
			var row := roster_list.add_item(lines[i])
			var index := i - (lines.size() - sides.size())
			if index >= 0 and sides[index] != 0:
				roster_list.set_item_custom_fg_color(row, PortArenaSession.TeamColors.color(sides[index]).lightened(0.3))


## Reuse one plain label per score. Nicknames are always text, including brackets.
func _refresh_score_rows(lines: PackedStringArray, sides: Array[int]) -> void:
	while _score_rows.get_child_count() <= sides.size():
		var label := Label.new()
		label.theme_type_variation = scoreboard.theme_type_variation
		_score_rows.add_child(label)
	for i in range(_score_rows.get_child_count() - 1):
		var label := _score_rows.get_child(i + 1) as Label
		label.visible = i < sides.size()
		if label.visible:
			label.text = lines[lines.size() - sides.size() + i]
			label.self_modulate = PortArenaSession.TeamColors.color(sides[i]).lightened(0.3)


## Return the interface to a disconnected lobby state.
func _on_disconnected() -> void:
	for index in _modifiers.get_popup().item_count:
		_modifiers.get_popup().set_item_disabled(index, false)
	_victory_panel.hide()
	$Chat.set_menu_open(false)
	settings_panel.hide()
	bots_menu.hide()
	pause_menu.hide()
	pause_shade.hide()
	arena.set_input_suspended(false)
	panel.show()
	$Backdrop.show()
	$Overlay/Board.hide()
	health_label.hide()
	ammo_label.hide()
	if _standard_hud != null:
		_standard_hud.hide()
		_follow_hud_player(null)
	ready_box.disabled = true
	start.disabled = true
	options.show()
	mode.show()
	roster_list.hide()
	$Center/Panel/Content/Round.hide()
	_game_mode.disabled = false
	_rebalance.disabled = false
	_allow_join.disabled = false
	_allow_join.set_pressed_no_signal(Settings.read().arena.allow_join_in_progress)
	_live_allow_join.hide()
	_internet.disconnected(arena.relay_error)
	if not arena.map_error.is_empty():
		status.text = tr(&"PORT_ARENA_ADDON_MISMATCH").format({"map": arena.map_error})
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


## Handle input that was left unconsumed by GUI controls.
func _unhandled_input(event: InputEvent) -> void:
	if character_menu.visible and event.is_action_pressed(&"port_pause"):
		get_viewport().set_input_as_handled()
		_close_character_menu()
		return
	if arena.phase != PortArenaSession.Phase.PLAYING or not event.is_action_pressed(&"port_pause"):
		return
	get_viewport().set_input_as_handled()
	if settings_panel.visible:
		settings_panel.cancel()
	elif bots_menu.visible:
		_close_bots()
	elif pause_menu.visible:
		_resume()
	else:
		_pause()
