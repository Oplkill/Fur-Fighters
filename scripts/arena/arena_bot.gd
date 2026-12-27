extends RefCounted
## Host-side arena AI. Decisions produce ordinary player input, never direct movement or damage.

const Navigation := preload("res://scripts/arena/arena_navigation.gd")
const Weapon := preload("res://scripts/combat/weapon.gd")
const REACTION := [0.65, 0.4, 0.24]
const AIM_ERROR := [0.12, 0.05, 0.018]
const TURN_SPEED := [3.5, 6.0, 9.0]
const FIRE_RANGE := 60.0
const MEMORY_TIME := 6.0
const PICKUP_QUERY_BUDGET := 6
const WEAPON_VALUE := [0.0, 1.0, 2.0, 3.0, 2.5, 4.0, 2.0, 2.5, 3.0, 3.5, 3.0, 4.0, 4.0, 3.5, 2.0]

enum State { WAITING, ROAM, SEEK, ENGAGE, SEARCH, RECOVER }

var skill := 1
## Host-provided flag or prey position. Ordinary deathmatch has no forced goal.
var objective := Vector3.INF
var state := State.WAITING
var _random := RandomNumberGenerator.new()
var _navigation: Navigation
var _navigation_seen := false
var _spawn_checked := false
var _spawn_check_left := 0.0
var _unreachable_time := 0.0
var _climb_needed := false
var _wall_age := 0.0
var _wall_cooldown := 0.0
var _crest_left := 0.0
var _agent: NavigationAgent3D
var _think_left := 0.0
var _age := 0.0
var _fire_left := 0.0
var _wait_left := 0.0
var _reaction_left := 0.0
var _yaw_error := 0.0
var _pitch_error := 0.0
var _strafe := 1.0
var _target_id := 0
var _last_seen := Vector3.INF
var _memory_left := 0.0
var _pickup: PortEquipmentPickup
var _goal := Vector3.INF
var _goal_key := ""
var _goal_left := 0.0
var _repath_left := 0.0
var _blocked: Dictionary[String, float] = {}
var _progress_position := Vector3.INF
var _progress_left := 0.0
var _recover_left := 0.0
var _recover_direction := Vector3.ZERO
var _previous_position := Vector3.INF
var _debug := false


func _init(bot_id: int, bot_skill := 1) -> void:
	skill = clampi(bot_skill, 0, 2)
	_random.seed = abs(bot_id) + 71
	_think_left = _random.randf_range(0.0, REACTION[skill])
	_debug = "--bot-debug" in OS.get_cmdline_user_args()


## The agent is an arena-only child. The shared player/controller and campaign stay untouched.
func bind(avatar: PortCampaignPlayer, navigation: Navigation) -> void:
	_navigation = navigation
	_agent = NavigationAgent3D.new()
	_agent.name = "ArenaBotAgent"
	_agent.path_desired_distance = 0.85
	_agent.target_desired_distance = 0.8
	_agent.path_max_distance = 3.0
	_agent.path_metadata_flags = 0
	_agent.path_search_max_polygons = 0
	_agent.debug_enabled = _debug
	avatar.add_child(_agent)
	_agent.set_navigation_map(navigation.map_rid())


## Forget stale paths, opponents and unreachable goals after death, respawn or character changes.
func reset() -> void:
	state = State.WAITING
	_target_id = 0
	_memory_left = 0.0
	_last_seen = Vector3.INF
	_pickup = null
	_goal = Vector3.INF
	_goal_key = ""
	_goal_left = 0.0
	_think_left = 0.0
	_navigation_seen = false
	_spawn_checked = false
	_spawn_check_left = 0.0
	_unreachable_time = 0.0
	_climb_needed = false
	_wall_age = 0.0
	_wall_cooldown = 0.0
	_crest_left = 0.0
	_repath_left = 0.0
	_recover_left = 0.0
	_progress_position = Vector3.INF
	_progress_left = 0.0
	_previous_position = Vector3.INF
	_fire_left = 0.0
	_wait_left = 0.0
	_reaction_left = 0.0
	_blocked.clear()
	if is_instance_valid(_agent):
		_agent.target_position = (_agent.get_parent() as Node3D).global_position


