extends SceneTree
## Focused live ENet bot churn, cosmetics, costume idle and settings regressions.

const Settings := preload("res://scripts/game_settings.gd")
const Lifetime := preload("res://scripts/materials/material_lifetime.gd")
const Gib := preload("res://scripts/combat/gib_effect.gd")
var _failures := 0


func _initialize() -> void:
	call_deferred("_check")


func _check() -> void:
	if "--peer-host" in OS.get_cmdline_user_args() or "--peer-client" in OS.get_cmdline_user_args():
		await _external("--peer-host" in OS.get_cmdline_user_args())
		quit(0 if _failures == 0 else 1)
		return
	await _ui()
	await _cosmetics()
	await _network()
	print("PASS: controls Apply, modifier migration, costume idle, deterministic weapon-free gibs, live team bot churn and disconnect." if _failures == 0 else "FAIL: %d checks." % _failures)
	quit(0 if _failures == 0 else 1)


func _ui() -> void:
	var panel := preload("res://scripts/options_panel.gd").new()
	root.add_child(panel)
	var state := Settings.read()
	state.fullscreen = false
	panel.open(state)
	panel._open_controls()
	var buttons := panel._controls.find_children("*", "Button", true, false)
	var apply: Button
	for button: Button in buttons:
		if button.text == "PORT_SETTINGS_APPLY":
			apply = button
	_expect(apply != null and panel._controls.apply_requested.is_connected(panel._commit), "Controls have no wired Apply button.")
	if OS.get_user_data_dir().begins_with("/tmp/opencode/") and apply != null:
		var saved := [false]
		panel.saved.connect(func(_state: Dictionary) -> void: saved[0] = true)
		panel._controls._start_capture(&"port_fire", &"bindings")
		var key := InputEventKey.new()
		key.pressed = true
		key.physical_keycode = KEY_F8
		panel._controls.handle_input(key)
		apply.pressed.emit()
		_expect(saved[0] and not panel.visible and Settings.read().bindings.port_fire.value == KEY_F8,
			"Controls Apply did not persist/close through the settings pipeline.")
		var live := false
		for event in InputMap.action_get_events(&"port_fire"):
			if event is InputEventKey and event.physical_keycode == KEY_F8:
				live = true
		_expect(live, "Applied binding not live.")
		Settings.write(state)
		Settings.apply(state)
	panel.queue_free()
	await _frames(2)


