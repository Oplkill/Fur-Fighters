extends "res://scripts/combat/enemies/source_fauna.gd"
## 95DF dry and wet locomotion, animated shotgun and the Jungle DF05 references.

## Animation roles in this skeleton’s source clip order.
enum Clip {
	WALK_ON_LAND = 0,
	SWIM = 1,
	IDLE = 2,
	LAND_MELEE = 5,
	FIRE_SHOTGUN = 6,
	ALTERNATE_LAND_MELEE = 7,
	WATER_MELEE = 8,
}

const BODY_MASK := SIGHT_LAYER | REACH_LAYER
const MOVING := [State.WANDER, State.PATROL, State.CHASE, State.FLEE]

var _armed := true
var _can_steer_vertical := false
var _forced_point: PortPlacement
var _waypoint_target := false
var _aim_chain: PackedInt32Array
var _aim_pivot := -1
var _shot_queued := false
var _shot_pose: Transform3D
var _route_seed := 1


## Connect the active player to the shrimp and register its player-dependent behavior.
func bind_player(player: CollisionObject3D, combat: Combat, world_mask: int,
		resolve := Callable(), depth := Callable()) -> bool:
	if not super.bind_player(player, combat, world_mask, resolve, depth):
		return false
	if source_flags & 1:
		_forced_point = resolve.call(parent_id) as PortPlacement
		if _forced_point == null or _forced_point.actor_type != 0xdf05:
			return false
	_aim_pivot = _skeleton.find_bone("joint_%02d" % int(profile["aim_pivot"]))
	for id: int in profile["aim_chain"]:
		_aim_chain.append(_skeleton.find_bone("joint_%02d" % id))
	_stride.goal = global_position
	_stride._smoothed = global_position
	_set_state(State.IDLE, int(Clip.IDLE), 120.0 + _random.randi_range(0, 29))
	return _aim_pivot >= 0 and _bone >= 0 and -1 not in _aim_chain


## Begin forced route. Return whether the request succeeded. Return [code]false[/code] when the
## forced point reference is unavailable.
func begin_forced_route() -> bool:
	if not is_instance_valid(_forced_point):
		return false
	if health > 0 and state != State.CORPSE:
		_waypoint_target = true
		_active_target = true
		_stride.goal = _forced_point.global_position
		_set_state(State.PATROL, int(Clip.WALK_ON_LAND), 1.0)
	return true


## Advance the living. Update armed, shot queued, and velocity.
func _advance_living(events: int) -> void:
	var moving := state in MOVING
	var speed := 0.0
	var damping := 0.65
	var smoothing := 0.125
	if moving:
		_armed = not _wet
		speed = 0.45 if state == State.FLEE else 0.3
		damping = 1.0 if state == State.FLEE else 0.95
		var distance := _distance(_stride.goal - global_position)
		speed *= 1.25 if _wet else minf(1.0, (distance - 3.0) * 0.125)
		_set_state(state, int(Clip.SWIM if _wet else Clip.WALK_ON_LAND), timer)
	elif state == State.MELEE:
		smoothing = 0.0625
		if _active_target and events & 1:
			var center := global_transform * _body_center
			var target := _combat_target()
			var hit := _distance(target - center) < 5.5 and _clear(center, target, BODY_MASK)
			if hit and not _waypoint_target:
				_melee(target - center)
			elif not hit and not _wet:
				_cue(Cues.MELEE_MISS, center)
			speed = 0.0 if hit else 0.03
			damping = 0.9
	elif state == State.FIRE:
		damping = 0.25
		_shot_queued = _shot_queued or bool(events & 1)
	if moving or state in [State.MELEE, State.FIRE]:
		_steer(speed, damping, smoothing, moving and _wet)
	else:
		_stride.velocity *= damping
	if moving:
		_locomotion_rate = 3.0 * _distance(_stride.velocity)
	timer -= 1.0
	if timer <= 0.0:
		_choose_action()


