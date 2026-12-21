extends Node3D
## Map-owned TEXT, SCPT, pad and actor links for the shared Sarge exercise.

## Reports a change in authored camera ownership or presentation.
const SargeClips := preload("res://scripts/minigames/sarge_animations.gd")
const ClipName := preload("res://scripts/animation_clip.gd")

signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)

const Presentation := preload("res://scripts/hub_routes.gd")
const Speech := preload("res://scripts/machinery/level_speech.gd")
const ARROWS := [&"ui_down", &"ui_right", &"ui_left", &"ui_up"]
const LANDING_AUDIO := "res://generated/audio/samples/furfighters/sample_0077.wav"
const Animations := preload("res://scripts/player_animations.gd")
## Input ownership modes for Sarge’s side trial.
enum ControlMode { INACTIVE = 0, AWAITING_JUMP = 1, CANCEL_ONLY = 2 }

## Named demo values used by the Sarge trial.
enum Demo { IDLE, READY, JUMP, WAIT }

## Sarge record owned by the Sarge trial.
class Sarge:
	var source: PortPlacement
	var rig: Node3D
	var animation: AnimationPlayer
	var rest: Transform3D
	var clip := int(SargeClips.Clip.UNSET)

## Model scene instantiated by the owning node.
@export var model: PackedScene
## Demonstrator ID used to resolve the authored recipient.
@export var demonstrator_id: StringName
## Control ID used to resolve the authored recipient.
@export var control_id: StringName
## Comparator ID used to resolve the authored recipient.
@export var comparator_id: StringName
## Finale ID used to resolve the authored recipient.
@export var finale_id: StringName
## Barrier ID used to resolve the authored recipient.
@export var barrier_id: StringName
## Presentation tracks used by the Sarge trial.
@export var presentation_tracks: PackedInt32Array
## Has hub presentation.
@export var has_hub_presentation := false

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _presentation := Presentation.new()
var _speech := Speech.new()
var _actors: Dictionary[StringName, Sarge] = {}
var _control: PortPlacement
var _comparator: PortPlacement
var _barrier: PortSectionMotion
var _hops: Array[PortPlacement] = []
var _markers: Array[PortPlacement] = []
var _groups: PackedStringArray
var _flight: PortPlacement
var _mode := ControlMode.INACTIVE
var _enabled := true
var _previous_buttons := 0
var _cancel_armed := false
var _compare_enabled := false
var _compare_group := 0
var _compare_digit := 0
var _demo := Demo.IDLE
var _demo_group := ""
var _demo_digit := 0
var _demo_age := 0
var _demo_start := Vector3.ZERO
var _demo_goal := Vector3.ZERO
var _demo_velocity := Vector3.ZERO
var _fall_life := -1
var _fall_speed := 0.0
var _seed := 1
var _ticks := 0
var _clock := 0.0
var _settled := false
var _speaker: Callable