func _cosmetics() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var floor_shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(100, 0.4, 100)
	floor_shape.shape = box
	floor_body.add_child(floor_shape)
	floor_body.position.y = -0.2
	world.add_child(floor_body)
	await _frames(1)
	var player := preload("res://scenes/player.tscn").instantiate() as PortCampaignPlayer
	world.add_child(player)
	player.apply_character(load("res://generated/characters/profiles/0.tres"))
	player.set_physics_process(false)
	player.use_remote_controls()
	for skin in [&"cast:beaver", &"cast:enemies-angkbear"]:
		player.character_skins[0] = skin
		player.apply_character(load("res://generated/characters/profiles/0.tres"))
		var costume: Node3D
		for node in player._model.get_children():
			if node.get_script() == preload("res://scripts/arena/cast_body.gd"):
				costume = node
		_expect(costume != null, "Costume failed to load.")
		if costume == null:
			continue
		player.velocity = Vector3.ZERO
		costume._process(0.1)
		_expect(costume._animation.is_playing() == costume._has_idle, "Idle walks on the spot, or a real idle was stopped.")
		player.velocity = Vector3.RIGHT * 3.0
		costume._process(0.1)
		_expect(costume._animation.is_playing(), "Moving costume no longer animates.")
		player.velocity = Vector3.ZERO
		costume._process(0.1)
		_expect(costume._animation.is_playing() == costume._has_idle, "Stopping did not leave the walk loop.")
		var replica := preload("res://scenes/player.tscn").instantiate() as PortCampaignPlayer
		world.add_child(replica)
		replica.character_skins[0] = skin
		replica.apply_character(load("res://generated/characters/profiles/0.tres"))
		replica.set_physics_process(false)
		var source_pose := Gib.capture_pose(player._model, Vector3.ZERO, player.combat._mounted)
		var replica_pose := Gib.capture_pose(replica._model, Vector3.ZERO, replica.combat._mounted)
		_expect(source_pose.keys() == replica_pose.keys(), "Independently spawned costume pose paths differ.")
		Lifetime.retire(replica)
	player.character_skins[0] = &""
	player.apply_character(load("res://generated/characters/profiles/0.tres"))
	var at := player.global_position + Vector3.UP
	var captured := Gib.capture_pose(player._model, at, player.combat._mounted)
	for key in captured:
		var node := player._model.get_node(key)
		_expect(not player.combat._mounted.is_ancestor_of(node), "Weapon entered the head bake.")
	var old := Settings.gibbing
	Settings.gibbing = true
	var first := Gib.present(world, player._model, at, Vector3.FORWARD, 1.5, 12345, captured, player.combat._mounted)
	# A replica may be arbitrarily far behind the actual death position.
	player.global_position += Vector3(30, -15, 5)
	var second := Gib.present(world, player._model, at, Vector3.FORWARD, 1.5, 12345, captured, player.combat._mounted)
	first.set_physics_process(false)
	second.set_physics_process(false)
	_expect(first._parts.size() == 13 and second._parts.size() == 13, "Missing head/chunks.")
	for index in first._parts.size():
		var a: Dictionary = first._parts[index]
		var b: Dictionary = second._parts[index]
		_expect(a.node.position.is_equal_approx(b.node.position) and a.velocity.is_equal_approx(b.velocity) \
			and a.spin.is_equal_approx(b.spin), "Host/client gib initial state differs.")
	_expect(first._parts[0].node.mesh.get_aabb().is_equal_approx(second._parts[0].node.mesh.get_aabb()),
		"Recorded head pose still follows the stale replica position.")
	for step in 150:
		first._physics_process(1.0 / 60.0)
		second._physics_process(1.0 / 60.0)
	for index in first._parts.size():
		_expect(first._parts[index].node.global_position.y >= 0.0 \
			and first._parts[index].node.position.is_equal_approx(second._parts[index].node.position),
			"Debris fell through the floor or diverged with identical collision.")
	Settings.gibbing = old
	Lifetime.retire(world)
	await _frames(5)


func _network() -> void:
	var lobby := (load("res://scenes/arena_lobby.tscn") as PackedScene).instantiate()
	root.add_child(lobby)
	var popup: PopupMenu = lobby._modifiers.get_popup()
	lobby._display_modifiers(7)
	_expect(not lobby.has_node("Center/Panel/Content/EquipmentRules") and (lobby._rules() & 7) == 7 \
		and popup.item_count == 7, "Equipment modifiers were not migrated to the shared menu.")
	_expect(popup.get_item_index(PortArenaSession.EquipmentRule.REBALANCE) == -1, "Rebalance was moved into Modifiers.")
	await _capture("client-fixes-setup")
	var host: PortArenaSession = lobby.arena
	var view := SubViewport.new()
	view.own_world_3d = true
	view.size = Vector2i(320, 180)
	root.add_child(view)
	var client := PortArenaSession.new()
	view.add_child(client)
	var port := 38000 + OS.get_process_id() % 10000
	var rules := PortArenaSession.EquipmentRule.TEAM | PortArenaSession.EquipmentRule.REBALANCE
	_expect(host.host(&"homew_dm", port, "Host", 0, 0, 0, "127.0.0.1", rules, &"", 1) == OK, "Host failed.")
	client.join("127.0.0.1", port, "Client", 4, &"", 2)
	await _until(func() -> bool: return client.roster.size() == 2, "Client failed to join.")
	var remote := client._api.get_unique_id()
	client.set_ready(true)
	await _until(func() -> bool: return host.roster[remote].ready, "Ready failed.")
	host.request_start()
	await _until(func() -> bool: return client.phase == PortArenaSession.Phase.PLAYING, "Start failed.")
	var ids: Array[int] = []
	for index in 14:
		ids.append(host.add_bot("Bot %d" % index, index % 6, 1, &"", index % 2 + 1))
	await _until(func() -> bool: return client.actors.size() == 16, "Full bot roster did not replicate.")
	host.set_physics_process(false)
	client.set_physics_process(false)
	for actor in host.actors.values():
		actor.set_physics_process(false)
		actor._age_units = 100
	await _gib_network(host, client)
	host.set_physics_process(true)
	client.set_physics_process(true)
	for turn in 3:
		for index in ids.size():
			host.update_bot(ids[index], "Edited %d" % index, (index + turn + 1) % 6, 1, &"", (index + turn) % 2 + 1)
		await _frames(3)
	for id in ids:
		host.remove_bot(id)
	await _until(func() -> bool: return client.actors.size() == 2, "Bot removal did not replicate.")
	# Force the transport's stale-peer window before the next multiplayer poll.
	host._peer.get_peer(remote).reset()
	host._advance_host(PortArenaSession.SNAPSHOT_INTERVAL)
	client._connection_closed()
	host._connection_closed()
	lobby.queue_free()
	view.queue_free()
	await _frames(5)


