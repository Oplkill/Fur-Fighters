extends SceneTree
## Focused AI/input checks, plus host/client bot lifecycle using real arena scenes.

const Bot := preload("res://scripts/arena/arena_bot.gd")
const Navigation := preload("res://scripts/arena/arena_navigation.gd")
const PLAYER := preload("res://scenes/player.tscn")

class BotWorld extends Node3D:
	var controller: RefCounted
	var actors: Dictionary[int, PortCampaignPlayer] = {}
	var equipment: PortEquipmentPool

	func _physics_process(delta: float) -> void:
		if controller != null:
			controller.advance(delta, -1, actors, equipment)

var _failures := 0


func _initialize() -> void:
	call_deferred("_check")


func _check() -> void:
	_expect(Bot._world_motion(Vector3.FORWARD, 0.0).is_equal_approx(Vector2(0, 1)),
		"Forward intent has the wrong sign for the shared player controller.")
	_expect(Bot._world_motion(Vector3.FORWARD.rotated(Vector3.UP, 1.0), 1.0).is_equal_approx(Vector2(0, 1)),
		"World motion is not converted relative to the bot's aim.")
	if "--arenas-only" in OS.get_cmdline_user_args():
		await _arenas()
	else:
		await _fixture()
		await _close_combat_fixture()
		await _network()
	if _failures == 0:
		print("PASS: arena bot focused checks.")
	quit(0 if _failures == 0 else 1)


