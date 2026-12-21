extends Node3D
## The hotel challenges share authored exits, memories, cameras and NPCs.

const Fox := preload("res://scripts/combat/enemies/fox.gd")
const StoryActor := preload("res://scripts/machinery/story_actor.gd")
const Imp := preload("res://scripts/bad_place/imp.gd")
const Memory := preload("res://scripts/machinery/level_memory.gd")
const Speech := preload("res://scripts/machinery/level_speech.gd")
const Presentation := preload("res://scripts/hub_routes.gd")

## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)
## Notifies listeners of the memory written event.
signal memory_written(pid: int)

## Stable placement IDs and their persistent memory ordinals.
@export var memory_ids: Dictionary[StringName, int]
## Return requirement ID used to resolve the authored recipient.
@export var return_requirement_id := &"apos_0740"
## Required level tokens used by the Bad Place level.
@export var required_level_tokens := 100

@onready var _voice: AudioStreamPlayer = $Voice

var _world: PortAuthoredWorld
var _return_gate: PortPlacement
var _foxes: Dictionary[StringName, Fox] = {}
var _story: Dictionary[StringName, StoryActor] = {}
var _imps: Dictionary[StringName, Imp] = {}
var _flight_sections: Dictionary[AnimatableBody3D, PortSectionMotion] = {}
var _camera := Presentation.new()
var _memory := Memory.new()
var _speech := Speech.new()
var _clock := 0.0
var _ticks := 0
var _level_tokens := 0
var _pause_foxes := false
var _heading_seed := 1
var _sample_seed := 1


## Connect the Bad Place level to the authored world, the active player, and the authored script
## tracks. Return false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer,
		tracks: Array[PortScriptTrack], saved: PackedInt32Array) -> bool:
	_world = world
	_return_gate = world._placements.get(return_requirement_id)
	if _return_gate == null or _return_gate.actor_type != 0x8f38 or _return_gate.flags != 0x84:
		return false
	for section: PortSectionMotion in world._machinery.values():
		if section.motion == PortSectionMotion.Motion.CONTACT_SPRING:
			section.bind_contact_actor(player)
	for fox: Fox in $Foxes.get_children():
		if not fox.bind_masked(world._placements.get(fox.name), player, world._receive):
			return false
		_foxes[fox.name] = fox
	for actor: StoryActor in $StoryActors.get_children():
		if not actor.bind(world):
			return false
		_story[actor.placement_id] = actor
	if not _bind_flight():
		return false
	if not _memory.configure(memory_ids, world._placements, tracks, saved) \
			or not _speech.configure("angkr_l3", world, player, tracks, $Captions/Subtitle, _voice) \
			or _camera.configure_presentation(world._placements, tracks, player, true, true) != OK:
		return false
	_camera.bind_sections(world._machinery)
	_camera.camera_changed.connect(_camera_changed)
	_memory.written.connect(memory_written.emit)
	world.bind_recipient(_receive)
	world.bind_script_recipient(_receive_script)
	return true


## Bind the flight. Return whether the request succeeded. Return [code]false[/code] when [code]not
## data is Dictionary or not data.get("clips") is Array[/code].
func _bind_flight() -> bool:
	var motion_by_section: Dictionary[StringName, PortSectionMotion] = {}
	for motion: PortSectionMotion in _world._machinery.values():
		motion_by_section[StringName(motion.geometry_section)] = motion
	for child in $FlightQueries.get_children():
		var body := child as AnimatableBody3D
		if body == null:
			continue
		var motion := motion_by_section.get(body.get_meta(&"geometry_section")) as PortSectionMotion
		if motion != null:
			body.set_meta(&"authored_flight_layer", body.collision_layer)
			body.reparent(motion)
			_flight_sections[body] = motion
	var clip_data: Array = []
	var pack := $Imps.get_children()
	pack.reverse()
	for imp: Imp in pack:
		if clip_data.is_empty():
			var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(imp.model_data_path))
			if not data is Dictionary or not data.get("clips") is Array:
				return false
			clip_data = data.clips
		var actor: PortPlacement = _world._placements.get(imp.name)
		if actor == null or not imp.bind(actor, _world._placements.get(actor.parent_id), clip_data,
				_next_flight_heading, _next_flight_sample):
			return false
		_imps[imp.name] = imp
	return true


## Return the next flight heading from the current state.
func _next_flight_heading() -> int:
	_heading_seed = (_heading_seed * 0x41c64e6d + 0x3039) & 0xffff
	return _heading_seed


## Return the next flight sample from the current state.
func _next_flight_sample() -> int:
	_sample_seed = (_sample_seed * 214013 + 2531011) & 0xffffffff
	return (_sample_seed >> 16) & 32767


## Run the Bad Place level update scheduled before the authored world step.
func advance_before(delta: float, level_tokens: int) -> void:
	_level_tokens = level_tokens
	var units := delta * 30.0
	_clock += units
	_ticks = int(_clock)
	_clock -= _ticks
	_memory.advance(_ticks, _world._submit)
	_camera.advance_movers(units, _ticks, _world._receive)


## Run the Bad Place level update scheduled after the authored world step.
func advance_after() -> void:
	for body: AnimatableBody3D in _flight_sections:
		var section := _flight_sections[body]
		var layer := int(body.get_meta(&"authored_flight_layer")) if section._collision_enabled and not section._retired else 0
		if layer != body.collision_layer:
			body.collision_layer = layer
	for imp: Imp in _imps.values():
		imp.step(_ticks)
	for fox: Fox in _foxes.values():
		fox.advance(_ticks, _pause_foxes)
	for actor: StoryActor in _story.values():
		actor.step(_ticks, _world)
	_camera.advance_camera()
	_speech.advance(_ticks)


## Route an incoming message to the Bad Place level.
func _receive(id: StringName, message: int, argument: int) -> bool:
	if id == _return_gate.source_id:
		if message == 6 and _level_tokens >= required_level_tokens:
			_world._receive(_return_gate.parent_id, 6, 0)
		return true
	if _story.has(id):
		_story[id].receive(message, argument)
		return true
	if _imps.has(id):
		_imps[id].receive(message)
		return true
	return _memory.receive(id, message) or _speech.receive(id, message, argument) \
		or _camera.receive(id, message, argument)


## Route an authored command to the Bad Place level.
func _receive_script(command: PortScriptCommand, sender: StringName) -> bool:
	return _speech.receive(command.target_id, command.message, command.argument, sender)


## Reconcile camera ownership and presentation with the incoming camera state.
func _camera_changed(active: bool, hide_hud: bool, pause_enemies: bool) -> void:
	_pause_foxes = active and pause_enemies
	camera_changed.emit(active, hide_hud, pause_enemies)


## Release resources and restore state when the Bad Place level leaves the scene tree.
func _exit_tree() -> void:
	_speech.stop()
	if is_instance_valid(_voice):
		_voice.stop()
		_voice.stream = null
