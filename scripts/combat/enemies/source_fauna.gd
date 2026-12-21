extends PortOrdinaryBear
## Fixed-clock body, water support and shared native query masks.

const SIGHT_LAYER := 1 << 15
const REACH_LAYER := 1 << 16
const ROUTE_LAYER := 1 << 18

## Raw flags retained from the source placement. The owning actor defines the bits.
@export var source_flags: int

var _target_player: PortCampaignPlayer
var _stride := Patrol.new()
var _random := RandomNumberGenerator.new()
var _fixed_clock := 0.0
var _age := 0
var _wet := false
var _locomotion_rate := -1.0
var _body_center: Vector3
var _sight_height: float
var _current: Callable


## Connect the active player to the source fauna and register its player-dependent behavior.
func bind_player(player: CollisionObject3D, combat: Combat, world_mask: int,
		resolve := Callable(), depth := Callable()) -> bool:
	_target_player = player as PortCampaignPlayer
	if _target_player == null or not super.bind_player(player, combat, world_mask, resolve, depth):
		return false
	_random.seed = abs(hash(source_id))
	var bounds: Array = profile["bounds"]
	_body_center = _bounds_center(bounds)
	_sight_height = float(bounds[3])
	var raw_pose := global_transform
	if resolve.is_valid():
		var source := resolve.call(source_id) as PortPlacement
		if source != null:
			raw_pose = source.global_transform
	if authored_patrol:
		_stride = _patrol
	_stride._smoothed = raw_pose * Vector3(0.0, 0.0, 2.0)
	if not authored_patrol:
		_stride.goal = _stride._smoothed
	if depth.is_valid() and depth.get_object().has_method(&"water_current"):
		_current = Callable(depth.get_object(), &"water_current")
	return true


## Run the source fauna update on the physics clock.
func _physics_process(delta: float) -> void:
	if not is_instance_valid(_target_player):
		return
	if state != State.CORPSE and MeleeStatus.blocks_control(self):
		_update_prop()
		return
	if state not in [State.CORPSE, State.FROZEN] and (camera_paused or _target_player.is_rescuing()):
		return
	var units := delta * 30.0
	if state != State.CORPSE and _distance(_target_player.global_position - global_position) - _range_radius >= _simulation_range():
		_range_hysteresis = maxf(0.0, _range_hysteresis - units)
		if _range_hysteresis == 0.0:
			collision_layer = 0
			hide()
			return
	elif state != State.CORPSE:
		_range_hysteresis = minf(16.0, _range_hysteresis + units)
		collision_layer = Combat.MASK_RECEIVERS
		show()
	_fixed_clock += units
	var ticks := int(_fixed_clock)
	_fixed_clock -= ticks
	for tick in ticks:
		_step()
		if is_queued_for_deletion():
			return
	if state != State.FROZEN:
		var depth := _depth()
		velocity = Vector3(_stride.velocity.x * 30.0, velocity.y, _stride.velocity.z * 30.0)
		if _current.is_valid():
			velocity += Vector3(_current.call(global_position, _sight_height)) * 30.0
		if depth >= 0.0:
			velocity.y = lerpf(velocity.y, (depth - 0.15) * 30.0, 1.0 - pow(0.9, units)) \
				if depth < 0.3 else velocity.y * pow(0.9, units) + 9.0 * delta
			velocity.y += _vertical_steering()
		elif is_on_floor():
			velocity.y = 0.0
		else:
			velocity.y -= 45.0 * delta
		move_and_slide()
		_wet = _depth() > 0.0
	_update_prop()
	_after_movement()


## Distance beyond which this actor sleeps. Long-range enemies can supply a larger range.
func _simulation_range() -> float:
	return 100.0


## Advance the source fauna through one update.
func _step() -> void:
	_age += 1
	if state == State.FROZEN:
		if timer <= 0.0:
			_active_target = false
			_set_state(State.CHASE, _clip, 5.0)
		timer -= 1.0
		return
	var events := _advance_pose(1.0, _locomotion_rate)
	_locomotion_rate = -1.0
	if state == State.CORPSE:
		if timer <= 0.0:
			retired.emit(source_id, parent_id)
			queue_free()
			return
		_stride.velocity *= 0.2 if is_on_floor() else 0.85
		timer -= 1.0
		return
	_advance_living(events)


## Advance the living.
func _advance_living(_events: int) -> void:
	pass


## Update state that depends on the resolved movement and contact results.
func _after_movement() -> void:
	pass


## Return the vertical steering from the current state.
func _vertical_steering() -> float:
	return 0.0


## Return the drop velocity from the current state.
func _drop_velocity() -> Vector3:
	return _stride.velocity


## Return the target center from the current state.
func _target_center() -> Vector3:
	return _target_player.rescue_pose() * _bounds_center(_target_player.authored_damage_bounds)


## Return the sensor from the current state.
func _sensor() -> Vector3:
	return to_global(Vector3(_body_center.x, _sight_height, _body_center.z))


## Clear the source fauna and discard its transient state.
func _clear(a: Vector3, b: Vector3, mask: int) -> bool:
	return _ray_clear(a, b, mask)


## Return the depth from the current state.
func _depth() -> float:
	return float(_water_depth.call(global_transform * _body_center)) if _water_depth.is_valid() else -1.0


## Return the aim endpoint from the current state.
func _aim_endpoint() -> Vector3:
	var endpoints: Array = profile["aim_endpoints"][_clip]
	if endpoints.is_empty():
		return Vector3.ZERO
	var sample := fposmod(_sample, float(endpoints.size())) if bool(_clips[_clip]["loop"]) \
		else minf(_sample, endpoints.size() - 1.0)
	var index := floori(sample)
	return Math.vector(endpoints[index]).lerp(Math.vector(endpoints[(index + 1) % endpoints.size()]), sample - index)


## Perform the bend bones step for the source fauna.
func _bend_bones(chain: PackedInt32Array, offset: Transform3D) -> void:
	var poses: Array[Transform3D] = []
	for bone in chain:
		poses.append(offset * _skeleton.get_bone_global_pose(bone))
	for index in chain.size():
		_skeleton.set_bone_global_pose(chain[index], poses[index])


## Return the bounds center for the supplied arguments.
static func _bounds_center(bounds: Array) -> Vector3:
	if bounds.size() < 6:
		return Vector3.UP
	return Vector3(bounds[0] + bounds[1], bounds[2] + bounds[3], bounds[4] + bounds[5]) * 0.5
