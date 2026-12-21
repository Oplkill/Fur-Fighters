extends "res://scripts/combat/enemies/source_fauna.gd"
## F5BA direct-path behavior. Both pistol events use the source gun matrices.

## Animation roles in this skeleton’s source clip order.
enum Clip {
	STEP_NEAR_TARGET = 0,
	WALK = 1,
	FIRE_FORWARD_ORBIT = 4,
	FIRE_REVERSE_ORBIT = 5,
}

const BLEND_STEP := 0.1

var _guns: Array[Node3D] = []
var _weapon_bones: PackedInt32Array
var _arm_chains: Array[PackedInt32Array] = []
var _head_chain: PackedInt32Array
var _grip: Transform3D
var _hat_offset: Vector3
var _reverse := false
var _decision_seed := 1
var _route_seed := 1
var _animation_pose: Array[Transform3D] = []
var _outgoing_pose: Array[Transform3D] = []
var _head_endpoint: Vector3
var _outgoing_endpoint: Vector3
var _blend_weight := 1.0
var _outgoing_weight := 0.0
var _fade_materials: Array[StandardMaterial3D] = []
var _forced_point: PortPlacement
var _parent_target := false


## Connect the active player to the ordinary fox and register its player-dependent behavior.
func bind_player(player: CollisionObject3D, combat: Combat, world_mask: int,
		resolve := Callable(), depth := Callable()) -> bool:
	if not super.bind_player(player, combat, world_mask, resolve, depth) or _prop == null:
		return false
	for id: int in profile["weapon_bones"]:
		var bone := _skeleton.find_bone("joint_%02d" % id)
		if bone < 0:
			return false
		_weapon_bones.append(bone)
	for ids: Array in profile["arm_chains"]:
		var chain := _resolve_chain(ids)
		if chain.is_empty():
			return false
		_arm_chains.append(chain)
	_head_chain = _resolve_chain(profile["head_chain"])
	if _head_chain.is_empty() or _weapon_bones.size() != 2 or _arm_chains.size() != 2:
		return false
	if source_flags & 4:
		_forced_point = resolve.call(parent_id) as PortPlacement if resolve.is_valid() else null
		if _forced_point == null or _forced_point.actor_type != 0xdf05:
			return false
	var other := _prop.duplicate() as Node3D
	other.name = "LeftWeapon"
	add_child(other)
	_guns.assign([_prop, other])
	_grip = Transform3D(Math.procedural_basis(Math.vector(profile["weapon_angles"])), Math.vector(profile["grip"]))
	_hat_offset = Math.vector(profile["hat_offset"])
	_decision_seed = abs(hash(source_id))
	_route_seed = _decision_seed & 0xffff
	_stride.goal = global_transform * Vector3(0, 0, 2)
	_stride._smoothed = _stride.goal
	_set_state(State.IDLE, int(_ai["idle"]), 120.0 + _draw() % 30)
	_advance_pose(0.0)
	_update_prop()
	return true


## Begin forced route. Return whether the request succeeded. Return [code]false[/code] when the
## forced point reference is unavailable.
func begin_forced_route() -> bool:
	if not is_instance_valid(_forced_point):
		return false
	if _ready_for_play and health > 0:
		_active_target = false
		_parent_target = true
		_stride.goal = _forced_point.global_position
		_set_state(State.PATROL, int(_ai["walk"]), 1.0)
	return true


## Enter the departure phase and initialize its timing.
func begin_departure(goal: Vector3) -> void:
	super.begin_departure(goal)
	_stride.goal = goal
	_outgoing_pose.clear()
	_outgoing_weight = 0.0
	_blend_weight = 1.0


## Apply an incoming damage packet using the ordinary fox’s own damage rules.
func receive_damage(packet: Packet) -> void:
	super.receive_damage(packet)
	if _active_target and state == State.HIT:
		_parent_target = false


## Resolve the chain.
func _resolve_chain(ids: Array) -> PackedInt32Array:
	var chain := PackedInt32Array()
	for id: int in ids:
		var bone := _skeleton.find_bone("joint_%02d" % id)
		if bone < 0:
			return PackedInt32Array()
		chain.append(bone)
	return chain


