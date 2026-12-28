extends RefCounted
## Host-owned objectives and their lightweight replica. Only the host changes
## scores, infects players, chooses flag carriers and creates the next wave.

const Rules := preload("res://scripts/arena/match_rules.gd")
const Weapon := preload("res://scripts/combat/weapon.gd")
const TeamColors := preload("res://scripts/arena/team_colors.gd")
const FLAG_REACH := 3.2
const FLAG_RETURN_SECONDS := 10.0
const PREDATOR_HEALTH := 200
const PREDATOR_SPEED := 1.5
const WAVE_DELAY := 5.0
const WAVE_SKINS := [&"cast:enemies-hellbear", &"cast:enemies-helldfox", &"cast:enemies-hellcroc",
	&"cast:enemies-hellarma", &"cast:enemies-hellcham"]
var mode := Rules.Mode.FREE
var predator := 0
var infected: Array[int] = []
var wave := 0
var outcome := &""
var _game: PortArenaSession
var _round: PortArenaRound
var _flags: Dictionary = {}
var _bases: Dictionary = {}
var _carriers := {1: 0, 2: 0}
# Absence from both carriers and drops means that the flag is home.
var _drops: Dictionary = {}
var _return_in: Dictionary = {}
var _next_wave := 0.0
var _roles: Dictionary = {}


## Prepare objective markers on all peers using deterministic spawn coordinates.
func setup(game: PortArenaSession, flags: int, ids: Array[int]) -> void:
	_game = game
	_round = game._round
	mode = Rules.mode(flags)
	if mode == Rules.Mode.PREDATOR:
		predator = ids[posmod(game._round_number - 1, ids.size())]
	elif mode == Rules.Mode.CTF:
		_create_flags()
	elif mode == Rules.Mode.INFECTION and ids.size() > 1:
		infected.append(ids[posmod(game._round_number, ids.size())])


## Populate solo zombie matches and reserve a finite default for untimed infection.
func start() -> void:
	if mode == Rules.Mode.INFECTION:
		if _round.time_left == 0.0:
			_round.time_left = 300.0
		if infected.is_empty():
			_spawn_zombie(0)
	elif mode == Rules.Mode.SURVIVAL:
		_start_wave()
	refresh_roles()


## Dynamic roles define sides independently of pre-match team preferences.
func side_for(id: int) -> int:
	match mode:
		Rules.Mode.PREDATOR:
			return 1 if id == predator else 2
		Rules.Mode.INFECTION, Rules.Mode.SURVIVAL:
			return 1 if id in infected or _game.roster.get(id, {}).get("managed", false) else 2
		Rules.Mode.TEAM, Rules.Mode.CTF:
			return int(_game.roster[id].team)
	return 0


## Enforce a mode's loadout on spawn, on conversion and after changing an avatar.
func equip(id: int, fresh_spawn := false) -> void:
	var avatar := _game.actors[id]
	avatar.arena_rules = _game._rules
	var was_predator := avatar.arena_predator
	avatar.arena_predator = mode == Rules.Mode.PREDATOR and id == predator
	if mode == Rules.Mode.PREDATOR:
		# Always derive speed from the profile so repeated snapshots cannot compound it.
		avatar.maximum_speed = avatar._profile.maximum_speed * (PREDATOR_SPEED if avatar.arena_predator else 1.0)
		if avatar.arena_predator and (fresh_spawn or not was_predator) and avatar.health > 0:
			avatar.health = PREDATOR_HEALTH
	avatar.arena_infected = id in infected
	var combat := avatar.combat
	combat.arena_weapon = -1
	var team := side_for(id)
	avatar.set_arena_team(team)
	if avatar.arena_infected:
		combat.arena_weapon = Weapon.Id.MELEE
		combat.select_weapon(Weapon.Id.MELEE)
	elif mode == Rules.Mode.INSTAGIB:
		combat.grant_weapon(Weapon.Id.BEAM_GUN, 100)
		combat.arena_weapon = Weapon.Id.BEAM_GUN
		combat.select_weapon(Weapon.Id.BEAM_GUN)
		combat.debug_infinite_ammo = true
	elif _game._rules & Rules.Modifier.ROCKET and not combat.has_weapon(Weapon.Id.ROCKET_LAUNCHER):
		combat.grant_weapon(Weapon.Id.ROCKET_LAUNCHER, 12)
	_roles[id] = team