## Update the heading or velocity toward the active movement target.
func _steer(speed: float, damping: float, smoothing: float, submerged: bool) -> void:
	_stride._smoothed = _stride._smoothed.lerp(_stride.goal, smoothing)
	var direction := _stride._smoothed - global_position
	var desired := direction if submerged else direction.slide(Vector3.UP)
	var length := _distance(desired)
	desired = desired * (minf(speed, length) / length) if length > 0.000001 else Vector3.ZERO
	var change := desired - _stride.velocity
	if not submerged:
		change.y = 0.0
	_stride.velocity = _stride.velocity * damping + Patrol._clamped(change, 0.06)
	_stride.velocity.y = _stride.velocity.y * 0.25 if submerged and _can_steer_vertical else 0.0
	if direction.x * direction.x + direction.z * direction.z >= 0.0625:
		var forward := global_basis.z
		var turn := Math.native_angle(atan2(direction.z, direction.x) - atan2(forward.z, forward.x))
		rotate_y(-clampf(turn, -0.35, 0.35))


## Choose the next behavior from the current state and available targets.
func _choose_action() -> void:
	_cue_if_idle()
	var center := global_transform * _body_center
	var target := _combat_target()
	var visible := _target_player.health > 0 and _clear(center, target, SIGHT_LAYER)
	var distance := _distance(global_position - target)
	match state:
		State.IDLE, State.WANDER:
			_acquire_player(center)
		State.PATROL:
			if not is_instance_valid(_forced_point):
				_set_state(State.WANDER, int(Clip.WALK_ON_LAND), 30.0)
			elif _distance(center - _stride.goal) < 8.0:
				_set_state(State.WANDER, _clip, 20.0)
			else:
				_stride.goal = _forced_point.global_position
				timer = 20.0 + _random.randi_range(0, 9)
				var player := _target_player.global_position
				if _target_player.health > 0 and _distance(global_position - player) < float(_ai["detect_range"]) \
						and global_basis.z.dot(player - center) > 0.0 and _clear(center, player, SIGHT_LAYER):
					_target_player_directly(player)
		State.CHASE:
			if not _active_target or not visible:
				_idle_or_search(State.WANDER, 10.0)
			else:
				_stride.goal = target
				timer = 10.0
				if _armed and not _wet and not _waypoint_target and _random.randi_range(0, 3) == 1 \
						and global_basis.z.dot((target - _sensor()).slide(Vector3.UP)) > 0.0 \
						and distance > 4.0 and absf(global_position.y - target.y) < 2.0:
					_set_state(State.FIRE, int(Clip.FIRE_SHOTGUN), 30.0)
				if _random.randi_range(0, 9) == 1:
					_set_state(State.CHASE, _clip, 20.0)
				if _wet:
					_can_steer_vertical = _waypoint_target or not _target_player.is_on_floor()
		State.MELEE:
			if not _active_target:
				_idle_or_search(State.IDLE, 20.0)
			else:
				var clip := Clip.ALTERNATE_LAND_MELEE if _random.randi_range(0, 1) else Clip.LAND_MELEE
				if _waypoint_target or _target_player.health > 0:
					if distance <= 6.0:
						_stride.goal = target
						_set_state(State.MELEE, int(Clip.WATER_MELEE if _wet else clip), 20.0)
					else:
						_set_state(State.CHASE, int(Clip.WATER_MELEE if _wet else clip), 20.0)
				else:
					_idle_or_search(State.IDLE, 20.0)
		State.FIRE:
			if not _active_target or not visible:
				_idle_or_search(State.WANDER, 20.0)
			elif _random.randi_range(0, 3) == 0:
				_set_state(State.CHASE, int(Clip.WALK_ON_LAND), 1.0)
			elif _clear(center, target, Combat.MASK_WORLD):
				_stride.goal = target + Vector3(1.0 - 2.0 * _jitter(), 0.0, 1.0 - 2.0 * _jitter())
				timer = 10.0
			else:
				_idle_or_search(State.WANDER, 20.0)
		State.HIT, State.TAUNT:
			_set_state(State.FIRE if _armed else State.CHASE, int(Clip.FIRE_SHOTGUN if _armed else Clip.WALK_ON_LAND), 10.0)
			if _random.randi_range(0, 1) and health < 5:
				_active_target = false
				_waypoint_target = false
				_stride.goal = global_position + 2.0 * (global_position - _target_player.global_position)
				_set_state(State.FLEE, int(Clip.WALK_ON_LAND), 30.0)
		State.FLEE:
			_continue_flee(center, visible)


