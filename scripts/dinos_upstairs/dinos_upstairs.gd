extends Node3D
## Dino_L2 source bosses, tank, story rigs, currents and scripted presentation.

const StoryRig := preload("res://scripts/dinos_downstairs/story_rig.gd")
const SourceSection := preload("res://scripts/machinery/source_section.gd")
const HubRoutes := preload("res://scripts/hub_routes.gd")
const Memory := preload("res://scripts/machinery/level_memory.gd")
const Speech := preload("res://scripts/machinery/level_speech.gd")
const Effects := preload("res://scripts/machinery/level_effects.gd")
const GroundVehicle := preload("res://scripts/machinery/ground_vehicle.gd")
const Dustee := preload("res://scripts/dinos_upstairs/dustee.gd")
const Destruction := preload("res://scripts/dinos_upstairs/section_destruction.gd")
const Launcher := preload("res://scripts/dinos_upstairs/tank_launcher.gd")

## Current record owned by the Dinos Upstairs level.
class Current:
	var volume: PortCurrentVolume
	var parent: Node3D
	var offset: Transform3D
	var running: bool
	var enabled := true

const DUSTEE := &"apos_0292"
const DUST_UV := &"apos_0308"

## Notifies listeners of the memory written event.
signal memory_written(pid: int)
## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)

## Stable placement IDs and their persistent memory ordinals.
@export var memory_ids: Dictionary[StringName, int]

@onready var tank: GroundVehicle = $Tank
@onready var _launcher: Launcher = $TankLauncher
@onready var _water: PortWaterArea = $Hydraulics/MovingWater
@onready var _caption: Label = $Captions/Subtitle
@onready var _voice: AudioStreamPlayer = $Voice

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _dustee := Dustee.new()
var _destruction := Destruction.new()
var _presentation := HubRoutes.new()
var _memory := Memory.new()
var _speech := Speech.new()
var _effects := Effects.new()
var _rigs: Dictionary[StringName, StoryRig] = {}
var _joints: Array[PortPlacement] = []
var _bone_followers: Array[PortSectionMotion] = []
var _currents: Dictionary[StringName, Current] = {}
var _water_parent: Node3D
var _water_offset: Transform3D
var _dust_section: PortSectionMotion
var _dust_uv_active := false
var _clock := 0.0
var _ticks := 0


## Connect the Dinos Upstairs level to the authored world, the active player, and the authored script
## tracks. Return false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer,
		tracks: Array[PortScriptTrack], saved: PackedInt32Array) -> bool:
	_world = world
	_player = player
	if not tank.bind(world, player) or not _launcher.bind(world, player):
		return false
	if not _dustee.bind(world, player, tank.get_node("VehicleQueries")):
		return false
	for rig: StoryRig in $Rigs.get_children():
		var actor: PortPlacement = world._placements.get(rig.placement_id)
		if actor == null or not rig.bind(actor, world.placement_node(actor.parent_id)):
			return false
		_rigs[rig.placement_id] = rig
	for actor: PortPlacement in world._placements.values():
		if actor.actor_type == 0x5cc4 and _rigs.has(actor.parent_id):
			if actor.parameters[0] not in range(_rigs[actor.parent_id].skeleton.get_bone_count()):
				return false
			_joints.append(actor)
	for section: PortSectionMotion in world._machinery.values():
		if section is SourceSection and not section.setup(player, world.placement_node, world._receive):
			return false
		if section.motion == PortSectionMotion.Motion.FOLLOW:
			var parent: PortPlacement = world._placements.get(section.follow_parent_id)
			if parent != null and parent in _joints:
				_bone_followers.append(section)
	if not _bind_hydraulics():
		return false
	var uv: PortPlacement = world._placements.get(DUST_UV)
	if uv == null or uv.actor_type != 0x721c:
		return false
	_dust_section = world.placement_node(uv.parent_id) as PortSectionMotion
	if _dust_section == null:
		return false
	_dust_section.bind_texture_motion()
	_dust_uv_active = bool(uv.flags & 1)
	_destruction.bind(world)
	if not _memory.configure(memory_ids, world._placements, tracks, saved):
		return false
	if _presentation.configure_presentation(world._placements, tracks, player) != OK:
		return false
	if not _speech.configure("dino_l2", world, player, tracks, _caption, _voice):
		return false
	_effects.bind(self, world, _speech.dialogue)
	_memory.written.connect(memory_written.emit)
	_presentation.bind_sections(world._machinery)
	_presentation.camera_changed.connect(camera_changed.emit)
	tank.camera_changed.connect(camera_changed.emit)
	world.bind_recipient(receive)
	world.bind_script_recipient(_receive_script)
	return true