## Connect the Sarge trial to the map key, the authored world, and the active player. Return false
## when its required bindings cannot be resolved.
func bind(key: StringName, world: PortAuthoredWorld, player: PortCampaignPlayer,
		text: PackedStringArray, tracks: Array[PortScriptTrack], speaker := Callable()) -> bool:
	_world = world
	_player = player
	_speaker = speaker
	_control = world._placements.get(control_id)
	_comparator = world._placements.get(comparator_id)
	var barrier_source: PortPlacement = world._placements.get(barrier_id)
	if _control == null or _control.actor_type != 0x25b7 or _comparator == null \
			or _comparator.actor_type != 0xf3b3 or barrier_source == null:
		return false
	_barrier = world._machinery.get(barrier_source.parent_id)
	if _barrier == null:
		return false
	var entry := _comparator.parameters[0] - 1
	if entry not in range(text.size()):
		return false
	_groups = text[entry].split(";", false)
	for index in _control.parameters:
		var pad: PortPlacement = world._placements.get(_id(index))
		if pad == null or pad.actor_type != 0xb61e or pad.parent_id != comparator_id or pad.parameters[0] <= 0:
			return false
		_hops.append(pad)
	for id in [demonstrator_id, finale_id]:
		var source: PortPlacement = world._placements.get(id)
		if source == null or source.actor_type != 0x0e41 or source.parameters[0] - 1 != entry:
			return false
		var sarge := _make_sarge(source)
		if sarge == null:
			return false
		_actors[id] = sarge
	var marker := _actors[demonstrator_id].source.parent_id
	for index in range(4):
		var placement: PortPlacement = world._placements.get(marker)
		if placement == null or placement.actor_type != 0xdf05:
			return false
		_markers.append(placement)
		marker = placement.parent_id
	if has_hub_presentation:
		var selected: Array[PortScriptTrack] = []
		for index in presentation_tracks:
			selected.append(tracks[index])
		if _presentation.configure_presentation(world._placements, selected, player, false) != OK \
				or not _speech.configure(String(key), world, player, selected, $Interface/Caption, $Voice):
			return false
		_presentation.bind_sections(world._machinery)
		_presentation.camera_changed.connect(camera_changed.emit)
		world.bind_script_recipient(_receive_script)
		_speaker = _speech.dialogue.speaking_family
	world.bind_recipient(receive)
	return true


## Return the ID for the supplied arguments.
func _id(index: int) -> StringName:
	return StringName("apos_%04d" % index)


## Make sarge. Return [code]null[/code] when [code]animations.is_empty()[/code].
func _make_sarge(source: PortPlacement) -> Sarge:
	var actor := Sarge.new()
	actor.source = source
	actor.rig = model.instantiate() as Node3D
	actor.rig.name = String(source.source_id)
	add_child(actor.rig)
	actor.rig.add_to_group(&"prototype_friendly_sarge")
	actor.rest = source.global_transform
	actor.rig.global_transform = actor.rest
	var animations := actor.rig.find_children("*", "AnimationPlayer", true, false)
	if animations.is_empty():
		return null
	actor.animation = animations[0] as AnimationPlayer
	actor.rig.visible = not bool(source.flags & 1)
	_play(actor, int(SargeClips.Clip.LISTEN), 0.4)
	return actor


## Route an incoming message to the Sarge trial.
func receive(id: StringName, message: int, argument: int) -> bool:
	if id == control_id:
		match message:
			17: _enabled = true
			18: _enabled = false
			6:
				if _enabled:
					_previous_buttons = _buttons()
					_cancel_armed = not _cancel_pressed()
					_mode = ControlMode.AWAITING_JUMP
			7:
				if _enabled and argument in [0, 1]:
					_mode = ControlMode.INACTIVE if argument == 0 else ControlMode.CANCEL_ONLY
		_update_controls()
		return true
	if id == comparator_id:
		_compare(message, argument)
		return true
	for pad in _hops:
		if id == pad.source_id:
			if message == 6:
				_flight = pad
				_player.end_authored_guidance()
				_player.begin_authored_flight(pad.global_transform, pad.parameters[0], pad.parameters[1],
					int(Animations.JUMP_CLIPS[int(_player.character_index)]))
				_update_controls()
			return true
	var actor := _actors.get(id) as Sarge
	if actor != null:
		_receive_actor(actor, id == demonstrator_id, message, argument)
		return true
	if has_hub_presentation and id == barrier_id and _world._placements[id].actor_type == 0x73b0:
		if message == 6 and _fall_life == -1:
			_barrier.hand_off_destruction()
			_fall_life = 100 + _random() % 60
			_fall_speed = 0.05 + (_random() & 127) * (0.01 / 128.0)
		return true
	return has_hub_presentation and (_speech.receive(id, message, argument) or _presentation.receive(id, message, argument))


## Route an authored command to the Sarge trial.
func _receive_script(command: PortScriptCommand, sender: StringName) -> bool:
	return _speech.receive(command.target_id, command.message, command.argument, sender)