## Advance the living. Update goal and locomotion rate.
func _advance_living(events: int) -> void:
	var target := _target_center()
	var center := global_transform * _body_center
	if state == State.FIRE and not _active_target:
		_set_state(State.IDLE, int(_ai["idle"]), 10.0)
	elif state in [State.CHASE, State.FLEE, State.FIRE]:
		if _marching:
			_stride.goal = _departure
		var facing := _facing(center, target)
		var firing := _fires(facing) if state == State.FIRE else _distance(_stride.goal - global_position) <= 40.0
		if firing:
			for hand in 2:
				if events & (1 << hand):
					_shoot_hand(hand)
		else:
			_set_state(state, int(Clip.FIRE_FORWARD_ORBIT if state == State.FIRE else Clip.STEP_NEAR_TARGET), timer)
	var parent_route := _parent_target and state in [State.PATROL, State.WANDER]
	var advancing := parent_route or state in [State.CHASE, State.FIRE, State.FLEE]
	var speed := (0.3 if state == State.FLEE else float(_ai["speed"])) if advancing else 0.0
	var damping := 1.0 if state == State.FLEE else (0.95 if advancing else 0.65)
	if parent_route:
		var approach := _distance(global_position - _stride.goal) - 3.0
		var near := approach <= 8.0
		speed *= approach * 0.125 if near else 1.0
		_set_state(state, int(Clip.STEP_NEAR_TARGET if near else int(_ai["walk"])), timer)
	var turn := _stride.steer(global_transform, speed, damping)
	if advancing:
		rotate_y(-turn)
		_locomotion_rate = (3.0 if parent_route else 2.0) * _distance(Vector3(_stride.velocity.x, velocity.y / 30.0, _stride.velocity.z))
	timer -= 1.0
	if timer <= 0.0:
		_choose_action(target, center)


## Choose the next behavior from the current state and available targets.
func _choose_action(target: Vector3, center: Vector3) -> void:
	_cue_if_idle()
	var alive := _target_player.health > 0
	var visible_target := alive and _clear(center, target, SIGHT_LAYER)
	var distance := _distance(target - global_position)
	match state:
		State.IDLE, State.WANDER:
			if distance >= 100.0:
				timer = 30.0
			elif not alive:
				timer = 20.0
			elif distance >= float(_ai["detect_range"]):
				timer = 10.0
			elif not visible_target or (distance >= 20.0 and global_basis.z.slide(Vector3.UP).dot(target - global_position) <= 0.0):
				timer = 5.0
			else:
				_parent_target = false
				_active_target = true
				_stride.goal = target
				_stride._smoothed = target
				_set_state(State.CHASE, int(Clip.STEP_NEAR_TARGET), 20.0)
		State.PATROL:
			if not is_instance_valid(_forced_point):
				_parent_target = false
				_set_state(State.WANDER, _clip, 30.0)
			elif _distance(center - _stride.goal) < 8.0:
				_set_state(State.WANDER, _clip, 20.0)
			else:
				_stride.goal = _forced_point.global_position
				timer = 20.0 + _draw() % 10
				if visible_target and distance < float(_ai["detect_range"]) and _facing(center, target) > 0.0:
					_parent_target = false
					_active_target = true
					_stride.goal = target
					_set_state(State.CHASE, _clip, 20.0)
		State.CHASE:
			_marching = false
			if not _active_target or not visible_target:
				_active_target = false
				_set_state(State.WANDER, int(Clip.STEP_NEAR_TARGET), 10.0)
			else:
				_stride.goal = target
				var delay := 20.0 if _draw() % 10 == 1 else 5.0
				var walk := _draw() & 1
				if distance < 15.0:
					_reverse = bool(_draw() & 1)
					_set_state(State.FIRE, int(Clip.FIRE_REVERSE_ORBIT if _reverse else Clip.FIRE_FORWARD_ORBIT), 10.0)
				else:
					_set_state(State.CHASE, walk, delay)
		State.FIRE:
			if not _active_target or not alive:
				_active_target = false
				_set_state(State.WANDER, int(Clip.STEP_NEAR_TARGET), 20.0)
			else:
				var facing := _facing(center, target)
				var clip := Clip.WALK if absf(facing) >= 0.4 else (Clip.FIRE_FORWARD_ORBIT if _reverse else Clip.FIRE_REVERSE_ORBIT)
				var angle := float(-_age if _reverse else _age) * 0.05
				_stride.goal = _orbit_goal(center, target + Vector3(sin(angle), 0.0, cos(angle)) * 15.0)
				_set_state(State.CHASE if _distance(target - center) > 20.0 else State.FIRE, int(clip), 5.0)
		State.HIT:
			_set_state(State.FIRE, int(Clip.FIRE_FORWARD_ORBIT), 10.0)
			if (_draw() & 1) and health < 5:
				_active_target = false
				_stride.goal = global_position + 2.0 * (global_position - _target_player.global_position)
				_set_state(State.FLEE, int(Clip.STEP_NEAR_TARGET), 30.0)
		State.FLEE:
			_flee_end(center, visible_target)
		State.TAUNT:
			_set_state(State.FIRE, int(Clip.FIRE_FORWARD_ORBIT), 10.0)


