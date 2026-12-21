extends Node3D
## Native ship controls, moving aircraft and their original progression recipients.

const Hornet := preload("res://scripts/hms/hornet.gd")
const MountedInputs := preload("res://scripts/hms/mounted_inputs.gd")
const FallingSections := preload("res://scripts/hms/falling_sections.gd")
const StoryActor := preload("res://scripts/machinery/story_actor.gd")
const StoryRig := preload("res://scripts/dinos_downstairs/story_rig.gd")
const SourceSection := preload("res://scripts/machinery/source_section.gd")
const HubRoutes := preload("res://scripts/hub_routes.gd")
const Memory := preload("res://scripts/machinery/level_memory.gd")
const Speech := preload("res://scripts/machinery/level_speech.gd")
const Effects := preload("res://scripts/machinery/level_effects.gd")
const NativeBullet := preload("res://scripts/machinery/native_bullet_emitter.gd")
const HORNET := &"apos_0299"
const COUNTER := &"apos_0126"
const DECK_ROCKET := &"apos_0164"
const MOUNTED_MUZZLE := &"apos_0133"
const HORNET_TARGETS := [&"apos_0304", &"apos_0319", &"apos_0333"]
const AUDIBLE_GUNS := [31, 36, 57, 62, 83, 88, 307, 314, 321, 328, 335, 342]

## Notifies listeners of the memory written event.
signal memory_written(pid: int)
## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)

## Stable placement IDs and their persistent memory ordinals.
@export var memory_ids: Dictionary[StringName, int]

@onready var viggo: StoryActor = $Viggo
@onready var hornet: Hornet = $Hornet
@onready var controls: MountedInputs = $MountedInput
@onready var _rocket_owner: StaticBody3D = $DeckRocketOwner
@onready var _caption: Label = $Captions/Subtitle
@onready var _voice: AudioStreamPlayer = $Voice
@onready var _target_label: Label = $Captions/AircraftLeft

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _presentation := HubRoutes.new()
var _memory := Memory.new()
var _speech := Speech.new()
var _effects := Effects.new()
var _falling := FallingSections.new()
var _rigs: Dictionary[StringName, StoryRig] = {}
var _joints: Array[PortPlacement] = []
var _emitters: Dictionary[StringName, NativeBullet] = {}
var _count_source: PortPlacement
var _show_count := true
var _remaining := -1
var _rocket_cooldown := 0.0
var _remaining_rocket_time := -1
var _clock := 0.0
var _ticks := 0
var _debug_landing_pending := false


## Connect the HMS level to the authored world, the active player, and the authored script tracks.
## Return false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer,
		tracks: Array[PortScriptTrack], saved: PackedInt32Array, water: Callable) -> bool:
	_world = world
	_player = player
	_count_source = world._placements.get(COUNTER)
	if _count_source == null or _count_source.actor_type != 0xa52e or _count_source.flags != 3:
		return false
	var rocket: PortPlacement = world._placements.get(DECK_ROCKET)
	if rocket == null or rocket.actor_type != 0x8789 or rocket.parameters[0] != 2:
		return false
	_rocket_owner.global_transform = rocket.global_transform
	var aircraft: PortPlacement = world._placements.get(HORNET)
	if aircraft == null or not hornet.bind(aircraft, world.placement_node(aircraft.parent_id), player, world._receive, water):
		return false
	hornet.gun_fired.connect(_play_gunshot)
	hornet.pilot_ejected.connect(func(point: Vector3) -> void: _effects.global_cue(0x83, point, 3))
	if not controls.bind(world, player):
		return false
	for section: PortSectionMotion in world._machinery.values():
		if section is SourceSection and not section.setup(player, world.placement_node, world._receive):
			return false
	for rig: StoryRig in $Pilots.get_children():
		var actor: PortPlacement = world._placements.get(rig.placement_id)
		if actor == null or not rig.bind(actor, world.placement_node(actor.parent_id)):
			return false
		_rigs[rig.placement_id] = rig
	for actor: PortPlacement in world._placements.values():
		if actor.actor_type == 0x5cc4 and _rigs.has(actor.parent_id):
			if actor.parameters[0] not in range(_rigs[actor.parent_id].skeleton.get_bone_count()):
				return false
			_joints.append(actor)
	if not viggo.bind(world):
		return false
	if not _bind_emitters():
		return false
	_falling.bind(world)
	if not _memory.configure(memory_ids, world._placements, tracks, saved):
		return false
	if _presentation.configure_presentation(world._placements, tracks, player, true, true) != OK:
		return false
	if not _speech.configure("final_l1", world, player, tracks, _caption, _voice):
		return false
	_effects.bind(self, world, _speech.dialogue)
	_memory.written.connect(memory_written.emit)
	_presentation.bind_sections(world._machinery)
	_presentation.camera_changed.connect(camera_changed.emit)
	world.bind_recipient(receive)
	world.bind_script_recipient(_receive_script)
	return true


