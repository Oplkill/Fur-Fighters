extends "res://scripts/bosses/late_boss_encounter.gd"
## Final_BS six target chain, two distinct encounters and final authored section event.

const Viggo := preload("res://scripts/bosses/viggo_boss.gd")
const Hazard := preload("res://scripts/bosses/boss_hazard.gd")
const ENDING := &"apos_0136"
const COMPLETED := &"apos_0257"
const TARGET_COUNT := &"apos_0070"
const TARGETS := [&"apos_0056", &"apos_0057", &"apos_0058", &"apos_0059", &"apos_0060", &"apos_0061"]

var _bosses: Dictionary[StringName, Viggo] = {}
var _hazards: Dictionary[StringName, Hazard] = {}
var _latches: Dictionary[StringName, bool] = {}
var _pending_restore := PackedStringArray()
var _is_completed := false
var _targets_retired := 0
var _target_receiver_enabled := true
var _finished := false

@onready var first: Viggo = $Cast/FirstArena
@onready var last: Viggo = $Cast/LastArena


## Connect the Viggo encounter to the level scene, the active player, and the authored world. Return
## false when its required bindings cannot be resolved.
func bind(level: Node3D, player: PortCampaignPlayer, world: PortAuthoredWorld,
		tracks: Array[PortScriptTrack], completed: PackedStringArray, _recover_intro: bool) -> bool:
	if not _bind_stage(level, player, world, tracks, PackedInt32Array([10, 20, 30, 100, 110, 120]), true):
		return false
	for boss in [first, last]:
		if not boss.configure(player, _data):
			return false
		_bosses[boss.source_id] = boss
		boss.route_selected.connect(_route)
		boss.cue_requested.connect(_boss_cue)
	for target in TARGETS:
		if not _sections.has(target):
			return false
	for actor: PortPlacement in _actors.values():
		match actor.actor_type:
			0x12e4: _hazards[actor.source_id] = Hazard.new(actor)
			0x58a6: _latches[actor.source_id] = false
	_is_completed = String(level_key) in completed
	if _is_completed:
		_world._receive(_actors[COMPLETED].parent_id, 6, 0)
	return true


## Restore latches.
func restore_latches(identifiers: PackedStringArray) -> void:
	if _is_completed:
		return
	for id in identifiers:
		if _latches.has(StringName(id)):
			_latches[StringName(id)] = true
			_pending_restore.append(id)
	_pending_restore.sort()


## Return the active latches from the current state.
func active_latches() -> PackedStringArray:
	var active := PackedStringArray()
	for id in _latches:
		if _latches[id]:
			active.append(String(id))
	active.sort()
	return active


## Route an incoming message to the Viggo encounter.
func receive(id: StringName, message: int, argument: int) -> bool:
	if _bosses.has(id):
		_bosses[id].receive(message)
	elif _latches.has(id):
		if message in [6, 7]:
			_latches[id] = message == 6
	elif _hazards.has(id):
		_hazards[id].receive(message)
	elif id == TARGET_COUNT:
		_receive_target_count(message)
	elif id == ENDING:
		if message == 6 and argument == 0 and not _finished:
			_finished = true
			ending_requested.emit()
	else:
		return super.receive(id, message, argument)
	return true


## Step chapter.
func _step_chapter() -> void:
	for active_id in _pending_restore:
		_world._receive(_actors[StringName(active_id)].parent_id, 6, 0)
	_pending_restore.clear()
	last.tick()
	first.tick()
	for trigger: Hazard in _hazards.values():
		trigger.tick(_player, _data["player_bounds"][_player.character_index])


## Receive target count.
func _receive_target_count(message: int) -> void:
	var actor := _actors[TARGET_COUNT]
	match message:
		6:
			if _target_receiver_enabled:
				_targets_retired += 1
				if _targets_retired == actor.parameters[0]:
					_world._receive(actor.parent_id, 6, 1)
		7: _targets_retired -= 1
		17: _target_receiver_enabled = true
		18: _target_receiver_enabled = false


## Send the selected route to its authored recipient.
func _route(recipient: StringName, selector: int) -> void:
	_world._receive(recipient, 6, selector)


## Perform the boss cue step for the Viggo encounter.
func _boss_cue(sample: int, position: Vector3) -> void:
	_cue(sample, position, Vector2(48.0, 360.0))
