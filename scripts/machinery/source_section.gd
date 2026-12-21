extends PortSectionMotion
## Live editable polygon owners driven by retained source APOS fields.

const SourcePose := preload("res://scripts/cinematics/cinematic_motion.gd")
const DIAL := 0xe890
const AIM := 0x6cc5
const LINK := 0x461b
const TETHER := 0x2e56
const EXHIBIT := 0x6fe9
const LINE_SPHERE := 0x5628
const PUSH_SLIDER := 0xf82e
const ANALOG_SLIDE := 0x40a1
const TRACKING_SLIDE := 0x88e4
const WEIGHTED_SWITCH := 0x5d70
const PUSH_HINGE := 0x616c
const FREE_CRATE := 0x3ee6
const TILTING_SUPPORT := 0x8867
const CONTACT_BODIES := [PUSH_SLIDER, PUSH_HINGE, FREE_CRATE, TILTING_SUPPORT]
const TRACK_TREAD := 0x0d01
const SCRIPTED_HULL := 0x9871
const GROUND_VEHICLE := 0x56e4
const HELD_SWITCH := 0xa8c9
const SOURCE_PI := 3.1415927410125732
const SOURCE_TAU := 2.0 * SOURCE_PI
const TICKS_PER_SECOND := 30.0

## Authored selectors sent by the slider when crossing the target window.
enum SliderPosition { UNSET = -1, BEFORE_TARGET = 0, ON_TARGET = 1, PAST_TARGET = 2 }

## Named crate mode values used by the source section.
enum CrateMode { ATTACHED, FREE, FROZEN }

## Contact radius used by the source section.
@export var contact_radius := 0.0

var _source: PortPlacement
var _reference: Node3D
var _target: PortCampaignPlayer
var _world_send: Callable
var _enabled := true
var _operating := false
var _clock := 0.0
var _phase := 0.0
var _previous_phase := 0.0
var _input_rate := 0.0
var _input_step := 0.0
var _link_offset: Transform3D
var _guide := Vector3.BACK
var _endpoint := Vector3.ZERO
var _previous_endpoint := Vector3.ZERO
var _velocity := Vector3.ZERO
var _rest_length := 0.0
var _hit_points := 0
var _line_point := Vector3.ZERO
var _line_axis := Vector3.ZERO
var _push_phase := 0.0
var _push_speed := 0.0
var _push_state := SliderPosition.UNSET
var _push_units := 1.0
var _sector_center := 0.0
var _held_rest: Vector3
var _held_pressed: Vector3
var _held_timer := -1
var _support_up := Vector3.UP
var _support_velocity := Vector3.ZERO
var _crate_mode := CrateMode.ATTACHED
var _crate_velocity := Vector3.ZERO
var _crate_support := Vector3.ZERO
var _crate_proxy: CharacterBody3D


## Connect the source section to the supplied placement and the editable geometry.
func bind(placement: PortPlacement, geometry: Node3D) -> void:
	super.bind(placement, geometry)
	_source = placement
	_operating = not bool(_source.flags & 8) if _source.actor_type == AIM else false
	_hit_points = _source.parameters[1]
	if _source.actor_type == TRACKING_SLIDE:
		_operating = not bool(_source.flags & 8)
	if _source.actor_type == WEIGHTED_SWITCH:
		_operating = not bool(_source.flags & 1)
		_push_phase = _source.parameters[1] / 128.0 if _operating else 0.0
	if _source.actor_type in [PUSH_SLIDER, PUSH_HINGE]:
		_enabled = not bool(_source.flags & (0x100 if _source.actor_type == PUSH_SLIDER else 0x1000))
	elif _source.actor_type == FREE_CRATE:
		_crate_mode = CrateMode.ATTACHED if _source.flags & 16 else CrateMode.FREE
	elif _source.actor_type == HELD_SWITCH:
		_enabled = not bool(_source.flags & 2)
		_held_rest = global_position
		_held_pressed = _held_rest + global_basis.y * (_source.parameters[1] / 128.0)
	elif _source.actor_type == TRACK_TREAD:
		var visual := get_node_or_null(NodePath(String(geometry_section).get_file())) as Node3D
		if visual != null:
			_bind_scrolling_materials(visual)


