extends RefCounted
## Authored level effect emitters sample live APOS poses against the active listener.

const Actor := preload("res://scripts/cinematics/cinematic_actor.gd")
const Effects := preload("res://scripts/cinematics/homew_effects.gd")
const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const GAMEPLAY_CONFIG := "res://scenes/cinematics/homew_cs_media.json"

var _level: Node3D
var _effects := Effects.new()
var _listener: Actor
var _emitters: Dictionary[StringName, Actor] = {}
var _section_emitters: Dictionary[StringName, Actor] = {}
var _parents: Dictionary[StringName, Node3D] = {}
var _offsets: Dictionary[StringName, Vector3] = {}


## Connect the level effects to the level scene, the authored world, and the supplied dialogue.
func bind(level: Node3D, world: PortAuthoredWorld, dialogue: Dialogue, gameplay_bank := false) -> void:
	if not gameplay_bank and DisplayServer.get_name() == "headless":
		return
	_level = level
	_effects.configure(level, dialogue, gameplay_bank)
	_listener = Actor.new()
	_level.add_child(_listener)
	for source: PortPlacement in world._placements.values():
		if source.actor_type != 0x6d0b:
			continue
		var emitter := Actor.new()
		emitter.source_id = source.source_id
		emitter.parameters = source.parameters
		emitter.flags = source.flags
		_level.add_child(emitter)
		emitter.global_transform = source.global_transform
		var parent := world.placement_node(source.parent_id)
		if parent != null:
			_parents[source.source_id] = parent
			_offsets[source.source_id] = parent.to_local(source.global_position)
		_emitters[source.source_id] = emitter


## Bind the gameplay. Connect scene signals.
func bind_gameplay(level: Node3D, world: PortAuthoredWorld, key: StringName) -> void:
	var bank := Dialogue.new()
	bank.configure_effect_bank(String(key), GAMEPLAY_CONFIG)
	bind(level, world, bank, true)
	for section in world._machinery.values():
		if section.authored_motion_audio:
			_bind_section_motion(section)
	world.bind_recipient(receive)
	world.presentation_message.connect(_direct_cue.bind(world.placement_node))


## Perform the direct cue step for the level effects.
func _direct_cue(target: StringName, selector: int, resolve: Callable) -> void:
	var anchor := resolve.call(target) as Node3D
	if anchor != null:
		_effects.spatial_at(_level.to_local(anchor.global_position), selector)


## Route an incoming message to the level effects. Return whether this receiver handled it.
func receive(id: StringName, message: int, argument: int) -> bool:
	if _section_emitters.has(id) and message >= 39 and message <= 41:
		# Authored mechanism messages set signed SRF start, movement and arrival selectors.
		_section_emitters[id].motion_samples[message - 39] = ((argument + 128) & 255) - 128
		return true
	var emitter := _emitters.get(id) as Actor
	if emitter == null or message not in [6, 7, 39]:
		return false
	_update_pose(id)
	_effects.message(emitter, message, argument)
	return true


## Bind the section motion. Update source ID, motion samples, and global position.
func _bind_section_motion(section: PortSectionMotion) -> void:
	var id := section.placement_id
	var emitter := Actor.new()
	emitter.source_id = id
	if section.mechanism_flags & 0x400:
		emitter.motion_samples = PackedInt32Array([1, 2, 3])
	_level.add_child(emitter)
	emitter.global_position = section.global_position
	_section_emitters[id] = emitter
	_parents[id] = section
	_offsets[id] = Vector3.ZERO
	section.motion_sound.connect(_section_motion.bind(emitter))


## Perform the section motion step for the level effects.
func _section_motion(event: StringName, emitter: Actor) -> void:
	_update_pose(emitter.source_id)
	_effects.motion(emitter, event)


## Advance the level effects through the current update. Update pose.
func advance(listener_position: Vector3) -> void:
	if not is_instance_valid(_listener):
		return
	for id: StringName in _parents:
		_update_pose(id)
	_listener.position = _level.to_local(listener_position)
	_effects.step(_listener)


## Compute and apply the pose for the current simulation state.
func _update_pose(id: StringName) -> void:
	var parent := _parents.get(id) as Node3D
	if parent != null:
		var emitter: Actor = _emitters.get(id, _section_emitters.get(id))
		emitter.global_position = parent.to_global(_offsets[id])


## Perform the global cue step for the level effects.
func global_cue(index: int, point: Vector3, category: int) -> void:
	if is_instance_valid(_listener):
		_effects.global_cue(index, _level.to_local(point), category)


## Stop the level effects.
func stop() -> void:
	_effects.cancel()
