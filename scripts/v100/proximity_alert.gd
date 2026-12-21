extends Node
## DBDF holds for its source cutaways and reads the four direction actions.

const Stage := preload("res://scripts/v100/proximity_stage.gd")
const INPUT_IDLE := 8
const DIRECTIONS := {
	Stage.Direction.UP: &"ui_up", Stage.Direction.DOWN: &"ui_down",
	Stage.Direction.LEFT: &"ui_left", Stage.Direction.RIGHT: &"ui_right",
}
const GLYPHS := {
	Stage.Direction.UP: "↑", Stage.Direction.DOWN: "↓",
	Stage.Direction.LEFT: "←", Stage.Direction.RIGHT: "→",
}
## Ordered phases used by the proximity alert.
enum Phase { SHOWING, RESPONSE, WAITING, CUTAWAY }

## Stable ID of the placement that controls this node.
@export var placement_id := &"apos_0152"
## Stages used by this scene, in authored order.
@export var stages: Array[Stage]
## Show size.
@export var show_size := 16
## Initial size used by the proximity alert.
@export var initial_size := 70
## Ring lead used by the proximity alert.
@export var ring_lead := 30

@onready var _display: Label = $Directions/Sequence

var _source: PortPlacement
var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var active := false
var phase := Phase.WAITING
var stage := 0
var frame := 0
var matched := 0
var wrong := false
var _last := INPUT_IDLE
var _passed := false
var _failed := false
var _radius := 70.0
var _next_first := 35.0
var _next_second := 70.0
var _rate := 0.0


## Connect the proximity alert to the authored world and the active player. Return false when its
## required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer) -> bool:
	_source = world._placements.get(placement_id)
	if _source == null or _source.actor_type != 0xdbdf or stages.size() != 5:
		return false
	_world = world
	_player = player
	return true


## Route an incoming message to the proximity alert.
func receive(message: int, argument: int) -> void:
	if message == 7:
		active = false
		_player.set_minigame_lock(placement_id, false)
	elif message == 6 and argument == 1:
		active = true
		phase = Phase.WAITING
		stage = 0
		frame = 0
		matched = 0
		wrong = false
		_last = INPUT_IDLE
		_passed = false
		_failed = false
		_timing()
		_player.set_minigame_lock(placement_id, true)
	elif message == 6 and argument == 2:
		if _passed:
			phase = Phase.WAITING
		_passed = false
		if _failed:
			receive(7, 0)
	_update_display()


## Sample the direction actions and apply the input to the requested number of simulation ticks.
func advance(ticks: int) -> void:
	if not active:
		return
	var input := INPUT_IDLE
	for direction: Stage.Direction in DIRECTIONS:
		if Input.is_action_pressed(DIRECTIONS[direction]):
			input = direction
			break
	for tick in ticks:
		if not active:
			break
		_tick(input)
	_update_display()


## Advance one challenge frame, match new direction edges and dispatch progress to the authored
## parent.
func _tick(input: int) -> void:
	frame += 1
	var current := stages[stage]
	if frame >= current.show_start:
		if frame < current.input_start:
			phase = Phase.SHOWING
			if frame == current.show_start:
				_radius = initial_size
				_rate = (_radius - show_size) / (current.end_frame - ring_lead - current.show_start)
				_signal_lane(2, 6)
		elif frame <= current.end_frame:
			if frame == current.input_start:
				matched = 0
				wrong = false
				_signal_lane(2, 7)
			phase = Phase.RESPONSE
			if matched < current.input_sequence.size():
				var key := input if input != _last else INPUT_IDLE
				_last = input
				if key != INPUT_IDLE:
					if key == current.input_sequence[matched]:
						matched += 1
					else:
						wrong = true
		_radius = maxf(10.0, _radius - _rate)
	if frame == current.end_frame + 1:
		var passed := not wrong and matched == current.input_sequence.size()
		if stage == stages.size() - 1:
			receive(7, 0)
			_world._receive(_source.parent_id, 6, 0 if passed else 2)
		else:
			frame = 0
			_timing()
			phase = Phase.CUTAWAY
			_passed = passed
			_failed = not passed
			_world._receive(_source.parent_id, 6, 1 if passed else 2)
			stage += 1
	if frame == int(_next_first):
		_signal_lane(0, 6)
		_next_first = frame + _radius
	if frame == int(_next_second):
		_signal_lane(1, 6)
		_next_second = frame + _radius
	if phase == Phase.CUTAWAY:
		frame = 0


## Update radius, next first, and next second.
func _timing() -> void:
	_radius = initial_size
	_next_first = _radius * 0.5
	_next_second = _radius


## Return whether the active challenge can accept a debug completion request.
func can_debug_win() -> bool:
	return active and phase != Phase.CUTAWAY and not _failed


## Request challenge completion through the debug action when the challenge can accept it.
func debug_win() -> void:
	if can_debug_win():
		receive(7, 0)
		_world._receive(_source.parent_id, 6, 0)


## Perform the signal lane step for the proximity alert.
func _signal_lane(lane: int, message: int) -> void:
	var id := StringName("apos_%04d" % _source.parameters[lane])
	_world._receive(id, message, 0)


## Show the current sequence during the response window using its direction glyphs.
func _update_display() -> void:
	_display.visible = active and phase == Phase.RESPONSE
	if not _display.visible:
		return
	var text := PackedStringArray()
	for direction in stages[stage].input_sequence:
		text.append(GLYPHS[direction])
	_display.text = "   ".join(text)


## Release resources and restore state when the proximity alert leaves the scene tree.
func _exit_tree() -> void:
	if is_instance_valid(_player):
		_player.set_minigame_lock(placement_id, false)