## Connect the source section to the active player, the placement resolver, and the supplied send.
## Return false when its required bindings cannot be resolved.
func setup(player: PortCampaignPlayer, resolve: Callable, send: Callable) -> bool:
	_target = player
	_world_send = send
	match _source.actor_type:
		LINK:
			_reference = resolve.call(StringName("apos_%04d" % _source.parameters[1]))
			if _reference == null or _follow_parent == null:
				return false
			_guide = global_basis.y
			_link_offset = _link_frame(_guide).affine_inverse() * global_transform
			if _source.flags & 1:
				_guide = _reference.global_basis.inverse() * _guide
			elif _source.flags & 2:
				_guide = _follow_parent.global_basis.inverse() * _guide
		TETHER:
			if _follow_parent == null:
				return false
			_endpoint = global_position
			_previous_endpoint = _endpoint
			_rest_length = _endpoint.distance_to(_follow_parent.global_position)
			if _rest_length < 0.0001:
				return false
			_guide = _follow_parent.global_basis.inverse() * global_basis.z if _source.flags & 1 else Vector3.BACK
		LINE_SPHERE:
			if _follow_parent == null:
				return false
			_line_point = global_position
			var flags := _source.flags
			_line_axis = ((global_basis.x if flags & 4 else Vector3.ZERO)
				+ (global_basis.y if flags & 8 else Vector3.ZERO)
				+ (global_basis.z if flags & 16 else Vector3.ZERO)).normalized()
			_rest_length = _line_point.distance_to(_follow_parent.global_position)
	return true


## Route an incoming message to the source section.
func receive(message: int, argument: int) -> void:
	if _retired:
		return
	match _source.actor_type:
		TRACKING_SLIDE:
			if message in [17, 18]:
				_enabled = message == 17
			elif message in [6, 7]:
				_operating = message == 6
		DIAL, AIM, ANALOG_SLIDE:
			if message in [17, 18]:
				_enabled = message == 17
			elif message in [6, 7] and (_source.actor_type == AIM or _enabled):
				_operating = message == 6
				if _source.actor_type in [DIAL, ANALOG_SLIDE] and _operating:
					_input_step = (float(argument == 2) - float(argument == 1)) if _source.flags & 2 else argument / 128.0
		WEIGHTED_SWITCH:
			if message == 6:
				_operating = not _operating
				if not _source.parent_id.is_empty():
					_world_send.call(_source.parent_id, 6 if _operating else 7, _source.parameters[2])
		PUSH_SLIDER, PUSH_HINGE:
			if message in [17, 18]:
				_enabled = message == 17
				_push_speed = 0.0
			elif (_source.actor_type == PUSH_HINGE and _source.flags & 32
					and message in [6, 7] and not _source.parent_id.is_empty()):
				_world_send.call(_source.parent_id, message, argument)
		FREE_CRATE:
			if message == 6 or (message == 7 and argument in [0, 1]):
				_crate_mode = CrateMode.FREE if message == 6 else (
					CrateMode.ATTACHED if argument == 1 else CrateMode.FROZEN)
				_crate_velocity = Vector3.ZERO
				_crate_support = Vector3.ZERO
		EXHIBIT:
			if message == 3:
				retire()
		HELD_SWITCH:
			_receive_held_switch(message)


