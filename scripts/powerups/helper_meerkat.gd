extends "res://scripts/powerups/powerup_model.gd"
## One 0051447A formation member. Update and draw visibility use separate clocks.

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const FORMATION_RADIUS := 0.3
const GROUND_SPAN := 10.0
const RETIRE_TIMER := 30
const RETIRE_CAP := 150

var variant := 0
var cooldown := 0
var retire_age := 0
var draw_seen := false
var _desired: Vector3
var _working: Vector3
var _probe := SphereShape3D.new()
var _vertical := 0.0
var _falling := false


## Begin the helper meerkat.
func begin(host: Node3D, asset: PackedScene, metadata: Array, owner_pose: Transform3D,
		desired: Vector3, group: int) -> void:
	_desired = desired
	_working = desired
	variant = group
	_probe.radius = FORMATION_RADIUS
	var visibility := VisibleOnScreenNotifier3D.new()
	visibility.aabb = AABB(Vector3(-1.0, 0.0, -1.0), Vector3(2.0, 1.5, 2.0))
	add_child(visibility)
	visibility.screen_entered.connect(func() -> void: draw_seen = true)
	visibility.screen_exited.connect(func() -> void: draw_seen = false)
	owner_pose.origin.y += 10.0
	mount(host, asset, metadata, owner_pose, group)


## Advance the helper meerkat through one update.
func step(owner_pose: Transform3D, owner_rid: RID, collision_mask: int, effect_ticks: int) -> bool:
	cooldown = maxi(0, cooldown - 1)
	var space := get_world_3d().direct_space_state
	if mode == 1:
		_retire(space, owner_rid, collision_mask)
		return false
	if effect_ticks == 0:
		mode = 1
		timer = RETIRE_TIMER
		_vertical = 0.0
		_falling = true
	var started := global_position
	var formation := _fit_formation(space, owner_pose, owner_rid, collision_mask)
	var target: Vector3 = formation[0]
	var hit := _ground(space, target, owner_rid, collision_mask)
	var floor_y := float(Vector3(hit.position).y) if not hit.is_empty() else target.y - GROUND_SPAN
	target.y = _descend(started.y, floor_y)
	global_transform = Transform3D(owner_pose.basis, target)
	if bool(formation[1]):
		_working = owner_pose.basis.inverse() * (target - owner_pose.origin)
		_working.y = 0.0
	else:
		_working = _working.lerp(_desired, 0.1)
	var displacement := started - target + _support_adjustment(hit)
	var movement := Vector2(displacement.x, displacement.z).length()
	_select_motion(1 if movement <= 0.1 else 0, 0.1 if movement <= 0.1 else movement * 3.0)
	return cooldown == 0


## Return the fit formation for the supplied arguments.
func _fit_formation(space: PhysicsDirectSpaceState3D, owner_pose: Transform3D, owner_rid: RID,
		mask: int) -> Array:
	var offset := owner_pose.basis * _working
	var origin := owner_pose.origin
	var destination := origin + offset
	var blocked := false
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _probe
	query.collision_mask = mask
	query.exclude = [owner_rid]
	query.transform = Transform3D(Basis.IDENTITY, origin)
	for attempt in 4:
		destination = origin + offset
		query.motion = offset
		var fractions := space.cast_motion(query)
		if fractions.is_empty() or fractions[0] >= 1.0:
			break
		blocked = true
		destination = origin + offset * fractions[0]
		query.transform.origin = origin + offset * minf(1.0, fractions[1] + 0.0001)
		query.motion = Vector3.ZERO
		var contact := space.get_rest_info(query)
		if contact.is_empty():
			break
		var normal: Vector3 = contact.normal
		offset = (offset * (1.0 - fractions[0])).slide(normal) + offset * fractions[0] * 0.8999999761581421
		query.transform.origin = origin
	return [destination, blocked]


## Return the ground for the supplied arguments.
func _ground(space: PhysicsDirectSpaceState3D, point: Vector3, owner_rid: RID, mask: int) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(point, point - Vector3.UP * GROUND_SPAN, mask, [owner_rid])
	query.hit_back_faces = true
	return space.intersect_ray(query)


## Return the descend for the supplied arguments.
func _descend(previous_y: float, floor_y: float) -> float:
	if previous_y <= floor_y:
		_vertical = 0.0
		return floor_y
	_vertical = maxf(-1.0, _vertical - 0.05000000074505806)
	return maxf(floor_y, previous_y + _vertical)


## Return the support adjustment for the supplied arguments.
func _support_adjustment(hit: Dictionary) -> Vector3:
	var support := hit.get("collider") as AnimatableBody3D
	if support == null:
		return Vector3.ZERO
	var saved: Transform3D = PhysicsServer3D.body_get_state(support.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM)
	var point: Vector3 = hit.position
	return support.global_transform * (saved.affine_inverse() * point) - point


## Remove this instance from active updates and release its presentation.
func _retire(space: PhysicsDirectSpaceState3D, owner_rid: RID, mask: int) -> void:
	if draw_seen:
		timer = RETIRE_TIMER
	if retire_age >= RETIRE_CAP or timer < 0:
		queue_free()
		return
	if _falling:
		var at := global_position + Vector3.UP * 0.01
		var hit := _ground(space, at, owner_rid, mask)
		var floor_y := Vector3(hit.position).y if not hit.is_empty() else at.y - GROUND_SPAN
		var next_y := _descend(global_position.y, floor_y)
		_falling = not (floor_y < next_y)
		global_position.y = next_y
	_select_motion(1, 0.1)
	retire_age += 1
	timer -= 1
	if retire_age > 90:
		fade(maxf(0.0, (RETIRE_CAP - retire_age) / 60.0))


## Select the motion.
func _select_motion(desired: int, rate: float) -> void:
	if desired != clip:
		switch_clip(desired, rate, 4.0)
	sample_rate = rate
	advance_clip()
