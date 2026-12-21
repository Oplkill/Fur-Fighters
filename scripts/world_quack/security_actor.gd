extends "res://scripts/machinery/story_actor.gd"
## E195 flag 0x40 turns the Security route parent into a steering goal.

## The movement clip used when following the authored route or parent.
enum Clip { WALK_ROUTE = 0 }

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")

var _travel := false
var _wanted_clip := int(Clip.WALK_ROUTE)


## Connect the security actor to the authored world. Return false when its required bindings cannot
## be resolved.
func bind(world: PortAuthoredWorld) -> bool:
	if not super.bind(world):
		return false
	_wanted_clip = clip
	_travel = bool(flags & 0x40)
	return true


## Route an incoming message to the security actor.
func receive(message: int, argument: int) -> void:
	if message == 6:
		_wanted_clip = argument
	super.receive(message, argument)


## Step security. Update travel and global transform.
func step_security(ticks: int, world: PortAuthoredWorld, speaker: int) -> void:
	if not visible:
		return
	var idle_clip := _wanted_clip if speaker == 1 or mode == 2 else parameters[2]
	if _live_parent == null or not flags & 0x40:
		super.step(ticks, world)
		return
	for tick in ticks:
		var heading := _live_parent.global_position - global_position
		var distance := Motion.approximate_distance(heading)
		_travel = distance >= 2.0 if _travel else distance > 3.0
		if not _travel:
			if clip != idle_clip:
				switch_clip(idle_clip, parameters[3] / 128.0, 10.0)
			advance_clip()
			continue
		var previous_position := global_position
		global_position = previous_position.move_toward(_live_parent.global_position + construction_shift, parameters[1] / 128.0)
		var planar := Vector3(heading.x, 0.0, heading.z)
		if planar.length_squared() > 0.0001:
			var goal := Motion.facing(planar, Vector3.UP, global_basis)
			global_basis = Motion.turn(global_basis, goal, PI / 32.0)
		if clip != int(Clip.WALK_ROUTE):
			switch_clip(int(Clip.WALK_ROUTE), 0.28, 10.0)
		else:
			sample_rate = 5.0 * Motion.approximate_distance(global_position - previous_position)
		advance_clip()
	_placement.global_transform = global_transform
