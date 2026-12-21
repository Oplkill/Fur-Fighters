extends Node3D
## Source-owned robot projectiles, memory, dialogue and hydraulic actors.

const SourceSection := preload("res://scripts/machinery/source_section.gd")
const BulletEmitter := preload("res://scripts/machinery/native_bullet_emitter.gd")
const LevelMemory := preload("res://scripts/machinery/level_memory.gd")
const HubRoutes := preload("res://scripts/hub_routes.gd")
const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const GUNS := [&"apos_0058", &"apos_0059"]

## Attachment record owned by the Beaver Dam level.
class Attachment:
	var node: Node3D
	var parent: Node3D
	var local: Transform3D
	var enabled := true

## Notifies listeners of the memory written event.
signal memory_written(pid: int)
## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)

## Stable placement IDs and their persistent memory ordinals.
@export var memory_ids: Dictionary[StringName, int]
@onready var _caption: Label = $Captions/Subtitle
@onready var _voice: AudioStreamPlayer = $Voice

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _emitters: Dictionary[StringName, BulletEmitter] = {}
var _attachments: Dictionary[StringName, Attachment] = {}
var _memory := LevelMemory.new()
var _presentation := HubRoutes.new()
var _speech := Dialogue.new()
var _speech_owner: StringName
var _waiter: StringName
var _clock := 0.0
var _ticks := 0


## Connect the Beaver Dam level to the authored world, the active player, and the authored script
## tracks. Return false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer,
		tracks: Array[PortScriptTrack], saved: PackedInt32Array) -> bool:
	_world = world
	_player = player
	for section: PortSectionMotion in world._machinery.values():
		if section is SourceSection and not section.setup(player, world.placement_node, world._receive):
			return false
	for id: StringName in GUNS:
		var actor: PortPlacement = world._placements.get(id)
		var emitter := BulletEmitter.new()
		if actor == null or not emitter.configure(actor, world.placement_node(actor.parent_id) as CollisionObject3D):
			return false
		_emitters[id] = emitter
	if not _memory.configure(memory_ids, world._placements, tracks, saved):
		return false
	_memory.written.connect(memory_written.emit)
	if _presentation.configure_presentation(world._placements, tracks, player) != OK:
		return false
	_presentation.bind_sections(world._machinery)
	_presentation.camera_changed.connect(camera_changed.emit)
	var groups := PackedInt32Array()
	for track in tracks:
		for command in track.commands:
			var actor: PortPlacement = world._placements.get(command.target_id)
			if actor == null or actor.actor_type != 0x0e3d or command.message != 6:
				continue
			var line := command.argument if actor.flags & 2 else actor.parameters[0]
			if line not in groups:
				groups.append(line)
	if not _speech.configure(TranslationServer.get_locale(), _caption, _voice, "dam_l3",
			"res://scenes/cinematics/homew_cs_media.json", groups, true, true):
		push_error(_speech.fault)
		return false
	for node in $Hydraulics.get_children():
		if not _bind_attachment(node):
			return false
	world.bind_recipient(receive)
	world.bind_script_recipient(_receive_script)
	return true


## Bind the attachment. Return whether the request succeeded. Return [code]false[/code] when
## [code]attachment.parent == null[/code].
func _bind_attachment(node: Node3D) -> bool:
	var id: StringName = node.source_id
	var actor: PortPlacement = _world._placements.get(id)
	if actor == null or actor.actor_type not in [0x8b1f, 0x8a97]:
		return false
	var attachment := Attachment.new()
	attachment.node = node
	attachment.parent = _world.placement_node(actor.parent_id)
	if attachment.parent == null:
		return false
	attachment.local = attachment.parent.global_transform.affine_inverse() * node.global_transform
	attachment.enabled = actor.actor_type == 0x8b1f or bool(actor.flags & 1)
	_attachments[id] = attachment
	return true


## Run the Beaver Dam level update scheduled before the authored world step.
func advance_before(delta: float) -> void:
	_clock += delta * 30.0
	_ticks = floori(_clock)
	_clock -= _ticks
	_memory.advance(_ticks, _world._submit)
	_presentation.advance_movers(delta * 30.0, _ticks, _world._receive)


## Run the Beaver Dam level update scheduled after the authored world step.
func advance_after(delta: float) -> void:
	for id in _attachments:
		var attachment := _attachments[id]
		attachment.node.global_transform = attachment.parent.global_transform * attachment.local
	for emitter: BulletEmitter in _emitters.values():
		emitter.advance(_player.combat, delta * 30.0, _ticks)
	_presentation.advance_camera()
	if _speech.active:
		for tick in _ticks:
			_speech.step()
		if not _speech.active:
			_finish_dialogue()


## Return the current at for the supplied arguments.
func current_at(point: Vector3, bounds_height: float) -> Vector3:
	var acceleration := Vector3.ZERO
	for attachment: Attachment in _attachments.values():
		var current := attachment.node as PortCurrentVolume
		if current != null and attachment.enabled:
			acceleration += current.acceleration_at(point, bounds_height)
	return acceleration


## Route an authored command to the Beaver Dam level. Return whether this receiver handled it.
func _receive_script(command: PortScriptCommand, sender: StringName) -> bool:
	var actor: PortPlacement = _world._placements.get(command.target_id)
	if actor != null and actor.actor_type == 0x0e3d:
		return _receive_dialogue(actor, command.message, command.argument, sender)
	if command.message == 43 and actor != null and actor.actor_type == 0xbc3f:
		if _speech.active and not _speech_owner.is_empty():
			_wait(command.target_id)
		return true
	return false


## Route an incoming message to the Beaver Dam level.
func receive(id: StringName, message: int, argument: int) -> bool:
	if _emitters.has(id):
		_emitters[id].receive(message)
		return true
	if _memory.receive(id, message):
		return true
	if _attachments.has(id) and _attachments[id].node is PortCurrentVolume:
		if message in [6, 7]:
			_attachments[id].enabled = message == 6
		return true
	var actor: PortPlacement = _world._placements.get(id)
	if actor != null and actor.actor_type == 0x0e3d:
		return _receive_dialogue(actor, message, argument, &"")
	return _presentation.receive(id, message, argument)


## Receive dialogue. Return [code]false[/code] when [code]not _speech.has_dialogue(line)[/code].
func _receive_dialogue(actor: PortPlacement, message: int, argument: int, sender: StringName) -> bool:
	if message == 7 and actor.source_id == _speech_owner:
		_speech.cancel()
		_finish_dialogue()
	elif message == 6:
		var line := argument if actor.flags & 2 else actor.parameters[0]
		if not _speech.has_dialogue(line):
			return false
		if _speech.active:
			_speech.cancel()
			_finish_dialogue()
		_speech.start(line, actor.parameters[2], _player.character_index)
		if _speech.active:
			_speech_owner = actor.source_id
			if actor.flags & 1 and _world._controllers.has(sender):
				_wait(sender)
	return true


## Perform the wait step for the Beaver Dam level.
func _wait(sender: StringName) -> void:
	if sender.is_empty() or _waiter == sender:
		return
	_waiter = sender
	_world._receive(sender, 37, 0)


## Finish dialogue. Update speech owner and waiter.
func _finish_dialogue() -> void:
	_speech_owner = &""
	if not _waiter.is_empty():
		var sender := _waiter
		_waiter = &""
		_world._receive(sender, 38, 0)


## Release resources and restore state when the Beaver Dam level leaves the scene tree.
func _exit_tree() -> void:
	if _speech.active:
		_speech.cancel()
	if is_instance_valid(_voice):
		_voice.stop()
		_voice.stream = null
