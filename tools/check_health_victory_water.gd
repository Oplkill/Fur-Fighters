extends SceneTree
## Focused health-can voices, winner presentation/timing and collider-less water impacts.
const PLAYER := preload("res://scenes/player.tscn")
const Weapon := preload("res://scripts/combat/weapon.gd")
const Lifetime := preload("res://scripts/materials/material_lifetime.gd")
var _failures := 0
var _world: Node3D


func _initialize() -> void:
	call_deferred("_check")


func _check() -> void:
	_world = Node3D.new()
	root.add_child(_world)
	await _health_samples()
	await _dam_water()
	await _network_and_victory()
	Lifetime.retire(_world)
	await _frames(5)
	print("PASS: health voices, victory timing/ENet/UI and Dam grenade water contacts." if _failures == 0 else "FAIL: %d checks." % _failures)
	quit(0 if _failures == 0 else 1)


func _health_samples() -> void:
	var expected := [28, 12, 4, 44, 35, 19]
	var pool := PortEquipmentPool.new()
	_world.add_child(pool)
	pool.bind_replica()
	pool.set_physics_process(false)
	for variant in ["", "variant_1/", "variant_3/"]:
		for character in 6:
			var player := _player(character, variant)
			var heard: Array[int] = []
			player.combat.health_pickup_voice.connect(func(sample: int) -> void: heard.append(sample))
			for kind in range(1, 5):
				var item := PortEquipmentPickup.new()
				item.pickup_id = kind
				player.health = 50
				_expect(pool._apply(item, player, 50, player.combat), "Health can did not apply.")
				item.free()
			_expect(heard == [expected[character], expected[character], expected[character], expected[character]] \
				if variant.is_empty() else heard.is_empty(), "Wrong health voice/variant silence for %s%d." % [variant, character])
			if variant.is_empty() and DisplayServer.get_name() != "headless":
				var voice := player.combat._sound_voices.back() as AudioStreamPlayer3D
				_expect(voice != null and voice.max_distance > 100 and voice.stream.resource_path.ends_with("sample_%04d.wav" % expected[character]),
					"Remote health cue is not spatial or uses the wrong sample.")
			heard.clear()
			var ammo := PortEquipmentPickup.new()
			ammo.pickup_id = 22
			pool._apply(ammo, player, 50, player.combat)
			_expect(heard.is_empty(), "Non-health pickup requested a health voice.")
			ammo.free()
			Lifetime.retire(player)
			await _frames(3)
	Lifetime.retire(pool)
	await _frames(3)
	print("Health: all six sample mappings, four HP types, model-variant silence and no ammo voice.")


func _dam_water() -> void:
	var map := (load("res://scenes/arenas/dam_dm.tscn") as PackedScene).instantiate() as PortArenaMap
	_world.add_child(map)
	var player := _player(0)
	map.bind_player_water(player)
	player.global_position = map.spawn_pose(0).origin
	_expect(not map._waters.is_empty(), "Dam fixture has no water.")
	var water := map._waters[0]
	var at := water.to_global(Vector3(water.footprint.x * 0.5, 0, water.footprint.y * 0.5))
	var combat := player.combat
	var contacts := [0]
	combat.water_impacted.connect(func(_at: Vector3, _normal: Vector3, _tag: int) -> void: contacts[0] += 1)
	var crossing := map.water_crossing(at + Vector3.UP, at - Vector3.UP)
	_expect(not crossing.is_empty() and not crossing.has("collider") and combat._hit_receiver(crossing, true) == null,
		"Water contact is incorrectly treated as a damage receiver.")
	_expect(combat._hit_receiver({}, true) == null, "Empty hit dictionary crashes receiver lookup.")
	await _frames(3)
	for id in [Weapon.Id.GRENADE_LAUNCHER, Weapon.Id.CLUSTER_LAUNCHER]:
		for visual in [false, true]:
			var shot := combat._submit(combat._definitions[id], at + Vector3.UP * 0.1, Vector3.DOWN * 0.3)
			shot.previous = shot.position
			shot.visual_only = visual
			shot.blast_radius = 15
			combat._last_water_impact = -1000
			var before: int = contacts[0]
			combat._advanced._segments(shot, player.get_world_3d().direct_space_state)
			_expect(shot.position.is_finite() and shot.velocity.is_finite(), "Grenade water bounce produced invalid state.")
			_expect(contacts[0] == before + (0 if visual else 1), "Water impact authority/presentation routing failed.")
			shot.clear_presentation()
	combat._projectiles.clear()
	Lifetime.retire(player)
	Lifetime.retire(map)
	await _frames(5)
	print("Dam water: grenade/cluster authoritative and cosmetic contacts without collider access.")


