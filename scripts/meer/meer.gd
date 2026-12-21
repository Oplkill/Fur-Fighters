extends Node3D
## Source shuttle, weighted control room and oxygen installation in Space_L3.

const SourceSection := preload("res://scripts/machinery/source_section.gd")
const Transport := preload("res://scripts/vab/transport.gd")
const HubRoutes := preload("res://scripts/hub_routes.gd")
const Memory := preload("res://scripts/machinery/level_memory.gd")
const Asteroids := preload("res://scripts/meer/asteroids.gd")
const Guardian := preload("res://scripts/combat/enemies/fox.gd")
const Panels := preload("res://scripts/meer/panels.gd")
const Speech := preload("res://scripts/machinery/level_speech.gd")
const GRAVITY := &"apos_0478"
const ASTEROID_GENERATOR := &"apos_0033"
const FOX := &"apos_0031"
const SHUTTLE := &"apos_0246"
const COUNTERS := [&"apos_0060", &"apos_0237", &"apos_0571"]
const SCENE_FAILURES := [&"apos_0044", &"apos_0125"]

## Notifies listeners of the memory written event.
signal memory_written(pid: int)
## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)

## Stable placement IDs and their persistent memory ordinals.
@export var memory_ids: Dictionary[StringName, int]

@onready var _caption: Label = $Captions/Subtitle
@onready var _voice: AudioStreamPlayer = $Voice
@onready var transport: Transport = $Transport
@onready var asteroids: Asteroids = $Asteroids
@onready var panels: Panels = $Panels
@onready var guardian: Guardian = $Guardian

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _presentation := HubRoutes.new()
var _memory := Memory.new()
var _speech := Speech.new()
var _counts: Dictionary[StringName, int] = {}
var _gravity: PortPlacement
var _gravity_enabled := true
var _clock := 0.0
var _ticks := 0


## Connect the meer to the authored world, the active player, and the authored script tracks. Return
## false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer,
		tracks: Array[PortScriptTrack], saved: PackedInt32Array, water: Callable) -> bool:
	_world = world
	_player = player
	_gravity = world._placements.get(GRAVITY)
	if _gravity == null or _gravity.actor_type != 0x1221 or _gravity.flags != 2 or _gravity.parameters[3] != 0:
		return false
	var actor: PortPlacement = world._placements.get(SHUTTLE)
	if actor == null or not transport.bind(actor, world.placement_node(actor.parent_id), player, world._receive, water, 2):
		return false
	var fox: PortPlacement = world._placements.get(FOX)
	if fox == null or not guardian.bind(fox, world.placement_node(fox.parent_id), player, world._receive):
		return false
	for section: PortSectionMotion in world._machinery.values():
		if section is SourceSection and not section.setup(player, world.placement_node, world._receive):
			return false
	for id: StringName in COUNTERS:
		var source: PortPlacement = world._placements.get(id)
		if source == null or source.actor_type != 0x6b04:
			return false
		_counts[id] = source.parameters[0]
	if not asteroids.bind(world._placements.get(ASTEROID_GENERATOR), player, world._receive) or not panels.bind(world, player):
		return false
	if not _memory.configure(memory_ids, world._placements, tracks, saved):
		return false
	if _presentation.configure_presentation(world._placements, tracks, player, true, true) != OK:
		return false
	if not _speech.configure("space_l3", world, player, tracks, _caption, _voice):
		return false
	_memory.written.connect(memory_written.emit)
	_presentation.bind_sections(world._machinery)
	_presentation.camera_changed.connect(camera_changed.emit)
	world.bind_recipient(receive)
	world.bind_script_recipient(_receive_script)
	return true


## Run the meer update scheduled before the authored world step.
func advance_before(delta: float) -> void:
	var units := delta * 30.0
	_clock += units
	_ticks = floori(_clock)
	_clock -= _ticks
	panels.advance_input(_ticks)
	_memory.advance(_ticks, _world._submit)
	_presentation.advance_movers(units, _ticks, _world._receive)


## Run the meer update scheduled after the authored world step.
func advance_after(delta: float) -> void:
	transport.advance(delta * 30.0, _ticks, _clock)
	panels.advance_emitters(_ticks)
	asteroids.advance(_ticks)
	guardian.advance(_ticks, _world._events.paused_world)
	_player.set_zone_gravity_scale(_gravity_scale())
	_presentation.advance_camera()
	_speech.advance(_ticks)


## Route an authored command to the meer.
func _receive_script(command: PortScriptCommand, sender: StringName) -> bool:
	return _speech.receive(command.target_id, command.message, command.argument, sender)


## Return the gravity scale from the current state.
func _gravity_scale() -> float:
	var bounds := _player.authored_damage_bounds
	if not _gravity_enabled or bounds.size() != 6:
		return 1.0
	var center := Vector3(bounds[0] + bounds[1], bounds[2] + bounds[3], bounds[4] + bounds[5]) * 0.5
	var point := _gravity.to_local(_player.rescue_pose() * center)
	var p := _gravity.parameters
	if (
		point.x >= -p[0] / 128.0 and point.x <= 0.0
		and point.y >= 0.0 and point.y <= p[1] / 128.0
		and point.z >= 0.0 and point.z <= p[2] / 128.0
	):
		return 0.25
	return 1.0


## Route an incoming message to the meer.
func receive(id: StringName, message: int, argument: int) -> bool:
	if id == GRAVITY:
		if message in [6, 7]:
			_gravity_enabled = message == 6
		return true
	if id == FOX:
		guardian.receive(message)
		return true
	if id == ASTEROID_GENERATOR:
		asteroids.receive(message)
		return true
	if panels.receive(id, message, argument):
		return true
	if id == SHUTTLE:
		transport.receive(message, argument)
		return true
	if id in SCENE_FAILURES:
		if message == 6:
			var source: PortPlacement = _world._placements[id]
			var packet := PortDamagePacket.new()
			packet.source_actor = source
			packet.amount = 2000
			packet.category = 9
			packet.position = _player.global_position
			_player.receive_damage(packet)
		return true
	if _counts.has(id):
		if message in [6, 7]:
			var counter: PortPlacement = _world._placements[id]
			_counts[id] += argument if message == 6 else -argument
			_world._receive(counter.parent_id, 6, _counts[id])
			var result := StringName("apos_%04d" % counter.parameters[2])
			_world._receive(result, 6 if _counts[id] == counter.parameters[1] else 7, 0)
		return true
	if _memory.receive(id, message) or _speech.receive(id, message, argument):
		return true
	return _presentation.receive(id, message, argument)


## Release resources and restore state when the meer leaves the scene tree.
func _exit_tree() -> void:
	_speech.stop()
	if is_instance_valid(_voice):
		_voice.stop()
		_voice.stream = null
