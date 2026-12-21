extends "res://scripts/combat/enemies/source_fauna.gd"
## FC52 shares world queries and body damage, with its own rocket and stationary states.

## Animation roles in this skeleton’s source clip order.
enum Clip {
	STEP_NEAR_TARGET = 0,
	FIRE_ROCKET = 2,
	IDLE = 4,
	ADVANCE = 6,
	PECK = 9,
	RETREAT = 10,
}

## Scale the damage per peck. The melee clip has six separate contacts.
@export_range(0.1, 1.0, 0.01) var peck_damage_scale := 1.0 / 3.0
## Scale the authored detection range while retaining the half-range placement flag.
@export_range(1.0, 20.0, 0.5) var detection_range_multiplier := 10.0
## Number of consecutive blocked firing decisions before taking one short step toward the target.
@export_range(1, 8, 1) var blocked_shot_checks_before_move := 3

var _stationary := false
var _fire_pending := false
var _blocked_shot_checks := 0
var _head_bones := PackedInt32Array()


## Connect the active player to the peacock and register its player-dependent behavior.
func bind_player(player: CollisionObject3D, combat: Combat, world_mask: int,
		resolve := Callable(), depth := Callable()) -> bool:
	if not super.bind_player(player, combat, world_mask, resolve, depth) or _bone < 0 or _prop == null:
		return false
	_stationary = bool(source_flags & 2)
	if bool(profile["head_tracking"]):
		for index in profile["head_chain"]:
			var bone := _skeleton.find_bone("joint_%02d" % int(index))
			if bone >= 0:
				_head_bones.append(bone)
	_set_state(State.IDLE, int(Clip.IDLE), 120.0 + _random.randi_range(0, 29))
	return true


## Keep the simulation awake beyond the entire rocket acquisition range.
func _simulation_range() -> float:
	return maxf(super._simulation_range(), _detection_range() + 20.0)


## Return the range after applying this placement's half-range flag.
func _detection_range() -> float:
	return float(_ai["detect_range"]) * detection_range_multiplier * (0.5 if source_flags & 1 else 1.0)


## In firing state the rocket event owns timing and the bird turns without advancing.
func _hold_for_rocket(target: Vector3) -> void:
	_stride.goal = target
	_stride.velocity = Vector3.ZERO
	_set_state(State.FIRE, int(Clip.FIRE_ROCKET), 30.0)


## Require line of sight from the head and enough clearance to launch from the weapon.
func _rocket_lane_is_clear(target: Vector3) -> bool:
	var muzzle := _anchor(_bone).origin + Vector3.UP * 0.4
	return _clear(_sensor(), target, SIGHT_LAYER) and _clear(muzzle, target, Combat.MASK_RECEIVERS)


## Advance the living. Update goal, velocity, and locomotion rate.
func _advance_living(events: int) -> void:
	var target := _target_center()
	var direction := target - global_transform * _body_center
	if state in [State.WANDER, State.CHASE, State.FLEE]:
		if _marching:
			_stride.goal = _departure
		var distance := _distance(_stride.goal - global_position) - 3.0
		var near := distance <= 8.0 and (_active_target or _marching)
		var speed: float = _ai["speed"] * (distance * 0.125 if near and state != State.FLEE else 1.0)
		var clip := Clip.RETREAT if state == State.FLEE else (Clip.STEP_NEAR_TARGET if near else Clip.ADVANCE)
		if _stationary:
			speed = 0.0
			_stride.velocity = Vector3.ZERO
		_set_state(state, int(clip), timer)
		rotate_y(-_stride.steer(global_transform, speed, 1.0 if state == State.FLEE else 0.95))
		_locomotion_rate = 3.0 * _distance(_stride.velocity)
	elif state == State.MELEE:
		var attack := bool(events & 1) and _active_target and _target_player.health > 0
		var hit := attack and _distance(direction) < 6.0 and _clear(global_transform * _body_center, target, SIGHT_LAYER | REACH_LAYER)
		if hit:
			_deliver_melee(direction, peck_damage_scale)
		var speed: float = _ai["speed"] if attack and not hit else 0.0
		rotate_y(-_stride.steer(global_transform, speed, 0.9 if attack else 0.65, 0.0625))
	elif state == State.FIRE:
		rotate_y(-_stride.steer(global_transform, 0.0, 0.95))
		_fire_pending = _fire_pending or bool(events & 1)
	else:
		_stride.velocity *= 0.0 if state == State.IDLE else 0.65
	if _active_target and not _head_bones.is_empty():
		_aim_head(target)
	if timer <= 0.0:
		_marching = false
		_decide_peacock(target)
	timer -= 1.0


