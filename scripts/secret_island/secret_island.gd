extends Node3D
## Native route, moving crater assembly, and the Secret Island source timelines.

const Guardian := preload("res://scripts/secret_island/guardian_bear.gd")
const Fox := preload("res://scripts/secret_island/guardian_fox.gd")
const GeneralProjection := preload("res://scripts/bosses/gwynth_cast.gd")
const Story := preload("res://scripts/machinery/story_actor.gd")
const QuestItems := preload("res://scripts/quests/quest_items.gd")
const Fifi := preload("res://scripts/secret_island/fifi.gd")
const SourceSection := preload("res://scripts/machinery/source_section.gd")
const SourceCurrent := preload("res://scripts/v100/source_current.gd")
const HubRoutes := preload("res://scripts/hub_routes.gd")
const Memory := preload("res://scripts/machinery/level_memory.gd")
const Speech := preload("res://scripts/machinery/level_speech.gd")
const Effects := preload("res://scripts/machinery/level_effects.gd")
const NativeBullet := preload("res://scripts/machinery/native_bullet_emitter.gd")
const GENERAL_RATES := [0.15000000596046448, 0.15000000596046448, 0.15000000596046448, 0.15000000596046448]
const FAILURES := {&"apos_0237": 18, &"apos_0371": 3}

## Orbit record owned by the Secret Island level.
class Orbit:
	var actor: PortPlacement
	var origin: Transform3D
	var frame := 0


## Notifies listeners of the memory written event.
signal memory_written(pid: int)
## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)

## Stable placement IDs and their persistent memory ordinals.
@export var memory_ids: Dictionary[StringName, int]
## Shell model scene instantiated by the owning node.
@export var shell_model: PackedScene
## Emitters used by the Secret Island level.
@export var emitters: PackedStringArray
## Orbits used by the Secret Island level.
@export var orbits: PackedStringArray

@onready var dojo: PortEnemyPool = $Cast/Dojo
@onready var fifi: Fifi = $Fifi
@onready var _caption: Label = $Captions/Subtitle
@onready var _voice: AudioStreamPlayer = $Voice

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _presentation := HubRoutes.new()
var _memory := Memory.new()
var _speech := Speech.new()
var _effects := Effects.new()
var _quests: QuestItems
var _encounters: Dictionary[StringName, Node3D] = {}
var _story: Dictionary[StringName, Story] = {}
var _projections: Dictionary[StringName, GeneralProjection] = {}
var _camera_paused := false
var _emitters: Dictionary[StringName, NativeBullet] = {}
var _orbits: Array[Orbit] = []
var _currents: Dictionary[StringName, SourceCurrent] = {}
var _clock := 0.0
var _ticks := 0


## Connect the Secret Island level to the authored world, the active player, and the authored script
## tracks. Return false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer,
		tracks: Array[PortScriptTrack], saved: PackedInt32Array, placed: PortEnemyPool, depth: Callable) -> bool:
	_world = world
	_player = player
	if not fifi.bind(world, depth):
		return false
	for section: PortSectionMotion in world._machinery.values():
		if section is SourceSection and not section.setup(player, world.placement_node, world._receive):
			return false
	for raw_id in emitters:
		var id := StringName(raw_id)
		var muzzle: PortPlacement = world._placements.get(id)
		var emitter := NativeBullet.new()
		emitter.shell_model = shell_model
		if muzzle == null or not emitter.configure(muzzle, world.placement_node(muzzle.parent_id)):
			return false
		_emitters[id] = emitter
	for raw_id in orbits:
		var actor: PortPlacement = world._placements.get(StringName(raw_id))
		if actor == null or actor.actor_type != 0x48aa or actor.parameters[1] <= 0 or not actor.parent_id.is_empty():
			return false
		var orbit := Orbit.new()
		orbit.actor = actor
		orbit.origin = actor.global_transform
		_orbits.append(orbit)
		_publish_orbit(orbit)
	for current: SourceCurrent in $Currents.get_children():
		if not world._placements.has(current.source_id):
			return false
		_currents[current.source_id] = current
	if placed != null:
		for bear: PortOrdinaryBear in placed.get_children():
			if bear.parent_id == &"apos_0199" and int(bear.profile["native_config_flags"]) & 0x100:
				bear.killed.connect(_dojo_bear_fell)
	if not _bind_cast(world, player, depth):
		return false
	if not _memory.configure(memory_ids, world._placements, tracks, saved):
		return false
	if _presentation.configure_presentation(world._placements, tracks, player, true, true) != OK:
		return false
	if not _speech.configure("final_l3", world, player, tracks, _caption, _voice, PackedInt32Array([115, 220, 280])):
		return false
	_effects.bind(self, world, _speech.dialogue)
	_memory.written.connect(memory_written.emit)
	_presentation.bind_sections(world._machinery)
	_presentation.camera_changed.connect(camera_changed.emit)
	world.bind_recipient(receive)
	world.bind_script_recipient(_receive_script)
	return true


## Bind the quests.
func bind_quests(quests: QuestItems) -> void:
	_quests = quests
	if quests == null:
		return
	for id: StringName in _encounters:
		var key: PortQuestActor = quests._actors.get(StringName("key_of_" + String(id)))
		if key != null and key.pickup_state == PortQuestActor.PickupState.REMOVED:
			_encounters[id].receive(18)