## Update active target and goal.
func _flee_end(center: Vector3, visible_target: bool) -> void:
	var away := global_position - _target_player.global_position
	if not visible_target:
		_active_target = false
		_set_state(State.IDLE, int(_ai["idle"]), 5.0)
	elif _distance(away) <= 50.0:
		var angle := _draw_route() * TAU / 65536.0
		var goal := global_position + (away.length() + 2.0) * away.normalized() \
			+ 10.0 * Vector3(sin(angle), 0, cos(angle))
		if _clear(center, goal, ROUTE_LAYER):
			_stride.goal = goal
		timer = 30.0
	else:
		_set_state(State.CHASE, int(Clip.STEP_NEAR_TARGET), 5.0)
	if _distance(_stride.goal - global_position) < 6.0:
		_set_state(State.IDLE, int(_ai["idle"]), 10.0)


## Return the orbit goal for the supplied arguments.
func _orbit_goal(center: Vector3, goal: Vector3) -> Vector3:
	var query := PhysicsRayQueryParameters3D.create(center, goal, ROUTE_LAYER)
	query.hit_back_faces = true
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return goal
	var normal: Vector3 = hit.normal
	var body := hit.collider as CollisionObject3D
	var owner := body.shape_find_owner(int(hit.shape))
	var shape := body.shape_owner_get_shape(owner, 0) as ConcavePolygonShape3D
	if shape != null and int(hit.face_index) >= 0:
		var faces := shape.get_faces()
		var point := int(hit.face_index) * 3
		if point + 2 < faces.size():
			var axes := body.global_basis * body.shape_owner_get_transform(owner).basis
			# Original route clipping uses face winding even for backface hits.
			normal = (axes * (faces[point + 1] - faces[point])).cross(axes * (faces[point + 2] - faces[point])).normalized()
	return Vector3(hit.position) + normal * 0.5


## Return the facing using the actor’s current pose.
func _facing(center: Vector3, target: Vector3) -> float:
	return (target - center).normalized().dot(global_basis.z)


## Report whether the fires condition is satisfied.
static func _fires(facing: float) -> bool:
	return (facing > -0.2 and facing < 0.2) or facing > 0.8


## Enter the requested state with its animation and duration.
func _set_state(next: State, animation: int, delay: float) -> void:
	state = next
	timer = delay
	if _clip == animation or animation < 0 or animation >= _clips.size():
		return
	if not _animation_pose.is_empty():
		if _outgoing_weight <= _blend_weight:
			_outgoing_pose = _animation_pose.duplicate()
			_outgoing_endpoint = _head_endpoint
			_outgoing_weight = _blend_weight
		_blend_weight = 0.0
	_clip = animation
	_sample = 0.0


## Advance the pose. Update blend weight, outgoing weight, and head endpoint.
func _advance_pose(units: float, override_rate := -1.0) -> int:
	var events := super._advance_pose(units, override_rate)
	if _guns.is_empty():
		return events
	_blend_weight = minf(1.0, _blend_weight + BLEND_STEP * units)
	_outgoing_weight = maxf(0.0, _outgoing_weight - BLEND_STEP * units)
	_head_endpoint = _aim_endpoint()
	var amount := _outgoing_weight / (_outgoing_weight + _blend_weight)
	_animation_pose.resize(_skeleton.get_bone_count())
	for bone in _animation_pose.size():
		var pose := _skeleton.get_bone_pose(bone)
		_animation_pose[bone] = pose
		if amount > 0.0:
			_skeleton.set_bone_pose(bone, pose.interpolate_with(_outgoing_pose[bone], amount))
	return events