## Receive actor. Update demo, global transform, and demo group.
func _receive_actor(actor: Sarge, demonstrator: bool, message: int, argument: int) -> void:
	if message == 17:
		actor.rig.show()
		if demonstrator:
			_demo = Demo.IDLE
	elif message == 18:
		actor.rig.hide()
	elif message == 7 and actor.rig.visible and argument in range(9):
		_play(actor, argument, 0.5)
	elif message == 6 and actor.rig.visible and demonstrator and argument in range(_groups.size()):
		actor.rig.global_transform = actor.rest
		actor.source.global_transform = actor.rest
		_demo_group = _groups[argument]
		_demo_digit = 0
		_demo = Demo.READY


## Update compare group, compare enabled, and compare digit.
func _compare(message: int, digit: int) -> void:
	match message:
		17:
			_compare_group = digit
			_compare_enabled = digit in range(_groups.size())
			_compare_digit = 0
		18:
			_compare_enabled = false
			_compare_digit = 0
		7: _compare_digit = 0
		6:
			if not _compare_enabled:
				return
			var group := _groups[_compare_group]
			if digit != group[_compare_digit].to_int():
				_compare_enabled = not bool(_comparator.flags & 4)
				_compare_digit = 0
				_world._receive(_comparator.parent_id, 7, 0)
				return
			_compare_digit += 1
			if _compare_digit == group.length():
				_compare_enabled = not bool(_comparator.flags & 2)
				_compare_digit = 0
				_world._receive(_comparator.parent_id, 6, 0)


## Advance the Sarge trial for the supplied frame interval. Advance demo and advance input.
func advance(delta: float) -> void:
	if not _settled:
		_settled = true
		for actor: Sarge in _actors.values():
			var start := actor.rest.origin + Vector3.UP * 4.5
			var query := PhysicsRayQueryParameters3D.create(start, start + Vector3.DOWN * 100.0, 1 | 2 | 8 | 64)
			query.hit_back_faces = true
			var support := get_world_3d().direct_space_state.intersect_ray(query)
			if not support.is_empty() and Vector3(support.normal).y > 0.0:
				actor.rest.origin = Vector3(support.position) + Vector3(support.normal) * 0.01
				actor.rig.global_transform = actor.rest
				actor.source.global_transform = actor.rest
	var units := delta * 30.0
	_clock += units
	_ticks = floori(_clock)
	_clock -= _ticks
	if has_hub_presentation:
		_presentation.advance_movers(units, _ticks, _world._receive)
	for tick in _ticks:
		_advance_demo(_actors[demonstrator_id])
		_advance_input()
		_advance_barrier()
	if has_hub_presentation:
		_presentation.advance_camera()
		_speech.advance(_ticks)
	if _ticks > 0 and _speaker.is_valid():
		var clip := int(SargeClips.Clip.TALK if int(_speaker.call()) == 2 else SargeClips.Clip.LISTEN)
		for actor: Sarge in _actors.values():
			if actor.rig.visible and actor.clip in [int(SargeClips.Clip.TALK), int(SargeClips.Clip.LISTEN)]:
				_play(actor, clip, 0.2)


## Advance the demo. Update demo start, demo goal, and demo velocity.
func _advance_demo(actor: Sarge) -> void:
	if not actor.rig.visible:
		return
	var returning := _demo_digit == _demo_group.length()
	match _demo:
		Demo.READY:
			_demo_start = actor.rig.global_position
			_demo_goal = actor.rest.origin
			if not returning:
				_demo_goal = _markers[_demo_group[_demo_digit].to_int()].global_position
				var gesture := int(SargeClips.DEMONSTRATION_GESTURES[_random() & 3])
				while gesture == actor.clip:
					gesture = int(SargeClips.DEMONSTRATION_GESTURES[_random() & 3])
				_play(actor, gesture, 0.45)
			_demo_velocity = (_demo_goal - _demo_start) / 25.0 + Vector3.UP * (0.035 * 25.0)
			_demo_age = 0
			_demo = Demo.JUMP
		Demo.JUMP:
			_demo_age += 1
			actor.rig.global_position = _demo_start + _demo_velocity * _demo_age - Vector3.UP * (0.035 * _demo_age * _demo_age)
			if _demo_age == 25:
				actor.rig.global_position = _demo_goal
				_demo_age = 0
				_land_sound(_demo_goal)
				if returning:
					_demo = Demo.IDLE
					_play(actor, int(SargeClips.Clip.LISTEN), 0.2)
					_world._receive(_id(actor.source.parameters[1]), 6, 0)
				else:
					_demo_digit += 1
					_demo = Demo.WAIT
		Demo.WAIT:
			_demo_age += 1
			if _demo_age == 10:
				if returning:
					_play(actor, int(SargeClips.Clip.JUMP_BACK_TO_MARKER), 0.5)
				_demo = Demo.READY
	actor.source.global_transform = actor.rig.global_transform


