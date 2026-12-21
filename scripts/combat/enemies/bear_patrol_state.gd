extends RefCounted
## A DF05 waypoint pointer, independent of the enemy's scene transform.

var waypoint: PortPlacement
var first: PortPlacement
var goal: Vector3
var velocity := Vector3.ZERO
var clock := 0.0
var age := 0
var random := RandomNumberGenerator.new()
var _smoothed: Vector3
var _resolve: Callable
var _source_id: StringName


## Connect the bear patrol state to the supplied source ID, the supplied first ID, and the placement
## resolver. Return false when its required bindings cannot be resolved.
func bind(source_id: StringName, first_id: StringName, resolve: Callable) -> bool:
	_source_id = source_id
	_resolve = resolve
	waypoint = resolve.call(first_id) as PortPlacement
	first = waypoint
	if not is_instance_valid(first) or first.actor_type != 0xdf05:
		return false
	random.seed = abs(hash(source_id))
	goal = waypoint.global_position
	_smoothed = goal
	return true


## Return the next at for the supplied arguments.
func next_at(center: Vector3) -> int:
	if not is_instance_valid(waypoint):
		return 2
	if distance(center - goal) < 8.0:
		var next := waypoint.parent_id
		if next == _source_id:
			return 0
		if next.is_empty():
			if waypoint == first:
				return 2
			waypoint = first
		else:
			var candidate := _resolve.call(next) as PortPlacement
			if candidate == null or candidate.actor_type != 0xdf05:
				return 2
			waypoint = candidate
	goal = waypoint.global_position
	return 3


## Update the heading or velocity toward the active movement target.
func steer(body: Transform3D, speed: float, damping := 0.95, smoothing := 0.125) -> float:
	_smoothed = _smoothed.lerp(goal, smoothing)
	var delta := _smoothed - body.origin
	delta.y = 0.0
	var desired := _clamped(delta, speed)
	velocity = velocity * damping + _clamped(desired - velocity, 0.06)
	if delta.length_squared() < 0.0625:
		return 0.0
	var direction := body.basis.z
	var angle := angle_difference(atan2(direction.z, direction.x), atan2(delta.z, delta.x))
	return clampf(angle, -0.35, 0.35)


## Measure separation using the distance function used by this controller.
static func distance(delta: Vector3) -> float:
	var values := [absf(delta.x), absf(delta.y), absf(delta.z)]
	values.sort()
	return values[2] + (values[0] + values[1]) * 0.5


## Return the clamped for the supplied arguments.
static func _clamped(delta: Vector3, max_speed: float) -> Vector3:
	var length := distance(delta)
	return delta * (minf(length, max_speed) / length) if length > 0.000001 else Vector3.ZERO
