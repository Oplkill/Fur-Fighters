extends Node3D
## Authored 6F4A pressure controls, camera and voice events in their source missions.

const HubRoutes := preload("res://scripts/hub_routes.gd")
const Memory := preload("res://scripts/machinery/level_memory.gd")
const Speech := preload("res://scripts/machinery/level_speech.gd")
const SourceSection := preload("res://scripts/machinery/source_section.gd")
const Panels := preload("res://scripts/minigames/vlf_panels.gd")
const Launch := preload("res://scripts/minigames/vlf_launch.gd")
const Transporter := preload("res://scripts/machinery/ground_vehicle.gd")
const Crane := preload("res://scripts/minigames/god_machine_crane.gd")
const RESISTANCE := [0.1, 0.125]

## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)
## Notifies listeners of the memory written event.
signal memory_written(pid: int)

## Pressure ID used to resolve the authored recipient.
@export var pressure_id: StringName
## Stable placement IDs and their persistent memory ordinals.
@export var memory_ids: Dictionary[StringName, int]
## Prompt key used by the pressure course.
@export var prompt_key: StringName
## Crane controls ID used to resolve the authored recipient.
@export var crane_controls_id: StringName

@onready var _caption: Label = $Presentation/Subtitle
@onready var _controls: VBoxContainer = $Presentation/Pressure
@onready var _gauge: ProgressBar = $Presentation/Pressure/Value
@onready var _voice: AudioStreamPlayer = $Voice

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _actor: PortPlacement
var _result_id: StringName
var _panels: Panels
var _launch: Launch
var _transporter: Transporter
var _crane: Crane
var _presentation := HubRoutes.new()
var _memory := Memory.new()
var _speech := Speech.new()
var _clock := 0.0
var _ticks := 0
var _active := false
var _result_pending := false
var _armed := true
var _age := 0
var _idle := 0
var _power := 64.0


## Connect the pressure course to the authored world, the active player, and the authored script
## tracks. Return false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer, tracks: Array[PortScriptTrack],
		saved: PackedInt32Array, key: StringName) -> bool:
	_world = world
	_player = player
	_actor = world._placements.get(pressure_id)
	if _actor == null or _actor.actor_type != 0x6f4a or _actor.flags != 3 \
			or _actor.parameters[0] not in range(RESISTANCE.size()) \
			or not world.placement_node(_actor.parent_id) is PortSectionMotion:
		return false
	_result_id = StringName("apos_%04d" % _actor.parameters[1])
	if not world._controllers.has(_result_id) or not _memory.configure(memory_ids, world._placements, tracks, saved):
		return false
	if _presentation.configure_presentation(world._placements, tracks, player, false) != OK \
			or not _speech.configure(String(key), world, player, tracks, _caption, _voice):
		return false
	$Presentation/Pressure/Prompt.text = prompt_key
	_memory.written.connect(memory_written.emit)
	_presentation.bind_sections(world._machinery)
	_presentation.camera_changed.connect(_script_camera_changed)
	_panels = get_node_or_null("VlfPanels") as Panels
	if _panels != null or not crane_controls_id.is_empty():
		for section in world._machinery.values():
			if section is SourceSection and not section.setup(player, world.placement_node, world._receive):
				return false
	if not crane_controls_id.is_empty():
		var crane := Crane.new()
		if not crane.bind(crane_controls_id, world, player):
			return false
		_crane = crane
	if _panels != null:
		if not _panels.bind(world, player):
			return false
		_launch = Launch.new()
		if not _launch.bind(world, player):
			return false
	_transporter = get_node_or_null("Transporter") as Transporter
	if _transporter != null:
		if not _transporter.bind(world, player):
			return false
		_transporter.camera_changed.connect(_vehicle_camera_changed)
	world.bind_recipient(_receive)
	world.bind_script_recipient(_receive_script)
	return true


## Run the pressure course update scheduled before the authored world step.
func advance_before(delta: float) -> void:
	var units := delta * 30.0
	_clock += units
	_ticks = int(_clock)
	_clock -= _ticks
	if _crane != null:
		_crane.advance(_ticks)
	if _transporter != null:
		_transporter.advance_before(_ticks, _clock, _world._events.paused_world)
	_memory.advance(_ticks, _world._submit)
	_presentation.advance_movers(units, _ticks, _world._receive)


## Run the pressure course update scheduled after the authored world step.
func advance_after() -> void:
	if _panels != null:
		_panels.advance(_ticks)
	if _launch != null:
		_launch.advance()
	for tick in _ticks:
		if not _active or _result_pending:
			break
		if _player.health <= 0:
			_set_active(false)
			break
		_step_pressure()
	_presentation.advance_camera()
	if _transporter != null:
		_transporter.advance_camera(_ticks)
	_speech.advance(_ticks)


## Perform the script camera changed step for the pressure course.
func _script_camera_changed(active: bool, hide_hud: bool, pause_enemies: bool) -> void:
	if active and _transporter != null:
		_transporter.replace_camera()
	camera_changed.emit(active, hide_hud, pause_enemies)


## Perform the vehicle camera changed step for the pressure course.
func _vehicle_camera_changed(active: bool, hide_hud: bool, pause_enemies: bool) -> void:
	if active:
		_presentation.end_camera()
	camera_changed.emit(active, hide_hud, pause_enemies)


## Step pressure. Update armed, idle, and power.
func _step_pressure() -> void:
	_world._receive(_actor.parent_id, 6, int(_power))
	var pressed := Input.is_action_pressed(&"move_forward") or Input.is_action_pressed(&"port_fire")
	if not pressed or _age < 16:
		_armed = true
		_idle += 1
	else:
		_idle = 0
		if _armed:
			_power += 1.0
			_armed = false
	_power -= 2.0 * RESISTANCE[_actor.parameters[0]] * (160.0 - _power) / 128.0
	if _idle > 10:
		_power -= 1.0
	if _power < 0.0 or _power > 128.0:
		var result := 7 if _power < 0.0 else 6
		_power = clampf(_power, 0.0, 128.0)
		_result_pending = true
		_world._receive(_result_id, result, 0)
	_age += 1
	_gauge.value = _power


## Set the active. Update active, visible, and result pending.
func _set_active(active: bool) -> void:
	_active = active
	_player.set_minigame_lock(pressure_id, active)
	_controls.visible = active
	if active:
		_result_pending = false
		_armed = true
		_age = 0
		_idle = 0
		_power = 64.0
		_gauge.value = _power


## Route an authored command to the pressure course.
func _receive_script(command: PortScriptCommand, sender: StringName) -> bool:
	return _speech.receive(command.target_id, command.message, command.argument, sender)


## Route an incoming message to the pressure course.
func _receive(id: StringName, message: int, argument: int) -> bool:
	if _crane != null and _crane.receive(id, message):
		return true
	if id == pressure_id:
		if message == 6 and not _active and _player.health > 0:
			_set_active(true)
		elif message == 7:
			_set_active(false)
		return true
	return _memory.receive(id, message) or _speech.receive(id, message, argument) \
		or _presentation.receive(id, message, argument)


## Release resources and restore state when the pressure course leaves the scene tree.
func _exit_tree() -> void:
	_speech.stop()
	if _crane != null:
		_crane.release()
	if _launch != null:
		_launch.release()
	if is_instance_valid(_player) and _active:
		_player.set_minigame_lock(pressure_id, false)
	if is_instance_valid(_voice):
		_voice.stop()
		_voice.stream = null
