extends SceneTree
## Instagib timing, Predator damage and disconnected-island Survival regression.

const Rules := preload("res://scripts/arena/match_rules.gd")
const Objectives := preload("res://scripts/arena/arena_objectives.gd")
const Lifetime := preload("res://scripts/materials/material_lifetime.gd")
const PLAYER := preload("res://scenes/player.tscn")

class FixtureMap extends PortArenaMap:
	func _ready() -> void:
		pass

var _failures := 0


func _initialize() -> void:
	call_deferred("_check")


func _check() -> void:
	await _damage()
	await _survival()
	await _network()
	print("PASS: 2.5s Instagib, ordinary Predator damage, connected bot spawns/goals and stranded wave recovery." \
		if _failures == 0 else "FAIL: %d checks." % _failures)
	quit(0 if _failures == 0 else 1)


func _damage() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var source := _player(world, Vector3.ZERO)
	var target := _player(world, Vector3(15, 0, 0))
	source.arena_predator = true
	source.arena_rules = Rules.encode(Rules.Mode.PREDATOR, 8)
	target.arena_rules = source.arena_rules
	source.arena_rebalance = true
	target.arena_rebalance = true
	source.set_arena_team(1)
	target.set_arena_team(2)
	var packet := PortDamagePacket.new()
	packet.source_actor = source
	packet.amount = 3
	packet.weapon_id = 1
	packet.category = 3
	packet.kind = PortDamagePacket.Kind.BULLET
	target.receive_damage(packet)
	_expect(target.health == 85, "Predator pistol is lethal instead of normal 15 HP damage.")
	source.arena_predator = false
	target.health = 100
	target.receive_damage(packet)
	_expect(target.health == 85, "Non-Predator weapon damage changed.")
	target.health = 100
	target.arena_rules = Rules.encode(Rules.Mode.INSTAGIB, 0)
	target.receive_damage(packet)
	_expect(target.health == 0, "Instagib stopped killing in one hit.")
	source.combat.grant_weapon(11, 100)
	source.combat.select_weapon(11)
	source.combat.arena_weapon = 11
	source.combat.cooldown = 0
	var origin := Vector3(0, 3, 0)
	source.combat.step(0.0, true, origin, Vector3.FORWARD)
	var shots := source.combat.total_shots
	_expect(is_equal_approx(source.combat.instagib_reload, 2.5), "Instagib reload is not 2.5 seconds.")
	source.combat.step(2.49, true, origin, Vector3.FORWARD)
	_expect(source.combat.total_shots == shots, "Instagib fired before 2.5 seconds.")
	source.combat.step(0.01, true, origin, Vector3.FORWARD)
	_expect(source.combat.total_shots == shots + 1, "Instagib cannot fire at the 2.5-second boundary.")
	Lifetime.retire(world)
	await _frames(5)


func _survival() -> void:
	var host := PortArenaSession.new()
	root.add_child(host)
	var port := 43000 + OS.get_process_id() % 10000
	host.host(&"homew_dm", port, "Human", 4, 0, 0, "127.0.0.1", Rules.encode(Rules.Mode.SURVIVAL, 0))
	host.set_physics_process(false)
	host.phase = PortArenaSession.Phase.PLAYING
	host.roster[1].spawn = 0
	var arena := FixtureMap.new()
	host.add_child(arena)
	host._map = arena
	_floor(arena, Vector3.ZERO, Vector3(40, 2, 30))
	_floor(arena, Vector3(44, 0, 0), Vector3(16, 2, 30))
	for point in [Vector3(-18, 1, 0), Vector3(15, 1, 0), Vector3(40, 1, 0),
			Vector3(48, 1, 0), Vector3(130, 20, 0)]:
		var marker := Marker3D.new()
		marker.position = point
		arena.add_child(marker)
		arena.spawns.append(marker)
	host._round = PortArenaRound.new([1], 0, 0)
	host.objectives = Objectives.new()
	host.objectives.setup(host, host._rules, [1])
	host._spawn(1)
	host.local_player.set_physics_process(false)
	var zombie := host.add_bot("Zombie", 0, 1, &"", 1, true)
	var helper := host.add_bot("Blue helper", 4, 1, &"", 2)
	for id in [zombie, helper]:
		host.actors[id].set_physics_process(false)
		host.actors[id].global_position = Vector3(40, 0.5, 0)
	var navigation := arena.bot_navigation
	var deadline := Time.get_ticks_msec() + 20000
	while not navigation.ready_for_paths() and not navigation.failed and Time.get_ticks_msec() < deadline:
		await physics_frame
	_expect(navigation.ready_for_paths(), "Fixture navigation did not synchronize.")
	var eligible := host._bot_spawn_choices(zombie, [0, 1, 2, 3, 4])
	_expect(eligible == [0, 1], "An isolated helper or void marker still attracts zombie spawns.")
	for seed_value in 64:
		host._spawn_random.seed = seed_value
		_expect(host._random_spawn_index(zombie) in [0, 1], "Random bot spawn escaped the connected component.")
	host.actors[zombie].health = 37
	host.actors[zombie]._age_units = 100.0
	var inventory := host.actors[zombie].combat.inventory_state()
	var life := host.actors[zombie].arena_life
	host._check_bot_spawn(zombie, 2.1)
	_expect(host.actors[zombie].arena_life == life + 1 \
		and host._bot_position_reachable(zombie, host.actors[zombie].global_position),
		"Pre-bake zombie spawn was not repaired after navigation became ready.")
	_expect(host.actors[zombie].health == 37 and host.actors[zombie]._age_units == 100.0 \
		and host.actors[zombie].combat.inventory_state() == inventory and host._round.scores[zombie] == 0,
		"Recovery healed/rearmed the zombie, granted protection or changed scores.")
	host.actors[zombie].global_position = Vector3(15, 0.5, 0)
	_expect(host.objectives.bot_goal(zombie) == host.local_player.global_position,
		"Zombie chose the closer, unreachable blue helper over the reachable human.")
	var brain = host._bots[zombie]
	brain.objective = host.actors[helper].global_position
	brain._choose_goal(host.actors[zombie], null, null)
	_expect(brain._goal_key != "objective", "Bot accepted an unreachable forced objective.")
	host._check_bot_spawn(helper, 2.1)
	_expect(host._bot_position_reachable(helper, host.actors[helper].global_position),
		"Random blue helper remained stranded away from the human.")
	# Later displacement is recovered only after a sustained no-route interval.
	host.actors[zombie].global_position = Vector3(48, 0.5, 0)
	life = host.actors[zombie].arena_life
	brain._unreachable_time = 0.0
	for step in 3:
		host._check_bot_spawn(zombie, 2.1)
	_expect(host.actors[zombie].arena_life == life, "Managed zombie recovery triggered immediately in combat.")
	host._check_bot_spawn(zombie, 2.1)
	_expect(host.actors[zombie].arena_life == life + 1, "A later stranded zombie can block the wave forever.")
	host.actors[zombie].health = 0
	host.objectives._start_wave()
	for id in host.objectives.infected:
		_expect(host._bot_position_reachable(id, host.actors[id].global_position),
			"Wave revival/addition placed a zombie on a disconnected island.")
	# Unreachable markers stay excluded even if every connected marker is occupied.
	host.actors[helper].global_position = arena.spawn_pose(1).origin - Vector3.UP * 0.5
	_expect(host._random_spawn_index(zombie) in [0, 1], "Occupied valid starts caused fallback to an invalid island.")
	host._connection_closed()
	host.queue_free()
	await _frames(5)