## Avoid rebuilding surface materials on every snapshot.
func refresh_roles() -> void:
	for id in _game.actors:
		var a := _game.actors[id]
		if _roles.get(id) != side_for(id) or a.arena_team != side_for(id):
			equip(id)


## The red hunter earns points for kills. A hunter's killer takes the role.
## In CTF individual frags are tracked separately from captures.
func death(victim: int, attacker: int) -> void:
	if _round.finished:
		return
	var frag := attacker != victim and _round.scores.has(attacker)
	match mode:
		Rules.Mode.PREDATOR:
			if attacker == predator and frag:
				_round.death(victim, attacker)
			elif victim == predator and frag:
				predator = attacker
				refresh_roles()
		Rules.Mode.CTF:
			for team in _carriers:
				if _carriers[team] == victim:
					_drop_flag(team, victim)
			if frag:
				_round.scores[attacker] += 1
		Rules.Mode.INFECTION, Rules.Mode.SURVIVAL:
			if frag:
				_round.scores[attacker] += 1
			if mode == Rules.Mode.INFECTION and victim not in infected:
				infected.append(victim)
				refresh_roles()
		_:
			_round.death(victim, attacker)


## In survival a fallen teammate returns only when the next wave begins.
func can_respawn() -> bool:
	return mode != Rules.Mode.SURVIVAL


## Reconcile disconnects, update objectives and handle zombie round endings.
func advance(delta: float) -> void:
	if mode == Rules.Mode.CTF:
		_flags_step(delta)
	elif mode == Rules.Mode.PREDATOR and not _game.actors.has(predator):
		predator = _game.actors.keys().front() if not _game.actors.is_empty() else 0
		refresh_roles()
	elif mode in [Rules.Mode.INFECTION, Rules.Mode.SURVIVAL]:
		var humans := 0
		var zombies := 0
		for id in _game.actors:
			var avatar := _game.actors[id]
			if avatar.health > 0:
				if id in infected:
					zombies += 1
				else:
					humans += 1
			elif mode == Rules.Mode.INFECTION and id in infected and avatar.can_recover() and id > 0:
				_game.respawn_participant(id)
		if humans == 0:
			_finish(false)
		elif _round.finished:
			_finish(mode == Rules.Mode.INFECTION)
		elif mode == Rules.Mode.INFECTION:
			if infected.is_empty():
				_finish(true)
		elif zombies == 0:
			if wave >= maxi(1, _round.score_limit if _round.score_limit > 0 else 10):
				_finish(true)
			else:
				_next_wave -= delta
				if _next_wave <= 0.0:
					_start_wave()


## Retain the side that won even when its last member was just eliminated.
func _finish(survived: bool) -> void:
	outcome = &"PORT_SURVIVORS_WIN" if survived else &"PORT_ZOMBIES_WIN"
	_round.finished = true


## Select the best member of the winning side for the victory camera.
func winner() -> int:
	if outcome.is_empty():
		return _round.winner()
	var best := 0
	for id in _round.scores:
		if (id in infected) == (outcome == &"PORT_ZOMBIES_WIN"):
			if best == 0 or _round.scores[id] > _round.scores[best]:
				best = id
	return best


## Reuse the previous wave's network participants and add one extra attacker.
func _start_wave() -> void:
	wave += 1
	_next_wave = WAVE_DELAY
	for id in _game.actors:
		if _game.actors[id].health <= 0:
			_game.respawn_participant(id)
	var free_slots := _game.MAX_PLAYERS - _game.roster.size() - _game._spectator_entries.size()
	var needed := mini(wave + 1, free_slots + infected.size())
	for i in range(infected.size(), needed):
		_spawn_zombie(i)


## Managed wave slots are removed when returning to the lobby.
func _spawn_zombie(index: int) -> void:
	var skin: StringName = WAVE_SKINS[index % WAVE_SKINS.size()]
	_game.add_bot("Zombie %02d" % (index + 1), index % 6, mini(2, wave / 3), skin, 1, true)


## Drop a missing carrier and discard any stale role before a peer rejoins.
func remove(id: int) -> void:
	infected.erase(id)
	_roles.erase(id)
	for team in _carriers:
		if _carriers[team] == id and _game.is_host():
			_drop_flag(team, id)


