extends Control
## Arena setup, connection status, lobby roster and round score display.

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
@onready var duration: SpinBox = $Center/Panel/Content/Options/Duration
@onready var score_limit: SpinBox = $Center/Panel/Content/Options/ScoreLimit
@onready var equipment_rules: VBoxContainer = $Center/Panel/Content/EquipmentRules
@onready var mode: HBoxContainer = $Center/Panel/Content/Connection
@onready var status: Label = $Center/Panel/Content/Status
@onready var roster_list: ItemList = $Center/Panel/Content/Roster
@onready var ready_box: CheckButton = $Center/Panel/Content/Round/Ready
@onready var start: Button = $Center/Panel/Content/Round/Start
@onready var hud: Label = $Overlay/Board/Score


## Initialize the arena lobby after its scene children become available. Connect scene signals and
## read the resource catalog.
func _ready() -> void:
	$PerformanceOverlay.read_context = _performance_context
	var navigation: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://generated/navigation.json"))
	if navigation is Dictionary:
		for key: String in navigation.get("levels", {}):
			var record: Dictionary = navigation.levels[key]
			if record.scene_mode == "DMATCH" and ResourceLoader.exists(PortArenaSession.MAPS + key + ".tscn"):
				map.add_item(str(record.settings.get("title", key)))
				map.set_item_metadata(map.item_count - 1, StringName(key))
	for index in 6:
		character.add_item(tr(StringName("PORT_CHAR_%d" % index)))
	if map.item_count > 0:
		map.select(0)
	character.select(0)
	$Center/Panel/Content/Connection/Host.pressed.connect(_host)
	$Center/Panel/Content/Connection/Join.pressed.connect(_join)
	$Center/Panel/Content/Connection/Back.pressed.connect(func() -> void: return_requested.emit())
	$Center/Panel/Content/Round/Leave.pressed.connect(func() -> void: return_requested.emit())
	ready_box.toggled.connect(arena.set_ready)
	start.pressed.connect(arena.request_start)
	arena.roster_changed.connect(_update_roster)
	arena.phase_changed.connect(_update_phase)
	arena.round_changed.connect(_update_round)
	arena.disconnected.connect(_on_disconnected)


## Open a room using the selected arena, player entry and equipment rules.
func _host() -> void:
	if map.selected < 0:
		return
	var result := arena.host(map.get_item_metadata(map.selected), int(port.value), name_entry.text,
		character.selected, int(duration.value) * 60, int(score_limit.value), "*", _rules())
	if result == OK:
		_enter_room(&"PORT_ARENA_WAITING")
	else:
		status.text = tr(&"PORT_ARENA_HOST_FAILED")


## Connect to the address and port entered in the lobby form.
func _join() -> void:
	var result := arena.join(address.text, int(port.value), name_entry.text, character.selected)
	if result == OK:
		_enter_room(&"PORT_ARENA_CONNECTING")
	else:
		status.text = tr(&"PORT_ARENA_JOIN_FAILED")


## Switch from the connection form to the lobby roster and round controls.
func _enter_room(label: StringName) -> void:
	options.hide()
	equipment_rules.hide()
	mode.hide()
	status.text = tr(label)
	roster_list.show()
	$Center/Panel/Content/Round.show()
	_update_roster(arena.roster)


## Combine the checked equipment rules into the lobby bitmask.
func _rules() -> int:
	var flags := 0
	if $Center/Panel/Content/EquipmentRules/Ammo.button_pressed:
		flags |= PortArenaSession.EquipmentRule.AMMO_X5
	if $Center/Panel/Content/EquipmentRules/Keep.button_pressed:
		flags |= PortArenaSession.EquipmentRule.KEEP
	if $Center/Panel/Content/EquipmentRules/Fast.button_pressed:
		flags |= PortArenaSession.EquipmentRule.FAST_RETURN
	return flags


## Refresh the player list and gate the host start button on participant readiness.
func _update_roster(roster: Dictionary) -> void:
	roster_list.clear()
	var all_ready := roster.size() >= 2
	for peer in roster:
		var item: Dictionary = roster[peer]
		var readiness := tr(&"PORT_ARENA_READY") if item.ready else tr(&"PORT_ARENA_WAITING")
		roster_list.add_item("%s  ·  %s" % [item.name, readiness])
		all_ready = all_ready and bool(item.ready)
	start.visible = arena.is_host()
	start.disabled = not all_ready
	var allocation := arena.multiplayer.get_unique_id()
	ready_box.disabled = not roster.has(allocation)
	if roster.has(allocation):
		ready_box.set_pressed_no_signal(roster[allocation].ready)
	if arena.phase == PortArenaSession.Phase.LOBBY and not roster.is_empty():
		status.text = tr(&"PORT_ARENA_WAITING")


## Supply the current arena key and local player position for performance diagnostics.
func _performance_context() -> Dictionary:
	var player := arena.local_player
	if arena.phase != PortArenaSession.Phase.PLAYING or not is_instance_valid(player):
		return {}
	return {"level": arena._map.arena_key, "position": player.rescue_pose().origin}


## Switch visibility between the in-round overlay and the lobby panel.
func _update_phase(phase: int) -> void:
	var playing := phase == PortArenaSession.Phase.PLAYING
	panel.visible = not playing
	$Backdrop.visible = not playing
	$Overlay/Board.visible = playing
	if not playing:
		start.text = "PORT_ARENA_REMATCH"


## Refresh the clock and scores, then show the winner or tie in the results phase.
func _update_round(seconds: int, scores: Dictionary, winner: int) -> void:
	var lines := PackedStringArray()
	lines.append(tr(&"PORT_ARENA_TIME").format({"seconds": seconds}))
	for peer in scores:
		if arena.roster.has(peer):
			lines.append("%s  %d" % [arena.roster[peer].name, scores[peer]])
	hud.text = "\n".join(lines)
	if arena.phase == PortArenaSession.Phase.RESULTS:
		status.text = tr(&"PORT_ARENA_WINNER").format({"name": arena.roster[winner].name}) \
			if winner != 0 and arena.roster.has(winner) else tr(&"PORT_ARENA_TIE")
		roster_list.clear()
		for line in lines.slice(1):
			roster_list.add_item(line)


## Return the interface to a disconnected lobby state.
func _on_disconnected() -> void:
	panel.show()
	$Backdrop.show()
	$Overlay/Board.hide()
	ready_box.disabled = true
	start.disabled = true
	status.text = tr(&"PORT_ARENA_DISCONNECTED")
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


## Handle input that was left unconsumed by GUI controls.
func _unhandled_input(event: InputEvent) -> void:
	if arena.phase == PortArenaSession.Phase.PLAYING and event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		return_requested.emit()
