extends PortOrdinaryBear
## Authored cage, paired melee and Funhouse actors extend the shared skinned body.

## Dedicated animation choices for the guardian skeleton variants.
enum UnfluffableClip { MOVE_AND_MELEE = 1, FIRE = 2 }
enum OdebahClip { MELEE = 4, ALTERNATE_MELEE = 5 }
enum OddfeltClip { THROW_HAT = 7, CATCH_HAT = 11 }
enum UberClip { GUARDED_HIT_REACTION = 12 }

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const Hat := preload("res://scripts/secret_island/oddfelt_hat.gd")
const UnfluffablesAim := preload("res://scripts/secret_island/unfluffables_aim.gd")
const UnfluffablesData := "res://generated/final_l3_story/unfluffables_aim.json"
const UberBearData := "res://generated/final_l3_story/uber_bear_aim.json"
const EnemyCues := preload("res://scripts/combat/enemy_cues.gd")
const ODDFELT := 0x767e
const ODEBAH := 0x7dd2
const UBER := 0xb9e8
const ARR := 0xa1be
const GRR := 0x83d1
const UNFLUFFABLES := 0xbba8

## Reports that the actor associated with a source placement has retired.
signal source_retired(id: StringName, pose: Transform3D)

var _source: PortPlacement
var _waypoint: Node3D
var _script_goal := Vector3.ZERO
var _script_speed := Vector3.ZERO
var _source_guarded := false
var _script_walk := false
var _awake := true
var _retired := false
var _rng := 1
var _hat_in_flight: Hat
var _hat_armed := true
var _hat_on_hand := false
var _catching := false
var _catch_units := 0.0
var _offhand: Node3D
var _unfluff_aim: UnfluffablesAim
var _fire_motion: Patrol
var _fire_clock := 0.0
var _pre_fire_basis: Basis
var _route_seed := 1
var _uber_aim_chain: PackedInt32Array
var _uber_pivots: Array
var _uber_fire_elapsed := 0
var _uber_fire_credit := 0.0
var _uber_grip: Transform3D


## Bind the source. Return whether the request succeeded. Return [code]false[/code] when [code]not
## bind_player(player, player.combat, Combat.MASK_WORLD)[/code].
func bind_source(actor: PortPlacement, waypoint: Node3D, player: PortCampaignPlayer,
		depth := Callable()) -> bool:
	_source = actor
	_waypoint = waypoint
	_source_guarded = actor_type in [ODDFELT, ODEBAH, UBER]
	_awake = not (actor_type in [ARR, GRR] and actor.flags & 1)
	if not bind_player(player, player.combat, Combat.MASK_WORLD):
		return false
	if actor_type in [ARR, GRR]:
		_set_state(State.IDLE, int(profile.initial_clip), 15.0)
	if actor_type == ODEBAH and _prop != null:
		_prop.hide()
	if actor_type == UNFLUFFABLES:
		_unfluff_aim = UnfluffablesAim.new()
		if _prop == null or not _unfluff_aim.bind(_skeleton, profile, _read(UnfluffablesData)):
			return false
		_offhand = _prop.duplicate() as Node3D
		_offhand.name = "LeftWeapon"
		add_child(_offhand)
	elif actor_type == UBER and not _bind_uber_aim():
		return false
	if actor_type in [UNFLUFFABLES, UBER]:
		_fire_motion = Patrol.new()
		_fire_motion.goal = global_transform * Vector3(0, 0, 2)
		_fire_motion._smoothed = _fire_motion.goal
		_route_seed = abs(hash(source_id)) & 0xffff
		_water_depth = depth
		_update_prop()
	visible = _awake
	collision_layer = Combat.MASK_RECEIVERS if _awake else 0
	retired.connect(func(id: StringName, _parent: StringName) -> void: source_retired.emit(id, global_transform))
	return true


