extends "res://scripts/combat/enemies/source_fauna.gd"
## B478 cloak, unarmed attack and the source aim chain.

## Animation roles in this skeleton’s source clip order.
enum Clip {
	WALK = 0,
	MELEE_AND_RECOVER = 1,
	IDLE = 7,
}

const ATTACK_RANGE := 30.0
const BODY_MASK := SIGHT_LAYER | REACH_LAYER

var _exposed := false
var _opacity := 0.0
var _materials: Array[StandardMaterial3D] = []
var _aim_chain: PackedInt32Array
var _decision_seed := 1
var _route_seed := 1


## Connect the active player to the chameleon and register its player-dependent behavior.
func bind_player(player: CollisionObject3D, combat: Combat, world_mask: int,
		resolve := Callable(), depth := Callable()) -> bool:
	if not super.bind_player(player, combat, world_mask, resolve, depth):
		return false
	for id: int in profile["aim_chain"]:
		var bone := _skeleton.find_bone("joint_%02d" % id)
		if bone < 0:
			return false
		_aim_chain.append(bone)
	for descendant in _model.find_children("*", "MeshInstance3D", true, false):
		var mesh := descendant as MeshInstance3D
		for index in mesh.mesh.get_surface_count():
			var source := mesh.get_active_material(index) as StandardMaterial3D
			if source == null:
				continue
			var material := source.duplicate() as StandardMaterial3D
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_ALWAYS
			mesh.set_surface_override_material(index, material)
			_materials.append(material)
	_decision_seed = abs(hash(source_id))
	_stride.goal = global_position
	_stride._smoothed = global_position
	_opacity = atan2(global_basis.z.z, global_basis.z.x)
	_set_state(State.IDLE, int(Clip.IDLE), 120.0 + _draw() % 30)
	_after_movement()
	return true


## Apply an incoming damage packet using the chameleon’s own damage rules.
func receive_damage(packet: Packet) -> void:
	if _ready_for_play and health > 0 and state != State.CORPSE:
		_exposed = true
	super.receive_damage(packet)


## Advance the chameleon through one update.
func _step() -> void:
	match state:
		State.IDLE, State.CHASE, State.FLEE, State.STRAFE: _exposed = false
		State.MELEE, State.FIRE: _exposed = true
	_opacity = lerpf(_opacity, 1.0 if _exposed else 0.0, 0.0625 if _exposed else 0.25)
	super._step()


## Advance the living. Update Y, velocity, and smoothed.
func _advance_living(events: int) -> void:
	var was_attacking := state == State.MELEE
	var target := _target_center()
	var center := global_transform * _body_center
	var distance := _distance(target - global_position)
	var alive := _target_player.health > 0
	if timer <= 0.0:
		_choose_action(target, center, distance, alive)
	timer -= 1.0
	match state:
		State.CHASE, State.FLEE:
			_set_state(state, int(Clip.WALK), timer)
			var move := (_stride.goal - global_position).slide(Vector3.UP).normalized()
			if not move.is_zero_approx():
				rotation.y = atan2(move.x, move.z)
			_stride.velocity = move * (0.45 if state == State.FLEE else float(_ai["speed"]))
		State.STRAFE:
			_stride._smoothed = _stride._smoothed.lerp(_stride.goal, 0.125)
			if _distance(_stride.goal - global_position) <= 0.25:
				_stride.velocity = Vector3.ZERO
			else:
				var direction := (_stride._smoothed - global_position).normalized().slide(Vector3.UP)
				_stride.velocity = (_stride.velocity + direction * 0.2) * 0.65
		_:
			_stride.velocity = Vector3.ZERO
	if was_attacking and state == State.MELEE and events & 1 and _active_target and alive:
		if _distance(target - center) < ATTACK_RANGE and _clear(center, target, BODY_MASK):
			_melee(target - center)
		elif not _wet:
			_cue(Cues.MELEE_MISS, center)


