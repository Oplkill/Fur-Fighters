extends Node3D
## Dinos Downstairs's live source rigs, water, volume and presentation owners.

const StoryRig := preload("res://scripts/dinos_downstairs/story_rig.gd")
const SourceSection := preload("res://scripts/machinery/source_section.gd")
const HubRoutes := preload("res://scripts/hub_routes.gd")
const Memory := preload("res://scripts/machinery/level_memory.gd")
const Speech := preload("res://scripts/machinery/level_speech.gd")
const Effects := preload("res://scripts/cinematics/homew_effects.gd")
const EffectActor := preload("res://scripts/cinematics/cinematic_actor.gd")

const GRAVITY := &"apos_0570"
const FIREPLACE := &"apos_0017"
const ICE_WATER := &"apos_0038"
const TEXTURE_CONTROLS := [&"apos_0439", &"apos_0562"]
const EFFECT_MESSAGES := [6, 7, 39]

## Notifies listeners of the memory written event.
signal memory_written(pid: int)
## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)

## Stable placement IDs and their persistent memory ordinals.
@export var memory_ids: Dictionary[StringName, int]

@onready var _caption: Label = $Captions/Subtitle
@onready var _voice: AudioStreamPlayer = $Voice
@onready var _fridge_water: PortWaterArea = $Hydraulics/FridgeWater

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _presentation := HubRoutes.new()
var _memory := Memory.new()
var _speech := Speech.new()
var _effects := Effects.new()
var _rigs: Dictionary[StringName, StoryRig] = {}
var _bones: Array[PortPlacement] = []
var _bone_followers: Array[PortSectionMotion] = []
var _emitters: Dictionary[StringName, EffectActor] = {}
var _emitter_offsets: Dictionary[StringName, Vector3] = {}
var _listener: EffectActor
var _texture_multipliers: Dictionary[StringName, float] = {}
var _gravity: PortPlacement
var _gravity_enabled := true
var _water_parent: Node3D
var _water_local: Transform3D
var _clock := 0.0
var _ticks := 0


## Connect the Dinos Downstairs level to the authored world, the active player, and the authored
## script tracks. Return false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer,
		tracks: Array[PortScriptTrack], saved: PackedInt32Array) -> bool:
	_world = world
	_player = player
	_gravity = world._placements.get(GRAVITY)
	if _gravity == null or _gravity.actor_type != 0x1221 or _gravity.flags != 1 or _gravity.parameters[3] != 0:
		return false
	var water: PortPlacement = world._placements.get(ICE_WATER)
	if water == null or water.actor_type != 0x8b1f:
		return false
	_water_parent = world.placement_node(water.parent_id)
	if _water_parent == null:
		return false
	_water_local = _water_parent.global_transform.affine_inverse() * _fridge_water.global_transform
	for rig: StoryRig in $Rigs.get_children():
		if not rig.bind(world._placements.get(rig.placement_id)):
			return false
		_rigs[rig.placement_id] = rig
	for actor: PortPlacement in world._placements.values():
		if actor.actor_type == 0x5cc4 and _rigs.has(actor.parent_id):
			var rig := _rigs[actor.parent_id]
			if actor.parameters[0] not in range(rig.skeleton.get_bone_count()):
				return false
			_bones.append(actor)
	for section: PortSectionMotion in world._machinery.values():
		if section is SourceSection and not section.setup(player, world.placement_node, world._receive):
			return false
		if section.motion == PortSectionMotion.Motion.FOLLOW:
			var parent: PortPlacement = world._placements.get(section.follow_parent_id)
			if parent != null and parent in _bones:
				_bone_followers.append(section)
	for id: StringName in TEXTURE_CONTROLS:
		var source: PortPlacement = world._placements.get(id)
		if source == null or source.actor_type != 0x721c or not world._machinery.has(source.parent_id):
			return false
		_texture_multipliers[id] = float(bool(source.flags & 1))
		world._machinery[source.parent_id].bind_texture_motion()
	if not _memory.configure(memory_ids, world._placements, tracks, saved):
		return false
	if _presentation.configure_presentation(world._placements, tracks, player) != OK:
		return false
	if not _speech.configure("dino_l1", world, player, tracks, _caption, _voice):
		return false
	if DisplayServer.get_name() != "headless":
		_bind_effects()
	_memory.written.connect(memory_written.emit)
	_presentation.bind_sections(world._machinery)
	_presentation.camera_changed.connect(camera_changed.emit)
	world.bind_recipient(receive)
	world.bind_script_recipient(_receive_script)
	return true


## Run the Dinos Downstairs level update scheduled before the authored world step.
func advance_before(delta: float) -> void:
	var units := delta * 30.0
	_clock += units
	_ticks = floori(_clock)
	_clock -= _ticks
	_memory.advance(_ticks, _world._submit)
	_presentation.advance_movers(units, _ticks, _world._receive)