## Choose the most widely separated pair of starts on this particular arena.
func _create_flags() -> void:
	var distance := -1.0
	for a in _game._map.spawns:
		for b in _game._map.spawns:
			var span := a.global_position.distance_squared_to(b.global_position)
			if span > distance:
				distance = span
				_bases = {1: a.global_position, 2: b.global_position}
	if _game._map.ctf_bases.size() == 2:
		_bases = {1: _game._map.ctf_bases[0], 2: _game._map.ctf_bases[1]}
	for team in [1, 2]:
		var flag := Node3D.new()
		_game._map.add_child(flag)
		_flags[team] = flag
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = TeamColors.color(team)
		for part in [Vector3(0.11, 3.4, 0.11), Vector3(1.5, 0.95, 0.1)]:
			var mesh := BoxMesh.new()
			mesh.size = part
			var visual := MeshInstance3D.new()
			visual.mesh = mesh
			visual.material_override = material
			visual.position = Vector3(0, 1.7, 0) if part.x < 1 else Vector3(0.75, 2.85, 0)
			flag.add_child(visual)
		flag.global_position = _bases[team]
	_game.get_tree().physics_frame.connect(_ground_flags, CONNECT_ONE_SHOT)


## Wait until physics has registered the map before tracing both bases.
func _ground_flags() -> void:
	for team in _flags:
		_ground_flag(team)


## Spawn points include character clearance. Place the pole on the actual walkable surface.
func _ground_flag(team: int) -> void:
	if not is_instance_valid(_flags[team]):
		return
	var flag := _flags[team] as Node3D
	if not flag.is_inside_tree():
		return
	var start: Vector3 = _bases[team]
	var ray := PhysicsRayQueryParameters3D.create(start, start + Vector3.DOWN * 10.0, 1)
	var hit := flag.get_world_3d().direct_space_state.intersect_ray(ray)
	if not hit.is_empty():
		_bases[team] = hit.position
		flag.global_position = hit.position


## Keep CTF starts on the team's side when possible. Use all remaining
## markers if that side is full, with the enemy flag itself as a last resort.
func spawn_choices(team: int, available: Array[int]) -> Array[int]:
	if mode != Rules.Mode.CTF or team not in [1, 2]:
		return available
	var home: Array[int] = []
	var neutral: Array[int] = []
	for index in available:
		var point := _game._map.spawn_pose(index).origin
		var enemy_distance := point.distance_to(_bases[3 - team])
		if enemy_distance <= FLAG_REACH:
			continue
		neutral.append(index)
		if point.distance_to(_bases[team]) <= enemy_distance:
			home.append(index)
	var choices: Array[int] = home if not home.is_empty() else neutral if not neutral.is_empty() else available
	choices.sort_custom(func(a: int, b: int) -> bool:
		return _game._map.spawn_pose(a).origin.distance_squared_to(_bases[team]) \
			< _game._map.spawn_pose(b).origin.distance_squared_to(_bases[team]))
	var nearest: Array[int] = []
	if choices.is_empty():
		return available
	nearest.append(choices[0])
	return nearest


## Leave the flag at the carrier's last position, including out-of-bounds deaths.
## A short downward trace settles airborne drops without moving them through floors.
func _drop_flag(team: int, id: int) -> void:
	var runner := _game.actors.get(id) as PortCampaignPlayer
	var point: Vector3 = runner.global_position if runner != null else _flags[team].global_position
	var ray := PhysicsRayQueryParameters3D.create(point + Vector3.UP * 0.5, point + Vector3.DOWN * 6.0, 1)
	var hit := _game.get_world_3d().direct_space_state.intersect_ray(ray)
	_carriers[team] = 0
	_drops[team] = hit.get("position", point)
	_return_in[team] = FLAG_RETURN_SECONDS