## Advance the source section for the supplied frame interval. Advance angle and apply pose.
func advance(delta: float) -> void:
	if _retired or not _world_send.is_valid():
		return
	_clock += delta * 30.0
	var ticks := floori(_clock)
	_clock -= ticks
	match _source.actor_type:
		SCRIPTED_HULL:
			global_transform = _source.global_transform
		DIAL, AIM:
			for tick in ticks:
				_advance_angle()
			_apply_pose(Transform3D(Basis(Vector3.UP, -lerpf(_previous_phase, _phase, _clock)), Vector3.ZERO))
		TRACKING_SLIDE:
			_advance_tracking_slide(ticks)
		ANALOG_SLIDE:
			if _enabled:
				var step := _input_step if _operating else -_phase * 0.5
				_input_rate = lerpf(_input_rate, step, pow(0.05, delta * 30.0)) if _source.flags & 1 else step
				_phase += _input_rate * _source.parameters[3] / 128.0 * delta * 30.0
				if not _source.flags & 4:
					var constrained := clampf(_phase, _source.parameters[1] / 128.0, _source.parameters[2] / 128.0)
					if constrained != _phase:
						_input_rate = 0.0
						_phase = constrained
			_apply_pose(Transform3D(Basis.IDENTITY, Vector3.RIGHT * _phase))
		LINK:
			var guide := _guide
			if _source.flags & 1:
				guide = _reference.global_basis * guide
			elif _source.flags & 2:
				guide = _follow_parent.global_basis * guide
			global_transform = _link_frame(guide) * _link_offset
		TETHER:
			_advance_tether(ticks)
		LINE_SPHERE:
			_advance_line_constraint()
		HELD_SWITCH:
			var goal := _held_pressed if _operating else _held_rest
			global_position = global_position.lerp(goal, pow(0.1, delta * 30.0))
			for tick in ticks:
				if _held_timer == 0:
					_receive_held_switch(3)
				if _held_timer >= 0:
					_held_timer -= 1
		WEIGHTED_SWITCH:
			var travel := _source.parameters[1] / 128.0
			var duration := maxi(1, _source.parameters[3])
			_push_phase = move_toward(_push_phase, travel if _operating else 0.0, absf(travel) * delta * 30.0 / duration)
			_apply_pose(Transform3D(Basis.IDENTITY, Vector3.UP * _push_phase))
		PUSH_SLIDER:
			_advance_push_slider(delta * 30.0)
		PUSH_HINGE:
			_advance_push_hinge(delta * 30.0)
		FREE_CRATE:
			_advance_crate(delta * TICKS_PER_SECOND)
		TILTING_SUPPORT:
			_advance_tilting_support(delta * TICKS_PER_SECOND)
		TRACK_TREAD:
			var previous := global_position
			_apply_pose(Transform3D.IDENTITY)
			var distance := (previous - global_position).dot(global_basis.z)
			var scale_uv := Vector3(_source.parameters[1], _source.parameters[2], 0.0) / 256.0
			_uv_offset = (_uv_offset + scale_uv * distance).posmod(1.0)
			_update_uv()


## Advance the tracking slide. Update previous phase, input rate, and phase.
func _advance_tracking_slide(ticks: int) -> void:
	var base := _baseline
	if _follow_parent != null:
		base = _follow_parent.global_transform * _follow_local
	else:
		base = get_parent_node_3d().global_transform * _baseline
	var flags := _source.flags
	var lower := _source.parameters[1] / 128.0
	var upper := _source.parameters[2] / 128.0
	var rate := _source.parameters[3] / 128.0
	var desired := (base.affine_inverse() * _target.rescue_pose().origin).z if _operating else 0.0
	if not flags & 1:
		desired = clampf(desired, lower, upper)
	if _enabled:
		for tick in ticks:
			_previous_phase = _phase
			var shift := clampf(desired - _phase, -rate, rate)
			_input_rate = _input_rate * 0.949999988079071 + shift * 0.10000000149011612 if flags & 16 else shift
			_phase += _input_rate
			if not flags & 1:
				_phase = clampf(_phase, lower, upper)
	_apply_pose(Transform3D(Basis.IDENTITY, Vector3.BACK * lerpf(_previous_phase, _phase, _clock)))


## Receive held switch. Update operating, enabled, and held timer.
func _receive_held_switch(message: int) -> void:
	if message == 17:
		_operating = false
		_enabled = true
		_held_timer = -1
	elif message == 18:
		_enabled = false
	elif _enabled:
		if message in [6, 10, 12]:
			_held_timer = _source.parameters[2]
			if not _operating:
				_operating = true
				_world_send.call(_source.parent_id, 6, _source.parameters[3])
		elif message in [3, 7]:
			_operating = false
			_held_timer = -1
			if not _source.flags & 1:
				_world_send.call(_source.parent_id, 7, _source.parameters[3])