## Bind the hydraulics. Return whether the request succeeded. Return [code]false[/code] when
## [code]water == null or water.actor_type != 0x8b1f[/code].
func _bind_hydraulics() -> bool:
	var water: PortPlacement = _world._placements.get(_water.source_id)
	if water == null or water.actor_type != 0x8b1f:
		return false
	_water_parent = _world.placement_node(water.parent_id)
	if _water_parent == null:
		return false
	_water_offset = _water_parent.global_transform.affine_inverse() * _water.global_transform
	for volume: PortCurrentVolume in $Currents.get_children():
		var actor: PortPlacement = _world._placements.get(volume.source_id)
		if actor == null or actor.actor_type != 0x8a97:
			return false
		var current := Current.new()
		current.volume = volume
		current.parent = _world.placement_node(actor.parent_id)
		if current.parent != null:
			current.offset = current.parent.global_transform.affine_inverse() * volume.global_transform
		current.running = bool(actor.flags & 1)
		_currents[actor.source_id] = current
	return true


## Run the Dinos Upstairs level update scheduled before the authored world step.
func advance_before(delta: float) -> void:
	var units := delta * 30.0
	_clock += units
	_ticks = floori(_clock)
	_clock -= _ticks
	_memory.advance(_ticks, _world._submit)
	_presentation.advance_movers(units, _ticks, _world._receive)
	_dustee.advance(units)
	tank.advance_before(_ticks, _clock, _world._events.paused_world)


## Run the Dinos Upstairs level update scheduled after the authored world step.
func advance_after(delta: float) -> void:
	_water.global_transform = _water_parent.global_transform * _water_offset
	for current: Current in _currents.values():
		if current.parent != null:
			current.volume.global_transform = current.parent.global_transform * current.offset
	for rig: StoryRig in _rigs.values():
		rig.advance(_ticks, _world._receive)
	for joint in _joints:
		var rig := _rigs[joint.parent_id]
		var pose := rig.skeleton.get_bone_global_pose(joint.parameters[0])
		pose.origin *= joint.parameters[2] / 128.0
		joint.global_transform = rig.global_transform * pose
	for section in _bone_followers:
		section.advance(0.0)
	if _dust_uv_active:
		var actor: PortPlacement = _world._placements[DUST_UV]
		_dust_section.advance_texture_offset(Vector3(actor.parameters[0], actor.parameters[1], 0.0) * (delta * 30.0 / 256.0))
	_launcher.advance(delta * 30.0, _ticks)
	_destruction.advance(_ticks)
	tank.advance_camera(_ticks)
	_presentation.advance_camera()
	_speech.advance(_ticks)
	_effects.advance(_player.view.global_position)


## Return the current at for the supplied arguments.
func current_at(point: Vector3, bounds_height: float) -> Vector3:
	var acceleration := Vector3.ZERO
	var ids := _currents.keys()
	ids.reverse()
	for id: StringName in ids:
		var current := _currents[id]
		if current.running:
			acceleration += current.volume.acceleration_at(point, bounds_height)
	return acceleration


## Route an authored command to the Dinos Upstairs level.
func _receive_script(command: PortScriptCommand, sender: StringName) -> bool:
	return _speech.receive(command.target_id, command.message, command.argument, sender)


## Route an incoming message to the Dinos Upstairs level.
func receive(id: StringName, message: int, argument: int) -> bool:
	if id == DUSTEE:
		_dustee.receive(message)
		return true
	if id == _launcher.placement_id:
		_launcher.receive(message)
		return true
	if id == DUST_UV:
		if message in [6, 7]:
			_dust_uv_active = message == 6 and argument != 0
		return true
	if _currents.has(id):
		var current := _currents[id]
		if message in [6, 7] and current.enabled:
			current.running = message == 6
		elif message in [17, 18]:
			current.enabled = message == 17
		return true
	if _rigs.has(id):
		_rigs[id].receive(message, argument)
		return true
	if _destruction.receive(id, message) or _memory.receive(id, message) 			or _speech.receive(id, message, argument) or _effects.receive(id, message, argument):
		return true
	return _presentation.receive(id, message, argument)


## Release resources and restore state when the Dinos Upstairs level leaves the scene tree.
func _exit_tree() -> void:
	_effects.stop()
	_speech.stop()
	if is_instance_valid(_voice):
		_voice.stop()
		_voice.stream = null
