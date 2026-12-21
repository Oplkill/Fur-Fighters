extends RefCounted
## Bind the original 1A43 path cursor and local attachment offset.

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")

var placement: PortPlacement
var section: PortSectionMotion
var points: PackedVector3Array
var cursor := 0.0
var running := false
var direction := 1
var _offset: Vector3
var _route_length := 0.0


## Connect the boss path section to the source actor, the supplied body, and the requested path.
func bind(actor: PortPlacement, body: PortSectionMotion, path: PackedVector3Array) -> void:
	placement = actor
	section = body
	points = path
	_route_length = 0.0
	for index in points.size():
		_route_length += points[index].distance_to(points[(index + 1) % points.size()])
	# Open routes have no authored chord between the last and first points.
	cursor = Motion.nearest(points, actor.global_position, not bool(actor.flags & 64))
	_offset = actor.global_basis.inverse() * (Motion.sample(points, cursor) - actor.global_position)
	running = bool(actor.flags & 1)


## Route an incoming message to the boss path section.
func receive(message: int, argument: int) -> void:
	if message == 6:
		running = true
		if placement.flags & 16:
			direction = argument
		if placement.flags & 8:
			cursor = 0.0
	elif message == 7:
		running = false


## Advance the boss path section by the supplied source time interval.
func advance(send: Callable, units := 1.0) -> void:
	if _route_length <= 0.0:
		return
	var p := placement.parameters
	var flags := placement.flags
	var rate := direction * p[2] / 128.0 if running else 0.0
	var aim := p[3] / 128.0
	if section.hidden_path_speed_multiplier > 1.0 \
			and Motion.sample(points, cursor).y < section.hidden_path_altitude:
		rate *= section.hidden_path_speed_multiplier
	# SCPT restoration can request more than one complete lap in one update.
	var step := rate * units
	var wrapped := absf(step) >= _route_length
	var next := Motion.advance(points, cursor, fmod(step, _route_length) if wrapped else step)
	var lead := Motion.advance(points, next, aim)
	var ended := (rate > 0.0 and (lead < cursor or (flags & 64 and lead > float(points.size() - 1))))
	ended = wrapped or ended or (rate < 0.0 and cursor < next)
	if ended:
		if flags & 32:
			direction = -direction
			next = cursor
			lead = Motion.advance(points, next, aim)
		if flags & 4 and not placement.parent_id.is_empty():
			send.call(placement.parent_id, 6, 0)
		if flags & 2:
			running = false
			direction = 0
			lead = float(points.size() - 1) if rate > 0.0 else Motion.advance(points, 0.0, aim)
			next = Motion.advance(points, lead, -aim) if rate > 0.0 else 0.0
	cursor = next
	var at := Motion.sample(points, next)
	var forward := Motion.sample(points, lead) - at
	if flags & 128:
		forward.y = 0.0
	var up := placement.global_basis.y if flags & 256 else Vector3.UP
	var basis := Motion.facing(forward, up, placement.global_basis)
	var pose := Transform3D(basis, at - basis * _offset)
	placement.global_transform = pose
	section.global_transform = pose