## Run the Dinos Downstairs level update scheduled after the authored world step.
func advance_after(delta: float) -> void:
	_fridge_water.global_transform = _water_parent.global_transform * _water_local
	for rig: StoryRig in _rigs.values():
		rig.advance(_ticks, _world._receive)
	for joint in _bones:
		var rig := _rigs[joint.parent_id]
		var pose := rig.skeleton.get_bone_global_pose(joint.parameters[0])
		pose.origin *= joint.parameters[2] / 128.0
		joint.global_transform = rig.global_transform * pose
	for section in _bone_followers:
		section.advance(0.0)
	for id: StringName in TEXTURE_CONTROLS:
		var actor: PortPlacement = _world._placements[id]
		var units := delta * 30.0 * _texture_multipliers[id]
		var offset := Vector3(actor.parameters[0], actor.parameters[1], 0.0) * (units / 256.0)
		_world._machinery[actor.parent_id].advance_texture_offset(offset)
	_advance_gravity()
	_presentation.advance_camera()
	_speech.advance(_ticks)
	if is_instance_valid(_listener):
		_update_effect_poses()
		_listener.position = to_local(_player.view.global_position)
		_effects.step(_listener)


## Route an authored command to the Dinos Downstairs level.
func _receive_script(command: PortScriptCommand, sender: StringName) -> bool:
	return _speech.receive(command.target_id, command.message, command.argument, sender)


## Advance the gravity.
func _advance_gravity() -> void:
	var scale_factor := 1.0
	var bounds := _player.authored_damage_bounds
	if _gravity_enabled and bounds.size() == 6:
		var center := Vector3(bounds[0] + bounds[1], bounds[2] + bounds[3], bounds[4] + bounds[5]) * 0.5
		var point := _gravity.to_local(_player.rescue_pose() * center)
		var p := _gravity.parameters
		if (
			point.x >= -p[0] / 128.0 and point.x <= 0.0
			and point.y >= 0.0 and point.y <= p[1] / 128.0
			and point.z >= 0.0 and point.z <= p[2] / 128.0
		):
			scale_factor = 0.0
	_player.set_zone_gravity_scale(scale_factor)


## Route an incoming message to the Dinos Downstairs level.
func receive(id: StringName, message: int, argument: int) -> bool:
	if id == GRAVITY:
		if message in [6, 7]:
			_gravity_enabled = message == 6
		return true
	if id == FIREPLACE:
		if message == 6:
			var packet := PortDamagePacket.new()
			packet.source_actor = _world._placements[id]
			packet.amount = 2000
			packet.category = 5
			packet.position = _player.global_position
			packet.direction = Vector3.UP
			_player.receive_damage(packet)
		return true
	if _rigs.has(id):
		_rigs[id].receive(message, argument)
		return true
	if _texture_multipliers.has(id):
		var flags: int = _world._placements[id].flags
		if message == 6:
			_texture_multipliers[id] = 1.0 if flags & 2 else float(argument)
		elif message == 7:
			_texture_multipliers[id] = 0.0
		return true
	var emitter := _emitters.get(id) as EffectActor
	if emitter != null and message in EFFECT_MESSAGES:
		_update_effect_poses()
		_effects.message(emitter, message, argument)
		return true
	if _memory.receive(id, message) or _speech.receive(id, message, argument):
		return true
	return _presentation.receive(id, message, argument)


## Bind the effects. Update listener, source ID, and parameters.
func _bind_effects() -> void:
	_effects.configure(self, _speech.dialogue)
	_listener = EffectActor.new()
	add_child(_listener)
	for source: PortPlacement in _world._placements.values():
		if source.actor_type != 0x6d0b:
			continue
		var emitter := EffectActor.new()
		emitter.source_id = source.source_id
		emitter.parameters = source.parameters
		emitter.flags = source.flags
		add_child(emitter)
		emitter.global_transform = source.global_transform
		var parent := _world.placement_node(source.parent_id)
		if parent != null:
			_emitter_offsets[source.source_id] = parent.to_local(source.global_position)
		_emitters[source.source_id] = emitter


## Update the effect poses.
func _update_effect_poses() -> void:
	for id: StringName in _emitter_offsets:
		var source: PortPlacement = _world._placements[id]
		var parent := _world.placement_node(source.parent_id)
		_emitters[id].global_position = parent.to_global(_emitter_offsets[id])


## Release resources and restore state when the Dinos Downstairs level leaves the scene tree.
func _exit_tree() -> void:
	_effects.cancel()
	_speech.stop()
	if is_instance_valid(_voice):
		_voice.stop()
		_voice.stream = null
