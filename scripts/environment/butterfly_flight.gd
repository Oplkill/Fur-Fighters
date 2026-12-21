extends RefCounted
## One source 592F flight and its independent range/timer state.

const Math := preload("res://scripts/combat/shot_math.gd")
const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const FLIGHT_LAYER := 1 << 14

var actor: PortPlacement
var draw: MeshInstance3D
var center: Vector3
var goal: Vector3
var velocity := Vector3(0.0, 0.0, 0.001)
var delay := 10
## Named flight values used by the butterfly flight.
enum Flight { CRUISING = 0, EVADING = 1, COLLISION_PAUSE = 2 }

var phase := 0
var state := Flight.CRUISING
var goals := 0
var contacts := 0
var _in_range := false
var _hysteresis := 0


## Connect the butterfly flight to the supplied placement.
func bind(placement: PortPlacement) -> void:
	actor = placement
	center = placement.global_position
	goal = center + Vector3.UP * 0.3
	draw = MeshInstance3D.new()
	draw.name = "Wings"
	draw.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	draw.hide()
	actor.add_child(draw)


## Advance the butterfly flight through one update.
func step(space: PhysicsDirectSpaceState3D, players: PackedVector3Array, origins: PackedVector3Array,
		math: Math, sample: Callable) -> void:
	var nearby := _near(origins, 101.5)
	if nearby:
		_hysteresis = mini(16, _hysteresis + 1)
		_in_range = true
	elif _in_range:
		if _hysteresis == 0:
			_in_range = false
		else:
			_hysteresis -= 1
	draw.visible = _in_range
	if not _in_range:
		return
	_move(space, math)
	if delay == 0:
		_timer(space, players, sample)
	delay -= 1


## Update global basis and global position.
func _move(space: PhysicsDirectSpaceState3D, math: Math) -> void:
	if state == Flight.COLLISION_PAUSE:
		phase = 60
		return
	phase = delay << (5 if state == Flight.CRUISING else 4)
	var at := actor.global_position
	var desired := math.normalized(goal - at) * 0.10000000149011612
	velocity = velocity.lerp(desired, 0.10000000149011612 if state == Flight.CRUISING else 0.05000000074505806)
	var next := at + velocity
	var hit := _trace(space, at, next)
	var guide := math.normalized(velocity)
	var up := Vector3(guide.x, -1.0, guide.z)
	if not hit.is_empty():
		var normal: Vector3 = hit.normal
		if normal.dot(next - at) > 0.0:
			normal = -normal
		velocity = velocity.slide(normal)
		next = Vector3(hit.position) + normal * 0.20000000298023224
		guide = math.normalized(velocity)
		up = normal
		state = Flight.COLLISION_PAUSE
		contacts += 1
	var y := math.normalized(up)
	var x := math.normalized(y.cross(guide))
	if not x.is_zero_approx():
		actor.global_basis = Basis(x, y, math.normalized(x.cross(y)))
	actor.global_position = next


## Perform the timer step for the butterfly flight.
func _timer(space: PhysicsDirectSpaceState3D, players: PackedVector3Array, sample: Callable) -> void:
	delay = int(sample.call()) % 20 + 10
	if state != Flight.CRUISING and not _near(players, 10.0):
		return
	state = Flight.CRUISING
	for attempt in 10:
		var point := center + Vector3(_offset(sample, 6.0), _offset(sample, 3.0), _offset(sample, 6.0))
		var hit := _trace(space, actor.global_position, point)
		goals += 1
		goal = point if hit.is_empty() else Vector3(hit.position)
		if hit.is_empty():
			return
		if attempt >= 2:
			state = Flight.EVADING
			return


## Test the near condition for the supplied state.
func _near(origins: PackedVector3Array, limit: float) -> bool:
	for origin in origins:
		if Motion.approximate_distance(origin - actor.global_position) < limit:
			return true
	return false


## Return the result of [code]((int(sample.call()) & 255) - 128) * extent / 128.0[/code].
static func _offset(sample: Callable, extent: float) -> float:
	return ((int(sample.call()) & 255) - 128) * extent / 128.0


## Trace the supplied segment against the relevant physics layers. An empty result means the trace
## found no contact.
static func _trace(space: PhysicsDirectSpaceState3D, start: Vector3, finish: Vector3) -> Dictionary:
	if start.is_equal_approx(finish):
		return {}
	var query := PhysicsRayQueryParameters3D.create(start, finish, FLIGHT_LAYER)
	query.hit_back_faces = true
	return space.intersect_ray(query)