## Choose the next behavior from the current state and available targets.
func _choose_action(target: Vector3, center: Vector3, distance: float, alive: bool) -> void:
	_cue_if_idle()
	var visible := alive and _clear(center, target, SIGHT_LAYER)
	match state:
		State.IDLE, State.WANDER:
			var seen := visible and (distance < 20.0 or global_basis.z.dot(target - global_position) > 0.0)
			if distance >= 100.0:
				timer = 30.0
			elif not alive:
				timer = 20.0
			elif distance >= float(_ai["detect_range"]):
				timer = 10.0
			elif seen:
				_active_target = true
				_stride.goal = target
				_set_state(State.CHASE, int(Clip.WALK), 20.0)
			else:
				timer = 5.0
		State.CHASE:
			if not _active_target or not visible:
				_active_target = false
				_set_state(State.WANDER, int(Clip.WALK), 10.0)
			else:
				_stride.goal = target
				timer = 20.0 if _draw() % 10 == 1 else 10.0
				if distance < ATTACK_RANGE:
					_set_state(State.MELEE, int(Clip.MELEE_AND_RECOVER), 40.0)
		State.MELEE:
			_draw() # A native single-clip choice still consumes a draw.
			if not _active_target or not alive or (distance <= 30.5 and not visible):
				_active_target = false
				_set_state(State.IDLE, int(Clip.IDLE), 20.0)
			elif distance <= 30.5:
				_stride.goal = target
				timer = 5.0
			else:
				_set_state(State.CHASE, int(Clip.MELEE_AND_RECOVER), 20.0)
		State.HIT:
			if _draw() & 1:
				_try_sidestep(center, 5.0 if _draw() & 1 else -5.0)
			else:
				_set_state(State.CHASE, int(Clip.WALK), 10.0)
			var leave := bool(_draw() & 1) and health < 5
			if (_draw() & 3) == 1 or leave:
				_active_target = false
				_stride.goal = global_position + 2.0 * (global_position - _target_player.global_position)
				_set_state(State.FLEE, int(Clip.WALK), 30.0)
		State.STRAFE:
			_stride.goal = global_position + global_basis.z
			_stride._smoothed = _stride.goal
			_set_state(State.CHASE, int(Clip.MELEE_AND_RECOVER), 10.0)
		State.FLEE:
			_flee_end(center)


## Update goal and smoothed.
func _try_sidestep(center: Vector3, side: float) -> void:
	if _wet:
		return
	_draw()
	var clip: int = profile["strafe_left"] if side > 0.0 else profile["strafe_right"]
	var goal := center + global_basis.x * side
	_stride.goal = goal
	if not _clear(center, goal, BODY_MASK) or _clear(goal, goal - Vector3.UP * 3.0, BODY_MASK):
		_set_state(state, clip, 4.0)
	else:
		_stride._smoothed = goal
		_set_state(State.STRAFE, clip, 16.0)


## Update route seed and goal.
func _flee_end(center: Vector3) -> void:
	var player := _target_player.global_position
	var away := global_position - player
	if not _clear(center, player, SIGHT_LAYER):
		_set_state(State.IDLE, int(Clip.IDLE), 5.0)
	elif _distance(away) <= 50.0:
		_route_seed = (_route_seed * 0x41c64e6d + 0x3039) & 65535
		var angle := _route_seed * TAU / 65536.0
		var goal := global_position + (away.length() + 2.0) * away.normalized() \
			+ 10.0 * Vector3(sin(angle), 0.0, cos(angle))
		if _clear(center, goal, ROUTE_LAYER):
			_stride.goal = goal
		timer = 30.0
	else:
		_set_state(State.CHASE, int(Clip.WALK), 5.0)
	if _distance(_stride.goal - global_position) < 6.0:
		_set_state(State.IDLE, int(Clip.IDLE), 10.0)


## Advance the pose.
func _advance_pose(units: float, override_rate := -1.0) -> int:
	var events := super._advance_pose(units, override_rate)
	if _active_target and state != State.CORPSE:
		_aim_at_player()
	return events


## Perform the aim at player step for the chameleon.
func _aim_at_player() -> void:
	var bounds := _target_player.authored_damage_bounds
	var top := _bounds_center(bounds)
	if bounds.size() >= 6:
		top.y = bounds[3]
	var target := _target_player.rescue_pose() * top
	_bend_bones(_aim_chain, Math.aim_offset(_aim_endpoint(), to_local(target), 1.5))


## Update state that depends on the resolved movement and contact results.
func _after_movement() -> void:
	var opacity := int(timer * 8.5) if state == State.CORPSE and timer < 30.0 else int(_opacity * 240.0) + 15
	var alpha := float(opacity & 255) / 255.0
	for material in _materials:
		var color := material.albedo_color
		color.a = alpha
		material.albedo_color = color


## Draw the chameleon from its current presentation state.
func _draw() -> int:
	_decision_seed = (_decision_seed * 0x343fd + 0x269ec3) & 0xffffffff
	return (_decision_seed >> 16) & 32767
