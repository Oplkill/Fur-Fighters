extends RefCounted
## Direct-chase deathmatch controller. The host translates its decisions into ordinary player input.

const REACTION := [0.65, 0.3, 0.12]
const AIM_ERROR := [0.14, 0.055, 0.0]
const TURN_SPEED := [3.5, 6.0, 10.0]
const FIRE_RANGE := 55.0

var skill := 1
var _random := RandomNumberGenerator.new()
var _think_left := 0.0
var _fire_left := 0.0
var _wait_left := 0.0
var _yaw_error := 0.0
var _pitch_error := 0.0
var _strafe := 1.0


func _init(bot_id: int, bot_skill := 1) -> void:
	skill = clampi(bot_skill, 0, 2)
	_random.seed = abs(bot_id)


## Choose the nearest living opponent and steer the host-owned avatar toward it.
func advance(delta: float, bot_id: int, actors: Dictionary[int, PortCampaignPlayer]) -> void:
	var avatar := actors.get(bot_id) as PortCampaignPlayer
	if not is_instance_valid(avatar):
		return
	var pose := avatar.read_arena_pose()
	if avatar.health <= 0:
		avatar.set_arena_input(Vector2.ZERO, pose[2], pose[3], 0)
		return
	var target := _nearest_target(bot_id, actors)
	if target == null:
		avatar.set_arena_input(Vector2.ZERO, pose[2], pose[3], 0)
		return
	_think_left -= delta
	_fire_left = maxf(0.0, _fire_left - delta)
	_wait_left = maxf(0.0, _wait_left - delta)
	if _think_left <= 0.0:
		_think_left = REACTION[skill] * _random.randf_range(0.8, 1.2)
		_yaw_error = _random.randf_range(-AIM_ERROR[skill], AIM_ERROR[skill])
		_pitch_error = _random.randf_range(-AIM_ERROR[skill], AIM_ERROR[skill])
		_strafe = -_strafe if _random.randf() < 0.5 else _strafe
		if _wait_left <= 0.0:
			_fire_left = _random.randf_range(0.18, 0.42)
			_wait_left = _fire_left + REACTION[skill] * _random.randf_range(0.8, 1.5)
	var origin := avatar.global_position + Vector3.UP
	var target_position := target.global_position + Vector3.UP
	var offset := target_position - origin
	var distance := offset.length()
	var visible := distance <= FIRE_RANGE and _clear_line(avatar, origin, target_position)
	var desired_yaw := atan2(-offset.x, -offset.z) + _yaw_error
	var desired_pitch := atan2(offset.y, Vector2(offset.x, offset.z).length()) + _pitch_error
	var blend := 1.0 - exp(-TURN_SPEED[skill] * delta)
	var yaw := lerp_angle(float(pose[2]), desired_yaw, blend)
	var pitch := lerpf(float(pose[3]), desired_pitch, blend)
	var motion := Vector2(_strafe, 0.0)
	if distance > 10.0:
		motion = Vector2(0.0, -1.0)
	elif distance < 4.0:
		motion = Vector2(0.0, 1.0)
	var buttons := PortCampaignPlayer.ARENA_FIRST_PERSON
	if visible and _fire_left > 0.0:
		buttons |= PortCampaignPlayer.ARENA_FIRE
	if avatar.is_on_wall() and distance > 4.0:
		buttons |= PortCampaignPlayer.ARENA_JUMP
	avatar.set_arena_input(motion, yaw, pitch, buttons)


## Return the closest living participant other than this bot.
func _nearest_target(bot_id: int, actors: Dictionary[int, PortCampaignPlayer]) -> PortCampaignPlayer:
	var avatar := actors.get(bot_id) as PortCampaignPlayer
	var target: PortCampaignPlayer = null
	var nearest := INF
	for id in actors:
		var candidate := actors[id]
		if id == bot_id or not is_instance_valid(candidate) or candidate.health <= 0:
			continue
		var distance := avatar.global_position.distance_squared_to(candidate.global_position)
		if distance < nearest:
			nearest = distance
			target = candidate
	return target


## Check only world geometry; players do not block line of sight for this prototype.
func _clear_line(avatar: PortCampaignPlayer, origin: Vector3, target: Vector3) -> bool:
	var query := PhysicsRayQueryParameters3D.create(origin, target, PortCombatController.MASK_WORLD)
	return avatar.get_world_3d().direct_space_state.intersect_ray(query).is_empty()