## Advance the angle. Update previous phase, input rate, and phase.
func _advance_angle() -> void:
	_previous_phase = _phase
	if not _enabled:
		return
	var parameters := _source.parameters
	var flags := _source.flags
	var constrained := not bool(flags & (4 if _source.actor_type == DIAL else 1))
	var lower: float
	var upper: float
	if _source.actor_type == DIAL:
		var step := _input_step if _operating else -_source_turn(_phase) * 0.5
		_input_rate = lerpf(_input_rate, step, 0.05) if flags & 1 else step
		_phase += _input_rate * parameters[3] * SOURCE_PI / (128.0 * 180.0)
		lower = parameters[1] * SOURCE_PI / (128.0 * 180.0)
		upper = parameters[2] * SOURCE_PI / (128.0 * 180.0)
	else:
		var desired := 0.0
		if _operating and _target != null and _target.health > 0:
			var point := _target.rescue_pose().origin
			var radius := 160.0 if flags & 64 else 80.0
			if SourcePose.approximate_distance(point - global_position) < radius:
				var base := _follow_parent.global_transform * _follow_local if _follow_parent != null else get_parent_node_3d().global_transform * _baseline
				var local := base.affine_inverse() * point
				desired = -atan2(local.x, Vector2(local.y, local.z).length() if flags & 32 else local.z)
		lower = -parameters[2] * SOURCE_PI / (128.0 * 180.0)
		upper = -parameters[1] * SOURCE_PI / (128.0 * 180.0)
		if constrained:
			desired = clampf(desired, lower, upper)
		var limit := parameters[3] * SOURCE_PI / (128.0 * 180.0)
		var change := clampf(_source_turn(desired - _phase), -limit, limit)
		_input_rate = _input_rate * 0.95 + change * 0.1 if flags & 16 else change
		_phase += _input_rate
	if constrained:
		_phase = clampf(_phase, lower, upper)


## Return the source turn for the supplied arguments.
func _source_turn(angle: float) -> float:
	return (int((angle + SOURCE_PI) * 65536.0 / SOURCE_TAU) & 0xffff) * SOURCE_TAU / 65536.0 - SOURCE_PI


## Return the link frame for the supplied arguments.
func _link_frame(guide: Vector3) -> Transform3D:
	var origin := _reference.global_position
	var forward := _follow_parent.global_position - origin
	return Transform3D(SourcePose.facing(forward, guide, global_basis), origin)


## Advance the tether. Update previous endpoint, velocity, and endpoint.
func _advance_tether(ticks: int) -> void:
	var anchor := _follow_parent.global_position
	for tick in ticks:
		_previous_endpoint = _endpoint
		var toward := anchor - _endpoint
		var distance := toward.length()
		_velocity = _velocity * 0.95 - Vector3.UP * 0.05
		_velocity += toward.normalized() * (0.1 * (distance - _rest_length) / _rest_length)
		_endpoint += _velocity
	var up := (anchor - _previous_endpoint.lerp(_endpoint, _clock)).normalized()
	if up.is_zero_approx():
		return
	var guide := _follow_parent.global_basis * _guide if _source.flags & 1 else _guide
	var right := up.cross(guide).normalized()
	if not right.is_zero_approx():
		global_transform = Transform3D(Basis(right, up, right.cross(up)), anchor - up * _rest_length)


## Advance the line constraint.
func _advance_line_constraint() -> void:
	var parent_point := _follow_parent.global_position
	var flags := _source.flags
	var next := global_position
	if not flags & 1:
		var axis := (parent_point - _line_point).normalized() if flags & 32 else _line_axis
		var along := (parent_point - _line_point).dot(axis)
		next = _line_point + axis * along
		var away := next.distance_to(parent_point)
		if away < _rest_length:
			var distance := sqrt(_rest_length * _rest_length - away * away)
			var low := next - axis * distance
			var high := next + axis * distance
			next = high if high.distance_squared_to(global_position) <= low.distance_squared_to(global_position) else low
	if not flags & 2:
		var inverse := global_basis.inverse()
		var toward := inverse * (parent_point - next)
		var forward := inverse * global_basis.z
		var delta := atan2(forward.x, forward.z) - atan2(toward.x, toward.z)
		var quantized := (int(delta * 65536.0 / SOURCE_TAU) & 0xffff) * SOURCE_TAU / 65536.0
		global_basis = Basis(Vector3.UP, -quantized) * global_basis
	global_position = next


## Advance the push slider. Update push units, push speed, and push phase.
func _advance_push_slider(units: float) -> void:
	_push_units = units
	if _enabled:
		if _source.flags & 2 and _push_speed > 0.0:
			_push_speed = 0.0
		var lower := -_source.parameters[1] / 128.0
		var phase := _push_phase + units * _push_speed
		_push_speed *= 0.5 if _source.flags & 0x80 else 0.9
		_push_phase = clampf(phase, lower, 0.0)
		if _push_phase != phase:
			_push_speed = 0.0
		var target := _source.parameters[2] / 128.0
		var half_width := _source.parameters[3] / 128.0
		var state := SliderPosition.ON_TARGET
		if -_push_phase < target - half_width:
			state = SliderPosition.BEFORE_TARGET
		elif -_push_phase > target + half_width:
			state = SliderPosition.PAST_TARGET
		if state != _push_state:
			_push_state = state
			if not _source.flags & 0x200 and not _source.parent_id.is_empty():
				_world_send.call(_source.parent_id, 6, state)
	_apply_pose(Transform3D(Basis.IDENTITY, Vector3.RIGHT * _push_phase))


