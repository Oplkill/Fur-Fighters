extends "res://scripts/combat/enemies/source_fauna.gd"
## 8F72 from the three Final_BS lifts. The two 4152 bosses own the ending.


## Animation roles in this skeleton’s source clip order.
enum Clip {
	SEARCH_IDLE = 0,
}

var _decision_seed := 1
var _spread_seed := 1
var _first_shot_clock := 0.0
var _aim_chain: PackedInt32Array
var _grip: Transform3D
var _barrel: Vector3


## Connect the active player to the Viggo clone and register its player-dependent behavior.
func bind_player(player: CollisionObject3D, combat: Combat, world_mask: int,
		resolve := Callable(), depth := Callable()) -> bool:
	if not super.bind_player(player, combat, world_mask, resolve, depth) or _prop == null or _bone < 0:
		return false
	for source_bone in range(29, 42):
		var index := _skeleton.find_bone("joint_%02d" % source_bone)
		if index < 0:
			return false
		_aim_chain.append(index)
	_decision_seed = abs(hash(source_id))
	_spread_seed = _decision_seed & 0xffff
	_grip = Transform3D(Math.procedural_basis(Math.vector(profile["weapon_angles"])), Math.vector(profile["grip"]))
	_barrel = Math.vector(profile["barrel"])
	_set_state(State.IDLE, int(_ai["idle"]), 60.0 + _draw() % 30)
	_advance_pose(0.0)
	_update_prop()
	return true


## Advance the Viggo clone through one update.
func _step() -> void:
	_first_shot_clock += 1.0
	if state != State.CORPSE:
		super._step()
		return
	_advance_pose(1.0)
	timer -= 1.0
	if timer <= 0.0:
		retired.emit(source_id, parent_id)
		queue_free()


## Advance the living. Update marching, Y, and velocity.
func _advance_living(events: int) -> void:
	var target := _target_center()
	var center := global_transform * _body_center
	var distance := _distance(target - global_position)
	var alive := _target_player.health > 0
	var clear := alive and _clear(center, target, SIGHT_LAYER)
	timer -= 1.0
	if timer <= 0.0:
		_marching = false
		_choose_action(target, distance, alive, clear)
	var driving := Vector3.ZERO
	if _marching:
		driving = (_departure - global_position).slide(Vector3.UP).normalized()
	elif state == State.CHASE and _active_target and clear and distance > float(_ai["melee_range"]) * 0.9:
		driving = (target - global_position).slide(Vector3.UP).normalized()
	var facing := driving if _marching else (target - global_position).slide(Vector3.UP).normalized()
	if (_active_target or _marching) and not facing.is_zero_approx():
		rotation.y = atan2(facing.x, facing.z)
	_stride.velocity = driving * float(_ai["speed"])
	if state == State.MELEE and events & 1 and _active_target and clear and distance < float(_ai["melee_range"]):
		_melee(target - center)
	elif state == State.FIRE:
		var fresh_aim := _first_shot_clock > float(profile["shot_period"]) and timer < 30.0
		if fresh_aim:
			_first_shot_clock = 0.0
		_shoot_from_bone(fresh_aim and _active_target)
		if _active_target:
			_pose_aim()