func _fixture() -> void:
	var world := BotWorld.new()
	root.add_child(world)
	_box(world, Vector3(0, -1, 0), Vector3(80, 2, 64))
	_box(world, Vector3(0, 4, 0), Vector3(2, 8, 34))
	var avatar := _player(world, Vector3(-18, 0, 0))
	var enemy := _player(world, Vector3(18, 0, 10))
	enemy.set_physics_process(false)
	world.actors[-1] = avatar
	world.actors[2] = enemy
	var pool := PortEquipmentPool.new()
	world.add_child(pool)
	var medicine := PortEquipmentPickup.new()
	medicine.source_id = &"fixture_medicine"
	medicine.pickup_id = 2
	medicine.position = Vector3(18, 0, 0)
	pool.add_child(medicine)
	pool.bind_arena(world.actors, 1)
	world.equipment = pool
	var navigation := Navigation.new()
	world.add_child(navigation)
	navigation.build(world)
	await _wait_navigation(navigation)
	if not navigation.ready_for_paths():
		_expect(false, "Fixture navigation did not synchronize.")
		world.queue_free()
		return
	var bot := Bot.new(-1, 1)
	bot.bind(avatar, navigation)
	avatar.health = 25
	bot.advance(0.7, -1, world.actors, pool)
	_expect(bot.diagnostics().target == 0, "A bot discovered an opponent through a wall.")
	_expect(bot.diagnostics().goal_key == "pickup:fixture_medicine",
		"An injured bot did not choose the reachable medical pickup behind a wall.")
	world.controller = bot
	var detour := 0.0
	for frame in 1000:
		await physics_frame
		detour = maxf(detour, absf(avatar.global_position.z))
		if not medicine.active:
			break
	_expect(not medicine.active and avatar.health >= 75,
		"Bot failed to walk around the wall and collect health: %s %s" % [avatar.global_position, bot.diagnostics()])
	_expect(detour > 17.0, "Bot did not physically follow the wall detour.")
	# Acquisition in front, reaction delay and normal weapon execution.
	avatar.enter(Transform3D(Basis.IDENTITY, Vector3(-18, 0.5, 0)))
	enemy.enter(Transform3D(Basis.IDENTITY, Vector3(-18, 0.5, -12)))
	avatar.combat.grant_ammo(0, 30)
	bot.reset()
	var shots := avatar.combat.total_shots
	await _frames(12)
	_expect(avatar.combat.total_shots == shots, "Bot fired before its acquisition/reaction delay.")
	for frame in 100:
		await physics_frame
	_expect(bot.diagnostics().target == 2, "Bot failed to acquire a visible opponent.")
	_expect(avatar.combat.total_shots > shots, "Ordinary weapon input did not fire at a visible opponent.")
	# Touching movement spheres are already more than 2.5 eye-to-centre units apart.
	# A melee decision must not be rejected by that old point-distance threshold.
	enemy.global_position = avatar.global_position + Vector3.FORWARD * 2.5
	bot._choose_weapon(avatar.combat, 2.5)
	bot._reaction_left = 0.0
	bot._wait_left = 0.0
	_expect(avatar.combat.selected_weapon == 0 and bot._should_fire(avatar, enemy, true, 0.0, 0.0),
		"A touching opponent leaves the bot idle instead of counterattacking.")
	var goal := bot._combat_position(avatar, enemy)
	_expect(goal.distance_to(avatar.global_position) > 1.0, "Close combat has no reachable evasive/spacing goal.")
	avatar.combat.select_weapon(1)
	# Immobilize only this fixture's player to keep it from rounding the corner during memory checks.
	avatar.set_physics_process(false)
	enemy.enter(Transform3D(Basis.IDENTITY, Vector3(18, 0.5, 0)))
	var last_seen: Vector3 = bot.diagnostics().last_seen
	shots = avatar.combat.total_shots
	for frame in 40:
		await physics_frame
	_expect(bot.diagnostics().last_seen.is_equal_approx(last_seen),
		"Hidden opponent movement updated the bot's last-known position.")
	_expect(avatar.combat.total_shots == shots, "Bot fired through solid world geometry.")
	_expect(not (avatar._remote_buttons & PortCampaignPlayer.ARENA_FIRE),
		"Bot requested fire at an opponent behind a wall.")
	var recovered := false
	for frame in 420:
		await physics_frame
		recovered = recovered or bot.diagnostics().state == "RECOVER"
	_expect(bot.diagnostics().target == 0 and bot.diagnostics().memory <= 0.0,
		"Opponent memory did not expire.")
	_expect(recovered, "Immobilized bot did not enter stuck recovery.")
	var shotgun_ammo := PortEquipmentPickup.new()
	shotgun_ammo.pickup_id = 23
	_expect(bot._pickup_benefit(avatar, shotgun_ammo) == 0.0,
		"Bot wants ammunition for weapons it does not own.")
	shotgun_ammo.free()
	bot.reset()
	_expect(bot.diagnostics().state == "WAITING" and not bot.diagnostics().goal.is_finite(),
		"Respawn/reset retained stale decisions.")
	world.controller = null
	world.queue_free()
	await _frames(4)
	print("AI fixture: detour, useful pickup, perception, normal fire, memory, ammo relevance and reset checked.")


func _close_combat_fixture() -> void:
	var world := BotWorld.new()
	root.add_child(world)
	_box(world, Vector3(0, -1, 0), Vector3(50, 2, 50))
	var avatar := _player(world, Vector3.ZERO)
	var enemy := _player(world, Vector3(0, 0, -2.5))
	avatar.collision_layer = 4 | PortCombatController.MASK_RECEIVERS
	enemy.collision_layer = 4 | PortCombatController.MASK_RECEIVERS
	enemy.apply_character(load("res://generated/characters/profiles/1.tres"))
	avatar.health = 100
	enemy.health = 100
	avatar._age_units = 100
	enemy._age_units = 100
	enemy.combat.select_weapon(0)
	enemy.set_arena_input(Vector2.ZERO, PI, 0.0, PortCampaignPlayer.ARENA_FIRE | PortCampaignPlayer.ARENA_FIRST_PERSON)
	world.actors[-1] = avatar
	world.actors[2] = enemy
	var navigation := Navigation.new()
	world.add_child(navigation)
	navigation.build(world)
	await _wait_navigation(navigation)
	var bot := Bot.new(-1, 2)
	bot.bind(avatar, navigation)
	world.controller = bot
	var start := avatar.global_position
	var moved := 0.0
	for tick in 150:
		await physics_frame
		moved = maxf(moved, avatar.global_position.distance_to(start))
	_expect(avatar.combat.total_shots > 0 and enemy.health < 100,
		"A bot under actual close melee input never counterattacks: HP %d/%d, shots %d, buttons %d, movement %.2f, %s." % [
			avatar.health, enemy.health, avatar.combat.total_shots, avatar._remote_buttons, moved, bot.diagnostics()])
	_expect(moved > 1.0, "A pressured bot stays rooted: start %s, end %s, input %s, yaw %s, clip %s, physics %s." % [
		start, avatar.global_position, avatar._remote_motion, avatar.arena_look(), avatar._current_clip, avatar.is_physics_processing()])
	world.controller = null
	world.queue_free()
	await _frames(5)
	print("Close combat: real melee pressure, counterattack and physical spacing checked.")


