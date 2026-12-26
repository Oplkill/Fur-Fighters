extends RefCounted
## Material-driven climbing and ledge motion in source world units.

const MOVEMENT_LAYER := 1
## Measured above the liquid surface, independent of each swimmer's immersion depth.
const MAX_BANK_HEIGHT := 2.0

var normal := Vector3.ZERO
var attached := false
var lockout := false
var side := 0
var ledge_units := 0.0
var _ledge_origin := Vector3.ZERO
var _ledge_travel := Vector3.ZERO
var _ledge_rise := 0.0


## Advance the climb motion through one update. The interval is expressed in source time units.
func step(body: CharacterBody3D, profile: PortCharacterProfile, heading: Vector3,
		drive: Vector2, units: float, wet_depth: float) -> bool:
	if ledge_units > 0.0:
		ledge_units = maxf(0.0, ledge_units - units)
		var target := _ledge_origin + Vector3.UP * _ledge_rise * minf((32.0 - ledge_units) / 16.0, 1.0)
		target += _ledge_travel * clampf((16.0 - ledge_units) / 16.0, 0.0, 1.0)
		var speed := maxf(2.0, maxf(_ledge_rise, _ledge_travel.length())) / 16.0
		body.move_and_collide((target - body.global_position).limit_length(speed * units))
		body.velocity = Vector3.ZERO
		attached = ledge_units > 0.0
		return true

	if (wet_depth > 1.0 if attached else wet_depth >= 1.0) or lockout:
		reset()
		return false
	if not attached and body.is_on_floor() and drive.y < 0.5:
		return false
	var direction := -normal if attached else heading
	var trace_offset := Vector3.UP * (0.5 + profile.climb_bounds_bottom + 1.2)
	var start := body.global_position + trace_offset
	var extent := profile.radius + (0.5 if attached else 1.0)
	var hit := trace(body, start, start + direction * extent)
	var material := (int(hit.get("flags", 0)) >> 4) & 15
	if material != 6 and (material != 1 or profile.character_index != PortCharacterProfile.Character.JULIETTE):
		reset()
		return false
	attached = true
	normal = hit.normal
	if normal.dot(direction) > 0.0:
		normal = -normal
	var axes := drive.limit_length() * (profile.maximum_speed / 30.0)
	side = 0
	if profile.character_index == PortCharacterProfile.Character.JULIETTE and absf(axes.x) > absf(axes.y) and absf(axes.x) * 128.0 > 2.0:
		axes.y = 0.0
		side = 1 if axes.x > 0.0 else -1
	else:
		axes.x = 0.0
	var tangent := Vector3.UP.cross(normal).normalized()
	var gap := (start - Vector3(hit.position)).dot(normal) - (profile.radius + 0.1)
	var motion := tangent * (axes.x * 0.1 * units) + Vector3.UP * (axes.y * 0.2 * units) - normal * gap
	body.move_and_collide(motion)
	body.velocity = Vector3.UP * (axes.y * 0.2 * 30.0)
	if axes.y > 0.0:
		_find_ledge(body, profile, direction)
	return true


## Reset the climb motion.
func reset() -> void:
	attached = false
	side = 0
	ledge_units = 0.0


## Update ledge origin and ledge direction.
func rebase(transfer: Transform3D) -> void:
	normal = (transfer.basis * normal).normalized()
	_ledge_origin = transfer * _ledge_origin
	_ledge_travel = transfer.basis * _ledge_travel


## Start a two-stage pull-up from surface swimming. Sample the bank on both
## sides of the landing footprint, then sweep the live body up and forward.
func try_bank(body: CharacterBody3D, profile: PortCharacterProfile, heading: Vector3,
		depth: float) -> bool:
	if depth < 0.0 or depth > 0.4 or lockout:
		return false
	var surface := body.global_position + Vector3.UP * (profile.water_probe_height + depth)
	var start := surface + Vector3.DOWN * 0.25
	# A diagonal approach casts farther along the wall. Measure reach along
	# its normal so swimming across a corner cannot pull the body sideways.
	var reach := profile.radius + 0.35
	var hit := trace(body, start, start + heading * (2.0 * reach))
	if hit.is_empty() or not hit.collider is StaticBody3D or absf(hit.normal.y) > 0.6:
		return false
	var inward := -Vector3(hit.normal).slide(Vector3.UP).normalized()
	var gap := (Vector3(hit.position) - start).dot(inward)
	if inward.dot(heading) < 0.5 or gap > reach:
		return false
	var edge := surface + inward * gap
	var top := surface.y
	for distance: float in [0.1, profile.radius * 0.75]:
		var point := edge + inward * distance
		var floor_hit := trace(body, point + Vector3.UP * MAX_BANK_HEIGHT, point + Vector3.DOWN * 0.25)
		if floor_hit.is_empty() or not floor_hit.collider is StaticBody3D \
				or floor_hit.normal.y < cos(body.floor_max_angle):
			return false
		top = maxf(top, floor_hit.position.y)
	var pose := body.global_transform
	var rise := Vector3.UP * (top - pose.origin.y + 0.05)
	var travel := inward * (gap + profile.radius * 0.75)
	if body.test_move(pose, rise, null, body.safe_margin) \
			or body.test_move(pose.translated(rise), travel, null, body.safe_margin):
		return false
	normal = -inward
	attached = true
	ledge_units = 32.0
	_ledge_origin = pose.origin
	_ledge_rise = rise.y
	_ledge_travel = travel
	return true


## Find the ledge.
func _find_ledge(body: CharacterBody3D, profile: PortCharacterProfile, direction: Vector3) -> void:
	var upper := body.global_position + Vector3.UP * (0.5 + profile.climb_bounds_bottom + 2.0)
	var front := upper + direction * (profile.radius + 0.5)
	if not trace(body, upper, front).is_empty():
		return
	var landing := trace(body, front, front + direction * 0.2 + Vector3.DOWN)
	if landing.is_empty():
		return
	ledge_units = 32.0
	_ledge_origin = body.global_position
	_ledge_travel = direction * 2.0
	_ledge_rise = 2.0 - (upper.y - Vector3(landing.position).y)


## Trace the supplied segment against the relevant physics layers. An empty result means the trace
## found no contact.
static func trace(body: CharacterBody3D, start: Vector3, end: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(start, end, MOVEMENT_LAYER)
	query.hit_back_faces = true
	var hit := body.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return hit
	var collider: Node = hit.collider
	var face_index := int(hit.get("face_index", -1))
	var flags: PackedInt32Array = collider.get_meta(&"prototype_face_flags", PackedInt32Array())
	hit.flags = flags[face_index] if face_index >= 0 and face_index < flags.size() \
		else int(collider.get_meta(&"prototype_surface_flags", 0))
	return hit