## Advance the input. Update flight, cancel armed, and previous buttons.
func _advance_input() -> void:
	if _flight != null and _player._flight_duration <= 0.0:
		var pad := _flight
		_flight = null
		if pad.flags & 1:
			_world._receive(pad.parent_id, 6, pad.parameters[2])
		if pad.flags & 2:
			_world._receive(control_id, 6, pad.parameters[2])
		_update_controls()
	if _mode == ControlMode.INACTIVE or _player.health <= 0:
		return
	var buttons := _buttons()
	if _mode == ControlMode.AWAITING_JUMP:
		for index in _hops.size():
			if not (buttons & ~_previous_buttons & (1 << index)):
				continue
			_world._receive(_hops[index].source_id, 6, 0)
			if _control.flags & 0x10:
				receive(control_id, 7, 0)
			break
	var cancel := _cancel_pressed()
	if cancel and _cancel_armed and _control.flags & 2:
		_world._receive(_control.parent_id, 7, 0)
	_cancel_armed = not cancel
	_previous_buttons = buttons


## Update the controls. Update visibility.
func _update_controls() -> void:
	_player.set_minigame_lock(control_id, _mode != ControlMode.INACTIVE or _flight != null)
	$Interface/Controls.visible = _mode == ControlMode.AWAITING_JUMP and _flight == null


## Return the buttons from the current state.
func _buttons() -> int:
	var state := 0
	for index in ARROWS.size():
		if Input.is_action_pressed(ARROWS[index]):
			state |= 1 << index
	return state


## Cancel pressed. Sample player input.
func _cancel_pressed() -> bool:
	return Input.is_action_pressed(&"port_leave_activity") \
		or (Input.is_action_pressed(&"ui_accept") and not Input.is_action_pressed(&"jump"))


## Advance the barrier. Update fall life, fall speed, and global position.
func _advance_barrier() -> void:
	if _fall_life <= 0:
		return
	_fall_life -= 1
	_fall_speed -= 0.002
	var x := ((_random() & 255) - 128) * (0.2 / 128.0)
	var z := ((_random() & 255) - 128) * (0.2 / 128.0)
	_barrier.global_position += Vector3(x, _fall_speed, z)
	if _fall_life == 0:
		_barrier.retire()


## Start the requested animation clip using this actor’s playback rate.
func _play(actor: Sarge, clip: int, rate: float) -> void:
	if actor.clip != clip:
		actor.clip = clip
		actor.animation.play(ClipName.numbered(clip), 8.0 / 30.0, rate)


## Update stream, bus, and unit size.
func _land_sound(point: Vector3) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var cue := AudioStreamPlayer3D.new()
	cue.stream = load(LANDING_AUDIO) as AudioStreamWAV
	cue.bus = &"Effects"
	cue.unit_size = 32.0
	add_child(cue)
	cue.global_position = point
	cue.finished.connect(cue.queue_free)
	cue.play()


## Advance the controller’s random sequence and return the resulting sample.
func _random() -> int:
	_seed = (_seed * 214013 + 2531011) & 0xffffffff
	return (_seed >> 16) & 32767
