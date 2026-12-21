extends Node3D
## Final_L2 authored steering, trial progression and event recipients.

const Alert := preload("res://scripts/v100/proximity_alert.gd")
const Sonar := preload("res://scripts/v100/sonar.gd")
const DepthCharges := preload("res://scripts/v100/depth_charges.gd")
const SourceCurrent := preload("res://scripts/v100/source_current.gd")
const Beaver := preload("res://scripts/v100/source_beaver.gd")
const StoryActor := preload("res://scripts/machinery/story_actor.gd")
const SourceSection := preload("res://scripts/machinery/source_section.gd")
const HubRoutes := preload("res://scripts/hub_routes.gd")
const Memory := preload("res://scripts/machinery/level_memory.gd")
const Speech := preload("res://scripts/machinery/level_speech.gd")
const Effects := preload("res://scripts/machinery/level_effects.gd")
const NativeBullet := preload("res://scripts/machinery/native_bullet_emitter.gd")
const VEHICLE := &"apos_0194"
const FAILURES := {&"apos_0174": 9, &"apos_0505": 5}

## Notifies listeners of the memory written event.
signal memory_written(pid: int)
## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)

## Stable placement IDs and their persistent memory ordinals.
@export var memory_ids: Dictionary[StringName, int]

@onready var alert: Alert = $ProximityAlert
@onready var sonar: Sonar = $Sonar
@onready var charges: DepthCharges = $DepthCharges
@onready var gate_bears: PortEnemyPool = $Cast/GateBears
@onready var _caption: Label = $Captions/Subtitle
@onready var _voice: AudioStreamPlayer = $Voice

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _presentation := HubRoutes.new()
var _memory := Memory.new()
var _speech := Speech.new()
var _effects := Effects.new()
var _cast: Dictionary[StringName, StoryActor] = {}
var _currents: Dictionary[StringName, SourceCurrent] = {}
var _emitters: Dictionary[StringName, NativeBullet] = {}
var _clock := 0.0
var _ticks := 0


## Connect the V-100 level to the authored world, the active player, and the authored script tracks.
## Return false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer,
		tracks: Array[PortScriptTrack], saved: PackedInt32Array, water: Callable) -> bool:
	_world = world
	_player = player
	var actor: PortPlacement = world._placements.get(VEHICLE)
	if actor == null or not sonar.bind(actor, world.placement_node(actor.parent_id), player, world._receive, water):
		return false
	if not alert.bind(world, player) or not charges.bind(world, player, water, sonar.hit_depth_charge):
		return false
	if not gate_bears.bind_player(player, player.combat):
		return false
	for bear: PortOrdinaryBear in gate_bears.get_children():
		bear.killed.connect(_on_gate_bear_death.bind(bear.parent_id))
	for child in $Cast.get_children():
		var story := child as StoryActor
		if story == null:
			continue
		if not story.bind(world):
			return false
		if story is Beaver:
			story.set_movement_player(player)
		_cast[story.placement_id] = story
	for section: PortSectionMotion in world._machinery.values():
		if section is SourceSection and not section.setup(player, world.placement_node, world._receive):
			return false
	for id in [&"apos_0008", &"apos_0015"]:
		var muzzle: PortPlacement = world._placements.get(id)
		var emitter := NativeBullet.new()
		if muzzle == null or not emitter.configure(muzzle, world.placement_node(muzzle.parent_id)):
			return false
		_emitters[id] = emitter
	for current: SourceCurrent in $Currents.get_children():
		var source: PortPlacement = world._placements.get(current.source_id)
		if source == null or source.actor_type != 0x8a97 or source.flags not in [0, 1]:
			return false
		_currents[current.source_id] = current
	if not _memory.configure(memory_ids, world._placements, tracks, saved):
		return false
	if _presentation.configure_presentation(world._placements, tracks, player, true, true) != OK:
		return false
	if not _speech.configure("final_l2", world, player, tracks, _caption, _voice):
		return false
	_effects.bind(self, world, _speech.dialogue)
	_memory.written.connect(memory_written.emit)
	_presentation.bind_sections(world._machinery)
	_presentation.camera_changed.connect(camera_changed.emit)
	world.bind_recipient(receive)
	world.bind_script_recipient(_receive_script)
	return true


## Run the V-100 level update scheduled before the authored world step.
func advance_before(delta: float) -> void:
	var units := delta * 30.0
	_clock += units
	_ticks = floori(_clock)
	_clock -= _ticks
	_memory.advance(_ticks, _world._submit)
	_presentation.advance_movers(units, _ticks, _world._receive)


## Run the V-100 level update scheduled after the authored world step.
func advance_after(delta: float) -> void:
	var units := delta * 30.0
	for id: StringName in _emitters:
		var emitter := _emitters[id]
		emitter.advance(_player.combat, units, _ticks)
		_world._placements[id].global_transform = emitter.previous
	for story: StoryActor in _cast.values():
		story.step(_ticks, _world)
	alert.advance(_ticks)
	sonar.advance(units, _ticks, _clock)
	charges.advance(_ticks)
	_presentation.advance_camera()
	_speech.advance(_ticks)
	_effects.advance(_player.view.global_position)


## Route an incoming message to the V-100 level.
func receive(id: StringName, message: int, argument: int) -> bool:
	if id == alert.placement_id:
		alert.receive(message, argument)
		return true
	if id == VEHICLE:
		sonar.receive(message, argument)
		return true
	if _cast.has(id):
		_cast[id].receive(message, argument)
		return true
	if id in FAILURES:
		if message == 6:
			var actor: PortPlacement = _world._placements[id]
			if actor.actor_type == 0x885a and actor.flags & 1:
				var packet := PortDamagePacket.new()
				packet.source_actor = actor
				packet.amount = 2000
				packet.category = FAILURES[id]
				packet.position = _player.global_position + Vector3.UP * 0.5
				packet.direction = Vector3.UP
				_player.receive_damage(packet)
		return true
	if _currents.has(id):
		_currents[id].receive(message)
		return true
	if _emitters.has(id):
		_emitters[id].receive(message)
		return true
	if charges.receive(id, message) or _memory.receive(id, message) \
			or _speech.receive(id, message, argument) or _effects.receive(id, message, argument):
		return true
	return _presentation.receive(id, message, argument)


## Respond to the gate bear death event.
func _on_gate_bear_death(type: int, parent_id: StringName) -> void:
	_world._receive(parent_id, 6, type)


## Route an authored command to the V-100 level.
func _receive_script(command: PortScriptCommand, sender: StringName) -> bool:
	return _speech.receive(command.target_id, command.message, command.argument, sender)


## Release resources and restore state when the V-100 level leaves the scene tree.
func _exit_tree() -> void:
	_effects.stop()
	_speech.stop()
	if is_instance_valid(_voice):
		_voice.stop()
		_voice.stream = null
