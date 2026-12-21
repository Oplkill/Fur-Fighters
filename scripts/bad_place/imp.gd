extends "res://scripts/cinematics/cinematic_actor.gd"
## A D56A creature follows sampled goals around its authored DF05 center.

## Motion and pause clips selected by the imp’s flight controller.
enum Clip { FLY = 0, HOVER_PAUSE = 2 }

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const FLIGHT_GOALS := 4096
const FLIGHT_CONTACT := 8192

## Named flight values used by the imp.
enum Flight { HIDDEN, MOVING, PAUSE }

var _original: PortPlacement
var _center: Vector3
var _goal := Vector3.ZERO
var _smooth := Vector3.ZERO
var _velocity := Vector3.ZERO
var _radius: float
var _flight: Flight
var _desired_clip := Clip.FLY
var _heading_random: Callable
var _sample_random: Callable


## Connect the imp to the source actor, the supplied anchor, and the supplied clip data. Return false
## when its required bindings cannot be resolved.
func bind(actor: PortPlacement, anchor: PortPlacement, clip_data: Array,
		heading_random: Callable, sample_random: Callable) -> bool:
	if actor == null or actor.actor_type != 0xd56a or anchor == null or anchor.actor_type != 0xdf05:
		return false
	if clip_data.size() != 3 or actor.parameters[1] <= 0:
		return false
	_original = actor
	_heading_random = heading_random
	_sample_random = sample_random
	_center = anchor.global_position
	global_transform = actor.global_transform
	source_id = actor.source_id
	actor_type = actor.actor_type
	flags = actor.flags
	parameters = actor.parameters
	initialise()
	clips = clip_data
	_radius = parameters[1] / 128.0
	_timer_reset(20, Flight.MOVING if flags & 1 else Flight.HIDDEN)
	switch_clip(int(Clip.FLY), _radius, 10.0)
	pose_model()
	return skeleton != null and animation != null


## Route an incoming message to the imp.
func receive(message: int) -> void:
	if message == 6 and _flight == Flight.HIDDEN:
		_timer_reset(10, Flight.MOVING)
	elif message == 7:
		_flight = Flight.HIDDEN
		hide()


## Advance the imp through one update. The tick count is supplied by the caller.
func step(ticks: int) -> void:
	for tick in ticks:
		if _flight != Flight.HIDDEN:
			advance_clip()
			if _flight == Flight.MOVING:
				_move_to_goal()
			else:
				_velocity *= 0.3
				global_position += _velocity
			if clip != int(_desired_clip):
				switch_clip(int(_desired_clip), 0.8, 8.0)
		if timer == 0:
			_on_timer()
		if timer >= 0:
			timer -= 1
	_original.global_transform = global_transform


## Reinitialize the timer using the current actor state.
func _timer_reset(delay: int, flight: Flight) -> void:
	timer = delay
	_flight = flight
	visible = flight != Flight.HIDDEN


## Move to goal. Update smooth, velocity, and Y.
func _move_to_goal() -> void:
	_smooth = _smooth.lerp(_goal, 0.0625)
	var direction := (_smooth - global_position).normalized()
	var displacement := Motion.approximate_distance(_goal - global_position)
	_velocity += direction * (0.1 * minf(displacement / 4.0, 1.0))
	_velocity *= 0.9
	direction.y = 0.0
	global_basis = Motion.facing(direction, Vector3.UP, global_basis)
	var finish := global_position + _velocity
	var hit := _trace(global_position, finish, FLIGHT_CONTACT)
	global_position = finish if hit.is_empty() else Vector3(hit.position) + Vector3(hit.normal)


## Respond to the timer event.
func _on_timer() -> void:
	if _flight == Flight.PAUSE:
		_timer_reset(1, Flight.MOVING)
		_desired_clip = Clip.FLY
	elif _flight == Flight.MOVING:
		var heading := atan2(global_basis.z.x, global_basis.z.z)
		var angle := heading + (int(_heading_random.call()) / 65536.0 - 0.5) * PI
		var candidate := _center + Vector3(sin(angle), 0.0, cos(angle)) * _radius
		_choose_goal(candidate)
		_goal.y = _center.y + ((int(_sample_random.call()) & 1023) / 1024.0 - 0.5) * _radius
		timer = (int(_sample_random.call()) & 15) + 5
		if (int(_sample_random.call()) & 7) == 1:
			_timer_reset(90, Flight.PAUSE)
			_desired_clip = Clip.HOVER_PAUSE


## Choose goal.
func _choose_goal(candidate: Vector3) -> void:
	var wall := _trace(global_position, candidate, FLIGHT_GOALS)
	if wall.is_empty():
		var floor_hit := _trace(candidate, candidate + Vector3.DOWN * 10.0, FLIGHT_GOALS)
		if not floor_hit.is_empty() and candidate.y - Vector3(floor_hit.position).y <= 8.0:
			_goal = candidate
		return
	var direction := (Vector3(wall.position) - global_position).normalized()
	var heading := atan2(direction.x * 0.1 + global_basis.z.x, direction.z * 0.1 + global_basis.z.z)
	var normal := _wall_normal(wall.normal, direction)
	var normal_yaw := atan2(normal.x, normal.z)
	candidate = _tangent(wall.position, normal, heading)
	var next := _trace(global_position, candidate, FLIGHT_GOALS)
	if not next.is_empty() and global_position.distance_to(next.position) < 4.0:
		var next_normal := _wall_normal(next.normal, (Vector3(next.position) - global_position).normalized())
		candidate = _tangent(next.position, next_normal, normal_yaw)
	var clipped := _trace(global_position, candidate, FLIGHT_GOALS)
	_goal = candidate if clipped.is_empty() else Vector3(clipped.position)


## Return the wall normal for the supplied arguments.
func _wall_normal(normal: Vector3, direction: Vector3) -> Vector3:
	return direction if normal.x * normal.x + normal.z * normal.z < 0.05 else normal


## Return the tangent for the supplied arguments.
func _tangent(point: Vector3, normal: Vector3, reference: float) -> Vector3:
	var angle := atan2(normal.x, normal.z)
	var turn := PI / 2.0 if wrapf(reference - angle, -PI, PI) >= 0.0 else -PI / 2.0
	return point + Vector3(normal.x, 0.0, normal.z) * 3.0 \
		+ Vector3(sin(angle + turn), 0.0, cos(angle + turn)) * 16.0


## Trace the supplied segment against the relevant physics layers. An empty result means the trace
## found no contact.
func _trace(from: Vector3, finish: Vector3, mask: int) -> Dictionary:
	if from.is_equal_approx(finish):
		return {}
	var query := PhysicsRayQueryParameters3D.create(from, finish, mask)
	return get_world_3d().direct_space_state.intersect_ray(query)