## Update active target, goal, and smoothed.
func _decide_peacock(target: Vector3) -> void:
	_cue_if_idle()
	var alive := _target_player.health > 0 and not _player_is_disguised()
	var source := global_transform * _body_center
	var root := _target_player.rescue_pose().origin
	var distance := _distance(root - global_position)
	match state:
		State.IDLE, State.WANDER:
			var radius := _detection_range()
			var acquired := _player_eyes()
			if alive and distance < radius and _sees(acquired, 0.0, true):
				_active_target = true
				_blocked_shot_checks = 0
				_stride._smoothed = acquired
				_hold_for_rocket(target)
			else:
				if distance >= 100.0:
					timer = float(_random.randi_range(30, 39))
				elif not alive:
					timer = 20.0
				else:
					timer = float(_random.randi_range(0, 9) + (10 if distance >= radius else 5))
		State.CHASE:
			if not alive or not _active_target:
				_active_target = false
				_set_state(State.IDLE, int(Clip.IDLE), 20.0)
			else:
				_stride.goal = target
				var reach := _distance(target - source)
				if reach < 6.0:
					_set_state(State.MELEE, int(Clip.PECK), 40.0)
				else:
					_hold_for_rocket(target)
		State.FIRE:
			if not alive or not _active_target or distance >= _detection_range() + 20.0:
				_active_target = false
				_set_state(State.IDLE, int(Clip.IDLE), 30.0 if _stationary else 10.0)
			elif _distance(target - source) < 6.0:
				_stride.goal = target
				_set_state(State.MELEE, int(Clip.PECK), 40.0)
			elif _rocket_lane_is_clear(target):
				_blocked_shot_checks = 0
				_hold_for_rocket(target)
			else:
				_blocked_shot_checks += 1
				_hold_for_rocket(target)
				if not _stationary and _blocked_shot_checks >= blocked_shot_checks_before_move:
					_blocked_shot_checks = 0
					_set_state(State.CHASE, int(Clip.STEP_NEAR_TARGET), 12.0)
		State.MELEE:
			if not alive or not _active_target or (distance <= 6.5 and not _sees(target, 0.0, false)):
				_active_target = false
				_set_state(State.IDLE, int(Clip.IDLE), 20.0)
			elif distance <= 6.5:
				_stride.goal = target
				_set_state(State.MELEE, int(Clip.PECK), 10.0)
			else:
				_hold_for_rocket(target)
		State.HIT:
			if health < 5 and _random.randi_range(0, 1):
				_stride.goal = global_position + (global_position - root) * 2.0
				_set_state(State.FLEE, int(Clip.RETREAT), 30.0)
			else:
				_hold_for_rocket(target)
		State.FLEE:
			if not alive or not _sees(target, 0.0, false) or _distance(_stride.goal - global_position) < 6.0:
				_active_target = false
				_set_state(State.IDLE, int(Clip.IDLE), 5.0)
			else:
				_hold_for_rocket(target)


## Update state that depends on the resolved movement and contact results.
func _after_movement() -> void:
	if not _fire_pending:
		return
	_fire_pending = false
	if state == State.FIRE and _active_target and _target_player.health > 0 and not _player_is_disguised():
		var local := _bounds_center(_target_player.authored_damage_bounds)
		local.x += float(_random.randi() & 511) / 256.0 - 1.0
		local.z += float(_random.randi() & 511) / 256.0 - 1.0
		var target := _target_player.rescue_pose() * local
		_stride.goal = target
		if _sees(target, 0.5, false) and _rocket_lane_is_clear(target):
			var origin := _anchor(_bone).origin + Vector3.UP * 0.4
			# Preserve normal rocket speed up close and reach distant targets before the rocket expires.
			var speed := maxf(1.5, origin.distance_to(target) / 75.0)
			_combat.submit_scripted_rocket(self, origin, target - origin, int(_ai["shot_damage"]),
				float(profile["rocket_radius"]), -1, speed)


## Test the sees condition for the supplied state.
func _sees(target: Vector3, cosine: float, close_exception: bool) -> bool:
	var sensor := _sensor()
	var ray := target - sensor
	var horizontal := ray.slide(Vector3.UP)
	var cone := global_basis.z.slide(Vector3.UP).dot(horizontal.normalized())
	if (cosine > 0.0 or close_exception) and cone <= cosine:
		if not close_exception or _distance(ray) >= (20.0 if _age < 90 else 50.0):
			return false
	return _clear(sensor, target, SIGHT_LAYER)


## Perform the aim head step for the peacock.
func _aim_head(target: Vector3) -> void:
	var pivot := _anchor(_head_bones[mini(1, _head_bones.size() - 1)]).origin
	var local := global_basis.inverse() * (target - pivot)
	var count := float(_head_bones.size())
	var yaw := clampf(atan2(local.x, local.z), -1.0, 1.0) / count
	var tilt := clampf(-atan2(local.y, Vector2(local.x, local.z).length()), -0.75, 0.75) / count
	var tracking := Quaternion(Vector3.UP, yaw) * Quaternion(Vector3.RIGHT, tilt)
	for bone in _head_bones:
		_skeleton.set_bone_pose_rotation(bone, _skeleton.get_bone_pose_rotation(bone) * tracking)