## The host advances the timer even when no player can reach the drop.
func _flags_step(delta := 0.0) -> void:
	for team in [1, 2]:
		if _drops.has(team):
			_return_in[team] -= delta
			if _return_in[team] <= 0.00001:
				_return_flag(team)
				continue
			var recovered := false
			for actor in _game.actors.values():
				if actor.health > 0 and actor.arena_team == team \
						and actor.global_position.distance_to(_drops[team]) < FLAG_REACH:
					_return_flag(team)
					recovered = true
					break
			if recovered:
				continue
		var carrier := int(_carriers[team])
		if carrier != 0:
			var runner := _game.actors.get(carrier) as PortCampaignPlayer
			if runner == null or runner.health <= 0 or runner.arena_team == team:
				_drop_flag(team, carrier)
			elif _carriers[3 - team] == 0 and not _drops.has(3 - team) \
					and runner.global_position.distance_to(_bases[3 - team]) < FLAG_REACH:
				_carriers[team] = 0
				_round.team_scores[3 - team] += 1
				_round.scores[carrier] += 1
				_game.flag_cue.rpc(_game._round_number, true)
				if _round.score_limit > 0 and _round.team_scores[3 - team] >= _round.score_limit:
					_round.finished = true
			continue
		for id in _game.actors:
			var a := _game.actors[id]
			if a.health > 0 and a.arena_team == 3 - team and a.global_position.distance_to(_drops.get(team, _bases[team])) < FLAG_REACH:
				_carriers[team] = id
				_drops.erase(team)
				_return_in.erase(team)
				_game.flag_cue.rpc(_game._round_number, false)
				break


func _return_flag(team: int) -> void:
	_drops.erase(team)
	_return_in.erase(team)
	_carriers[team] = 0
	_game.flag_cue.rpc(_game._round_number, false, true)


## Keep the flag attached to the rendered runner between network updates.
func present() -> void:
	for team in _flags:
		var runner := _game.actors.get(_carriers[team]) as PortCampaignPlayer
		_flags[team].global_position = runner.global_position + Vector3.UP * 2.0 if runner != null else _drops.get(team, _bases[team])


## Give bots a destination even when there is no opponent in their view.
func bot_goal(id: int) -> Vector3:
	var bot := _game.actors[id]
	if mode == Rules.Mode.CTF:
		var team := bot.arena_team
		if _drops.has(team):
			return _drops[team]
		var thief := _game.actors.get(_carriers[team]) as PortCampaignPlayer
		if thief != null:
			return thief.global_position
		return _bases[team] if _carriers[3 - team] == id else _drops.get(3 - team, _bases[3 - team])
	if id in infected or mode == Rules.Mode.PREDATOR:
		var candidates: Array[PortCampaignPlayer] = []
		for other in _game.actors.values():
			if other.health > 0 and not bot.is_teammate(other):
				candidates.append(other)
		candidates.sort_custom(func(a: PortCampaignPlayer, b: PortCampaignPlayer) -> bool:
			return bot.global_position.distance_squared_to(a.global_position) \
				< bot.global_position.distance_squared_to(b.global_position))
		var navigation := _game._map.bot_navigation
		if is_instance_valid(navigation) and navigation.ready_for_paths():
			for other in candidates:
				if not navigation.route(bot.global_position, other.global_position).is_empty():
					return other.global_position
		if id in infected and not candidates.is_empty():
			return candidates[0].global_position # May require wall-climbing.
	return Vector3.INF


## Serialize only objective state. Avatar transforms use the normal snapshot.
func snapshot() -> Dictionary:
	return {"predator": predator, "infected": infected.duplicate(), "wave": wave,
		"flags": _carriers, "drops": _drops, "outcome": outcome}


## Apply the authoritative role and marker state to this client.
func receive(data: Dictionary) -> void:
	if data.is_empty():
		return
	predator = data.predator
	infected.assign(data.infected)
	wave = data.wave
	_carriers = data.flags
	_drops = data.drops
	outcome = data.outcome
	refresh_roles()


## Compose the local objective line in the viewer's language.
func summary() -> String:
	match mode:
		Rules.Mode.CTF:
			var line := PackedStringArray()
			for team in [1, 2]:
				var carrier: Dictionary = _game.roster.get(_carriers[team], {})
				var place := tr(&"PORT_FLAG_DROPPED") if _drops.has(team) else tr(&"PORT_FLAG_HOME")
				line.append("%s · %s" % [_game.team_name(team), carrier.get("name", place)])
			return "   ".join(line)
		Rules.Mode.PREDATOR:
			return tr(&"PORT_MODE_PREDATOR") + " · " + str(_game.roster.get(predator, {}).get("name", ""))
		Rules.Mode.INFECTION:
			return tr(&"PORT_MODE_INFECTION") + " · %d / %d" % [infected.size(), _game.actors.size()]
		Rules.Mode.SURVIVAL:
			var alive := 0
			for id in infected:
				if _game.actors.has(id) and _game.actors[id].health > 0:
					alive += 1
			return tr(&"PORT_WAVE") + " %d · %d" % [wave, alive]
	return ""
