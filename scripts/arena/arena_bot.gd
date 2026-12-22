extends RefCounted
## Direct-chase and equipment-seeking deathmatch controller owned by the host.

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
var _stuck_clock := 0.0
var _reverse_left := 0.0
var _ignore_left := 0.0
var _ignored_pickup: StringName
var _last_position := Vector3.INF


func _init(bot_id: int, bot_skill := 1) -> void:
	skill = clampi(bot_skill, 0, 2)
	_random.seed = abs(bot_id)


## Choose an opponent or useful pickup and translate the decision into ordinary player input.
func advance(delta: float, bot_id: int, actors: Dictionary[int, PortCampaignPlayer], equipment: PortEquipmentPool = null) -> void:
	var avatar := actors.get(bot_id) as PortCampaignPlayer
	if not is_instance_valid(avatar):
		return
	var pose := avatar.read_arena_pose()
	if avatar.health <= 0:
		avatar.set_arena_input(Vector2.ZERO, pose[2], pose[3], 0)
		return
	_reverse_left = maxf(0.0, _reverse_left - delta)
	_ignore_left = maxf(0.0, _ignore_left - delta)
	_think_left -= delta
	_fire_left = maxf(0.0, _fire_left - delta)
	_wait_left = maxf(0.0, _wait_left - delta)
	if _think_left <= 0.0:
		_think_left = REACTION[skill] * _random.randf_range(0.8, 1.2)
		_yaw_error = _random.randf_range(-AIM_ERROR[skill], AIM_ERROR[skill])
		_pitch_error = _random.randf_range(-AIM_ERROR[skill], AIM_ERROR[skill])
		_strafe = _random.randf_range(-1.0, 1.0)
		if _wait_left <= 0.0:
			_fire_left = _random.randf_range(0.18, 0.42)
			_wait_left = _fire_left + REACTION[skill] * _random.randf_range(0.8, 1.5)
	var target := _nearest_target(bot_id, actors)
	var origin := avatar.global_position + Vector3.UP
	var target_position := target.global_position + Vector3.UP if target != null else origin
	var offset := target_position - origin
	var distance := offset.length()
	var dry: bool = avatar.combat._dry()
	if not dry and avatar.combat.selected_weapon == PortCombatController.Weapon.Id.MELEE:
		avatar.combat._select_best()
	elif dry and distance <= 6.0:
		avatar.combat.select_weapon(PortCombatController.Weapon.Id.MELEE)
	var pickup := _nearest_equipment(avatar, equipment, distance if dry else INF)
	var visible := target != null and distance <= FIRE_RANGE and _clear_line(avatar, origin, target_position)
	var desired_yaw := atan2(-offset.x, -offset.z) + _yaw_error if target != null else float(pose[2])
	var desired_pitch := atan2(offset.y, Vector2(offset.x, offset.z).length()) + _pitch_error
	var blend := 1.0 - exp(-TURN_SPEED[skill] * delta)
	var yaw := lerp_angle(float(pose[2]), desired_yaw, blend)
	var pitch := lerpf(float(pose[3]), desired_pitch, blend)
	var motion := Vector2(_strafe, 0.0)
	if distance > 10.0:
		motion = Vector2(0.0, -1.0)
	elif distance < 4.0:
		motion = Vector2(0.0, 1.0)
	if pickup != null:
		motion = _motion_toward(avatar, pickup.global_position, yaw)
	elif target == null:
		motion = Vector2.ZERO
	if _reverse_left > 0.0:
		motion = Vector2(_strafe, 1.0)
	_update_stuck(delta, avatar, pickup != null or target != null, pickup)
	var buttons := PortCampaignPlayer.ARENA_FIRST_PERSON
	if visible and _fire_left > 0.0 and (not dry or distance <= 2.5):
		buttons |= PortCampaignPlayer.ARENA_FIRE
	if avatar.is_on_wall() or _reverse_left > 0.0:
		buttons |= PortCampaignPlayer.ARENA_JUMP
	avatar.set_arena_input(motion, yaw, pitch, buttons)


## Pick the closest living participant other than this bot.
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


## Return the nearest useful health, weapon or ammo pickup, excluding a temporarily unreachable one.
func _nearest_equipment(avatar: PortCampaignPlayer, equipment: PortEquipmentPool, enemy_distance: float) -> PortEquipmentPickup:
	if equipment == null:
		return null
	var combat := avatar.combat
	if avatar.health < 55:
		var health: PortEquipmentPickup = null
		var health_distance := INF
		for item: PortEquipmentPickup in equipment.available_items():
			if item.pickup_id not in range(1, 5) or (_ignore_left > 0.0 and item.source_id == _ignored_pickup) \
					or not _clear_line(avatar, avatar.global_position + Vector3.UP, item.global_position + Vector3.UP):
				continue
			var distance := avatar.global_position.distance_squared_to(item.global_position)
			if distance < health_distance:
				health_distance = distance
				health = item
		if health != null:
			return health
	var dry: bool = combat._dry()
	if dry and enemy_distance <= 6.0 and avatar.health > 55:
		return null
	var result: PortEquipmentPickup = null
	var nearest := INF
	for item: PortEquipmentPickup in equipment.available_items():
		if _ignore_left > 0.0 and item.source_id == _ignored_pickup:
			continue
		var useful := false
		if avatar.health < 55 and item.pickup_id in range(1, 5):
			useful = true
		elif item.weapon_grant_slot >= 0 and not combat.has_weapon(int(item.weapon_id)):
			useful = true
		elif item.pickup_id >= 22 and item.pickup_id < 36 and (dry or combat.rounds_for(combat.selected_weapon) < 10):
			useful = true
		if not useful or not _clear_line(avatar, avatar.global_position + Vector3.UP, item.global_position + Vector3.UP):
			continue
		var distance := avatar.global_position.distance_squared_to(item.global_position)
		if distance < nearest:
			nearest = distance
			result = item
	return result


## Convert a world-space destination into camera-relative movement.
func _motion_toward(avatar: PortCampaignPlayer, destination: Vector3, yaw: float) -> Vector2:
	var direction := destination - avatar.global_position
	direction.y = 0.0
	if direction.length_squared() < 1.0:
		return Vector2.ZERO
	var local := Basis(Vector3.UP, yaw).inverse() * direction.normalized()
	return Vector2(local.x, local.z)


## Detect a lack of progress and briefly reverse or abandon an unreachable pickup.
func _update_stuck(delta: float, avatar: PortCampaignPlayer, moving: bool, pickup: PortEquipmentPickup) -> void:
	if _reverse_left > 0.0:
		return
	if not _last_position.is_finite():
		_last_position = avatar.global_position
		return
	if moving and avatar.global_position.distance_to(_last_position) < 0.05:
		_stuck_clock += delta
	else:
		_stuck_clock = 0.0
	_last_position = avatar.global_position
	if _stuck_clock >= 1.2:
		_stuck_clock = 0.0
		_reverse_left = 0.65
		_strafe = -_strafe
		if pickup != null:
			_ignored_pickup = pickup.source_id
			_ignore_left = 6.0


## Check only world geometry; players do not block line of sight for this prototype.
func _clear_line(avatar: PortCampaignPlayer, origin: Vector3, target: Vector3) -> bool:
	var query := PhysicsRayQueryParameters3D.create(origin, target, PortCombatController.MASK_WORLD)
	return avatar.get_world_3d().direct_space_state.intersect_ray(query).is_empty()
