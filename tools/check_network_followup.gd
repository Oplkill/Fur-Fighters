extends SceneTree
## Focused combat, CTF, retained-death spectator, room lifecycle and render retirement.
const PLAYER := preload("res://scenes/player.tscn")
const Rules := preload("res://scripts/arena/match_rules.gd")
const Settings := preload("res://scripts/game_settings.gd")
const Lifetime := preload("res://scripts/materials/material_lifetime.gd")
const Balance := preload("res://scripts/arena/weapon_balance.gd")
var _failures := 0


func _initialize() -> void:
	call_deferred("_check")


func _check() -> void:
	await _combat()
	await _network()
	await _climbing()
	await _retirement()
	print("PASS: held pistol, rebalance freeze/explosives, CTF returns/spawns, wave spectator/scores, room map/return and materials." \
		if _failures == 0 else "FAIL: %d checks." % _failures)
	quit(0 if _failures == 0 else 1)


func _combat() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var source := _player(world, Vector3.ZERO)
	var target := _player(world, Vector3(15, 0, 0))
	source.combat.select_weapon(1)
	var before := source.combat.total_shots
	source.combat.step(0.0, true, Vector3.UP, Vector3.FORWARD)
	source.combat.step(0.99, true, Vector3.UP, Vector3.FORWARD)
	_expect(source.combat.total_shots == before + 1, "Held pistol repeats too soon.")
	source.combat.step(0.01, true, Vector3.UP, Vector3.FORWARD)
	_expect(source.combat.total_shots == before + 2, "Held pistol did not repeat after a second.")
	var packet := PortDamagePacket.new()
	packet.source_actor = source
	packet.amount = 210
	packet.weapon_id = 13
	packet.category = 17
	source.arena_rebalance = true
	target.arena_rebalance = true
	for hp in [100, 20, 19]:
		target.health = hp
		target._arena_slow_seconds = 0
		target._frozen_units = 0
		target.receive_damage(packet)
		_expect(target.health == hp, "Freeze status dealt HP damage.")
		_expect((target._frozen_units > 0) == (hp < 20) and (target._arena_slow_seconds == 2.0) == (hp >= 20),
			"Freeze HP threshold/slow duration is wrong.")
	target._frozen_units = 0
	target._sync_frozen_visual()
	target.health = 100
	target.arena_rebalance = false
	target.receive_damage(packet)
	_expect(target._frozen_units == 210, "Campaign/unchecked freeze was changed.")
	_expect(Balance.DAMAGE[6] == 90 and Balance.DAMAGE[8] == 95 and Balance.DAMAGE[9] == 90,
		"Rebalance explosive peaks still guarantee a 100 HP one-shot.")
	Lifetime.retire(world)
	await _frames(6)