func advance(delta: float, bot_id: int, actors: Dictionary[int, PortCampaignPlayer],
		equipment: PortEquipmentPool = null) -> void:
	var avatar := actors.get(bot_id) as PortCampaignPlayer
	if not is_instance_valid(avatar) or not is_instance_valid(_agent):
		return
	avatar.arena_zombie_climb = Vector3.ZERO
	if avatar.health <= 0:
		reset()
		avatar.set_arena_input(Vector2.ZERO, avatar.arena_look().x, avatar.arena_look().y, 0)
		return
	# Also catch arena mechanisms/administrative teleports without sweeping across the old route.
	if _previous_position.is_finite() and avatar.global_position.distance_to(_previous_position) > 12.0:
		reset()
	_previous_position = avatar.global_position
	_age += delta
	_memory_left = maxf(0.0, _memory_left - delta)
	_reaction_left = maxf(0.0, _reaction_left - delta)
	_think_left -= delta
	_goal_left -= delta
	_repath_left -= delta
	_fire_left = maxf(0.0, _fire_left - delta)
	_wait_left = maxf(0.0, _wait_left - delta)
	_recover_left = maxf(0.0, _recover_left - delta)
	if not is_instance_valid(_navigation) or not _navigation.ready_for_paths():
		state = State.WAITING
		avatar.set_arena_input(Vector2.ZERO, avatar.arena_look().x, avatar.arena_look().y,
			PortCampaignPlayer.ARENA_FIRST_PERSON)
		return
	if not _navigation_seen:
		_navigation_seen = true
		# A shared asynchronous bake must not wake all 15 brains on the same physics tick.
		_think_left = _random.randf_range(0.0, REACTION[skill]) - delta
	if is_instance_valid(_pickup) and (not _pickup.active or not _pickup.visible):
		_pickup = null
		_goal_left = 0.0
		_think_left = 0.0
	if _think_left <= 0.0:
		_think_left = REACTION[skill] * _random.randf_range(0.85, 1.15)
		# The body can temporarily stand on another player while its path starts on
		# the floor below. Align the agent's path height to the current feet; otherwise
		# it waits forever at a vertically unreachable first waypoint and emits zero input.
		var surface := NavigationServer3D.map_get_closest_point(_navigation.map_rid(), avatar.global_position)
		_agent.path_height_offset = surface.y - avatar.global_position.y
		_observe(avatar, bot_id, actors)
		var enemy := actors.get(_target_id) as PortCampaignPlayer
		var distance := avatar.global_position.distance_to(_last_seen) if _memory_left > 0.0 else 20.0
		if avatar.combat.arena_weapon < 0:
			_choose_weapon(avatar.combat, distance)
		_choose_goal(avatar, enemy, equipment)
		_yaw_error = _random.randf_range(-AIM_ERROR[skill], AIM_ERROR[skill])
		_pitch_error = _random.randf_range(-AIM_ERROR[skill], AIM_ERROR[skill])
	_update_wall_climb(avatar, delta)
	var target := actors.get(_target_id) as PortCampaignPlayer
	var visible := _can_see(avatar, target, false)
	var next := avatar.global_position
	if _goal.is_finite():
		# Do not reset target_position every frame: that would restart path following.
		if _repath_left <= 0.0:
			_agent.target_position = _goal
			_repath_left = 1.2
		next = _agent.get_next_path_position()
	var look := avatar.arena_look()
	var origin := avatar.global_position + Vector3.UP * avatar.eye_height
	var aim := target.arena_aim_point() - origin if visible else next - avatar.global_position
	if aim.length_squared() < 0.01 and _memory_left > 0.0:
		aim = _last_seen - avatar.global_position
	var desired_yaw := atan2(-aim.x, -aim.z) if aim.length_squared() > 0.01 else look.x
	var desired_pitch := atan2(aim.y, Vector2(aim.x, aim.z).length()) if visible else 0.0
	var blend := 1.0 - exp(-TURN_SPEED[skill] * delta)
	var yaw := lerp_angle(look.x, desired_yaw + (_yaw_error if visible else 0.0), blend)
	var pitch := lerpf(look.y, desired_pitch + (_pitch_error if visible else 0.0), blend)
	if not visible and not _goal.is_finite() and _memory_left <= 0.0:
		yaw = look.x + delta * 0.7
	var direction := next - avatar.global_position
	direction.y = 0.0
	var motion := Vector2.ZERO
	if _goal.is_finite() and not _agent.is_navigation_finished() and direction.length_squared() > 0.04:
		# Slow down near the end so acceleration/inertia do not overshoot a small pickup.
		var speed := clampf(avatar.global_position.distance_to(_goal) / 3.0, 0.25, 1.0)
		motion = _world_motion(direction.normalized() * speed, yaw)
	if _recover_left > 0.0:
		state = State.RECOVER
		motion = _world_motion(_recover_direction * 0.6, yaw)
	_update_progress(delta, avatar, motion.length_squared() > 0.01)
	var buttons := PortCampaignPlayer.ARENA_FIRST_PERSON
	if _should_fire(avatar, target, visible, yaw, pitch):
		buttons |= PortCampaignPlayer.ARENA_FIRE
	# Recovery emits a short jump pulse, never a continuously held jump button.
	if _recover_left > 0.4 and avatar.is_on_floor():
		buttons |= PortCampaignPlayer.ARENA_JUMP
	avatar.set_arena_input(motion, yaw, pitch, buttons)


