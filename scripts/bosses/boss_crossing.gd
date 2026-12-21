extends RefCounted
## D9AC uses a swept parent position and schedules its own SCPT.

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")

## Volume test chosen for a swept authored trigger.
enum Predicate { SWEEP, POINT_OUTSIDE, MOVING_OR_INSIDE, OUTSIDE_OR_REVERSE, ENTERING_OR_INSIDE }

## Lifecycle states of the boss crossing.
enum State { ARMED = -1, WAITING_FOR_EXIT = 0, RUNNING = 1 }

var actor: PortPlacement
var track: PortScriptTrack
var enabled := true
var state := State.ARMED
var frame := 0
var previous := Vector3.ZERO
var predicate := Predicate.SWEEP


## Connect the boss crossing to the source record, the authored script tracks, and the supplied
## initial position. Return false when its required bindings cannot be resolved.
func bind(source: PortPlacement, tracks: Array[PortScriptTrack], initial_position: Vector3) -> bool:
	actor = source
	enabled = not bool(source.flags & 1)
	previous = initial_position
	var id := StringName("scpt_%04d" % source.parameters[3])
	for candidate in tracks:
		if candidate.source_id == id:
			track = candidate
			return true
	return false


## Route an incoming message to the boss crossing.
func receive(message: int) -> void:
	match message:
		6:
			if enabled:
				state = State.RUNNING
				frame = 0
		17: enabled = true
		18: enabled = false


## Advance the boss crossing by the supplied simulation ticks.
func advance(position: Vector3, ticks: int, submit: Callable) -> void:
	if state == State.RUNNING:
		for tick in ticks:
			if frame > track.last_frame:
				state = State.WAITING_FOR_EXIT
				break
			for command in track.commands:
				if command.frame == frame and command.selector in [-1, 0]:
					submit.call(command)
			frame += 1
	else:
		var hit := _crosses(actor.to_local(previous), actor.to_local(position))
		if not hit and state == State.WAITING_FOR_EXIT:
			state = State.ARMED
		elif hit and state == State.ARMED:
			receive(6)
	previous = position


## Test the crosses condition for the supplied state.
func _crosses(start: Vector3, finish: Vector3) -> bool:
	var parameters := actor.parameters
	var moving := start.distance_squared_to(finish) > 0.000000000001
	match predicate:
		Predicate.POINT_OUTSIDE:
			return not Motion.crossed_volume(finish, finish, parameters)
		Predicate.MOVING_OR_INSIDE:
			return Motion.crossed_volume(finish, finish, parameters) \
				or (moving and Motion.crossed_volume(start, finish, parameters))
		Predicate.OUTSIDE_OR_REVERSE:
			return not Motion.crossed_volume(finish, finish, parameters) \
				or (moving and Motion.crossed_volume(finish, start, parameters))
		Predicate.ENTERING_OR_INSIDE:
			return Motion.crossed_volume(finish, finish, parameters) \
				or (not Motion.crossed_volume(start, start, parameters) and Motion.crossed_volume(start, finish, parameters))
		_:
			return Motion.crossed_volume(start, finish, parameters)