func _network() -> void:
	var host := PortArenaSession.new()
	host.name = "BotHost"
	root.add_child(host)
	var port := 32000 + OS.get_process_id() % 10000
	var error := host.host(&"homew_dm", port, "Host", 0, 0, 0, "127.0.0.1")
	_expect(error == OK, "Could not open the focused ENet host.")
	if error != OK:
		host.queue_free()
		return
	var client := PortArenaSession.new()
	client.name = "BotClient"
	root.add_child(client)
	_expect(client.join("127.0.0.1", port, "Client", 1) == OK, "Could not join focused ENet host.")
	await _until(func() -> bool: return host.roster.size() == 2 and client.roster.size() == 2)
	client.set_ready(true)
	await _until(func() -> bool:
		for entry in host.roster.values():
			if not entry.ready:
				return false
		return host.roster.size() == 2)
	_expect(host.request_start(), "Host could not start the arena.")
	await _until(func() -> bool: return client.phase == PortArenaSession.Phase.PLAYING)
	_expect(host._map.bot_navigation == null and client._map.bot_navigation == null,
		"Navigation was generated without any bots.")
	var id := host.add_bot("RouteBot", 0, 1)
	_expect(id < 0, "Host failed to add an arena bot.")
	await _until(func() -> bool: return client.actors.has(id))
	await _wait_navigation(host._map.bot_navigation)
	_expect(client._map.bot_navigation == null, "Client generated authoritative AI/navigation.")
	_expect(client._bots.is_empty() and not client.actors[id].has_node("ArenaBotAgent"),
		"Client replica runs its own bot brain or navigation agent.")
	_expect(host.actors[id].has_node("ArenaBotAgent"), "Host bot lacks its navigation agent.")
	var position := host.actors[id].global_position
	await _frames(180)
	_expect(host.actors[id].global_position.distance_to(position) > 1.0,
		"Bot did not move on the real arena: %s" % host._bots[id].diagnostics())
	_expect(client.actors[id].global_position.distance_to(host.actors[id].global_position) < 10.0,
		"Bot movement did not replicate to the client.")
	_expect(host.update_bot(id, "ChangedBot", 2, 2), "Live bot character/skill update failed.")
	await _frames(4)
	_expect(host._bots[id].skill == 2 and client.actors[id].character_index == 2,
		"Bot settings were not retained or replicated.")
	host.actors[id].health = 0
	await _frames(150)
	_expect(host.actors[id].health > 0, "Defeated bot failed to respawn.")
	var extras: Array[int] = []
	for index in 13:
		extras.append(host.add_bot("LoadBot%d" % index, 0, index % 3))
	await _until(func() -> bool: return client.actors.size() == PortArenaSession.MAX_PLAYERS)
	await _frames(120)
	_expect(host._bots.size() == 14 and not extras.has(0), "A full 16-participant round did not retain all bots.")
	for extra in extras:
		_expect(host.actors[extra].has_node("ArenaBotAgent"), "Full-round bot lost its navigation agent.")
		host.remove_bot(extra)
	_expect(host.remove_bot(id), "Bot removal failed.")
	await _until(func() -> bool: return client.actors.size() == 2)
	_expect(not host._bots.has(id) and not host.actors.has(id), "Bot removal retained host AI state.")
	host._show_results.rpc({}, 0)
	await _frames(4)
	host._advance_victory(15.0)
	await _frames(4)
	_expect(host.request_start(), "Rematch failed.")
	await _frames(8)
	id = host.add_bot("RematchBot", 0, 1)
	await _wait_navigation(host._map.bot_navigation)
	_expect(host._map.bot_navigation.cache_hit, "Rematch did not reuse unchanged generated navigation.")
	host.set_physics_process(false)
	client.set_physics_process(false)
	host._clear_world()
	client._clear_world()
	host.queue_free()
	client.queue_free()
	await _frames(5)
	print("ENet: host-only AI, input/replicas, character/skill, respawn, 16 participants, removal, rematch/cache and cleanup checked.")


