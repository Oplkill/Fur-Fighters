extends Node3D
## Authoring links and moment-to-moment playback for the Undermill lessons.

const Cast := preload("res://scripts/undermill/lesson_actor.gd")
const Memory := preload("res://scripts/machinery/level_memory.gd")
const Speech := preload("res://scripts/machinery/level_speech.gd")
const Presentation := preload("res://scripts/hub_routes.gd")
const TALK := 0xfb99
const FLIGHT := 0xb61e
const HEALTH_LESSON_DAMAGE := &"apos_0346"

## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)
## Notifies listeners of the memory written event.
signal memory_written(pid: int)

## Stable placement IDs and their persistent memory ordinals.
@export var memory_ids: Dictionary[StringName, int]
## General rates used by this scene, in authored order.
@export var general_rates: Array[float]

@onready var _voice: AudioStreamPlayer = $Voice

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _memory := Memory.new()
var _speech := Speech.new()
var _presentation := Presentation.new()
var _cast: Dictionary[StringName, Cast] = {}
var _flight: PortPlacement
var _clock := 0.0
var _ticks := 0


## Connect the lessons to the authored world, the active player, and the authored script tracks.
## Return false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer,
		tracks: Array[PortScriptTrack], saved: PackedInt32Array) -> bool:
	_world = world
	_player = player
	for actor: Cast in $Cast.get_children():
		if not actor.bind_placement(world._placements.get(actor.source_id), general_rates):
			return false
		_cast[actor.source_id] = actor
		if not world.bind_live_placement(actor.source_id, actor):
			return false
	if not _memory.configure(memory_ids, world._placements, tracks, saved) \
			or not _speech.configure("homew_l1", world, player, tracks, $Captions/Subtitle, _voice, PackedInt32Array([2]), PackedInt32Array([45])) \
			or _presentation.configure_presentation(world._placements, tracks, player, true, true) != OK:
		return false
	_presentation.bind_sections(world._machinery)
	_presentation.bind_live_poses(world.placement_node)
	_presentation.camera_changed.connect(camera_changed.emit)
	_memory.written.connect(memory_written.emit)
	world.bind_recipient(receive)
	world.bind_script_recipient(_receive_script)
	_memory.advance(1, world._submit)
	return true


## Run the lessons update scheduled before the authored world step.
func advance_before(delta: float) -> void:
	_finish_flight()
	var units := delta * 30.0
	_clock += units
	_ticks = int(_clock)
	_clock -= _ticks
	_memory.advance(_ticks, _world._submit)
	_presentation.advance_movers(units, _ticks, _world._receive)


## Run the lessons update scheduled after the authored world step.
func advance_after() -> void:
	_presentation.advance_camera()
	_speech.advance(_ticks)
	var speaker := _speech.dialogue.speaking_family()
	for tick in _ticks:
		for actor in _cast.values():
			actor.tick(Transform3D.IDENTITY, _world._receive, speaker)


## Finish flight.
func _finish_flight() -> void:
	if _flight != null and _player._flight_duration <= 0.0:
		var completed := _flight
		_flight = null
		_player.set_authored_talking(false)
		if completed.flags & 1 and not completed.parent_id.is_empty():
			_world._receive(completed.parent_id, 6, completed.parameters[0])


## Route an incoming message to the lessons.
func receive(id: StringName, message: int, argument: int) -> bool:
	if _cast.has(id):
		_cast[id].receive(message, argument)
		return true
	var actor := _world._placements.get(id) as PortPlacement
	if id == HEALTH_LESSON_DAMAGE and actor != null:
		# SCPT37 frame 49 demonstrates a fixed loss before the scripted flight.
		# Spawn protection and low starting health must not skip or end the lesson.
		if message == 6 and _player.health > 0:
			_player.health = maxi(1, _player.health - actor.parameters[1])
		return true
	if actor != null and actor.actor_type == TALK:
		if message in [6, 7]:
			_player.set_authored_talking(message == 6)
		return true
	if actor != null and actor.actor_type == FLIGHT:
		if message == 6 and actor.parameters[0] > 0:
			_flight = actor
			_player.set_authored_talking(true)
			_player.begin_authored_flight(actor.global_transform, actor.parameters[0], actor.parameters[1], -1, true)
		return true
	return _memory.receive(id, message) or _speech.receive(id, message, argument) \
		or _presentation.receive(id, message, argument)


## Route an authored command to the lessons.
func _receive_script(command: PortScriptCommand, sender: StringName) -> bool:
	return _speech.receive(command.target_id, command.message, command.argument, sender)


## Release resources and restore state when the lessons leaves the scene tree.
func _exit_tree() -> void:
	_speech.stop()
	if is_instance_valid(_voice):
		_voice.stop()
		_voice.stream = null