## Vision discovers opponents; hidden actors never update the last-known position.
func _observe(avatar: PortCampaignPlayer, bot_id: int, actors: Dictionary[int, PortCampaignPlayer]) -> void:
	var best := 0
	var best_score := -INF
	for id in actors:
		var candidate := actors[id]
		if id == bot_id or not _can_see(avatar, candidate, true):
			continue
		var score := 1.0 / (1.0 + avatar.global_position.distance_to(candidate.global_position))
		if id == _target_id:
			score *= 1.35
		if score > best_score:
			best_score = score
			best = id
	if best != 0:
		if best != _target_id or _memory_left <= 0.0:
			_reaction_left = REACTION[skill]
		_target_id = best
		_last_seen = actors[best].global_position
		_memory_left = MEMORY_TIME
	elif not is_instance_valid(actors.get(_target_id)) or actors[_target_id].health <= 0 \
			or avatar.is_teammate(actors[_target_id]) or _memory_left <= 0.0:
		_target_id = 0
		_memory_left = 0.0
		_last_seen = Vector3.INF


func _can_see(avatar: PortCampaignPlayer, target: PortCampaignPlayer, field_of_view: bool) -> bool:
	if not is_instance_valid(target) or target.health <= 0 or avatar.is_teammate(target):
		return false
	var origin := avatar.global_position + Vector3.UP * avatar.eye_height
	var offset := target.arena_aim_point() - origin
	if offset.length_squared() > FIRE_RANGE * FIRE_RANGE:
		return false
	if field_of_view and offset.length_squared() > 64.0:
		var forward := Vector3.FORWARD.rotated(Vector3.UP, avatar.arena_look().x)
		if forward.dot(offset.normalized()) < 0.0:
			return false
	return _clear_line(avatar, origin, origin + offset)


