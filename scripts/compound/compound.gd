extends Node3D
## Author-linked crane controls, swinging sections and mission presentation.

const Section := preload("res://scripts/machinery/source_section.gd")
const StoryActor := preload("res://scripts/machinery/story_actor.gd")
const Memory := preload("res://scripts/machinery/level_memory.gd")
const Speech := preload("res://scripts/machinery/level_speech.gd")
const Presentation := preload("res://scripts/hub_routes.gd")
const Burst := preload("res://scripts/compound/destruction_burst.gd")

## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)
## Notifies listeners of the memory written event.
signal memory_written(pid: int)

## Controls ID used to resolve the authored recipient.
@export var controls_id := &"apos_0473"
## Stable placement IDs and their persistent memory ordinals.
@export var memory_ids: Dictionary[StringName, int]

@onready var _voice: AudioStreamPlayer = $Voice

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _source: PortPlacement
var _actors: Dictionary[StringName, StoryActor] = {}
var _walls: Dictionary[StringName, PortSectionMotion] = {}
var _camera := Presentation.new()
var _memory := Memory.new()
var _speech := Speech.new()
var _axes: Array[StringName] = []
var _axis_values := Vector2.ZERO
var _mounted := false
var _release_armed := false
var _clock := 0.0
var _ticks := 0
var _burst_sources: Dictionary[StringName, PortPlacement] = {}
var _active_bursts: Array[Burst] = []
var _last_shake := Vector3.ZERO


## Connect the compound to the authored world, the active player, and the authored script tracks.
## Return false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer,
		tracks: Array[PortScriptTrack], saved: PackedInt32Array) -> bool:
	_world = world
	_player = player
	_source = world._placements.get(controls_id)
	if _source == null or _source.actor_type != 0x295a or _source.flags != 0x101:
		return false
	for slot in [1, 3]:
		var id := StringName("apos_%04d" % _source.parameters[slot])
		if not world._machinery.has(id):
			return false
		_axes.append(id)
	for section in world._machinery.values():
		if section is Section and not section.setup(player, world.placement_node, world._receive):
			return false
	for actor: PortPlacement in world._placements.values():
		if actor.actor_type == 0x73b0 and world._machinery.has(actor.parent_id):
			_walls[actor.source_id] = world._machinery[actor.parent_id]
		if actor.actor_type == 0xecb1 and actor.parameters[0] == 0 and actor.flags in [0, 4]:
			_burst_sources[actor.source_id] = actor
	for rig: StoryActor in $StoryActors.get_children():
		if not rig.bind(world):
			return false
		_actors[rig.placement_id] = rig
	if not _memory.configure(memory_ids, world._placements, tracks, saved) \
			or not _speech.configure("dam_l1", world, player, tracks, $Captions/Subtitle, _voice) \
			or _camera.configure_presentation(world._placements, tracks, player, true, true) != OK:
		return false
	_camera.bind_sections(world._machinery)
	_camera.camera_changed.connect(camera_changed.emit)
	_memory.written.connect(memory_written.emit)
	world.bind_recipient(_receive)
	world.bind_script_recipient(_receive_script)
	return true


## Run the compound update scheduled before the authored world step.
func advance_before(delta: float) -> void:
	var units := delta * 30.0
	_clock += units
	_ticks = int(_clock)
	_clock -= _ticks
	_memory.advance(_ticks, _world._submit)
	_camera.advance_movers(units, _ticks, _world._receive)
	if not _mounted:
		return
	if _player.health <= 0:
		_mount(false)
		return
	var forward := Input.get_axis(&"move_back", &"move_forward")
	var lateral := Input.get_axis(&"move_left", &"move_right")
	_axis_values = _axis_values.lerp(Vector2(-forward, lateral) * 127.0, 1.0 - pow(0.7, _ticks))
	_world._receive(_axes[0], 6, int(_axis_values.x))
	_world._receive(_axes[1], 6, int(_axis_values.y))
	var release := Input.is_action_pressed(&"jump")
	_release_armed = _release_armed or not release
	if release and _release_armed:
		_release_armed = false
		_world._receive(_source.parent_id, 6, 1)


## Run the compound update scheduled after the authored world step.
func advance_after() -> void:
	for rig in _actors.values():
		rig.step(_ticks, _world)
	_camera.advance_camera()
	_speech.advance(_ticks)
	if _ticks > 0:
		for index in range(_active_bursts.size() - 1, -1, -1):
			var burst := _active_bursts[index]
			if burst.advance(_ticks):
				burst.queue_free()
				_active_bursts.remove_at(index)
		if not _active_bursts.is_empty() or not _last_shake.is_zero_approx():
			_last_shake = _active_bursts[-1].shake(_player.view.global_position) if not _active_bursts.is_empty() else Vector3.ZERO
			var local := _player.view.global_basis.inverse() * _last_shake
			_player.view.h_offset = local.x
			_player.view.v_offset = local.y


## Attach the requested model or carried object to its current owner.
func _mount(active: bool) -> void:
	_mounted = active
	_release_armed = false
	_player.set_minigame_lock(controls_id, active)


## Route an incoming message to the compound.
func _receive(id: StringName, message: int, argument: int) -> bool:
	if _burst_sources.has(id):
		if message in [6, 7]:
			var burst := Burst.new()
			burst.name = "DestructionBurst"
			add_child(burst)
			burst.start(_burst_sources[id].global_position, _burst_sources[id].source_id.get_slice("_", 1).to_int())
			_active_bursts.append(burst)
		return true
	if id == controls_id:
		if message in [6, 7] and _mounted != (message == 6):
			_mount(message == 6)
		return true
	if _walls.has(id) and (message == 7 or (message == 6 and _world._placements[id].flags & 2)):
		_walls[id].retire()
		_walls.erase(id)
		return true
	if _actors.has(id):
		_actors[id].receive(message, argument)
		return true
	return _memory.receive(id, message) or _speech.receive(id, message, argument) \
		or _camera.receive(id, message, argument)


## Route an authored command to the compound.
func _receive_script(command: PortScriptCommand, sender: StringName) -> bool:
	return _speech.receive(command.target_id, command.message, command.argument, sender)


## Release resources and restore state when the compound leaves the scene tree.
func _exit_tree() -> void:
	_speech.stop()
	if is_instance_valid(_player) and _mounted:
		_mount(false)
	if is_instance_valid(_voice):
		_voice.stop()
		_voice.stream = null
