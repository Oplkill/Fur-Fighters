extends RefCounted
## Steps onto walkable treads using the player's live collision shape.

const ClimbMotion := preload("res://scripts/climb_motion.gd")
const MIN_RISE := 0.10
const MIN_TREAD := 0.38

var _riser := KinematicCollision3D.new()


## Test the raise over step condition for the supplied state.
func raise_over_step(body: CharacterBody3D, advance: Vector3, max_rise: float) -> bool:
	if max_rise <= MIN_RISE or advance.length_squared() <= 0.000001:
		return false
	var pose := body.global_transform
	if not body.test_move(pose, advance, _riser, body.safe_margin):
		return false
	var up := body.up_direction
	var floor_cos := cos(body.floor_max_angle)
	var obstacle := _riser.get_collider()
	var face := _riser.get_normal()
	if not _supports_step(obstacle) or absf(face.dot(up)) >= floor_cos:
		return false
	var inward := -face.slide(up).normalized()
	var direction := advance.normalized()
	var approach := inward.dot(direction)
	if approach < 0.25:
		return false

	# Use the obstacle's inside edge so diagonal approaches still find the tread.
	var edge := _riser.get_position()
	edge -= up * (edge - pose.origin).dot(up)
	var front := edge + inward * 0.08
	var back := front + inward * MIN_TREAD
	var tread := _tread(body, front, max_rise, floor_cos)
	var deep_tread := _tread(body, back, max_rise, floor_cos)
	if tread.is_empty() or deep_tread.is_empty():
		return false
	var height := (Vector3(tread.position) - pose.origin).dot(up)
	var deep_height := (Vector3(deep_tread.position) - pose.origin).dot(up)
	# Ramps and consecutive narrow treads need not have equal sample heights.
	# Both samples still need walkable tops within the configured maximum rise.
	if deep_height < height - 0.12:
		return false
	height = maxf(height, deep_height)
	if height < MIN_RISE:
		return false

	# The tread rays establish a walkable top, while shape sweeps protect against
	# low ceilings, doors and other solid obstructions at the raised position.
	var rise := up * (height + body.safe_margin * 3.0)
	if body.test_move(pose, rise, null, body.safe_margin):
		return false
	pose.origin += rise
	# Sweeping all the way to the sphere's centre hits the next riser on narrow
	# static stairs too. Validate this tick, then solve the next rise on its own tick.
	if body.test_move(pose, advance, null, body.safe_margin):
		return false
	body.global_position += rise
	return true


## Return the tread for the supplied arguments.
func _tread(body: CharacterBody3D, position: Vector3, height: float, floor_cos: float) -> Dictionary:
	var up := body.up_direction
	var hit := ClimbMotion.trace(body, position + up * height, position + up * MIN_RISE)
	if hit.is_empty() or not _supports_step(hit.collider) or Vector3(hit.normal).dot(up) < floor_cos:
		return {}
	# Explicit climbs and damaging floors retain their existing movement path.
	var material := (int(hit.get("flags", 0)) >> 4) & 15
	return {} if material in [1, 5, 6, 7] else hit


## Treat authored moving stairs like static treads, including their split collision layers.
func _supports_step(collider: Object) -> bool:
	var section := PortSectionMotion.collision_owner(collider)
	if section != null:
		return section.allows_stair_step
	if collider is AnimatableBody3D:
		return false
	return collider is StaticBody3D