## Utilities combine actual need with reachable route length, with a bonus for keeping a goal.
func _choose_goal(avatar: PortCampaignPlayer, enemy: PortCampaignPlayer, equipment: PortEquipmentPool) -> void:
	if _recover_left > 0.0:
		return
	if objective.is_finite():
		var path := _navigation.route(avatar.global_position, objective)
		_climb_needed = path.is_empty()
		if not path.is_empty():
			_set_goal(State.ENGAGE, path[path.size() - 1], "objective", null)
			return
		if avatar.arena_infected:
			path = _navigation.wall_approach(avatar.global_position, objective)
			if not path.is_empty():
				_set_goal(State.ENGAGE, path[path.size() - 1], "wall-approach", null)
				return
	for key in _blocked.keys():
		if _blocked[key] <= _age:
			_blocked.erase(key)
	var position := avatar.global_position
	var visible := _can_see(avatar, enemy, true)
	var best_score := 0.0
	var best_goal := Vector3.INF
	var best_key := ""
	var best_state := State.ROAM
	var best_pickup: PortEquipmentPickup
	if visible:
		var combat_key := "enemy:%d" % _target_id
		if not _blocked.has(combat_key):
			var combat_goal := _combat_position(avatar, enemy)
			var path := _navigation.route(position, combat_goal)
			if not path.is_empty():
				best_goal = path[path.size() - 1]
				best_key = combat_key
				best_state = State.ENGAGE
				var close := position.distance_to(enemy.global_position) < 6.0
				best_score = 3.0 if close else (2.2 if not avatar.combat._dry() else 0.5)
	elif _memory_left > 0.0:
		if position.distance_to(_last_seen) < 2.5:
			_memory_left = 0.0
		else:
			var path := _navigation.route(position, _last_seen)
			if not path.is_empty() and not _blocked.has("search"):
				best_goal = path[path.size() - 1]
				best_key = "search"
				best_state = State.SEARCH
				best_score = 1.1
	var candidates: Array[Dictionary] = []
	if equipment != null:
		for item in equipment.available_items():
			var key := "pickup:" + String(item.source_id)
			if _blocked.has(key):
				continue
			var benefit := _pickup_benefit(avatar, item)
			if benefit <= 0.0:
				continue
			if key == _goal_key:
				benefit *= 1.25
			var estimate := benefit / (1.0 + position.distance_to(item.global_position) / 20.0)
			candidates.append({"item": item, "benefit": benefit, "estimate": estimate, "key": key})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.estimate > b.estimate)
	for index in mini(PICKUP_QUERY_BUDGET, candidates.size()):
		var candidate := candidates[index]
		var item: PortEquipmentPickup = candidate.item
		var path := _navigation.route(position, item.global_position)
		if path.is_empty() or not item.touched(path[path.size() - 1]):
			_blocked[candidate.key] = _age + 8.0
			continue
		var score: float = candidate.benefit / (1.0 + Navigation.path_length(path) / 20.0)
		if score > best_score:
			best_score = score
			best_goal = path[path.size() - 1]
			best_key = candidate.key
			best_state = State.SEEK
			best_pickup = item
	if best_goal.is_finite():
		_set_goal(best_state, best_goal, best_key, best_pickup)
		return
	# Keep a roaming route between decision ticks instead of sampling a new point every time.
	if state == State.ROAM and _goal_left > 0.0 and _goal.is_finite() \
			and position.distance_to(_goal) > 2.0:
		return
	for attempt in 8:
		var destination := _navigation.roam_point(_random)
		if not destination.is_finite() or position.distance_to(destination) < 8.0:
			continue
		var path := _navigation.route(position, destination)
		if not path.is_empty():
			_set_goal(State.ROAM, path[path.size() - 1], "roam", null)
			return
	_goal = Vector3.INF
	_goal_key = ""
	_pickup = null
	state = State.WAITING


## Only infected arena actors gain this ability. Rays require a real, near-vertical
## wall; CharacterBody collision remains authoritative (no flight/ceiling passage).
func _update_wall_climb(avatar: PortCampaignPlayer, delta: float) -> void:
	_wall_cooldown = maxf(0.0, _wall_cooldown - delta)
	if not avatar.arena_infected or avatar._frozen_units > 0.0 or not objective.is_finite() \
			or _wall_cooldown > 0.0 or not (_climb_needed or _recover_left > 0.0 or _wall_age > 0.0):
		return
	if _wall_age > 1.5 and avatar.velocity.y < 0.2:
		_wall_age = 0.0
		_wall_cooldown = 1.5
		return
	var direction := (objective - avatar.global_position).slide(Vector3.UP).normalized()
	if direction.is_zero_approx():
		return
	var start := avatar.global_position + Vector3.UP
	var query := PhysicsRayQueryParameters3D.create(start, start + direction * (avatar._profile.radius + 1.8), 1)
	var hit := avatar.get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty() and absf(hit.normal.y) < 0.3:
		direction = -hit.normal
		_crest_left = 0.6
	elif _wall_age > 0.0 and _crest_left > 0.0:
		_crest_left -= delta
	else:
		_wall_age = 0.0
		return
	_wall_age += delta
	avatar.arena_zombie_climb = direction * (2.0 if hit.is_empty() else 1.0)


func _pickup_benefit(avatar: PortCampaignPlayer, item: PortEquipmentPickup) -> float:
	var combat := avatar.combat
	var effect := item.pickup_id
	if effect in range(1, 5):
		var missing := maxf(0.0, 100.0 - avatar.health)
		return missing / 10.0 + (6.0 if avatar.health < 35 else 0.0) if missing > 15.0 else 0.0
	if item.weapon_grant_slot >= 0:
		if not combat.has_weapon(item.weapon_id):
			return 5.5 if combat.selected_weapon in [Weapon.Id.PISTOL, Weapon.Id.MELEE] else 3.0
		# Weapon pickups can also replenish ammunition for an already-owned weapon.
		var family := int(combat._definitions[item.weapon_id]["family"])
		return _ammo_benefit(combat, family)
	if effect in range(22, 36):
		return _ammo_benefit(combat, (effect - 22) % 7)
	return 0.0