## Choose the next behavior from the current state and available targets.
func _choose_action(target: Vector3, distance: float, alive: bool, clear: bool) -> void:
	_cue_if_idle()
	var heading := (target - global_position).slide(Vector3.UP)
	var facing := global_basis.z.dot(heading)
	match state:
		State.IDLE, State.WANDER:
			if distance >= 100.0:
				timer = 30.0
			elif not alive:
				timer = 20.0
			elif distance >= float(_ai["detect_range"]):
				timer = 10.0
			elif not clear or (distance >= 20.0 and facing <= 0.0):
				timer = 5.0
			else:
				_active_target = true
				_set_state(State.CHASE, int(_ai["walk"]), 20.0)
		State.CHASE:
			if not _active_target or not clear:
				_active_target = false
				_set_state(State.WANDER, int(_clip if clear else Clip.SEARCH_IDLE), 10.0 if clear else 20.0)
				return
			timer = 10.0
			if _draw() % 4 == 1 and facing > 0.0 and distance > 4.0 and not _wet \
					and absf(target.y - global_position.y) < 2.0 and _shot_lane(target):
				_set_state(State.FIRE, int(_ai["fire"]), 40.0)
			if distance < float(_ai["melee_range"]) and facing > heading.length() * 0.5:
				_set_state(State.MELEE, int(_ai["melee"]), 40.0)
		State.MELEE:
			if not _active_target or not alive or (distance <= float(_ai["melee_range"]) + 0.5 and not clear):
				_active_target = false
				_set_state(State.IDLE, int(_ai["idle"]), 20.0)
			elif distance <= float(_ai["melee_range"]) + 0.5:
				timer = 5.0
			else:
				_set_state(State.CHASE, int(_ai["walk"]), 20.0)
		State.HIT, State.TAUNT:
			_set_state(State.FIRE, int(_ai["fire"]), 10.0)
		State.FIRE:
			_set_state(State.CHASE if _active_target else State.WANDER, int(_ai["walk"]), 1.0 if _active_target else 20.0)


## Test the shot lane condition for the supplied state.
func _shot_lane(target: Vector3) -> bool:
	var ray := PhysicsRayQueryParameters3D.create(global_position, target, 4 | Combat.MASK_RECEIVERS, [get_rid()])
	ray.hit_back_faces = true
	var hit := get_world_3d().direct_space_state.intersect_ray(ray)
	return not hit.is_empty() and hit.collider == _target_player


## Return the aim offset from the current state.
func _aim_offset() -> Transform3D:
	var point := _target_center()
	point.y -= _distance(point - global_position) * (_barrel.y + _barrel.z) * 0.02
	return Math.aim_offset(_aim_endpoint(), _skeleton.to_local(point), 1.0)


## Perform the pose aim step for the Viggo clone.
func _pose_aim() -> void:
	var visible_bones := PackedInt32Array()
	for bone in _aim_chain:
		if absf(_skeleton.get_bone_global_pose(bone).basis.determinant()) > 0.000001:
			visible_bones.append(bone)
	# Some Viggo clips collapse source bone scales. Their authored pose is already invisible.
	_bend_bones(visible_bones, _aim_offset())


## Update the prop. Update visible, basis, and global transform.
func _update_prop() -> void:
	if _prop == null or _aim_chain.is_empty():
		return
	_prop.visible = health > 0 and absf(_skeleton.get_bone_global_pose(_bone).basis.determinant()) > 0.000001
	if not _prop.visible:
		return
	var gun := _anchor(_bone) * _grip
	gun.basis = gun.basis.scaled(Vector3.ONE * float(profile["scale"]))
	_prop.global_transform = gun


## Perform the shoot from bone step for the Viggo clone.
func _shoot_from_bone(aim: bool) -> void:
	if not is_instance_valid(_combat):
		return
	var pose := _skeleton.get_bone_global_pose(_bone)
	if absf(pose.basis.determinant()) <= 0.000001:
		return
	if aim:
		pose = _aim_offset() * pose
	var world_pose := _skeleton.global_transform * pose
	var gun := Transform3D(world_pose.basis.orthonormalized(), world_pose.origin) * _grip
	var direction := gun.basis.z
	for axis in 3:
		_spread_seed = (_spread_seed * 0x41c64e6d + 0x3039) & 0xffff
		direction[axis] += (1.0 - 2.0 * _spread_seed / 65536.0) * 0.01
	_combat.submit_enemy_shot(self, gun * _barrel, direction, 10.0, int(_ai["shot_damage"]), 0)
	_combat.play_enemy_fire(global_position, 240 + (_draw() & 31))


## Enter the requested state with its animation and duration.
func _set_state(next: State, clip: int, delay: float) -> void:
	if next == State.CORPSE:
		var deaths: Array = profile["death_clips"]
		super._set_state(next, int(deaths[_draw() & 1]), 240.0)
	else:
		super._set_state(next, clip, delay)


## Draw the Viggo clone from its current presentation state.
func _draw() -> int:
	_decision_seed = (_decision_seed * 0x343fd + 0x269ec3) & 0xffffffff
	return (_decision_seed >> 16) & 32767
