extends Node3D
## E945 reel motion and AC59 prize matching on the authored Temple placements.

const Memory := preload("res://scripts/machinery/level_memory.gd")
const Speech := preload("res://scripts/machinery/level_speech.gd")
const Presentation := preload("res://scripts/hub_routes.gd")
const ProjectileEmitter := preload("res://scripts/machinery/native_bullet_emitter.gd")
const StoryActor := preload("res://scripts/machinery/story_actor.gd")

## Notifies listeners of the memory written event.
signal memory_written(pid: int)
## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)

## Reel record owned by the slot machine.
class Reel:
	## Named operating modes of the slot machine.
	enum Mode { SETTLING, SPINNING, STOPPING }
	var body: PortSectionMotion
	var faces: String
	var stops: String
	var speed: float
	var mode := Mode.SETTLING
	var index := 0
	var target := 0
	var angle := 0.0
	var goal := 0.0
	var velocity := 0.0

	## Advance the slot machine by the supplied source time interval.
	func advance(units: float) -> int:
		var result := -1
		var change := speed
		if mode == Mode.SETTLING:
			velocity = pow(0.7, units) * velocity - pow(0.4, units) * (angle - goal)
			change = velocity
		elif mode == Mode.STOPPING:
			var step := TAU / faces.length()
			var previous := floori(angle / step)
			var next := floori((angle + change) / step)
			if previous != next and faces.unicode_at(posmod(next, faces.length())) == target:
				goal = next * step
				velocity = change
				mode = Mode.SETTLING
				result = target - 48
		angle += change * units
		body.apply_reel_angle(angle)
		return result

## Matcher ID used to resolve the authored recipient.
@export var matcher_id: StringName
## Reel IDs used by this scene, in authored order.
@export var reel_ids: Array[StringName] = []
## Stable placement IDs and their persistent memory ordinals.
@export var memory_ids: Dictionary[StringName, int] = {}
## Emitter IDs used by this scene, in authored order.
@export var emitter_ids: Array[StringName] = []

@onready var _voice: AudioStreamPlayer = $Voice
@onready var _caption: Label = $Captions/Subtitle
@onready var _finale_actor: StoryActor = $WinnieWithPup

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _reels: Dictionary[StringName, Reel] = {}
var _emitters: Dictionary[StringName, ProjectileEmitter] = {}
var _matcher: PortPlacement
var _camera := Presentation.new()
var _memory := Memory.new()
var _speech := Speech.new()
var _seed := 1
var _first := -1
var _count := 0
var _clock := 0.0
var _ticks := 0


## Connect the slot machine to the authored world, the active player, and the supplied text. Return
## false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer,
		text: PackedStringArray, tracks: Array[PortScriptTrack], saved: PackedInt32Array) -> bool:
	_world = world
	_player = player
	_matcher = world._placements.get(matcher_id)
	if _matcher == null or _matcher.actor_type != 0xac59:
		return false
	for id in reel_ids:
		var actor: PortPlacement = world._placements.get(id)
		var body: PortSectionMotion = world._machinery.get(id)
		var symbols := $ReelSymbols.get_node_or_null(NodePath(id)) as MeshInstance3D
		if actor == null or actor.actor_type != 0xe945 or actor.parent_id != matcher_id or body == null or symbols == null:
			return false
		var parameters := actor.parameters
		var faces_index := parameters[1] - 1
		var stops_index := parameters[2] - 1
		if faces_index not in range(text.size()) or stops_index not in range(text.size()):
			return false
		var reel := Reel.new()
		reel.body = body
		reel.faces = text[faces_index]
		reel.stops = text[stops_index]
		reel.speed = deg_to_rad(parameters[3] / 128.0)
		if not reel.faces.is_valid_int() or not reel.stops.is_valid_int():
			return false
		var visual := body.get_node_or_null(body.geometry_section) as Node3D
		if visual == null:
			return false
		symbols.reparent(visual, false)
		_reels[id] = reel
	for id in emitter_ids:
		var actor: PortPlacement = world._placements.get(id)
		if actor == null:
			return false
		var owner := Area3D.new()
		owner.name = String(id)
		owner.collision_layer = 0
		owner.collision_mask = 0
		add_child(owner)
		owner.global_transform = actor.global_transform
		var anchor := world.placement_node(actor.parent_id)
		var emitter := ProjectileEmitter.new()
		if not emitter.configure(actor, anchor if anchor != null else owner, owner):
			return false
		_emitters[id] = emitter
	if not _finale_actor.bind(world) or not _memory.configure(memory_ids, world._placements, tracks, saved) \
			or not _speech.configure("angkr_l2", world, player, tracks, _caption, _voice) \
			or _camera.configure_presentation(world._placements, tracks, player) != OK:
		return false
	_camera.bind_sections(world._machinery)
	_camera.camera_changed.connect(camera_changed.emit)
	_memory.written.connect(memory_written.emit)
	world.bind_recipient(_receive)
	world.bind_script_recipient(_receive_script)
	return true


## Run the slot machine update scheduled before the authored world step.
func advance_before(delta: float) -> void:
	var units := delta * 30.0
	_clock += units
	_ticks = int(_clock)
	_clock -= _ticks
	_memory.advance(_ticks, _world._submit)
	_camera.advance_movers(units, _ticks, _world._receive)
	for emitter: ProjectileEmitter in _emitters.values():
		emitter.advance(_player.combat, units, _ticks)
	for id in reel_ids:
		var result := _reels[id].advance(units)
		if result >= 0:
			_world._receive(matcher_id, 6, result)


## Run the slot machine update scheduled after the authored world step.
func advance_after() -> void:
	_finale_actor.step(_ticks, _world)
	_camera.advance_camera()
	_speech.advance(_ticks)


## Route an authored command to the slot machine.
func _receive_script(command: PortScriptCommand, sender: StringName) -> bool:
	return _speech.receive(command.target_id, command.message, command.argument, sender)


## Route an incoming message to the slot machine.
func _receive(id: StringName, message: int, argument: int) -> bool:
	if id == _finale_actor.placement_id:
		_finale_actor.receive(message, argument)
		return true
	if _emitters.has(id):
		_emitters[id].receive(message)
		return true
	if id == matcher_id:
		if message == 7:
			_first = -1
			_count = 0
		elif message == 6:
			if _first == -1:
				_first = argument
			if _first == argument:
				_count += 1
				if _count == _matcher.parameters[0]:
					_world._receive(_matcher.parent_id, 6, _first)
		return true
	var reel := _reels.get(id) as Reel
	if reel != null:
		if message == 6:
			reel.mode = Reel.Mode.SPINNING
		elif message == 7:
			reel.mode = Reel.Mode.STOPPING
			if reel.index < reel.stops.length():
				reel.target = reel.stops.unicode_at(reel.index)
				reel.index += 1
			else:
				_seed = (_seed * 0x343fd + 0x269ec3) & 0xffffffff
				reel.target = reel.faces.unicode_at(((_seed >> 16) & 32767) % reel.faces.length())
		return true
	return _memory.receive(id, message) or _speech.receive(id, message, argument) \
		or _camera.receive(id, message, argument)


## Release resources and restore state when the slot machine leaves the scene tree.
func _exit_tree() -> void:
	_speech.stop()
	if is_instance_valid(_voice):
		_voice.stop()
		_voice.stream = null
