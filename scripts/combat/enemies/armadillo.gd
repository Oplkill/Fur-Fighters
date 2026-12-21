extends "res://scripts/combat/enemies/source_fauna.gd"
## The 96F2 shell, attack states and integral model's muzzle.

## Animation roles in this skeleton’s source clip order.
enum Clip {
	ROLL = 0,
	FIRE = 1,
	IDLE = 4,
	MELEE = 7,
}

const EXPOSED := [State.MELEE, State.FIRE, State.HIT, State.FROZEN, State.TAUNT]

var _fire_pending := false
var _spread_seed := 1
var _pivot_bone := -1


## Connect the active player to the armadillo and register its player-dependent behavior.
func bind_player(player: CollisionObject3D, combat: Combat, world_mask: int,
		resolve := Callable(), depth := Callable()) -> bool:
	if not super.bind_player(player, combat, world_mask, resolve, depth) or _bone < 0:
		return false
	_pivot_bone = _skeleton.find_bone(&"joint_05")
	_set_state(State.PATROL if authored_patrol else State.IDLE, int(Clip.ROLL if authored_patrol else Clip.IDLE),
		120.0 + _random.randi_range(0, 29))
	return _pivot_bone >= 0


## Apply an incoming damage packet using the armadillo’s own damage rules.
func receive_damage(packet: Packet) -> void:
	if state in EXPOSED:
		super.receive_damage(packet)


## Advance the living. Update goal, locomotion rate, and fire pending.
func _advance_living(events: int) -> void:
	var target := _target_center()
	if state in [State.WANDER, State.PATROL, State.CHASE, State.FLEE]:
		if _marching:
			_stride.goal = _departure
		var patrolling := state == State.PATROL and is_instance_valid(_patrol.waypoint)
		var destination := _patrol.waypoint.global_position if patrolling else _target_player.rescue_pose().origin
		var distance := _distance(destination - global_position) - 3.0
		var near := distance <= 8.0 and (patrolling or _active_target)
		var speed := 0.3 * (distance * 0.125 if near else 1.0) * (0.5 if _wet else 1.0)
		_set_state(state, int(Clip.ROLL), timer)
		rotate_y(-_stride.steer(global_transform, speed, 1.0 if state == State.FLEE else 0.95))
		_locomotion_rate = 3.0 * _distance(_stride.velocity)
	elif state == State.MELEE:
		var source := global_transform * _body_center
		var attack := bool(events & 1) and _active_target and _target_player.health > 0
		var hit := attack and _distance(target - source) < float(_ai["melee_range"]) \
			and _clear(source, target, SIGHT_LAYER | REACH_LAYER)
		if hit:
			_melee(target - source)
		elif attack and not _wet:
			_cue(Cues.MELEE_MISS, source)
		var speed: float = _ai["speed"] if attack and not hit else 0.0
		rotate_y(-_stride.steer(global_transform, speed, 0.9 if attack else 0.65, 0.0625))
	elif state == State.FIRE:
		rotate_y(-_stride.steer(global_transform, 0.0, 0.25))
		_fire_pending = _fire_pending or bool(events & 1)
	else:
		_stride.velocity *= 0.65
	if timer <= 0.0:
		_marching = false
		_choose_action(target)
	timer -= 1.0


