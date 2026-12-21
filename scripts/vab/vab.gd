extends Node3D
## VAB source timeline, camera, APOS362 aircraft and loading-disk progression.

const SourceSection := preload("res://scripts/machinery/source_section.gd")
const Beam := preload("res://scripts/vab/beam.gd")
const Transport := preload("res://scripts/vab/transport.gd")
const HubRoutes := preload("res://scripts/hub_routes.gd")
const Memory := preload("res://scripts/machinery/level_memory.gd")
const Speech := preload("res://scripts/machinery/level_speech.gd")
const AIRCRAFT := &"apos_0362"
const BEAM := &"apos_0075"
const BEAM_SENSOR := &"apos_0080"
const TEMPORARY_RETIREMENT := &"apos_0377"

## Notifies listeners of the memory written event.
signal memory_written(pid: int)
## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)

## Stable placement IDs and their persistent memory ordinals.
@export var memory_ids: Dictionary[StringName, int]

@onready var _caption: Label = $Captions/Subtitle
@onready var _voice: AudioStreamPlayer = $Voice
@onready var transport: Transport = $Transport
@onready var beam: Beam = $Beam

var _world: PortAuthoredWorld
var _presentation := HubRoutes.new()
var _memory := Memory.new()
var _speech := Speech.new()
var _clock := 0.0
var _ticks := 0


## Connect the VAB to the authored world, the active player, and the authored script tracks. Return
## false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer,
		tracks: Array[PortScriptTrack], saved: PackedInt32Array, water: Callable) -> bool:
	_world = world
	var actor: PortPlacement = world._placements.get(AIRCRAFT)
	if actor == null or not transport.bind(actor, world.placement_node(actor.parent_id), player, world._receive, water):
		return false
	for section: PortSectionMotion in world._machinery.values():
		if section is SourceSection and not section.setup(player, world.placement_node, world._receive):
			return false
	if not beam.bind(world._placements.get(BEAM), world._placements.get(BEAM_SENSOR), player, tracks, world._submit):
		return false
	if not _memory.configure(memory_ids, world._placements, tracks, saved):
		return false
	if _presentation.configure_presentation(world._placements, tracks, player, true, true) != OK:
		return false
	if not _speech.configure("space_l1", world, player, tracks, _caption, _voice):
		return false
	_memory.written.connect(memory_written.emit)
	_presentation.bind_sections(world._machinery)
	_presentation.camera_changed.connect(camera_changed.emit)
	world.bind_recipient(receive)
	world.bind_script_recipient(_receive_script)
	return true


## Run the VAB update scheduled before the authored world step.
func advance_before(delta: float) -> void:
	var units := delta * 30.0
	_clock += units
	_ticks = floori(_clock)
	_clock -= _ticks
	_memory.advance(_ticks, _world._submit)
	_presentation.advance_movers(units, _ticks, _world._receive)


## Run the VAB update scheduled after the authored world step.
func advance_after(delta: float) -> void:
	transport.advance(delta * 30.0, _ticks, _clock)
	beam.advance(_ticks, transport.phase == Transport.Phase.INACTIVE)
	_presentation.advance_camera()
	_speech.advance(_ticks)


## Route an authored command to the VAB.
func _receive_script(command: PortScriptCommand, sender: StringName) -> bool:
	return _speech.receive(command.target_id, command.message, command.argument, sender)


## Route an incoming message to the VAB.
func receive(id: StringName, message: int, argument: int) -> bool:
	if id == BEAM_SENSOR:
		beam.receive(message)
		return true
	if id == AIRCRAFT:
		transport.receive(message, argument)
		return true
	if id == TEMPORARY_RETIREMENT:
		var source: PortPlacement = _world._placements[id]
		var section_id := source.parent_id
		var section := _world.placement_node(section_id) as PortSectionMotion
		if section != null and message in [6, 7, 18]:
			section.retire()
		return true
	if _memory.receive(id, message) or _speech.receive(id, message, argument):
		return true
	return _presentation.receive(id, message, argument)


## Release resources and restore state when the VAB leaves the scene tree.
func _exit_tree() -> void:
	_speech.stop()
	if is_instance_valid(_voice):
		_voice.stop()
		_voice.stream = null
