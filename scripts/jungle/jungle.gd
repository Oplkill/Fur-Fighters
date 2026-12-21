extends Node3D
## Jungle story timelines, parent-relative NPCs and the authored cannon input.

const HubRoutes := preload("res://scripts/hub_routes.gd")
const Memory := preload("res://scripts/machinery/level_memory.gd")
const Speech := preload("res://scripts/machinery/level_speech.gd")
const SourceSection := preload("res://scripts/machinery/source_section.gd")
const Emitter := preload("res://scripts/machinery/native_bullet_emitter.gd")
const StoryActor := preload("res://scripts/machinery/story_actor.gd")
const CONTROLS := &"apos_0434"
const BULLET := &"apos_0437"

## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)
## Notifies listeners of the memory written event.
signal memory_written(pid: int)

## Stable placement IDs and their persistent memory ordinals.
@export var memory_ids: Dictionary[StringName, int]
## Retired callbacks used by this scene, in authored order.
@export var retired_callbacks: Array[StringName]

@onready var _caption: Label = $Captions/Subtitle
@onready var _voice: AudioStreamPlayer = $Voice
@onready var _muzzle: Area3D = $MuzzleSource

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _camera := HubRoutes.new()
var _memory := Memory.new()
var _speech := Speech.new()
var _emitter := Emitter.new()
var _actors: Dictionary[StringName, StoryActor] = {}
var _controls: PortPlacement
var _muzzle_parent: Node3D
var _axis_y: StringName
var _axis_x: StringName
var _mouse := Vector2.ZERO
var _mounted := false
var _fire_armed := false
var _cancel_armed := false
var _clock := 0.0
var _ticks := 0


## Connect the jungle to the authored world, the active player, and the authored script tracks.
## Return false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer,
		tracks: Array[PortScriptTrack], saved: PackedInt32Array) -> bool:
	_world = world
	_player = player
	_controls = world._placements.get(CONTROLS)
	var source: PortPlacement = world._placements.get(BULLET)
	if _controls == null or _controls.actor_type != 0x295a or _controls.flags != 6 or source == null:
		return false
	_axis_y = StringName("apos_%04d" % _controls.parameters[1])
	_axis_x = StringName("apos_%04d" % _controls.parameters[3])
	_muzzle_parent = world.placement_node(source.parent_id)
	if _muzzle_parent == null or not world._machinery.has(_axis_x) or not world._machinery.has(_axis_y):
		return false
	_muzzle.global_transform = _muzzle_parent.global_transform
	if not _emitter.configure(source, _muzzle):
		return false
	for section in world._machinery.values():
		if section is SourceSection and not section.setup(player, world.placement_node, world._receive):
			return false
	for rig: StoryActor in $StoryActors.get_children():
		if not rig.bind(world):
			return false
		_actors[rig.placement_id] = rig
	if not _memory.configure(memory_ids, world._placements, tracks, saved) or not _speech.configure("angkr_l1", world, player, tracks, _caption, _voice):
		return false
	if _camera.configure_presentation(world._placements, tracks, player, true, true) != OK:
		return false
	_camera.bind_sections(world._machinery)
	_camera.camera_changed.connect(camera_changed.emit)
	_memory.written.connect(memory_written.emit)
	world.bind_recipient(_receive)
	world.bind_script_recipient(_receive_script)
	return true


## Run the jungle update scheduled before the authored world step.
func advance_before(delta: float) -> void:
	var units := delta * 30.0
	_clock += units
	_ticks = int(_clock)
	_clock -= _ticks
	_memory.advance(_ticks, _world._submit)
	_camera.advance_movers(units, _ticks, _world._receive)
	if _mounted:
		if _player.health > 0:
			_advance_input()
		else:
			_capture(false)


## Run the jungle update scheduled after the authored world step.
func advance_after(delta: float) -> void:
	for rig in _actors.values():
		rig.step(_ticks, _world)
	_muzzle.global_transform = _muzzle_parent.global_transform
	_emitter.advance(_player.combat, delta * 30.0, _ticks)
	_camera.advance_camera()
	_speech.advance(_ticks)


## Handle input events used by the jungle.
func _input(event: InputEvent) -> void:
	if _mounted and event is InputEventMouseMotion:
		_mouse += event.relative


## Advance the input. Update mouse, fire armed, and cancel armed.
func _advance_input() -> void:
	_world._receive(_axis_y, 6, int(-_mouse.y * 0.5))
	_world._receive(_axis_x, 6, int(_mouse.x * 0.5))
	_mouse = Vector2.ZERO
	var fire := Input.is_action_pressed(&"port_fire")
	var cancel := Input.is_action_pressed(&"jump")
	_fire_armed = _fire_armed or not fire
	_cancel_armed = _cancel_armed or not cancel
	if _fire_armed and fire:
		_world._receive(_controls.parent_id, 6, 1)
	if _cancel_armed and cancel:
		_world._receive(_controls.parent_id, 7, 1)


## Update mounted, mouse, and fire armed.
func _capture(active: bool) -> void:
	_mounted = active
	_player.set_minigame_lock(CONTROLS, active)
	_mouse = Vector2.ZERO
	_fire_armed = false
	_cancel_armed = false


## Route an authored command to the jungle.
func _receive_script(command: PortScriptCommand, sender: StringName) -> bool:
	return _speech.receive(command.target_id, command.message, command.argument, sender)


## Route an incoming message to the jungle.
func _receive(id: StringName, message: int, argument: int) -> bool:
	if _actors.has(id):
		_actors[id].receive(message, argument)
		return true
	if id == CONTROLS:
		if message in [6, 7] and _mounted != (message == 6):
			_capture(message == 6)
		return true
	if id == BULLET:
		_emitter.receive(message)
		return true
	if id in retired_callbacks:
		var actor: PortPlacement = _world._placements.get(id)
		var target := _world.placement_node(actor.parent_id) as PortSectionMotion
		if target != null and message in [6, 7]:
			target.retire()
		return true
	return _memory.receive(id, message) or _speech.receive(id, message, argument) or _camera.receive(id, message, argument)


## Release resources and restore state when the jungle leaves the scene tree.
func _exit_tree() -> void:
	_speech.stop()
	if is_instance_valid(_player) and _mounted:
		_capture(false)
	if is_instance_valid(_voice):
		_voice.stop()
		_voice.stream = null
