extends SceneTree
## Real ENet camera ownership, replicated melee and joining a running match.

var _failures := 0
const Rules := preload("res://scripts/arena/match_rules.gd")
const Settings := preload("res://scripts/game_settings.gd")


func _initialize() -> void:
	call_deferred("_check")


func _check() -> void:
	await _ui()
	var host := PortArenaSession.new()
	root.add_child(host)
	var view := SubViewport.new()
	view.own_world_3d = true
	view.size = Vector2i(320, 180)
	root.add_child(view)
	var client := PortArenaSession.new()
	view.add_child(client)
	var port := 40000 + OS.get_process_id() % 10000
	_expect(host.host(&"homew_dm", port, "Host", 0, 0, 0, "127.0.0.1") == OK, "Host failed.")
	client.join("127.0.0.1", port, "Client", 1)
	await _until(func() -> bool: return client.roster.size() == 2, "Client failed.")
	var remote := client._api.get_unique_id()
	client.set_ready(true)
	await _until(func() -> bool: return host.roster[remote].ready, "Ready failed.")
	host.request_start()
	await _until(func() -> bool: return client.phase == PortArenaSession.Phase.PLAYING, "Start failed.")
	var local_camera := client.local_player.view
	_expect(view.get_camera_3d() == local_camera, "Initial client camera is not local.")
	var bot := host.add_bot("Bot", 3)
	await _until(func() -> bool: return client.actors.has(bot), "Bot missing.")
	_expect(view.get_camera_3d() == local_camera, "Bot stole the client's camera.")
	_expect(root.get_camera_3d() == host.local_player.view, "Bot stole the host's camera.")
	for actor in host.actors.values():
		actor.set_physics_process(false)
	host._equipment.set_physics_process(false)
	host.local_player.combat.select_weapon(0)
	host.local_player.combat._start_melee()
	await _until(func() -> bool: return client.actors[1].combat.owns_melee_animation(), "Host melee never reached client.")
	var sample: float = host.local_player.combat._melee_clip["samples"].size() * 0.2
	host.local_player.combat._melee_sample = sample
	host.local_player.combat._present_melee_sample()
	await _until(func() -> bool: return client.actors[1].combat._replica_melee_sample == sample, "Host melee sample not replicated.")
	var position := client.actors[1]._animation.current_animation_position
	await _frames(2)
	_expect(client.actors[1]._animation.current_animation_position > position, "Replica melee pose does not advance between snapshots.")
	host.actors[remote].combat.select_weapon(0)
	host.actors[remote].combat._start_melee()
	await _until(func() -> bool: return client.local_player.combat.owns_melee_animation(), "Own melee never reached client.")
	host.local_player.combat._end_melee()
	host.actors[remote].combat._end_melee()
	await _until(func() -> bool: return not client.local_player.combat.owns_melee_animation(), "Melee did not end on client.")
	_expect(client.local_player.combat.total_shots == 0 and client.actors[1].combat.total_shots == 0,
		"Cosmetic melee authorized a client attack.")
	await _live_join(host, client, port)
	client.set_spectator(true)
	await _until(func() -> bool: return client.is_spectator(), "Spectator entry failed.")
	var spectator_camera := view.get_camera_3d()
	var second_bot := host.add_bot("Spectator camera check", 5)
	await _until(func() -> bool: return client.actors.has(second_bot), "Spectator bot missing.")
	_expect(view.get_camera_3d() == spectator_camera, "New bot stole the spectator camera.")
	host.remove_bot(second_bot)
	client.set_spectator(false)
	await _until(func() -> bool: return not client.is_spectator() and is_instance_valid(client.local_player), "Spectator rejoin failed.")
	_expect(view.get_camera_3d() == client.local_player.view, "Returning spectator did not regain its own camera.")
	host._connection_closed()
	client._connection_closed()
	host.queue_free()
	view.queue_free()
	await _frames(5)
	await _mode_joins()
	print("PASS: live join, camera ownership and melee." if _failures == 0 else "FAIL: %d checks." % _failures)
	quit(0 if _failures == 0 else 1)


func _ui() -> void:
	var lobby := preload("res://scenes/arena_lobby.tscn").instantiate()
	root.add_child(lobby)
	_expect(lobby._allow_join.button_pressed, "Lobby live-join checkbox is not on by default.")
	await _capture("livejoin-setup")
	if OS.get_user_data_dir().begins_with("/tmp/opencode/"):
		lobby._join_policy_changed(false)
		_expect(not Settings.read().arena.allow_join_in_progress, "Live-join preference did not persist.")
		lobby._join_policy_changed(true)
		var port := 39000 + OS.get_process_id() % 10000
		lobby.arena.host(&"homew_dm", port, "Policy host", 0, 0, 0, "127.0.0.1")
		lobby._enter_room(&"PORT_ARENA_WAITING")
		lobby.arena.request_start()
		lobby._pause()
		_expect(lobby._live_allow_join.visible, "Host cannot change admission in the live pause menu.")
		await _capture("livejoin-pause")
		lobby._live_allow_join.toggled.emit(false)
		_expect(not lobby.arena.allow_join_in_progress, "Live host checkbox did not change admission.")
		lobby._live_allow_join.toggled.emit(true)
		lobby.arena._connection_closed()
	lobby.queue_free()
	await _frames(3)