## Resolve an available player as the current target.
func _acquire_player(center: Vector3) -> void:
	var target := _target_center()
	var distance := _distance(global_position - target)
	var seen := (distance < 20.0 or global_basis.z.dot(target - center) > 0.0) and _clear(center, target, SIGHT_LAYER)
	if distance >= 100.0:
		timer = 30.0
	elif _target_player.health <= 0:
		timer = 20.0
	elif distance >= float(_ai["detect_range"]):
		timer = 10.0
	elif seen:
		_target_player_directly(target)
		_stride._smoothed = target
	else:
		timer = 5.0


## Update waypoint target, active target, and goal.
func _target_player_directly(target: Vector3) -> void:
	_waypoint_target = false
	_active_target = true
	_stride.goal = target
	_set_state(State.CHASE, int(Clip.WALK_ON_LAND), 20.0)


## Update waypoint target and active target.
func _idle_or_search(next: State, delay: float) -> void:
	_waypoint_target = false
	_active_target = false
	_set_state(next, int(Clip.IDLE if next == State.IDLE else Clip.WALK_ON_LAND), delay)


## Perform the continue flee step for the shrimp.
func _continue_flee(center: Vector3, visible: bool) -> void:
	var away := global_position - _target_player.global_position
	if not visible:
		_idle_or_search(State.IDLE, 5.0)
	elif _distance(away) <= 50.0:
		var angle := _jitter() * TAU
		var goal := global_position + away.normalized() * (away.length() + 2.0) \
			+ Vector3(sin(angle), 0, cos(angle)) * 10.0
		if _clear(center, goal, ROUTE_LAYER):
			_stride.goal = goal
		timer = 30.0
	else:
		_set_state(State.CHASE, int(Clip.WALK_ON_LAND), 5.0)
	if _distance(global_position - _stride.goal) < 6.0:
		_idle_or_search(State.IDLE, 10.0)


## Return the combat target from the current state.
func _combat_target() -> Vector3:
	return _forced_point.global_position if _waypoint_target and is_instance_valid(_forced_point) else _target_center()


## Return the result of [code]_stride.velocity.y * 30.0 if _can_steer_vertical else 0.0[/code].
func _vertical_steering() -> float:
	return _stride.velocity.y * 30.0 if _can_steer_vertical else 0.0


## Advance the pose.
func _advance_pose(units: float, override_rate := -1.0) -> int:
	var events := super._advance_pose(units, override_rate)
	if state == State.FIRE and events & 1:
		_shot_pose = _skeleton.get_bone_global_pose(_bone)
		if _active_target:
			_shot_pose = Math.aim_offset(_aim_endpoint(), to_local(_combat_target()), 1.0) * _shot_pose
	if _active_target and state != State.CORPSE and _aim_pivot >= 0:
		var pivot := _skeleton.get_bone_global_pose(_aim_pivot).origin
		_bend_bones(_aim_chain, Math.aim_offset(pivot, to_local(_combat_target()), 1.0))
	return events


## Update state that depends on the resolved movement and contact results.
func _after_movement() -> void:
	if _prop != null:
		_prop.visible = _armed and not _wet and state != State.CORPSE
	if _shot_queued:
		_shot_queued = false
		var gun_local := Transform3D(Math.procedural_basis(Math.vector(profile["weapon_angles"])), Math.vector(profile["grip"]))
		var gun := global_transform * Transform3D(_shot_pose.basis.orthonormalized(), _shot_pose.origin) * gun_local
		var direction := gun.basis.z + Vector3(1.0 - 2.0 * _jitter(), 1.0 - 2.0 * _jitter(), 1.0 - 2.0 * _jitter()) * 0.01
		_combat.submit_enemy_shot(self, gun.origin, direction, 10.0, int(_ai["shot_damage"]), 0)
		_combat.play_enemy_fire(global_position)
		_stride.velocity -= global_basis.z
	if state in MOVING and _target_player.health > 0 and _distance(global_position - _target_player.global_position) < 5.0:
		_set_state(State.MELEE, int(Clip.WATER_MELEE if _wet else Clip.LAND_MELEE), 40.0)


## Spawn a drop.
func _spawn_drop() -> void:
	if _armed:
		super._spawn_drop()


## Sample a random offset for the current effect.
func _jitter() -> float:
	_route_seed = (_route_seed * 0x41c64e6d + 0x3039) & 65535
	return float(_route_seed) / 65536.0