## Bind the uber aim. Return whether the request succeeded. Return [code]false[/code] when [code]bone
## < 0[/code].
func _bind_uber_aim() -> bool:
	var data := _read(UberBearData)
	if _prop == null or _bone < 0 or data.get("format") != "prototype.uber_bear_aim.v1" or data.get("source_id") != String(source_id):
		return false
	_uber_pivots = data["endpoints"][str(int(profile["aim_bone"]))]
	if _uber_pivots.size() != _clips.size() or data["clip_rates"].size() != _clips.size():
		return false
	for id: int in profile["aim_chain"]:
		var bone := _skeleton.find_bone("joint_%02d" % id)
		if bone < 0:
			return false
		_uber_aim_chain.append(bone)
	_rates = data["clip_rates"]
	_uber_grip = Transform3D(Math.procedural_basis(Math.vector(profile["weapon_angles"])), Vector3.ZERO)
	return true


## Route an incoming message to the guardian bear.
func receive(message: int) -> void:
	if _retired:
		return
	match message:
		6:
			if _source_guarded or _script_walk:
				_source_guarded = false
				_script_walk = false
				_active_target = true
				_set_state(State.CHASE, _walk_clip(), 20.0)
		17:
			if actor_type in [ARR, GRR]:
				_awake = true
				show()
				collision_layer = Combat.MASK_RECEIVERS
			elif state != State.CORPSE and _waypoint != null:
				_script_walk = true
				_script_goal = _waypoint.global_position
				_set_state(State.CHASE, _walk_clip(), 20.0)
		18:
			_retired = true
			source_retired.emit(source_id, global_transform)
			collision_layer = 0
			collision_mask = 0
			hide()
			set_physics_process(false)
			if is_instance_valid(_hat_in_flight):
				_hat_in_flight.queue_free()


## Run the guardian bear update on the physics clock.
func _physics_process(delta: float) -> void:
	if not _awake or _retired:
		return
	if state != State.CORPSE and MeleeStatus.blocks_control(self):
		_update_prop()
		return
	var units := delta * 30.0
	if _script_walk:
		_advance_script_walk(delta)
	elif _catching:
		_advance_catch(units)
	elif _source_guarded and state not in [State.TAUNT, State.CORPSE]:
		_advance_pose(units)
		_update_prop()
	else:
		super._physics_process(delta)
	_source.global_transform = global_transform


## Advance the script walk. Update Y and script speed.
func _advance_script_walk(delta: float) -> void:
	var toward := _script_goal - global_position
	toward.y = 0.0
	var distance := Motion.approximate_distance(toward)
	var speed := minf(distance * 0.075, float(profile.get("chase_speed", _ai.speed)))
	var goal := toward * (speed / distance) if distance > 0.000001 else Vector3.ZERO
	_script_speed = _script_speed * 0.65 + (goal - _script_speed).limit_length(0.06)
	if toward.length_squared() > 0.0625:
		var heading := global_basis.z
		var yaw := atan2(heading.x, heading.z)
		var target := atan2(toward.x, toward.z)
		yaw += clampf(wrapf(target - yaw, -PI, PI), -0.35, 0.35)
		global_basis = Motion.facing(Vector3(sin(yaw), 0, cos(yaw)), Vector3.UP, global_basis)
	_move_with_velocity(delta, _script_speed * 30.0)
	_advance_pose(delta * 30.0, Motion.approximate_distance(_script_speed) * 1.5)
	_update_prop()