## Bind the emitters. Return whether the request succeeded. Return [code]false[/code] when [code]not
## emitter.configure(actor, parent, owner)[/code].
func _bind_emitters() -> bool:
	for actor: PortPlacement in _world._placements.values():
		if actor.actor_type != 0x8789 or actor.parameters[0] != 0:
			continue
		var parent := _world.placement_node(actor.parent_id)
		var owner := parent as CollisionObject3D
		if parent is PortPlacement and _rigs.has(parent.parent_id):
			var rig := _rigs[parent.parent_id]
			owner = _world.placement_node(rig.source_actor.parent_id) as CollisionObject3D
		var emitter := NativeBullet.new()
		if not emitter.configure(actor, parent, owner):
			return false
		if String(actor.source_id).get_slice("_", 1).to_int() in AUDIBLE_GUNS:
			emitter.fired = _play_gunshot
		_emitters[actor.source_id] = emitter
	return _emitters.has(MOUNTED_MUZZLE)


## Run the HMS level update scheduled before the authored world step.
func advance_before(delta: float) -> void:
	var units := delta * 30.0
	_clock += units
	_ticks = floori(_clock)
	_clock -= _ticks
	_memory.advance(_ticks, _world._submit)
	controls.advance(_ticks)
	_presentation.advance_movers(units, _ticks, _world._receive)


## Run the HMS level update scheduled after the authored world step.
func advance_after(delta: float) -> void:
	viggo.step(_ticks, _world)
	for rig: StoryRig in _rigs.values():
		rig.advance(_ticks, _world._receive)
	for joint in _joints:
		var rig := _rigs[joint.parent_id]
		var pose := rig.skeleton.get_bone_global_pose(joint.parameters[0])
		pose.origin *= joint.parameters[2] / 128.0
		joint.global_transform = rig.global_transform * pose
	var units := delta * 30.0
	for id: StringName in _emitters:
		var emitter := _emitters[id]
		emitter.advance(_player.combat, units, _ticks)
		_world._placements[id].global_transform = emitter.previous
	if _debug_landing_pending:
		if not hornet.can_debug_win() or _player.health <= 0:
			_debug_landing_pending = false
		elif hornet.targets_left == 0:
			_debug_landing_pending = false
			hornet.debug_win()
	else:
		hornet.advance(units, _ticks, _clock)
	_falling.advance(_ticks)
	_advance_rocket(units)
	_presentation.advance_camera()
	_speech.advance(_ticks)
	_effects.advance(_player.view.global_position)
	_target_label.visible = _show_count
	var counter := _world._events._counters[COUNTER]
	if counter.remaining != _remaining:
		_remaining = counter.remaining
		_target_label.text = tr("PORT_AIRCRAFT_LEFT") % _remaining


## Route an incoming message to the HMS level. Return whether this receiver handled it.
func receive(id: StringName, message: int, argument: int) -> bool:
	if id == viggo.placement_id:
		viggo.receive(message, argument)
		return true
	if id == COUNTER and message in [17, 18]:
		_show_count = message == 17
		return false
	if id == DECK_ROCKET:
		if message == 6 and _remaining_rocket_time < 0:
			var actor: PortPlacement = _world._placements[id]
			_remaining_rocket_time = actor.parameters[1]
		return true
	if id == HORNET:
		hornet.receive(message, argument)
		return true
	if controls.receive(id, message):
		return true
	if _emitters.has(id):
		_emitters[id].receive(message)
		return true
	if _rigs.has(id):
		_rigs[id].receive(message, argument)
		return true
	if _falling.receive(id, message) or _memory.receive(id, message) 			or _speech.receive(id, message, argument) or _effects.receive(id, message, argument):
		return true
	return _presentation.receive(id, message, argument)


## Return whether the active challenge can accept a debug completion request.
func can_debug_win() -> bool:
	if _debug_landing_pending or not hornet.can_debug_win():
		return false
	for id: StringName in HORNET_TARGETS:
		var target: PortSectionMotion = _world._machinery.get(id)
		if target == null or (target._damage_state < 2 and (not target._slide_enabled or target._section_health <= 0)):
			return false
	return true


## Request challenge completion through the debug action when the challenge can accept it.
func debug_win() -> void:
	if not can_debug_win():
		return
	_debug_landing_pending = true
	for id: StringName in HORNET_TARGETS:
		var target: PortSectionMotion = _world._machinery[id]
		if target._damage_state >= 2:
			continue
		var packet := PortDamagePacket.new()
		packet.amount = target._section_health
		packet.category = 20
		packet.position = target.global_position
		packet.source_actor = _player
		target.receive_damage(packet)


## Advance the rocket. Update rocket cooldown and remaining rocket time.
func _advance_rocket(units: float) -> void:
	var ready := _rocket_cooldown == 0.0
	_rocket_cooldown = maxf(0.0, _rocket_cooldown - units)
	if _remaining_rocket_time >= 0:
		_remaining_rocket_time = maxi(0, _remaining_rocket_time - _ticks)
		if _remaining_rocket_time == 0 and ready:
			_player.combat.submit_scripted_rocket(_rocket_owner, _rocket_owner.global_position, _rocket_owner.global_basis.z)
			_remaining_rocket_time = -1
			_rocket_cooldown = 3.0


## Play the gunshot.
func _play_gunshot(point: Vector3) -> void:
	_effects.global_cue(0x59, point, 3)


## Route an authored command to the HMS level.
func _receive_script(command: PortScriptCommand, sender: StringName) -> bool:
	return _speech.receive(command.target_id, command.message, command.argument, sender)


## Release resources and restore state when the HMS level leaves the scene tree.
func _exit_tree() -> void:
	_effects.stop()
	_speech.stop()
	if is_instance_valid(_voice):
		_voice.stop()
		_voice.stream = null