func _player(world: Node3D, at: Vector3) -> PortCampaignPlayer:
	var player := PLAYER.instantiate() as PortCampaignPlayer
	player.local_audio_listener = false
	world.add_child(player)
	player.apply_character(load("res://generated/characters/profiles/4.tres"))
	player.global_position = at
	player.set_physics_process(false)
	player.use_remote_controls()
	player._age_units = 100
	return player


func _network() -> void:
	var host := PortArenaSession.new()
	root.add_child(host)
	var view := SubViewport.new()
	view.own_world_3d = true
	view.size = Vector2i(320, 180)
	root.add_child(view)
	var client := PortArenaSession.new()
	view.add_child(client)
	var port := 44000 + OS.get_process_id() % 10000
	host.host(&"homew_dm", port, "Host", 4, 0, 0, "127.0.0.1", Rules.encode(Rules.Mode.SURVIVAL, 0))
	client.join("127.0.0.1", port, "Client", 4)
	await _until(func() -> bool: return client.roster.size() == 2, "ENet client did not join.")
	var remote := client._api.get_unique_id()
	client.set_ready(true)
	await _until(func() -> bool: return host.roster[remote].ready, "Ready failed.")
	host.request_start()
	host.set_physics_process(false)
	for actor in host.actors.values():
		actor.set_physics_process(false)
	await _until(func() -> bool: return client.phase == PortArenaSession.Phase.PLAYING, "Survival round did not start.")
	client.set_physics_process(false)
	var zombie: int = host.objectives.infected[0]
	await _until(func() -> bool: return client.actors.has(zombie), "Zombie did not replicate.")
	var actor := host.actors[zombie]
	var inventory := actor.combat.inventory_state()
	var life := actor.arena_life
	actor.health = 43
	actor._age_units = 100
	host._round.scores[zombie] = 3
	var marker: int = (int(host.roster[zombie].spawn) + 1) % host._map.spawns.size()
	host._relocate_bot.rpc(zombie, marker, actor.health)
	await _until(func() -> bool: return client.actors[zombie].arena_life == life + 1, "Bot recovery life did not replicate.")
	_expect(client.actors[zombie].health == 43 and actor.health == 43 and actor._age_units == 100 \
		and host._round.scores[zombie] == 3, "Reliable recovery changed HP/protection/score.")
	_expect(client.actors[zombie].global_position.is_equal_approx(actor.global_position) \
		and client.actors[zombie].combat.inventory_state() == inventory, "Client recovered the bot to a different position/loadout.")
	host._connection_closed()
	client._connection_closed()
	host.queue_free()
	view.queue_free()
	await _frames(5)


func _until(predicate: Callable, message: String) -> void:
	for index in 180:
		if predicate.call():
			return
		await physics_frame
	_expect(false, message)


func _floor(parent: Node3D, at: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.position = at - Vector3.UP
	parent.add_child(body)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)


func _frames(count: int) -> void:
	for index in count:
		await physics_frame


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error(message)
