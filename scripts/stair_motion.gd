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
	if height < MIN_RISE or absf((Vector3(deep_tread.position) - Vector3(tread.position)).dot(up)) > 0.12:
		return false

	# The tread rays establish a walkable top, while shape sweeps protect against
	# low ceilings, doors and other solid obstructions at the raised position.
	var rise := up * (height + body.safe_margin * 3.0)
	if body.test_move(pose, rise, null, body.safe_margin):
		return false
	pose.origin += rise
	var tread_distance := (front - pose.origin).dot(inward) / approach
	# The capsule reaches the next riser before its center reaches a narrow
	# moving tread. Sweep only this tick's motion so each riser can be solved in turn.
	var room := advance if obstacle is AnimatableBody3D else direction * maxf(tread_distance, advance.length())
	if body.test_move(pose, room, null, body.safe_margin):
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
	if collider is AnimatableBody3D:
		var section := collider as PortSectionMotion
		if section == null:
			section = collider.get_parent() as PortSectionMotion
		return section != null and section.allows_stair_step
	return collider is StaticBody3D