## Evaluate the current context and choose the next behavior or state transition.
func _decide(distance: float, alive: bool, visible_target: bool) -> void:
	if _source_guarded:
		_set_state(State.IDLE, int(_ai.idle), 20.0)
		return
	if _unfluff_aim != null and state == State.FIRE:
		_unfluff_fire_end()
		return
	if not alive or not visible_target:
		super._decide(distance, alive, visible_target)
		return
	_active_target = true
	if state == State.MELEE and actor_type == ODEBAH and distance <= float(_ai.melee_range) + 0.5:
		_set_odebah_attack()
	elif actor_type in [ODDFELT, ODEBAH, UBER, ARR, GRR] and distance < float(_ai.melee_range):
		if actor_type == ODEBAH:
			_set_odebah_attack()
		else:
			var options: Array = profile.get("melee_clips", [_ai.melee])
			_set_state(State.MELEE, int(options[_random() % options.size()]), 40.0)
	elif actor_type == UNFLUFFABLES and distance <= 30.0:
		_set_state(State.MELEE, int(UnfluffableClip.MOVE_AND_MELEE), 20.0)
	elif actor_type == UBER and distance > 3.0 and distance < 30.0:
		_set_state(State.FIRE, int(_ai.fire), 10.0)
	elif actor_type == ODDFELT and state != State.FIRE and _hat_armed and distance < 80.0 and _random() % 4 == 0:
		_set_state(State.FIRE, int(OddfeltClip.THROW_HAT), 20.0)
	elif actor_type == UNFLUFFABLES and distance > 4.0 and _random() % 4 == 0:
		_set_state(State.FIRE, int(UnfluffableClip.FIRE), 10.0)
	elif state == State.FIRE and actor_type == ODDFELT and not _animation_finished():
		timer = 4.0
	else:
		_set_state(State.CHASE, _walk_clip(), 10.0)


## Report whether the animation finished condition is satisfied.
func _animation_finished() -> bool:
	var frames: Array = _clips[_clip]["samples"]
	return frames.is_empty() or _sample >= frames.size() - 1


## Set the odebah attack.
func _set_odebah_attack() -> void:
	_set_state(State.MELEE, int(OdebahClip.ALTERNATE_MELEE if _random() & 1 else OdebahClip.MELEE), 40.0)
	_sample = 0.0


## Return the walk clip from the current state.
func _walk_clip() -> int:
	return int(profile.get("walk_fast", _ai.walk))


## Advance the pose. Update pre fire basis and hat on hand.
func _advance_pose(units: float, override_rate := -1.0) -> int:
	var events := super._advance_pose(units, override_rate)
	if _fire_motion != null:
		_pre_fire_basis = global_basis
	if _unfluff_aim != null:
		_unfluff_aim.set_sample(_clip, _sample, bool(_clips[_clip]["loop"]))
		if _active_target:
			var target := _unfluff_target(false)
			if state == State.FIRE and events & 3 and not camera_paused:
				for gun in _unfluff_aim.shot_poses(events & 3, target):
					_emit_guardian_shot(gun, _unfluff_aim.barrel)
			_unfluff_aim.pose_for_render(target, _unfluff_target(true), state == State.FIRE)
		if state == State.FIRE:
			events &= ~CLIP_END
	if not _uber_aim_chain.is_empty():
		_advance_uber_fire(units)
		if state == State.FIRE:
			events &= ~CLIP_END
	if actor_type == ODDFELT and state == State.FIRE and events & 2 and _hat_armed:
		_hat_on_hand = true
	return events


## Update hat in flight, hat armed, and hat on hand.
func _shoot() -> void:
	if actor_type == ODDFELT:
		if _hat_armed and _hat_on_hand and not _catching:
			var thrown := Hat.new()
			add_child(thrown)
			if thrown.bind(self, _player as PortCampaignPlayer, _anchor(int(profile.hat_bone))):
				_hat_in_flight = thrown
				_hat_armed = false
				_hat_on_hand = false
			else:
				thrown.queue_free()
		return


## Advance the uber fire. Update uber fire credit and uber fire elapsed.
func _advance_uber_fire(units: float) -> void:
	_uber_fire_credit += units
	var ticks := int(_uber_fire_credit)
	_uber_fire_credit -= ticks
	if camera_paused:
		return
	var in_fire := state == State.FIRE
	var offset := _uber_aim_offset() if in_fire and _active_target else Transform3D.IDENTITY
	for i in ticks:
		_uber_fire_elapsed += 1
		if in_fire and _uber_fire_elapsed > int(profile["shot_period"]) and timer < 30.0:
			_uber_fire_elapsed = 0
			var muzzle := _skeleton.global_transform * offset * _skeleton.get_bone_global_pose(_bone)
			var gun := Transform3D(muzzle.basis.orthonormalized(), muzzle.origin) * _uber_grip
			_emit_guardian_shot(gun, Math.vector(profile["barrel"]))
	if in_fire and _active_target:
		UnfluffablesAim.bend_chain(_skeleton, _uber_aim_chain, offset)


