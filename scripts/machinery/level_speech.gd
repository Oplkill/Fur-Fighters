extends RefCounted
## Timeline-owned 0E3D speech with native input release and BC3F pause messages.

const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const CONTROL_TABLES := "res://scenes/cinematics/homew_cs_media.json"

var dialogue := Dialogue.new()
var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _owner: StringName
var _waiter: StringName
var _absent_source_groups := PackedInt32Array()
var _release_missing := false


## Connect the level speech to the map key, the authored world, and the active player. Return false
## when its required bindings cannot be resolved.
func configure(key: String, world: PortAuthoredWorld, player: PortCampaignPlayer,
		tracks: Array[PortScriptTrack], caption: Label, audio: AudioStreamPlayer,
		absent_source_groups := PackedInt32Array(), direct_groups := PackedInt32Array()) -> bool:
	_world = world
	_player = player
	_absent_source_groups = absent_source_groups
	var groups := direct_groups.duplicate()
	for track in tracks:
		for command in track.commands:
			var actor: PortPlacement = world._placements.get(command.target_id)
			if actor == null or actor.actor_type != 0x0e3d or command.message != 6:
				continue
			var line := command.argument if actor.flags & 2 else actor.parameters[0]
			if line not in groups and line not in _absent_source_groups:
				groups.append(line)
	if dialogue.configure(TranslationServer.get_locale(), caption, audio, key, CONTROL_TABLES, groups, true, true):
		return true
	push_error(dialogue.fault)
	return false


## Advance the level speech by the supplied simulation ticks.
func advance(ticks: int) -> void:
	if _release_missing and ticks > 0:
		_release_missing = false
		_resume()
	if not dialogue.active:
		return
	if _player._replay_controls:
		dialogue.confirm(_player.dialogue_accept_held())
	for tick in ticks:
		dialogue.step()
	if not dialogue.active:
		_resume()


## Route an incoming message to the level speech. Return whether this receiver handled it.
func receive(id: StringName, message: int, argument: int, sender := &"") -> bool:
	var actor: PortPlacement = _world._placements.get(id)
	if actor == null:
		return false
	if message == 43 and actor.actor_type == 0xbc3f:
		if dialogue.active:
			_pause(id)
		return true
	if actor.actor_type != 0x0e3d:
		return false
	if message == 7 and id == _owner:
		dialogue.cancel()
		_resume()
	elif message == 6:
		var line := argument if actor.flags & 2 else actor.parameters[0]
		if not dialogue.has_dialogue(line):
			if line not in _absent_source_groups:
				return false
			if dialogue.active:
				dialogue.cancel()
				_resume()
			if actor.flags & 1 and _world._controllers.has(sender):
				_pause(sender)
				_release_missing = true
			return true
		if dialogue.active:
			dialogue.cancel()
			_resume()
		dialogue.start(line, actor.parameters[2], _player.character_index)
		if dialogue.active:
			_owner = id
			if actor.flags & 1 and _world._controllers.has(sender):
				_pause(sender)
	return true


## Perform the pause step for the level speech.
func _pause(target: StringName) -> void:
	if _waiter != target:
		_waiter = target
		_world._receive(target, 37, 0)


## Update owner and waiter.
func _resume() -> void:
	_owner = &""
	if not _waiter.is_empty():
		var sender := _waiter
		_waiter = &""
		_world._receive(sender, 38, 0)


## Stop the level speech.
func stop() -> void:
	if dialogue.active:
		dialogue.cancel()