func _gib_network(host: PortArenaSession, client: PortArenaSession) -> void:
	var actor := host.local_player
	var replica: PortCampaignPlayer = client.actors[1]
	var alive := actor.read_arena_pose()
	var old := Settings.gibbing
	Settings.gibbing = true
	var packet := PortDamagePacket.new()
	packet.amount = 300
	packet.kind = PortDamagePacket.Kind.EXPLOSION
	packet.category = 5
	actor.receive_damage(packet)
	await _until(func() -> bool: return replica._gib_seed == actor._gib_seed and replica._was_gibbed, "Reliable gib pose/seed failed.")
	_expect(replica.health == 0 and not replica.presentation.visible, "Reliable death event left an alive/visible body.")
	var focus := replica.defeat_focus()
	replica.apply_arena_pose(alive, false, 1.0, 0.1)
	_expect(replica.health == 0 and not replica.presentation.visible and replica.defeat_focus() == focus,
		"Late alive snapshot resurrected the gibbed body.")
	var dead := actor.read_arena_pose()
	host._respawn.rpc(1, host._random_spawn_index(1))
	await _until(func() -> bool: return replica.arena_life == actor.arena_life and replica.health > 0, "Respawn life not replicated.")
	replica.apply_arena_pose(dead, false, 1.0, 0.1)
	_expect(replica.health == 100 and not replica._was_gibbed and replica.presentation.visible,
		"Previous-life snapshot restored the falling/hidden corpse.")
	var old_life := actor.arena_life
	host.set_spectator(true)
	await _until(func() -> bool: return not client.actors.has(1), "Spectator transition failed.")
	host.set_spectator(false)
	await _until(func() -> bool: return client.actors.has(1), "Spectator rejoin failed.")
	replica = client.actors[1]
	replica.apply_arena_pose(dead, false, 1.0, 0.1)
	_expect(replica.arena_life > old_life and replica.health == 100 and not replica._was_gibbed,
		"Spectator rejoin accepted a previous body's dead pose.")
	Settings.gibbing = old


func _capture(label: String) -> void:
	if DisplayServer.get_name() == "headless" or "--capture-fixes" not in OS.get_cmdline_user_args():
		return
	await _frames(3)
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("/tmp/opencode/" + label + ".png")