## Return the uber aim offset from the current state.
func _uber_aim_offset() -> Transform3D:
	var target := _unfluff_target(false)
	target.y -= _distance(target - global_position) * float(profile["barrel"][1]) * 0.15
	var pivot := UnfluffablesAim.interpolate_endpoint(_uber_pivots[_clip], _sample, bool(_clips[_clip]["loop"]))
	return Math.aim_offset(pivot, _skeleton.to_local(target), 1.0)


## Update the prop. Update visible and global transform.
func _update_prop() -> void:
	super._update_prop()
	if actor_type == ODEBAH and _prop != null:
		_prop.hide()
	if actor_type == ODDFELT and _hat != null:
		_hat.visible = _hat_in_flight == null or _hat_on_hand
		if _hat_on_hand:
			_hat.global_transform = _anchor(int(profile.hat_bone)) * Transform3D(
				Motion.rotation(Math.vector(profile.hat_angles)), Math.vector(profile.hat_offset))
	if _prop != null:
		_prop.visible = health > 0 and actor_type != ODEBAH
	if _offhand != null:
		_offhand.visible = health > 0
		_offhand.global_transform = _unfluff_aim.gun(1)
		_prop.global_transform = _unfluff_aim.gun(0)


## Enter the requested state with its animation and duration.
func _set_state(next: State, animation: int, delay: float) -> void:
	if _fire_motion != null and state != State.FIRE and next == State.FIRE:
		_fire_motion.goal = _unfluff_target(false)
		_fire_motion._smoothed = _fire_motion.goal
	super._set_state(next, animation, delay)


## Update velocity and fire clock.
func _move(delta: float, at: Vector3, visible_target: bool) -> void:
	if _fire_motion == null or state != State.FIRE:
		super._move(delta, at, visible_target)
		if _fire_motion != null:
			_fire_motion.velocity = velocity.slide(Vector3.UP) / 30.0
			_fire_clock = 0.0
		return
	global_basis = _pre_fire_basis
	_fire_clock += delta * 30.0
	var ticks := int(_fire_clock)
	_fire_clock -= ticks
	var wet := _water_depth.is_valid() and float(_water_depth.call(to_global(Vector3.UP * 2.0))) > 0.0
	var speed: float = 0.0 if actor_type == UBER else (profile["wet_fire_speed"] if wet else profile["fire_speed"])
	var damping := 0.4 if actor_type == UBER else 0.95
	for tick in ticks:
		rotate_y(-_fire_motion.steer(global_transform, speed, damping))
	_move_with_velocity(delta, _fire_motion.velocity * 30.0)


## Return the unfluff target for the supplied arguments.
func _unfluff_target(head: bool) -> Vector3:
	var player := _player as PortCampaignPlayer
	var bounds := player.authored_damage_bounds
	var y: float = bounds[3] if head else (bounds[2] + bounds[3]) * 0.5
	return player.rescue_pose() * Vector3((bounds[0] + bounds[1]) * 0.5, y, (bounds[4] + bounds[5]) * 0.5)