func _mode_joins() -> void:
	for mode: int in Rules.Mode.values():
		var host := PortArenaSession.new()
		root.add_child(host)
		var port := 41000 + OS.get_process_id() % 10000 + mode
		host.host(&"homew_dm", port, "Mode host", 0, 0, 0, "127.0.0.1", Rules.encode(mode, 0), &"", 1)
		host.request_start()
		host.set_physics_process(false)
		for actor in host.actors.values():
			actor.set_physics_process(false)
		if host._equipment != null:
			host._equipment.set_physics_process(false)
		host.local_player.health = 52
		host.local_player.arena_life = 3
		var old := host.local_player
		var view := SubViewport.new()
		view.own_world_3d = true
		view.size = Vector2i(320, 180)
		root.add_child(view)
		var client := PortArenaSession.new()
		view.add_child(client)
		client.join("127.0.0.1", port, "Mode late client", 2, &"", 2)
		await _until(func() -> bool: return client.phase == PortArenaSession.Phase.PLAYING,
			"Late join failed in mode %s." % Rules.TITLES[mode])
		if client.phase == PortArenaSession.Phase.PLAYING:
			_expect(host.local_player == old and client.actors[1].health == 52 and client.actors[1].arena_life == 3,
				"Late join reset an actor or lost its current life in %s." % Rules.TITLES[mode])
			_expect(client.objectives.mode == mode and client.objectives.snapshot() == host.objectives.snapshot(),
				"Late join lost roles/flags/wave state in %s." % Rules.TITLES[mode])
			_expect(client.local_player.arena_team == host.actors[client._api.get_unique_id()].arena_team,
				"Late join assigned a different team/role in %s." % Rules.TITLES[mode])
			_expect(client.local_player.combat.arena_weapon == host.actors[client._api.get_unique_id()].combat.arena_weapon,
				"Late join lost the locked mode weapon in %s." % Rules.TITLES[mode])
		host._connection_closed()
		client._connection_closed()
		host.queue_free()
		view.queue_free()
		await _frames(5)
		print("Late join: ", Rules.TITLES[mode])


func _live_join(host: PortArenaSession, client: PortArenaSession, port: int) -> void:
	_expect(host.allow_join_in_progress, "Live joining is not on by default.")
	host.set_physics_process(false)
	host._round.scores[1] = 7
	host._round.time_left = 123.5
	host.local_player.health = 65
	host.local_player.combat.grant_weapon(11, 40)
	var old_host := host.local_player
	var old_client := client.local_player
	var old_camera := client.get_viewport().get_camera_3d()
	var item = host._equipment._items[0]
	item.consume(-1)
	var late_view := SubViewport.new()
	late_view.own_world_3d = true
	late_view.size = Vector2i(320, 180)
	root.add_child(late_view)
	var late := PortArenaSession.new()
	late_view.add_child(late)
	late.join("127.0.0.1", port, "Late client", 4)
	await _until(func() -> bool: return late.phase == PortArenaSession.Phase.PLAYING, "Live joining failed.")
	if late.phase == PortArenaSession.Phase.PLAYING:
		var id := late._api.get_unique_id()
		await _until(func() -> bool: return client.actors.has(id), "Existing client did not receive new human.")
		_expect(host.local_player == old_host and client.local_player == old_client \
			and client.get_viewport().get_camera_3d() == old_camera, "Joining rebuilt existing players or stole the camera.")
		_expect(late_view.get_camera_3d() == late.local_player.view and late.local_player == late.actors[id],
			"Late joiner does not own its camera/avatar.")
		_expect(late._round_number == host._round_number and late._round.time_left == 123.5 \
			and late._round.scores[1] == 7 and host._round.scores[1] == 7, "Joining reset the round clock/scores.")
		_expect(late.actors[1].health == 65 and late.actors[1].combat.inventory_state() == host.local_player.combat.inventory_state(),
			"Late joiner did not receive live health/inventory.")
		_expect(not late._equipment._by_id[item.source_id].active, "Consumed equipment reappeared for late joiner.")
		_expect(late.actors[1].global_position.is_equal_approx(host.local_player.global_position), "Existing actors moved to new spawn markers.")
	host.set_allow_join_in_progress(false)
	await _until(func() -> bool: return not client.allow_join_in_progress and not late.allow_join_in_progress,
		"Host admission setting was not replicated.")
	var denied_view := SubViewport.new()
	denied_view.own_world_3d = true
	root.add_child(denied_view)
	var denied := PortArenaSession.new()
	denied_view.add_child(denied)
	var rejected := [false]
	denied.disconnected.connect(func() -> void: rejected[0] = true)
	denied.join("127.0.0.1", port, "Denied client", 2)
	await _until(func() -> bool: return rejected[0], "Host's disabled live-join policy was ignored.")
	_expect(host.roster.size() == 4 and host.local_player == old_host, "Denied join changed the active match.")
	denied._connection_closed()
	denied_view.queue_free()
	late._connection_closed()
	late_view.queue_free()
	host.set_physics_process(true)
	await _frames(3)


func _frames(count: int) -> void:
	for index in count:
		await physics_frame


func _capture(name_id: String) -> void:
	if DisplayServer.get_name() == "headless" or "--capture-livejoin" not in OS.get_cmdline_user_args():
		return
	await _frames(3)
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("/tmp/opencode/" + name_id + ".png")


func _until(predicate: Callable, message: String) -> void:
	for index in 180:
		if predicate.call():
			return
		await physics_frame
	_expect(false, message)


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error(message)