func _network() -> void:
	var lobby := preload("res://scenes/arena_lobby.tscn").instantiate()
	root.add_child(lobby)
	var host: PortArenaSession = lobby.arena
	var view := SubViewport.new()
	view.own_world_3d = true
	view.size = Vector2i(320, 180)
	root.add_child(view)
	var client := PortArenaSession.new()
	view.add_child(client)
	var port := 45000 + OS.get_process_id() % 10000
	var flags := Rules.encode(Rules.Mode.CTF, 8)
	host.host(&"homew_dm", port, "Host", 4, 0, 0, "127.0.0.1", flags, &"", 1)
	lobby._enter_room(&"PORT_ARENA_WAITING")
	client.join("127.0.0.1", port, "Client", 4, &"", 2)
	await _until(func() -> bool: return client.roster.size() == 2, "Client failed to join.")
	var remote := client._api.get_unique_id()
	client.set_ready(true)
	await _until(func() -> bool: return host.roster[remote].ready, "Ready failed.")
	host.request_start()
	await _until(func() -> bool: return client.phase == PortArenaSession.Phase.PLAYING, "CTF failed to start.")
	host.set_physics_process(false)
	client.set_physics_process(false)
	for actor in host.actors.values():
		actor.set_physics_process(false)
	var goals = host.objectives
	goals._drops[1] = host.local_player.global_position
	goals._return_in[1] = 10.0
	var old_score: int = host._round.scores[1]
	goals._flags_step(0.0)
	_expect(not goals._drops.has(1) and goals._carriers[1] == 0 and host._round.scores[1] == old_score,
		"Own flag was not immediately returned, or recovery awarded a frag.")
	var choices: Array[int] = []
	choices.assign(range(host._map.spawns.size()))
	var chosen: Array[int] = goals.spawn_choices(1, choices)
	for index in choices:
		_expect(host._map.spawn_pose(chosen[0]).origin.distance_squared_to(goals._bases[1]) \
			<= host._map.spawn_pose(index).origin.distance_squared_to(goals._bases[1]) + 0.01,
			"CTF did not prefer the nearest home spawn.")
	# Rebalanced slow is delivered by the real combat receive path and snapshot.
	host.local_player._age_units = 100
	var freeze := PortDamagePacket.new()
	freeze.source_actor = host.actors[remote]
	freeze.amount = 210
	freeze.category = 17
	freeze.weapon_id = 13
	host.local_player.receive_damage(freeze)
	client.actors[1].apply_arena_pose(host.local_player.read_arena_pose(), false, 1.0, 0.0)
	_expect(client.actors[1]._arena_slow_seconds == 2.0 and client.actors[1]._frozen_units == 0,
		"Client did not receive slow status.")
	lobby._leave_match()
	await _until(func() -> bool: return client.phase == PortArenaSession.Phase.LOBBY, "Host leave did not return guests to lobby.")
	_expect(host.connected() and client.connected() and host.actors.is_empty() and client.actors.is_empty(),
		"Returning to the room disconnected peers or retained live actors.")
	if DisplayServer.get_name() != "headless" and "--capture-followup" in OS.get_cmdline_user_args():
		await _frames(3)
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("/tmp/opencode/network-followup-lobby.png")
	host.select_map(&"final_dm")
	await _until(func() -> bool: return client._arena_key == &"final_dm", "Room map selection did not replicate.")
	_expect(lobby._room_map_row.visible and not lobby._room_map.disabled and not host.roster[remote].ready,
		"Room map UI/readiness was not updated.")
	client.select_map(&"homew_dm")
	_expect(host._arena_key == &"final_dm", "A guest changed the host's map.")
	host.select_map(&"homew_dm")
	host.configure_room(false, true, Rules.encode(Rules.Mode.SURVIVAL, 8))
	client.set_ready(true)
	await _until(func() -> bool: return host.roster[remote].ready, "Survival readiness failed.")
	host.request_start()
	await _until(func() -> bool: return client.phase == PortArenaSession.Phase.PLAYING, "Survival rematch failed.")
	for actor in host.actors.values():
		actor.set_physics_process(false)
	host._round.scores[1] = 9
	host.local_player.health = 0
	host._update_fallen_view(2.99)
	_expect(not host.is_spectator(), "Fallen survivor spectates before three seconds.")
	host._update_fallen_view(0.02)
	_expect(host.is_spectator() and host.actors.has(1) and host._round.scores[1] == 9,
		"Automatic spectator removed the actor or its score.")
	host.objectives._start_wave()
	_expect(not host.is_spectator() and host.local_player.health > 0 and host._round.scores[1] == 9,
		"Wave did not restore the player/camera with scores retained.")
	host.return_room_to_lobby()
	await _until(func() -> bool: return client.phase == PortArenaSession.Phase.LOBBY, "Second lobby return failed.")
	host._connection_closed()
	client._connection_closed()
	lobby.queue_free()
	view.queue_free()
	await _frames(6)


func _climbing() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var zombie := _player(world, Vector3(0, 0, 2))
	zombie.arena_infected = true
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	world.add_child(wall)
	var collider := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(20, 12, 8)
	collider.shape = box
	collider.position = Vector3(0, 5, -3.5)
	wall.add_child(collider)
	await _frames(2)
	var brain := preload("res://scripts/arena/arena_bot.gd").new(-1)
	brain.objective = Vector3(0, 11, -5)
	brain._climb_needed = true
	brain._update_wall_climb(zombie, 0.1)
	_expect(not zombie.arena_zombie_climb.is_zero_approx(), "Zombie did not recognize the blocking wall.")
	var height := zombie.global_position.y
	for step in 30:
		zombie._physics_process(1.0 / 60.0)
	_expect(zombie.global_position.y > height + 2.0, "Zombie cannot physically climb.")
	_expect(zombie.global_position.z > -1.0, "Zombie passed through the wall.")
	for step in 180:
		zombie.arena_zombie_climb = Vector3.ZERO
		brain._update_wall_climb(zombie, 1.0 / 60.0)
		zombie._physics_process(1.0 / 60.0)
	_expect(zombie.global_position.z < 0 and zombie.global_position.y >= 10.5,
		"Zombie climbed upward but could not cross the ledge onto the roof.")
	zombie.arena_infected = false
	zombie.arena_zombie_climb = Vector3.ZERO
	brain._update_wall_climb(zombie, 0.1)
	_expect(zombie.arena_zombie_climb.is_zero_approx(), "Non-zombies gained wall climbing.")
	Lifetime.retire(world)
	await _frames(6)


func _retirement() -> void:
	var world := Node3D.new()
	root.add_child(world)
	for iteration in 8:
		for index in 24:
			var visual := MeshInstance3D.new()
			var mesh := SphereMesh.new()
			mesh.material = StandardMaterial3D.new()
			visual.mesh = mesh
			visual.material_override = StandardMaterial3D.new()
			world.add_child(visual)
			Lifetime.retire(visual)
		await _frames(1)
	Lifetime.retire(world)
	await _frames(10)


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


func _frames(count: int) -> void:
	for index in count:
		await physics_frame


func _until(predicate: Callable, message: String) -> void:
	for index in 240:
		if predicate.call():
			return
		await physics_frame
	_expect(false, message)


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error(message)