## Optional geometry acceptance matrix; no campaign simulation or rendering.
func _arenas() -> void:
	var directory := DirAccess.open("res://scenes/arenas")
	for file in directory.get_files():
		if not file.ends_with(".tscn"):
			continue
		var filter := ""
		for argument in OS.get_cmdline_user_args():
			if argument.begins_with("--arena="):
				filter = argument.trim_prefix("--arena=")
		if not filter.is_empty() and file != filter + ".tscn":
			continue
		var arena := (load("res://scenes/arenas/" + file) as PackedScene).instantiate() as PortArenaMap
		root.add_child(arena)
		var navigation := arena.ensure_bot_navigation()
		await _wait_navigation(navigation)
		_expect(navigation.ready_for_paths(), "Automatic bake failed for " + file)
		var connected := 0
		var total := 0
		if navigation.ready_for_paths():
			# Authored spawn markers can hover several units above the floor; players fall first.
			var grounded := PackedVector3Array()
			for spawn in arena.spawns:
				var ray := PhysicsRayQueryParameters3D.create(spawn.global_position + Vector3.UP * 0.25,
					spawn.global_position - Vector3.UP * 32.0, 1)
				var hit := arena.get_world_3d().direct_space_state.intersect_ray(ray)
				if not hit.is_empty():
					grounded.append(hit.position)
			for spawn in grounded:
				for other in grounded:
					if other == spawn:
						continue
					total += 1
					if not navigation.route(spawn, other).is_empty():
						connected += 1
		print("Arena %s: %d/%d spawn routes reachable on static walking mesh." % [file, connected, total])
		_expect(connected > 0, "No authored spawn pair is walkable on " + file)
		arena.queue_free()
		await _frames(4)


func _player(parent: Node3D, at: Vector3) -> PortCampaignPlayer:
	var player := PLAYER.instantiate() as PortCampaignPlayer
	player.local_audio_listener = false
	player.campaign_spawn_protection = false
	parent.add_child(player)
	player.apply_character(load("res://generated/characters/profiles/0.tres"))
	player.use_remote_controls()
	player.enter(Transform3D(Basis.IDENTITY, at + Vector3.UP * 0.5))
	return player


func _box(parent: Node3D, at: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 9
	body.position = at
	parent.add_child(body)
	var collider := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	collider.shape = shape
	body.add_child(collider)


func _wait_navigation(navigation: Navigation) -> void:
	await _until(func() -> bool: return navigation.ready_for_paths() or navigation.failed)
	_expect(navigation.ready_for_paths(), "Navigation did not become ready.")


func _frames(count: int) -> void:
	for frame in count:
		await physics_frame


func _until(predicate: Callable) -> void:
	var deadline := Time.get_ticks_msec() + 20000
	while not predicate.call() and Time.get_ticks_msec() < deadline:
		await physics_frame
	_expect(predicate.call(), "Timed out waiting for arena lifecycle/synchronization.")


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error(message)