## Return the arm rotation for the supplied arguments.
func _arm_rotation(hand: int, target: Vector3) -> Transform3D:
	var pivot := _skeleton.get_bone_global_pose(_arm_chains[hand][0]).origin
	var bone := _skeleton.get_bone_global_pose(_weapon_bones[hand]).basis.orthonormalized()
	# The aiming frame's forward axis is the source weapon bone's end minus start.
	var axes := Basis(-bone.x, bone.z, bone.y)
	var direction := axes.transposed() * (_skeleton.to_local(target) - pivot)
	var pitch := Math.native_angle(atan2(direction.y, Vector2(direction.x, direction.z).length()))
	var yaw := -Math.native_angle(atan2(direction.x, direction.z))
	var rotate := axes * Math.procedural_basis(Vector3(pitch, yaw, 0.0)) * axes.transposed()
	return Transform3D(rotate, pivot - rotate * pivot)


## Resolve the gun attachment pose from the active model.
func _gun_pose(hand: int, offset := Transform3D.IDENTITY) -> Transform3D:
	var pose := _skeleton.global_transform * offset * _skeleton.get_bone_global_pose(_weapon_bones[hand])
	return Transform3D(pose.basis.orthonormalized(), pose.origin) * _grip


## Perform the shoot hand step for the ordinary fox.
func _shoot_hand(hand: int) -> void:
	if not is_instance_valid(_combat):
		return
	var offset := _arm_rotation(hand, _target_player.global_position) if state == State.FIRE else Transform3D.IDENTITY
	var muzzle := _gun_pose(hand, offset)
	var direction := muzzle.basis.z
	for axis in 3:
		direction[axis] += (1.0 - 2.0 * _draw_route() / 65536.0) * 0.01
	_combat.submit_enemy_shot(self, muzzle.origin, direction, 10.0, int(_ai["shot_damage"]), 0)
	_combat.play_enemy_fire(global_position)


## Update the prop. Update Y and global transform.
func _update_prop() -> void:
	if _guns.is_empty():
		return
	if not _animation_pose.is_empty():
		var amount := _outgoing_weight / (_outgoing_weight + _blend_weight)
		for bone in _animation_pose.size():
			var original := _animation_pose[bone]
			_skeleton.set_bone_pose(bone, original.interpolate_with(_outgoing_pose[bone], amount) if amount > 0.0 else original)
		if _active_target or (_parent_target and is_instance_valid(_forced_point)):
			if state == State.FIRE and _active_target:
				var target := _target_center()
				for hand in 2:
					_bend_bones(_arm_chains[hand], _arm_rotation(hand, target))
			var bounds := _target_player.authored_damage_bounds
			var top := _bounds_center(bounds)
			top.y = bounds[3]
			var endpoint := _head_endpoint.lerp(_outgoing_endpoint, amount)
			var world_target := _target_player.rescue_pose() * top if _active_target else _forced_point.global_position
			var head := _skeleton.to_local(world_target)
			_bend_bones(_head_chain, Math.aim_offset(endpoint, head, 1.0))
	for hand in 2:
		_guns[hand].visible = health > 0
		_guns[hand].global_transform = _gun_pose(hand)
	if _hat != null and _hat_bone >= 0:
		_hat.global_transform = _anchor(_hat_bone) * Transform3D(Basis.IDENTITY, _hat_offset)


## Update state that depends on the resolved movement and contact results.
func _after_movement() -> void:
	if state != State.CORPSE or timer >= 30.0:
		return
	if _fade_materials.is_empty():
		for node in _model.find_children("*", "MeshInstance3D", true, false):
			var mesh := node as MeshInstance3D
			for surface in mesh.mesh.get_surface_count():
				var current := mesh.get_active_material(surface) as StandardMaterial3D
				if current == null:
					continue
				var material := current.duplicate() as StandardMaterial3D
				material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_ALWAYS
				mesh.set_surface_override_material(surface, material)
				_fade_materials.append(material)
	var alpha := floorf(maxf(timer, 0.0) * 8.5) / 255.0
	for material in _fade_materials:
		var color := material.albedo_color
		color.a = alpha
		material.albedo_color = color


## Draw the ordinary fox from its current presentation state.
func _draw() -> int:
	_decision_seed = (_decision_seed * 0x343fd + 0x269ec3) & 0xffffffff
	return (_decision_seed >> 16) & 32767


## Draw the route.
func _draw_route() -> int:
	_route_seed = (_route_seed * 0x41c64e6d + 0x3039) & 0xffff
	return _route_seed