func _ammo_benefit(combat: PortCombatController, family: int) -> float:
	if family < 0 or combat.ammo_at_capacity(family):
		return 0.0
	var available := false
	var rounds := 0
	for weapon in range(1, combat._definitions.size()):
		if combat.has_weapon(weapon) and int(combat._definitions[weapon]["family"]) == family:
			available = true
			rounds = combat.rounds_for(weapon)
			break
	if not available:
		return 0.0
	return 7.0 if rounds == 0 else (3.5 if rounds < 10 else 0.5)


## Pick a weapon for the distance, using the host's actual balanced definitions and ammo costs.
func _choose_weapon(combat: PortCombatController, distance: float) -> void:
	# Body contact can put a barrel past the opponent. Use the existing melee sweep
	# instead of aiming a gun through them or refusing to fire a nearby explosive.
	if distance < 3.75:
		if combat.selected_weapon != Weapon.Id.MELEE:
			combat.select_weapon(Weapon.Id.MELEE)
		return
	var best := Weapon.Id.MELEE
	var best_score := 0.1
	for weapon in range(1, combat._definitions.size()):
		var definition: Dictionary = combat._definitions[weapon]
		if not combat.has_weapon(weapon) or combat.rounds_for(weapon) < int(definition["ammo_cost"]):
			continue
		var score: float = WEAPON_VALUE[weapon]
		if weapon in [Weapon.Id.SHOTGUN, Weapon.Id.AUTO_SHOTGUN, Weapon.Id.FLAMETHROWER]:
			score *= 1.5 if distance < 14.0 else 0.3
		if weapon in [Weapon.Id.GRENADE_LAUNCHER, Weapon.Id.CLUSTER_LAUNCHER,
				Weapon.Id.ROCKET_LAUNCHER, Weapon.Id.HOMING_LAUNCHER] and distance < 9.0:
			score *= 0.1
		if weapon == combat.selected_weapon:
			score *= 1.15
		if score > best_score:
			best = weapon
			best_score = score
	if best != combat.selected_weapon:
		combat.select_weapon(best)


func _combat_position(avatar: PortCampaignPlayer, enemy: PortCampaignPlayer) -> Vector3:
	var offset := avatar.global_position - enemy.global_position
	offset.y = 0.0
	var distance := offset.length()
	var preferred := 18.0
	if avatar.combat.selected_weapon == Weapon.Id.MELEE:
		preferred = minf(3.0, avatar.combat._abilities.reach * 0.8)
	if avatar.combat.selected_weapon in [Weapon.Id.SHOTGUN, Weapon.Id.AUTO_SHOTGUN, Weapon.Id.FLAMETHROWER]:
		preferred = 8.0
	var away := offset.normalized() if distance > 0.1 else Vector3.RIGHT
	_strafe = -_strafe if _random.randf() < 0.15 else _strafe
	var destination := avatar.global_position + away.cross(Vector3.UP) * _strafe * 4.0
	if distance > preferred + 5.0 or distance < preferred * 0.5:
		destination = enemy.global_position + away * preferred
	var path := _navigation.route(avatar.global_position, destination)
	if not path.is_empty():
		return path[path.size() - 1]
	# Long backpedals often point off a ledge or behind a wall. Try shorter, navigable
	# escape steps before accepting a stationary firing position.
	if distance < 6.0:
		for side in [0.0, 0.8, -0.8, 1.5, -1.5]:
			var retreat := away.rotated(Vector3.UP, side)
			path = _navigation.route(avatar.global_position, avatar.global_position + retreat * 3.0)
			if not path.is_empty() and path[path.size() - 1].distance_to(avatar.global_position) > 1.0:
				return path[path.size() - 1]
	# A visible opponent across a gap is shootable but not necessarily walkable.
	return avatar.global_position