## Update hit back faces, X, and Z.
func _unfluff_fire_end() -> void:
	if not _active_target:
		_set_state(State.WANDER, int(UnfluffableClip.MOVE_AND_MELEE), 20.0)
		return
	var target := _unfluff_target(false)
	if _distance(target - global_position) > 4.099999904632568:
		var query := PhysicsRayQueryParameters3D.create(to_global(Vector3.UP * 4.0), target, 1 << 15, [get_rid()])
		query.hit_back_faces = true
		if not get_world_3d().direct_space_state.intersect_ray(query).is_empty():
			_set_state(State.CHASE, int(UnfluffableClip.MOVE_AND_MELEE), 10.0)
			return
		if _random() % 4 == 0:
			_set_state(State.CHASE, int(UnfluffableClip.MOVE_AND_MELEE), 1.0)
			return
	_fire_motion.goal.x = target.x + _unfluff_jitter()
	_fire_motion.goal.z = target.z + _unfluff_jitter()
	timer = 10.0


## Emit a guardian shot.
func _emit_guardian_shot(gun: Transform3D, barrel: Vector3) -> void:
	if _combat == null:
		return
	var direction := gun.basis.z
	for axis in 3:
		direction[axis] += _unfluff_jitter() * 0.01
	_combat.submit_enemy_shot(self, gun * barrel, direction, 10.0, int(_ai.shot_damage), 0)
	_combat.play_enemy_fire(global_position, 240 + (_random() & 31))


## Perform the melee step for the guardian bear.
func _melee(toward: Vector3) -> void:
	if actor_type == UBER and _combat != null:
		_combat.play_enemy_cue(actor_type, EnemyCues.MELEE_HIT, to_global(Vector3.UP * 4.0))
	super._melee(toward)


## Return the unfluff jitter from the current state.
func _unfluff_jitter() -> float:
	_route_seed = (_route_seed * 0x41c64e6d + 0x3039) & 0xffff
	return 1.0 - 2.0 * _route_seed / 65536.0


## Apply an incoming damage packet using the guardian bear’s own damage rules.
func receive_damage(packet: PortDamagePacket) -> void:
	if not _awake or _retired:
		return
	if _source_guarded and state == State.IDLE and packet.amount > 0:
		if actor_type == UBER:
			_set_state(State.TAUNT, int(UberClip.GUARDED_HIT_REACTION), 20.0)
		return
	super.receive_damage(packet)


## Enter the death state and perform the actor’s retirement bookkeeping.
func _die(from_player: bool, behind: bool, category: int) -> void:
	_script_walk = false
	_catching = false
	super._die(from_player, behind, category)
	timer = 120.0


## Return the drop actor flags from the current state.
func _drop_actor_flags() -> int:
	var flags := super._drop_actor_flags()
	# Removing the flying child during a catch precedes the native rearm at catch end.
	return flags & ~0x10 if actor_type == ODDFELT and not _hat_armed else flags


## Start the hat catch. Return whether the request succeeded. Return [code]false[/code] when
## [code]state == State.CORPSE or _retired[/code].
func start_hat_catch() -> bool:
	if state == State.CORPSE or _retired:
		return false
	_catching = true
	_catch_units = 40.0
	_set_state(State.TAUNT, int(OddfeltClip.CATCH_HAT), 40.0)
	return true


## Delegate the request to [code]_anchor()[/code] and return its result.
func hat_hand() -> Vector3:
	return _anchor(int(profile.hat_bone)).origin


## Advance the catch. Update hat in flight, hat on hand, and catch units.
func _advance_catch(units: float) -> void:
	var events := _advance_pose(units)
	if events & 1 and is_instance_valid(_hat_in_flight):
		_hat_in_flight.queue_free()
		_hat_in_flight = null
		_hat_on_hand = true
	if events & 2:
		_hat_on_hand = false
	_catch_units -= units
	if _catch_units <= 0.0 or events & CLIP_END:
		if is_instance_valid(_hat_in_flight):
			_hat_in_flight.queue_free()
		_hat_in_flight = null
		_hat_on_hand = false
		_hat_armed = true
		_catching = false
		_set_state(State.CHASE if _active_target else State.IDLE, _walk_clip() if _active_target else int(_ai.idle), 20.0)
	_update_prop()


## Advance the controller’s random sequence and return the resulting sample.
func _random() -> int:
	_rng = (214013 * _rng + 2531011) & 0xffffffff
	return (_rng >> 16) & 32767