## Set the camera paused.
func set_camera_paused(paused: bool) -> void:
	_camera_paused = paused
	dojo.pause_for_camera(paused)
	for guardian in _encounters.values():
		if is_instance_valid(guardian) and guardian is Guardian:
			guardian.camera_paused = paused


## Bind the cast. Return whether the request succeeded. Return [code]false[/code] when [code]not
## dojo.bind_player(player, player.combat)[/code].
func _bind_cast(world: PortAuthoredWorld, player: PortCampaignPlayer, depth: Callable) -> bool:
	if not dojo.bind_player(player, player.combat):
		return false
	for bear: PortOrdinaryBear in dojo.get_children():
		bear.killed.connect(_dojo_bear_fell)
	for node in $Cast/Encounters.get_children():
		var id: StringName
		if node is Fox:
			id = node.placement_id
		elif node is Guardian:
			id = node.source_id
		else:
			return false
		var actor: PortPlacement = world._placements.get(id)
		if actor == null:
			return false
		var parent := world.placement_node(actor.parent_id)
		if node is Fox:
			if not node.bind(actor, parent, player, world._receive):
				return false
		elif node is Guardian:
			if not node.bind_source(actor, parent, player, depth):
				return false
			if actor.flags & 1 and actor.actor_type not in [0x83d1, 0xa1be]:
				return false
			if int(node.profile.native_config_flags) & 0x100:
				node.killed.connect(_encounter_killed.bind(actor.parent_id))
		else:
			return false
		node.source_retired.connect(_encounter_retired)
		_encounters[id] = node
	for node in $Cast/Presentation.get_children():
		if node is Story:
			if not node.bind(world):
				return false
			_story[node.placement_id] = node
		elif node is GeneralProjection:
			if not node.configure(GENERAL_RATES, Transform3D.IDENTITY):
				return false
			_projections[node.source_id] = node
	return true


## Perform the encounter killed step for the Secret Island level.
func _encounter_killed(type: int, parent_id: StringName) -> void:
	_world._receive(parent_id, 6, type)


## Perform the encounter retired step for the Secret Island level.
func _encounter_retired(id: StringName, pose: Transform3D) -> void:
	if _quests != null:
		_quests.spawn_retirement_pickup(StringName("key_of_" + String(id)), pose)


## Run the Secret Island level update scheduled before the authored world step.
func advance_before(delta: float) -> void:
	var units := delta * 30.0
	_clock += units
	_ticks = floori(_clock)
	_clock -= _ticks
	_memory.advance(_ticks, _world._submit)
	_presentation.advance_movers(units, _ticks, _world._receive)
	fifi.advance(_ticks)
	for orbit in _orbits:
		if orbit.actor.flags & 1:
			continue
		for tick in _ticks:
			_publish_orbit(orbit)
			orbit.frame += 1


## Run the Secret Island level update scheduled after the authored world step.
func advance_after(delta: float) -> void:
	var units := delta * 30.0
	for id: StringName in _emitters:
		var emitter := _emitters[id]
		emitter.advance(_player.combat, units, _ticks)
		_world._placements[id].global_transform = emitter.previous
	for actor: Story in _story.values():
		actor.step(_ticks, _world)
	for actor: GeneralProjection in _projections.values():
		for tick in _ticks:
			actor.tick(Transform3D.IDENTITY, _world._receive)
	for id: StringName in _encounters:
		var actor: Node3D = _encounters[id]
		if not is_instance_valid(actor):
			continue
		if actor is Fox:
			actor.advance(_ticks, _camera_paused)
		_world._placements[id].global_transform = actor.global_transform
	_presentation.advance_camera()
	_speech.advance(_ticks)
	_effects.advance(_player.view.global_position)


## Route an incoming message to the Secret Island level.
func receive(id: StringName, message: int, argument: int) -> bool:
	if id == fifi.placement_id:
		fifi.receive(message, argument)
		return true
	if _encounters.has(id):
		if is_instance_valid(_encounters[id]):
			_encounters[id].receive(message)
		return true
	if _story.has(id):
		_story[id].receive(message, argument)
		return true
	if _projections.has(id):
		_projections[id].receive(message, argument)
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
	if _memory.receive(id, message) or _speech.receive(id, message, argument) or _effects.receive(id, message, argument):
		return true
	return _presentation.receive(id, message, argument)


## Publish orbit.
func _publish_orbit(orbit: Orbit) -> void:
	var radius := orbit.actor.parameters[0] / 128.0
	var phase := float(orbit.frame) / orbit.actor.parameters[1] * 6.2831854820251465 + 3.1415927410125732
	orbit.actor.global_position = orbit.origin * Vector3(cos(phase) * radius, 0.0, sin(phase) * radius)


## Perform the dojo bear fell step for the Secret Island level.
func _dojo_bear_fell(type: int) -> void:
	_world._receive(&"apos_0199", 6, type)


## Route an authored command to the Secret Island level.
func _receive_script(command: PortScriptCommand, sender: StringName) -> bool:
	return _speech.receive(command.target_id, command.message, command.argument, sender)


## Release resources and restore state when the Secret Island level leaves the scene tree.
func _exit_tree() -> void:
	_effects.stop()
	_speech.stop()
	if is_instance_valid(_voice):
		_voice.stop()
		_voice.stream = null