func _set_goal(next_state: State, destination: Vector3, key: String, item: PortEquipmentPickup) -> void:
	if key != _goal_key or state != next_state:
		_progress_position = Vector3.INF
		_progress_left = 0.0
		if _debug:
			print("Arena bot %s: %s -> %s (%s)" % [
				_agent.get_parent().name, State.keys()[state], State.keys()[next_state], key])
	if not _goal.is_finite() or _goal.distance_to(destination) > 1.0:
		_repath_left = 0.0
	state = next_state
	_agent.target_desired_distance = 0.45 if state == State.SEEK else 0.8
	_goal = destination
	_goal_key = key
	_pickup = item
	_goal_left = 10.0


## Measure progress over a time window, not per-frame displacement (which depends on FPS).
func _update_progress(delta: float, avatar: PortCampaignPlayer, moving: bool) -> void:
	if not moving or _recover_left > 0.0 or avatar._frozen_units > 0.0:
		_progress_position = avatar.global_position
		_progress_left = 0.0
		return
	if not _progress_position.is_finite():
		_progress_position = avatar.global_position
	_progress_left += delta
	if _progress_left < 1.5:
		return
	if avatar.global_position.distance_to(_progress_position) < 0.75:
		if not _goal_key.is_empty():
			_blocked[_goal_key] = _age + 8.0
		var away := _progress_position - _goal
		away.y = 0.0
		var retreat := away.normalized().rotated(Vector3.UP, _random.randf_range(-0.7, 0.7))
		var path := _navigation.route(avatar.global_position, avatar.global_position + retreat * 3.0)
		_recover_direction = Vector3.ZERO
		if not path.is_empty():
			_recover_direction = (path[path.size() - 1] - avatar.global_position).normalized()
			_recover_direction.y = 0.0
		_recover_left = 0.6
		_goal = Vector3.INF
		_goal_key = ""
		_pickup = null
		_think_left = _recover_left
		state = State.RECOVER
	_progress_position = avatar.global_position
	_progress_left = 0.0


func _should_fire(avatar: PortCampaignPlayer, target: PortCampaignPlayer,
		visible: bool, yaw: float, pitch: float) -> bool:
	if not visible or _reaction_left > 0.0:
		return false
	var aim := target.arena_aim_point() - (avatar.global_position + Vector3.UP * avatar.eye_height)
	var distance := aim.length()
	var weapon := avatar.combat.selected_weapon
	if weapon == Weapon.Id.MELEE:
		var horizontal := target.global_position - avatar.global_position
		horizontal.y = 0.0
		if horizontal.length() > avatar.combat._abilities.reach + target._profile.radius * 0.5:
			return false
		# Melee swings follow body yaw, not the eye-to-target pitch at touching distance.
		aim = horizontal
		pitch = 0.0
	if weapon in [Weapon.Id.GRENADE_LAUNCHER, Weapon.Id.CLUSTER_LAUNCHER,
			Weapon.Id.ROCKET_LAUNCHER, Weapon.Id.HOMING_LAUNCHER] and distance < 7.0:
		return false
	var forward := Vector3(-sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch))
	if forward.dot(aim.normalized()) < cos(0.18):
		return false
	if _wait_left <= 0.0:
		_fire_left = _random.randf_range(0.15, 0.4)
		_wait_left = _fire_left + REACTION[skill] * _random.randf_range(0.5, 1.0)
	return _fire_left > 0.0


## Player input uses positive Y for forward, unlike Godot's negative-Z world forward.
static func _world_motion(direction: Vector3, yaw: float) -> Vector2:
	var local := direction.rotated(Vector3.UP, -yaw)
	return Vector2(local.x, -local.z).limit_length()


static func _clear_line(avatar: PortCampaignPlayer, origin: Vector3, target: Vector3) -> bool:
	var query := PhysicsRayQueryParameters3D.create(origin, target, PortCombatController.MASK_WORLD)
	return avatar.get_world_3d().direct_space_state.intersect_ray(query).is_empty()


## Available to focused checks and live inspection without exposing AI internals over the network.
func diagnostics() -> Dictionary:
	return {"state": State.keys()[state], "goal": _goal, "goal_key": _goal_key,
		"target": _target_id, "last_seen": _last_seen, "memory": _memory_left,
		"path": _agent.get_current_navigation_path() if is_instance_valid(_agent) and _goal.is_finite()
			else PackedVector3Array()}