## Advance the push hinge. Update push units, push speed, and push phase.
func _advance_push_hinge(units: float) -> void:
	_push_units = units
	if _enabled:
		var flags := _source.flags
		if (flags & 4 and _push_speed > 0.0) or (flags & 8 and _push_speed < 0.0):
			_push_speed = 0.0
		_push_phase += units * _push_speed
		_push_speed *= 0.95
		if flags & 16:
			var lower := deg_to_rad(_source.parameters[3] / 128.0)
			var upper := deg_to_rad(_source.parameters[2] / 128.0)
			var limit := clampf(_push_phase, lower, upper)
			if limit != _push_phase:
				_push_speed = 0.0
				_push_phase = limit
		if flags & 1:
			_push_speed -= _push_phase * 0.004
		_emit_hinge_sector()
	_apply_pose(Transform3D(Basis(Vector3.UP, -_push_phase), Vector3.ZERO))


## Emit a hinge sector.
func _emit_hinge_sector() -> void:
	var angle := deg_to_rad(_source.parameters[1] / 128.0)
	if angle <= 0.0 or _source.parent_id.is_empty():
		return
	while absf(_push_phase - _sector_center) > angle:
		_world_send.call(_source.parent_id, 6 if _push_phase > 0.0 else 7, absi(floori(_push_phase / angle)))
		_sector_center += angle if _push_phase > _sector_center else -angle


## Apply the hinge force.
func _apply_hinge_force(point: Vector3, force: Vector3) -> void:
	if not _enabled or _retired or contact_radius <= 0.0:
		return
	var collision_offset := to_local(point)
	var local_force := global_basis.inverse() * force
	var torque := collision_offset.z * local_force.x - collision_offset.x * local_force.z
	var flags := _source.flags
	var inertia := 1.0 if flags & 0x400 else (2.0 if flags & 0x200 else (4.0 if flags & 0x100 else 1.0))
	var change := torque * 3000.0 * _push_units / (inertia * pow(contact_radius, 3.0))
	_push_speed = clampf(_push_speed - change, -0.06, 0.06)


## Return the crate resistance from the current state.
func _crate_resistance() -> float:
	return 2.0 if _source.flags & 4 else (1.5 if _source.flags & 2 else 1.0)


## Advance the crate. Update crate proxy, name, and top level.
func _advance_crate(units: float) -> void:
	if _crate_mode == CrateMode.ATTACHED:
		_apply_pose(Transform3D.IDENTITY)
	if _crate_mode != CrateMode.FREE:
		return
	if _crate_proxy == null:
		_crate_proxy = CharacterBody3D.new()
		_crate_proxy.name = "MotionProxy"
		_crate_proxy.top_level = true
		_crate_proxy.motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
		_crate_proxy.collision_layer = 0
		_crate_proxy.collision_mask = 1
		var shape := CollisionShape3D.new()
		var proxy := SphereShape3D.new()
		proxy.radius = 1.0
		shape.shape = proxy
		_crate_proxy.add_child(shape)
		add_child(_crate_proxy)
		for body: CollisionObject3D in _saved_layers.keys():
			_crate_proxy.add_collision_exception_with(body)
	if _crate_support.y > 0.0 and _crate_support.y < 0.95:
		var downhill := Vector3(_crate_support.x, 0.0, _crate_support.z).normalized()
		_crate_velocity += downhill * (1.0 - _crate_support.y) * 0.01
	_crate_velocity += (-_crate_velocity * 0.4).limit_length(0.02 * _crate_resistance())
	_crate_velocity.y -= 0.04 * units
	_crate_proxy.global_transform = global_transform
	_crate_proxy.velocity = _crate_velocity * TICKS_PER_SECOND
	_crate_proxy.move_and_slide()
	global_position = _crate_proxy.global_position
	_crate_velocity = _crate_proxy.velocity / TICKS_PER_SECOND
	_crate_support = Vector3.ZERO
	for index in _crate_proxy.get_slide_collision_count():
		var normal := _crate_proxy.get_slide_collision(index).get_normal()
		if normal.y > _crate_support.y:
			_crate_support = normal