## Run this role in separate processes to exercise unshared renderer resources.
func _external(hosting: bool) -> void:
	var lobby := (load("res://scenes/arena_lobby.tscn") as PackedScene).instantiate()
	root.add_child(lobby)
	var arena: PortArenaSession = lobby.arena
	Settings.gibbing = true
	if hosting:
		_expect(arena.host(&"homew_dm", 39877, "Host", 0, 0, 0, "127.0.0.1",
			PortArenaSession.EquipmentRule.TEAM, &"", 1) == OK, "External host failed.")
		if "--join-running" in OS.get_cmdline_user_args():
			arena.request_start()
		await _until(func() -> bool: return arena.roster.size() == 2, "External client missing.", 1800)
		if arena.phase == PortArenaSession.Phase.LOBBY:
			await _until(func() -> bool:
				for entry in arena.roster.values():
					if not entry.ready:
						return false
				return true, "External client not ready.", 1800)
			arena.request_start()
		var ids: Array[int] = []
		for index in 14:
			ids.append(arena.add_bot("Bot %d" % index, index % 6, 1, &"", index % 2 + 1))
			await _frames(4)
		for turn in 3:
			for index in ids.size():
				var skin := &""
				if turn == 2 and index < 3:
					skin = [&"cast:beaver", &"cast:chicken", &"cast:enemies-angkbear"][index]
				arena.update_bot(ids[index], "Edit %d" % index, (index + turn + 1) % 6, 1, skin, (index + turn) % 2 + 1)
			await _frames(8)
		for actor in arena.actors.values():
			actor.set_physics_process(false)
		var victim: PortCampaignPlayer
		for id in arena.actors:
			if id > 1:
				victim = arena.actors[id]
		arena._respawn.rpc(arena.actors.find_key(victim), arena._random_spawn_index(arena.actors.find_key(victim)))
		victim._age_units = 100
		var packet := PortDamagePacket.new()
		packet.amount = 300
		packet.kind = PortDamagePacket.Kind.EXPLOSION
		packet.category = 5
		victim.receive_damage(packet)
		await _frames(40)
		arena.respawn_participant(arena.actors.find_key(victim))
		await _frames(15)
		for id in ids:
			arena.remove_bot(id)
		arena.send_chat("CHECK_COMPLETE")
		await _until(func() -> bool: return arena._api.get_peers().is_empty(), "External client never completed.", 3600)
	else:
		var done := [false]
		var seen := [0, false]
		# A slow client may process death and respawn in the same multiplayer poll.
		var observe := func(node: Node) -> void:
			if node.get_script() == Gib and node.get_parent() == arena:
				seen[1] = true
		node_added.connect(observe)
		arena.chat_message.connect(func(_name: String, text: String, _spectator: bool) -> void:
			if text == "CHECK_COMPLETE":
				done[0] = true)
		arena.join("127.0.0.1", 39877, "Client", 4, &"", 2)
		await _until(func() -> bool: return arena.roster.size() == 2, "External host missing.", 1800)
		arena.set_ready(true)
		for step in 3600:
			seen[0] = maxi(seen[0], arena.actors.size())
			if arena.phase == PortArenaSession.Phase.PLAYING and is_instance_valid(arena.local_player) and not arena.is_spectator():
				_expect(arena.get_viewport().get_camera_3d() == arena.local_player.view,
					"A live participant stole the standalone client's camera.")
			if is_instance_valid(arena.local_player) and arena.local_player._was_gibbed:
				seen[1] = true
				_expect(arena.local_player.health == 0 and not arena.local_player.presentation.visible,
					"External client retained the gibbed body.")
			if done[0]:
				break
			await physics_frame
		print("External client observations: done=%s, maximum actors=%d, gib=%s." % [done[0], seen[0], seen[1]])
		_expect(done[0] and seen[0] == 16 and seen[1], "External bot/gib stress did not complete.")
		node_added.disconnect(observe)
	arena._connection_closed()
	lobby.queue_free()
	await _frames(5)
	print("%s: external %s team bot rebuild/removal and gib/respawn." % [
		"PASS" if _failures == 0 else "FAIL", "host" if hosting else "client"])


func _frames(count: int) -> void:
	for index in count:
		await physics_frame


func _until(predicate: Callable, message: String, frames := 240) -> void:
	for index in frames:
		if predicate.call():
			return
		await physics_frame
	_expect(false, message)


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error(message)