func _network_and_victory() -> void:
	var lobby := (load("res://scenes/arena_lobby.tscn") as PackedScene).instantiate()
	root.add_child(lobby)
	var host: PortArenaSession = lobby.arena
	var client := PortArenaSession.new()
	var remote_view := SubViewport.new()
	remote_view.own_world_3d = true
	remote_view.size = Vector2i(320, 180)
	root.add_child(remote_view)
	remote_view.add_child(client)
	var port := 36000 + OS.get_process_id() % 10000
	_expect(host.host(&"homew_dm", port, "Victory Tester", 0, 0, 0, "127.0.0.1") == OK, "Could not host victory fixture.")
	lobby._enter_room(&"PORT_ARENA_WAITING")
	client.join("127.0.0.1", port, "Remote Listener", 1)
	await _until(func() -> bool: return client.roster.size() == 2, "Client never joined.")
	client.set_ready(true)
	await _until(func() -> bool: return host.roster.size() == 2 and host.roster[client._api.get_unique_id()].ready, "Ready state failed.")
	host.request_start()
	await _until(func() -> bool: return client.phase == PortArenaSession.Phase.PLAYING, "Round did not start.")
	host.local_player.set_physics_process(false)
	host._equipment.set_physics_process(false)
	client._equipment.set_physics_process(false)
	var item: PortEquipmentPickup
	for candidate in host._equipment._items:
		if candidate.pickup_id in range(1, 4):
			item = candidate
			break
	_expect(item != null, "No health pickup in network fixture.")
	var remote_events: Array[int] = []
	client.actors[1].combat.health_pickup_voice.connect(func(sample: int) -> void: remote_events.append(sample))
	host.local_player.health = 50
	host.local_player.global_position = item.global_position
	var result := host._equipment._apply_contact(item, host.local_player, host.local_player.combat)
	_expect(result == 1, "Actual HP pickup was rejected.")
	await _until(func() -> bool: return remote_events.size() == 1, "Other peer cannot hear a real health pickup.")
	_expect(remote_events == [28], "Wrong replicated health sample.")
	if DisplayServer.get_name() != "headless":
		var voice := client.actors[1].combat._sound_voices.back() as AudioStreamPlayer3D
		_expect(voice != null and voice.global_position.distance_to(item.global_position) < 0.01,
			"Remote pickup sound did not use the authoritative position.")
	client._apply_pickup(item.source_id, false, 1, item.global_position)
	_expect(remote_events.size() == 1, "Duplicate pickup event plays the voice twice.")
	var client_id := client._api.get_unique_id()
	var second: PortEquipmentPickup
	for candidate in host._equipment._items:
		if candidate != item and candidate.active and candidate.pickup_id in range(1, 4):
			second = candidate
			break
	_expect(second != null, "Missing second health can.")
	var own_events: Array[int] = []
	client.local_player.combat.health_pickup_voice.connect(func(sample: int) -> void: own_events.append(sample))
	host.actors[client_id].set_physics_process(false)
	host.actors[client_id].health = 50
	host.actors[client_id].global_position = second.global_position
	host._equipment._apply_contact(second, host.actors[client_id], host.actors[client_id].combat)
	await _until(func() -> bool: return own_events == [12], "Collector client did not hear its own HP voice.")
	if DisplayServer.get_name() != "headless":
		_expect(client.local_player.combat._sound_voices.back() is AudioStreamPlayer \
			and host.actors[client_id].combat._sound_voices.back() is AudioStreamPlayer3D,
			"Local and distant HP feedback use the wrong audio route.")
	# A final first-person winner must be shown as an ordinary visible body.
	host.local_player.first_person = true
	host.local_player.presentation.hide()
	host._round.scores[1] = 5
	host._round.finished = true
	await _until(func() -> bool: return client.phase == PortArenaSession.Phase.VICTORY, "No shared victory phase.")
	host.set_physics_process(false)
	client.set_physics_process(false)
	host._victory_elapsed = 0
	client._victory_elapsed = 0
	_expect(not lobby.panel.visible and not lobby.get_node("Backdrop").visible and lobby._victory_panel.visible,
		"Lobby hides the winner during the victory scene.")
	_expect(host.local_player.presentation.visible and not host.local_player.first_person \
		and host._victory_camera.current and host.result_message().contains("Victory Tester"),
		"Winner body/camera/name is missing.")
	var camera_start := host._victory_camera.global_position
	host._advance_victory(4)
	client._advance_victory(4)
	_expect(camera_start.distance_to(host._victory_camera.global_position) > 0.1, "Winner camera does not orbit.")
	_expect(not host.request_start(), "Rematch bypasses the five-second victory gate.")
	client._request_results.rpc_id(1, host._round_number)
	await _frames(5)
	_expect(host.phase == PortArenaSession.Phase.VICTORY, "Host accepts premature remote skip.")
	host._advance_victory(1)
	client._advance_victory(1)
	await _capture("--capture-victory=")
	var attack := InputEventAction.new()
	attack.action = &"port_fire"
	attack.pressed = true
	client._unhandled_input(attack)
	await _until(func() -> bool: return client.phase == PortArenaSession.Phase.RESULTS, "Attack after five seconds did not return all peers.")
	_expect(lobby.panel.visible and lobby.status.text.contains("Victory Tester") and host._victory_camera == null,
		"Lobby lost winner text or retained its victory camera.")
	# A rematch has a fresh timer. With no click the authority returns everyone at 15s.
	host.set_physics_process(true)
	client.set_physics_process(true)
	var number := host._round_number
	_expect(host.request_start(), "Rematch from results failed.")
	await _until(func() -> bool: return client._round_number > number and client.phase == PortArenaSession.Phase.PLAYING, "Rematch did not replicate.")
	host._show_results.rpc({}, 0, {})
	await _until(func() -> bool: return client.phase == PortArenaSession.Phase.VICTORY, "Tie presentation did not start.")
	host.set_physics_process(false)
	client.set_physics_process(false)
	host._victory_elapsed = 0
	host._advance_victory(14.99)
	_expect(host.phase == PortArenaSession.Phase.VICTORY, "Automatic return occurred before 15 seconds.")
	host._advance_victory(0.02)
	await _until(func() -> bool: return client.phase == PortArenaSession.Phase.RESULTS, "No automatic shared lobby return.")
	_expect(host._victory_name.is_empty() and lobby.panel.visible, "Tie results are not safe.")
	host._connection_closed()
	client._connection_closed()
	lobby.queue_free()
	remote_view.queue_free()
	await _frames(5)
	print("ENet/UI: spatial HP voice, duplicate suppression, visible orbiting winner, 5s remote skip, 15s timeout, rematch/tie.")


func _player(character: int, variant := "") -> PortCampaignPlayer:
	var player := PLAYER.instantiate() as PortCampaignPlayer
	player.local_audio_listener = false
	_world.add_child(player)
	player.apply_character(load("res://generated/characters/profiles/%s%d.tres" % [variant, character]))
	player.set_physics_process(false)
	player.use_remote_controls()
	return player


func _capture(prefix: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with(prefix):
			await _frames(3)
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png(argument.trim_prefix(prefix))


func _frames(count: int) -> void:
	for index in count:
		await physics_frame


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
