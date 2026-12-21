extends Node3D
## Source balls, released mechanisms and localized Rumpus Room presentation.

const DisplayAlias := preload("res://scripts/rumpus_room/texture_alias.gd")
const Ball := preload("res://scripts/rumpus_room/source_ball.gd")
const SourceSection := preload("res://scripts/machinery/source_section.gd")
const HubRoutes := preload("res://scripts/hub_routes.gd")
const Memory := preload("res://scripts/machinery/level_memory.gd")
const Speech := preload("res://scripts/machinery/level_speech.gd")
const Effects := preload("res://scripts/machinery/level_effects.gd")
const BomberCabinet := preload("res://scripts/rumpus_room/bomber_cabinet.gd")

## Notifies listeners of the memory written event.
signal memory_written(pid: int)
## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)

## Stable placement IDs and their persistent memory ordinals.
@export var memory_ids: Dictionary[StringName, int]

@onready var _caption: Label = $Captions/Subtitle
@onready var _screen: DisplayAlias = $Screen
@onready var _voice: AudioStreamPlayer = $Voice
@onready var _cabinet: BomberCabinet = $BomberCabinet

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _presentation := HubRoutes.new()
var _memory := Memory.new()
var _speech := Speech.new()
var _effects := Effects.new()
var _balls: Dictionary[StringName, Ball] = {}
var _clock := 0.0
var _ticks := 0


## Connect the Rumpus Room to the authored world, the active player, and the authored script tracks.
## Return false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer,
		tracks: Array[PortScriptTrack], saved: PackedInt32Array) -> bool:
	_world = world
	_player = player
	for ball: Ball in $Balls.get_children():
		if not ball.bind(world._placements.get(ball.placement_id)):
			return false
		if not world.bind_live_placement(ball.placement_id, ball):
			return false
		_balls[ball.placement_id] = ball
		ball.ball_contact_sound.connect(_ball_contact_sound)
	for section: PortSectionMotion in world._machinery.values():
		if section is SourceSection and not section.setup(player, world.placement_node, world._receive):
			return false
	if not _screen.bind():
		return false
	var geometry := get_parent().get_node_or_null("Geometry") as Node3D
	if geometry == null or not _cabinet.bind(world, player, geometry):
		return false
	if not _memory.configure(memory_ids, world._placements, tracks, saved):
		return false
	if _presentation.configure_presentation(world._placements, tracks, player, true, true) != OK:
		return false
	if not _speech.configure("dino_l3", world, player, tracks, _caption, _voice):
		return false
	_effects.bind(self, world, _speech.dialogue)
	_presentation.bind_sections(world._machinery)
	_presentation.camera_changed.connect(camera_changed.emit)
	_memory.written.connect(memory_written.emit)
	world.bind_recipient(receive)
	world.bind_script_recipient(_receive_script)
	return true


## Run the Rumpus Room update scheduled before the authored world step.
func advance_before(delta: float) -> void:
	var units := delta * 30.0
	_clock += units
	_ticks = floori(_clock)
	_clock -= _ticks
	_memory.advance(_ticks, _world._submit)
	_presentation.advance_movers(units, _ticks, _world._receive)


## Run the Rumpus Room update scheduled after the authored world step.
func advance_after() -> void:
	_presentation.advance_camera()
	_speech.advance(_ticks)
	_effects.advance(_player.view.global_position)
	_cabinet.advance(_ticks)


## Route an incoming message to the Rumpus Room.
func receive(id: StringName, message: int, argument: int) -> bool:
	if _balls.has(id):
		_balls[id].receive(message, argument)
		return true
	if _screen.receive(_world._placements.get(id), message):
		return true
	if _memory.receive(id, message) or _speech.receive(id, message, argument) 			or _effects.receive(id, message, argument):
		return true
	return _presentation.receive(id, message, argument)


## Route an authored command to the Rumpus Room.
func _receive_script(command: PortScriptCommand, sender: StringName) -> bool:
	return _speech.receive(command.target_id, command.message, command.argument, sender)


## Update bus, stream, and unit size.
func _ball_contact_sound(selector: int, point: Vector3) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var data := _speech.dialogue.sample("dino_l3", selector - 1)
	var stream := _speech.dialogue.stream(data) if not data.is_empty() else null
	if stream == null:
		return
	var speaker := AudioStreamPlayer3D.new()
	speaker.bus = &"Effects"
	speaker.stream = stream
	speaker.unit_size = 32.0
	add_child(speaker)
	speaker.global_position = point
	speaker.finished.connect(speaker.queue_free, CONNECT_ONE_SHOT)
	speaker.play()


## Release resources and restore state when the Rumpus Room leaves the scene tree.
func _exit_tree() -> void:
	_effects.stop()
	_speech.stop()
	if is_instance_valid(_voice):
		_voice.stop()
		_voice.stream = null