## Choose the next behavior from the current state and available targets.
func _choose_action(target: Vector3) -> void:
	_cue_if_idle()
	var alive := _target_player.health > 0 and not _player_is_disguised()
	var distance := _distance(target - global_position)
	match state:
		State.IDLE, State.WANDER, State.PATROL:
			var sensor := _sensor()
			var seen_limit := 20.0 if _age < 90 else 50.0
			var near := _distance(target - sensor) < seen_limit
			var range_limit: float = _ai["detect_range"] * (0.5 if source_flags & 8 else 1.0)
			if alive and distance < range_limit and (near or _facing(sensor, target) > 0.0) and _clear(sensor, target, SIGHT_LAYER):
				_active_target = true
				_stride.goal = target
				_set_state(State.CHASE, int(Clip.ROLL), 20.0)
			elif state == State.PATROL and alive:
				var next := _patrol.next_at(global_transform * _body_center)
				_set_state(next as State, int(Clip.ROLL), 20.0 + _random.randi_range(0, 9))
			else:
				timer = 20.0
		State.CHASE:
			if not alive or not _active_target or not _choose_goal(target, distance):
				_search()
				return
			var sensor := to_global(Vector3(_body_center.x, float(profile["bounds"][2]), _body_center.z))
			var cosine := _facing(sensor, target)
			var clear := _clear(sensor, target, SIGHT_LAYER)
			timer = 20.0 if _random.randi_range(0, 9) == 1 else 10.0
			if clear and distance < float(_ai["melee_range"]) and cosine > 0.5:
				_set_state(State.MELEE, int(Clip.MELEE), 40.0)
			elif clear and not _wet and distance > 4 and cosine > 0.0 \
					and absf(global_position.y - target.y) < 2 and _random.randi_range(0, 3) == 1 \
					and _clear(sensor, target, Combat.MASK_RECEIVERS):
				_stride.goal = target
				_set_state(State.FIRE, int(Clip.FIRE), 40.0)
		State.FIRE:
			if not alive or not _active_target or not _choose_goal(target, distance) \
					or not _clear(global_transform * _body_center, target, Combat.MASK_WORLD):
				_search()
			elif _random.randi_range(0, 3) == 0:
				_set_state(State.CHASE, int(Clip.ROLL), 1.0)
			else:
				timer = 10.0
		State.MELEE:
			if alive and _active_target and distance < float(_ai["melee_range"]) + 0.5:
				_set_state(State.MELEE, int(Clip.MELEE), 15.0)
			else:
				_set_state(State.CHASE, _clip, 20.0)
		State.HIT, State.TAUNT:
			_set_state(State.CHASE, int(Clip.ROLL), 10.0)
		State.FLEE:
			_search()


## Choose goal.
func _choose_goal(target: Vector3, distance: float) -> bool:
	var angle := _random.randf_range(0.0, TAU)
	var radius := minf(distance, 16.0) * 0.5
	var motion := _target_player.velocity.slide(Vector3.UP) / 30.0
	var proposed := target + motion + Vector3(sin(angle), 0.0, cos(angle)) * radius
	var center := global_transform * _body_center
	if _clear(center, proposed, SIGHT_LAYER):
		_stride.goal = proposed
	elif _clear(center, target, SIGHT_LAYER):
		_stride.goal = target
	else:
		return false
	return true


## Perform the search step for the armadillo.
func _search() -> void:
	_active_target = false
	_set_state(State.WANDER, int(Clip.ROLL), 20.0)


## Return the facing using the actor’s current pose.
func _facing(from: Vector3, to: Vector3) -> float:
	return global_basis.z.slide(Vector3.UP).dot((to - from).slide(Vector3.UP).normalized())


## Update state that depends on the resolved movement and contact results.
func _after_movement() -> void:
	if not _fire_pending:
		return
	_fire_pending = false
	var muzzle := _anchor(_bone)
	if _active_target:
		var pivot := _anchor(_pivot_bone).origin
		var target := _target_center()
		target.y -= _distance(target - global_position) * (2.1 + 3.2) * 0.005
		var relative := global_basis.inverse() * (target - pivot)
		var yaw := clampf(atan2(relative.x, relative.z), -1.0, 1.0)
		var pitch := clampf(-atan2(relative.y, Vector2(relative.x, relative.z).length()), -0.75, 0.75)
		var aiming := global_basis * Math.procedural_basis(Vector3(pitch, yaw, 0.0)) * global_basis.inverse()
		muzzle = Transform3D(aiming * muzzle.basis, pivot + aiming * (muzzle.origin - pivot))
	var grip := Transform3D(Math.procedural_basis(Math.vector(profile["weapon_angles"])), Math.vector(profile["grip"]))
	var gun := muzzle * grip
	var spread := gun.basis.z
	for axis in range(3):
		_spread_seed = (_spread_seed * 0x41c64e6d + 0x3039) & 65535
		spread[axis] += (1.0 - 2.0 * _spread_seed / 65536.0) * 0.01
	_combat.submit_enemy_shot(self, gun * Math.vector(profile["barrel"]), spread, 10.0, int(_ai["shot_damage"]), 0)
	_combat.play_enemy_fire(global_position)
	_stride.velocity -= global_basis.z
