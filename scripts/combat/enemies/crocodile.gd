extends "res://scripts/combat/enemies/source_fauna.gd"
## A957 keeps its own source clips, sight, steering, water and bite rules.

## Animation roles in this skeleton’s source clip order.
enum Clip {
	RUN = 0,
	WALK = 2,
	IDLE = 3,
	IDLE_VARIANT_ONE = 4,
	BITE = 5,
	ALTERNATE_BITE = 6,
	IDLE_VARIANT_TWO = 13,
	SWIM = 14,
	WATER_BITE = 15,
}

const IDLE_CLIPS: Array[Clip] = [Clip.IDLE, Clip.IDLE_VARIANT_ONE, Clip.IDLE_VARIANT_TWO]


## Connect the active player to the crocodile and register its player-dependent behavior.
func bind_player(player: CollisionObject3D, combat: Combat, world_mask: int,
		resolve := Callable(), depth := Callable()) -> bool:
	if not super.bind_player(player, combat, world_mask, resolve, depth):
		return false
	var initial := State.PATROL if authored_patrol else (State.WANDER if source_flags & 8 else State.IDLE)
	_set_state(initial, int(Clip.WALK if initial != State.IDLE else Clip.IDLE), 120.0 + _random.randi_range(0, 29))
	return true


## Advance the living. Update goal, locomotion rate, and velocity.
func _advance_living(events: int) -> void:
	var player_root := _target_player.rescue_pose()
	var target := _target_center()
	var source := global_transform * _body_center
	var direction := target - source
	var has_target := _active_target and _target_player.health > 0
	if state in [State.WANDER, State.PATROL, State.CHASE, State.FLEE]:
		var follows_patrol := state == State.PATROL and is_instance_valid(_patrol.waypoint)
		var has_recipient := has_target or follows_patrol
		var recipient := _patrol.waypoint.global_position if follows_patrol else target
		var distance := _distance(recipient - global_position) - 3.0
		var near := has_recipient and distance <= 8.0
		var speed: float = _ai["speed"] * (0.125 * distance if near else 1.0)
		if _marching:
			_stride.goal = _departure
		_set_state(state, int(Clip.SWIM if _wet else (Clip.WALK if near else Clip.RUN)), timer)
		rotate_y(-_stride.steer(global_transform, speed * (0.5 if _wet else 1.0)))
		_locomotion_rate = 3.0 * _distance(_stride.velocity)
	elif state == State.MELEE:
		if _wet:
			_set_state(State.MELEE, int(Clip.WATER_BITE), timer)
		var bite := bool(events & 1) and has_target
		var hit := bite and _distance(direction) < float(_ai["melee_range"]) and _clear(source, target, SIGHT_LAYER | REACH_LAYER)
		if hit:
			_melee(direction)
		elif bite and not _wet:
			_cue(Cues.MELEE_MISS, source)
		rotate_y(-_stride.steer(global_transform, 0.2 if bite and not hit else 0.0))
	else:
		_stride.velocity *= 0.65
		if state == State.IDLE and source_flags & 0x10 and ((_age - 1) & 0x1e) == 0:
			_set_state(State.IDLE, int(IDLE_CLIPS[_random.randi_range(0, 2)]), timer)
	if timer <= 0.0 or (events & CLIP_END and state in [State.HIT, State.MELEE]):
		_marching = false
		_decide_croc(player_root.origin, target, _distance(target - global_position))
	timer -= 1.0


## Update active target and goal.
func _decide_croc(root: Vector3, target: Vector3, distance: float) -> void:
	_cue_if_idle()
	var alive := _target_player.health > 0 and not _player_is_disguised()
	var sensor := _sensor()
	var sight := target - sensor
	var range_limit: float = _ai["detect_range"] * (0.5 if source_flags & 1 else 1.0)
	var close_range := 20.0 if _age < 90 else 50.0
	var can_see := alive and _distance(root - global_position) < range_limit \
		and (_distance(sight) < close_range or global_basis.z.slide(Vector3.UP).dot(sight.slide(Vector3.UP)) > 0.0) \
		and _clear(sensor, target, SIGHT_LAYER)
	match state:
		State.IDLE, State.WANDER, State.PATROL:
			if can_see:
				_active_target = true
				_stride.goal = target
				_set_state(State.CHASE, _clip, 20.0)
			elif state == State.PATROL and alive:
				var next := _patrol.next_at(global_transform * _body_center)
				_set_state(next as State, _clip, 20.0 + _random.randi_range(0, 9))
			else:
				timer = 20.0
		State.CHASE:
			if not _active_target or not alive or not _clear(sensor, target, SIGHT_LAYER):
				_active_target = false
				_set_state(State.WANDER, int(Clip.WALK), 10.0)
			else:
				_stride.goal = target
				if distance < float(_ai["melee_range"]):
					_set_state(State.MELEE, int(Clip.BITE), 40.0)
				else:
					timer = 20.0 if _random.randi_range(0, 9) == 1 else 8.0
		State.MELEE:
			if not alive or not _active_target:
				_set_state(State.IDLE, int(Clip.IDLE), 20.0)
			elif distance <= float(_ai["melee_range"]) + 0.5 and _clear(sensor, target, SIGHT_LAYER):
				_stride.goal = target
				var bite := Clip.ALTERNATE_BITE if _random.randi_range(0, 1) else Clip.BITE
				_set_state(State.MELEE, int(bite), 15.0)
			else:
				_set_state(State.CHASE, _clip, 20.0)
		State.HIT:
			if health < 5 and _random.randi_range(0, 1) != 0:
				_stride.goal = global_position + (global_position - root) * 2.0
				_set_state(State.FLEE, int(Clip.RUN), 30.0)
			else:
				_set_state(State.CHASE, int(Clip.RUN), 10.0)
		State.FLEE:
			if not can_see or _distance(_stride.goal - global_position) < 6.0:
				_set_state(State.IDLE, int(Clip.IDLE), 10.0)
			else:
				_set_state(State.CHASE, int(Clip.RUN), 5.0)


## Return the damage amount for the supplied arguments.
func _damage_amount(packet: Packet) -> int:
	return packet.amount * 4 if packet.source_actor == _target_player \
		and _distance(_target_player.rescue_pose().origin - global_position) < 10.0 else packet.amount