## Advance the tilting support. Update support velocity and support up.
func _advance_tilting_support(units: float) -> void:
	_support_velocity += (Vector3.UP - _support_up) * 0.005 * units
	_support_velocity *= pow(0.9, units)
	_support_up = (_support_up + _support_velocity * units).normalized()
	var right := _support_up.cross(Vector3.BACK).normalized()
	_apply_pose(Transform3D(Basis(right, _support_up, right.cross(_support_up)), Vector3.ZERO))


## The player keeps applying drive into these movable faces while the body solver
## removes its actual inward velocity. Static sections still cancel traction.
func accepts_player_push() -> bool:
	if _retired:
		return false
	match _source.actor_type:
		PUSH_SLIDER: return _enabled and not _source.flags & 8
		PUSH_HINGE: return _enabled and not _source.flags & 0x80
		FREE_CRATE: return _crate_mode == CrateMode.FREE
	return false


## Handle contact with the player using the source section’s own contact rules.
func receive_contact(point: Vector3, normal: Vector3, impulse: Vector3) -> void:
	if _source.actor_type == HELD_SWITCH:
		_receive_held_switch(12 if normal.y > 0.6 else 10)
		return
	if _source.actor_type == FREE_CRATE:
		if _crate_mode == CrateMode.FREE:
			_crate_velocity += impulse / _crate_resistance()
		return
	if _source.actor_type == TILTING_SUPPORT:
		if normal.y <= 0.6 and impulse.length_squared() <= 0.1:
			return
		var sender := _target.rescue_pose().origin if is_instance_valid(_target) else point
		var force := Vector3.DOWN if normal.y > 0.6 else impulse.normalized()
		var local_force := global_basis.inverse() * force
		var weight := 0.0001 * _source.parameters[1] / 128.0
		_support_velocity += _support_up.cross(local_force.cross(to_local(sender))) * weight
		return
	if _source.actor_type == PUSH_HINGE and accepts_player_push():
		var sender := _target.rescue_pose().origin if _target != null else point
		_apply_hinge_force(sender, Vector3.DOWN * 0.001 if normal.y > 0.6 else impulse * 0.01)
		return
	if _source.actor_type != PUSH_SLIDER or normal.y > 0.6 or _source.flags & 8 or not _enabled or _retired:
		return
	if absf(_push_speed) < 0.001:
		_push_state = SliderPosition.UNSET
	_apply_push(impulse, 0.1)


## Apply the push.
func _apply_push(direction: Vector3, scale_factor: float) -> void:
	var axis := global_basis.x.normalized()
	if absf(direction.normalized().dot(axis)) <= cos(0.7853981852531433):
		return
	var magnitude := direction.dot(axis) * scale_factor
	var flags := _source.flags
	if flags & 0x80:
		_push_speed = 0.3 if magnitude > 0.0 else -0.3
	elif contact_radius > 0.0:
		var inertia := 1.0 if flags & 0x40 else (2.0 if flags & 0x20 else (4.0 if flags & 0x10 else 1.0))
		_push_speed += magnitude * 3000.0 * _push_units / (inertia * pow(contact_radius, 3.0))


## Return whether a shot approaching with the supplied properties can target the current receiver.
func is_shot_target(_direction: Vector3, _category: int, _surface_flags: int) -> bool:
	return is_instance_valid(_source) and _source.actor_type == EXHIBIT and not _retired


## Apply an incoming damage packet using the source section’s own damage rules.
func receive_damage(packet: PortDamagePacket) -> void:
	if _retired:
		return
	if _source.actor_type == PUSH_HINGE and not _source.flags & 0x40:
		var sender := packet.source_actor as Node3D
		if is_instance_valid(sender):
			var point := _target.rescue_pose().origin if sender == _target else sender.global_position
			_apply_hinge_force(point, packet.direction.normalized() * 0.001)
		return
	if _source.actor_type == PUSH_SLIDER:
		if _enabled and not _source.flags & 4:
			_apply_push(packet.direction.normalized(), 0.01)
		return
	if _source.actor_type != EXHIBIT:
		return
	_hit_points -= packet.amount
	if _hit_points < 1:
		retire()
		_world_send.call(_source.parent_id, 6, 1)
