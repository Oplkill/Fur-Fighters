extends SceneTree
## Optional PvP balance, team rules/materials/ENet and death-camera/projectile isolation.
const PLAYER := preload("res://scenes/player.tscn")
const Balance := preload("res://scripts/arena/weapon_balance.gd")
const Colors := preload("res://scripts/arena/team_colors.gd")
const Settings := preload("res://scripts/game_settings.gd")
const Lifetime := preload("res://scripts/materials/material_lifetime.gd")
var _failures := 0
var _world: Node3D


func _initialize() -> void:
	call_deferred("_check")


func _check() -> void:
	_world = Node3D.new()
	root.add_child(_world)
	_score_rules()
	await _damage_and_death()
	await _network()
	Lifetime.retire(_world)
	await _frames(5)
	print("PASS: optional PvP damage, dead-owner rockets, team scores/colors/bots/lobby/victory/ENet." if _failures == 0 else "FAIL: %d checks." % _failures)
	quit(0 if _failures == 0 else 1)


func _score_rules() -> void:
	var round := PortArenaRound.new([1, 2, 3], 0, 2, {1: 1, 2: 2, 3: 1})
	round.death(2, 1)
	round.death(2, 3)
	_expect(round.finished and round.team_scores[1] == 2 and round.winning_team() == 1 \
		and round.scores[1] == 1 and round.scores[3] == 1, "Team limit does not aggregate multiple participants.")
	_expect(round.winner() == 1, "Team victory has no stable representative.")
	round = PortArenaRound.new([1, 2, 3], 0, 0, {1: 1, 2: 2, 3: 1})
	round.death(1, 1)
	_expect(round.team_scores[1] == -1, "Team suicide has no team penalty.")
	round.death(3, 1)
	_expect(round.team_scores[1] == -2 and round.scores[1] == -2, "Team kill awards/ignores a frag.")
	round.death(2, 3)
	round.remove_peer(3)
	_expect(round.team_scores[1] == -1, "Disconnect rewrites historical team totals.")
	round = PortArenaRound.new([1, 2], 0, 1)
	round.death(2, 1)
	_expect(round.finished and round.winner() == 1 and round.team_scores.is_empty(), "FFA scoring regressed.")


func _damage_and_death() -> void:
	var source := _player(4, Vector3(-8, 0, 0))
	var target := _player(4, Vector3(8, 0, 0))
	source.arena_rebalance = true
	target.arena_rebalance = true
	for id in range(1, 15):
		var definition: Dictionary = source.combat._definitions[id]
		target.health = 1000
		target._age_units = 100
		var packet := PortDamagePacket.new()
		packet.source_actor = source
		packet.weapon_id = id
		packet.category = int(definition.category)
		packet.amount = int(definition.damage)
		packet.kind = PortDamagePacket.Kind.EXPLOSION if id in [6, 7, 8, 9] else PortDamagePacket.Kind.BULLET \
			if id <= 5 else PortDamagePacket.Kind.AUTHORED
		target.receive_damage(packet)
		_expect(1000 - target.health == (0 if id == 13 else Balance.DAMAGE[id]), "Wrong rebalance damage for weapon %d." % id)
		if id == 13:
			_expect(target._frozen_units == 0 and target._arena_slow_seconds == 2.0,
				"Rebalance freeze did not slow a healthy player without HP damage.")
		target._frozen_units = 0
		target._sync_frozen_visual()
		target.health = 1000
		target.arena_rebalance = false
		target.receive_damage(packet)
		_expect(1000 - target.health == (0 if id == 13 else packet.amount), "Campaign/unchecked damage changed for weapon %d." % id)
		target._frozen_units = 0
		target._sync_frozen_visual()
		target.arena_rebalance = true
	# Friendly fire also rejects freezing/status damage; self damage is not suppressed.
	source.set_arena_team(1)
	target.set_arena_team(1)
	var packet := PortDamagePacket.new()
	packet.source_actor = source
	packet.weapon_id = 13
	packet.category = 17
	packet.amount = 210
	target.health = 100
	target._arena_slow_seconds = 0.0
	target.receive_damage(packet)
	_expect(target.health == 100 and target._frozen_units == 0 and target._arena_slow_seconds == 0,
		"A teammate can freeze/slow another teammate.")
	packet.weapon_id = 8
	packet.category = 5
	packet.kind = PortDamagePacket.Kind.EXPLOSION
	packet.amount = 25
	source.health = 1000
	source.receive_damage(packet)
	_expect(source.health == 1000 - Balance.DAMAGE[8], "Team rules blocked self damage or scaled a rocket twice.")
	_materials(source)
	await _team_gallery(source, target)
	Lifetime.retire(target)
	# A live rocket must move after its owner dies, without acquiring the death camera.
	source.set_arena_team(0)
	source.arena_rebalance = false
	source.global_position = Vector3(0, 8, 0)
	source.health = 1
	source._age_units = 100
	Settings.death_orbit = true
	source.view.make_current()
	var shot := source.combat._submit(source.combat._definitions[8], source.global_position + Vector3.UP, Vector3.FORWARD * 1.5)
	source.combat._advanced._prepare_presentation(shot)
	var initial := shot.position
	packet.source_actor = null
	packet.amount = 1000
	source.receive_damage(packet)
	for frame in 12:
		source._physics_process(1.0 / 30.0)
		await physics_frame
	_expect(shot.age >= 12 and initial.distance_to(shot.position) > 10, "Dead owner's rocket is frozen beside the camera.")
	_expect(root.get_camera_3d() == source.view and source._current_clip == source._profile.death_animation,
		"A projectile stole the death camera or advancing combat replaced the death clip.")
	var focus := source.defeat_focus()
	_expect((-source.view.global_basis.z).dot((focus - source.view.global_position).normalized()) > 0.99,
		"Death view no longer aims at the player's body.")
	var old_gibbing := Settings.gibbing
	Settings.gibbing = true
	source._was_gibbed = true
	source._defeat_focus = focus
	source.global_position += Vector3.DOWN * 20
	_expect(source.defeat_focus().is_equal_approx(focus), "Gib camera follows an invisible falling body instead of the death location.")
	Settings.gibbing = old_gibbing
	Lifetime.retire(source)
	await _frames(5)
	print("Damage: all ranged HP values, unchanged campaign/freeze, no friendly fire, self damage; dead-owner rocket keeps moving.")


func _team_gallery(red: PortCampaignPlayer, blue: PortCampaignPlayer) -> void:
	if DisplayServer.get_name() == "headless":
		return
	red.global_position = Vector3(-3, 0, 0)
	blue.global_position = Vector3(3, 0, 0)
	red.set_arena_team(1)
	blue.set_arena_team(2)
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color(0.06, 0.07, 0.09)
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color.WHITE
	environment.environment.ambient_light_energy = 0.8
	_world.add_child(environment)
	var camera := Camera3D.new()
	_world.add_child(camera)
	camera.position = Vector3(9, 6, -16)
	camera.look_at(Vector3(0, 1.5, 0))
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 12
	camera.make_current()
	for player in [red, blue]:
		player._hurt_pose_units = 0
		player._current_clip = &"idle"
		player._animation.play(&"idle")
		player._animation.advance(0)
		player.presentation.rotation.y = PI
		player.combat.select_weapon(0)
	await _capture("--capture-team-models=")
	camera.queue_free()
	environment.queue_free()


func _materials(player: PortCampaignPlayer) -> void:
	for mesh: MeshInstance3D in player._model.find_children("*", "MeshInstance3D", true, false):
		if player.combat._mounted.is_ancestor_of(mesh):
			_expect(not mesh.get_active_material(0).has_meta(&"port_team_base"), "Team color leaked into a mounted weapon.")
			continue
		for surface in mesh.mesh.get_surface_count():
			var tinted := mesh.get_active_material(surface) as StandardMaterial3D
			var original := tinted.get_meta(&"port_team_base") as StandardMaterial3D
			var overlay := tinted.next_pass as ShaderMaterial
			_expect(original != null and tinted.albedo_texture == original.albedo_texture \
				and is_equal_approx(overlay.get_shader_parameter("strength"), Colors.STRENGTH),
				"Team color replaced the skin or lost its configured overlay.")
	player.set_arena_team(2)
	var first := player._model.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var blue := first.get_active_material(0) as StandardMaterial3D
	_expect(blue.next_pass.get_shader_parameter("team_color") == Colors.BLUE, "Team switch left the old red overlay.")
	var base: Material = blue.get_meta(&"port_team_base")
	player.set_arena_team(0)
	_expect(first.get_active_material(0) == base, "FFA did not restore the original skin material.")


func _network() -> void:
	var lobby := (load("res://scenes/arena_lobby.tscn") as PackedScene).instantiate()
	root.add_child(lobby)
	var host: PortArenaSession = lobby.arena
	_expect(lobby._rebalance.button_pressed, "New lobby's optional rebalance is not checked by default.")
	await _capture("--capture-team-setup=")
	var remote_view := SubViewport.new()
	remote_view.own_world_3d = true
	remote_view.size = Vector2i(320, 180)
	root.add_child(remote_view)
	var client := PortArenaSession.new()
	remote_view.add_child(client)
	var port := 38000 + OS.get_process_id() % 10000
	var rules := PortArenaSession.EquipmentRule.TEAM | PortArenaSession.EquipmentRule.REBALANCE
	_expect(host.host(&"homew_dm", port, "Red Captain", 4, 0, 2, "127.0.0.1", rules, &"", 1) == OK, "Could not host team fixture.")
	lobby._enter_room(&"PORT_ARENA_WAITING")
	client.join("127.0.0.1", port, "Blue Captain", 4, &"", 2)
	await _until(func() -> bool: return client.roster.size() == 2, "Team client never joined.")
	var remote := client._api.get_unique_id()
	_expect(host.roster[remote].team == 2 and client.team_mode() \
		and client._rules == preload("res://scripts/arena/match_rules.gd").encode(
			preload("res://scripts/arena/match_rules.gd").Mode.TEAM, rules), "Room team/rules not replicated.")
	await _capture("--capture-team-lobby=")
	client.set_team(1)
	await _until(func() -> bool: return host.roster[remote].team == 1, "Lobby team change was not authorized/replicated.")
	client.set_team(2)
	await _until(func() -> bool: return host.roster[remote].team == 2, "Blue team selection failed.")
	client.set_ready(true)
	await _until(func() -> bool: return host.roster[remote].ready, "Ready state failed.")
	host.request_start()
	await _until(func() -> bool: return client.phase == PortArenaSession.Phase.PLAYING, "Team round did not start.")
	_expect(host.local_player.arena_team == 1 and client.local_player.arena_team == 2 \
		and host.local_player.arena_rebalance and client.local_player.arena_rebalance, "Actors lack their authoritative team/balance.")
	var ally := host.add_bot("Red Ally", 0, 1, &"", 1)
	var enemy := host.add_bot("Blue Rival", 4, 1, &"", 2)
	await _until(func() -> bool: return client.actors.has(ally) and client.actors.has(enemy), "Bot teams did not replicate.")
	for actor in host.actors.values():
		actor.set_physics_process(false)
		actor.health = 100
		actor._age_units = 100
	_expect(not host._bots[ally]._can_see(host.actors[ally], host.local_player, false) \
		and not host.local_player.combat.can_lock_on(host.actors[ally]) \
		and host.local_player.combat.can_lock_on(host.actors[enemy]), "Bots/seeker lock target teammates.")
	_expect(host.update_bot(ally, "Blue Ally", 0, 1, &"", 2), "Bot team edit failed.")
	await _until(func() -> bool: return client.actors[ally].arena_team == 2, "Bot's new team/tint failed to replicate.")
	host.update_bot(ally, "Red Ally", 0, 1, &"", 1)
	await _until(func() -> bool: return client.actors[ally].arena_team == 1, "Bot could not return to red.")
	client._request_team.rpc_id(1, 1)
	await _frames(4)
	_expect(host.roster[remote].team == 2, "Client changed teams during a live round.")
	host._equipment.set_physics_process(false)
	# Two red participants each make one real PvP kill: team limit 2 must finish.
	for killer: PortCampaignPlayer in [host.local_player, host.actors[ally]]:
		var victim: PortCampaignPlayer = host.actors[enemy]
		victim.health = 15
		victim._age_units = 100
		var shot := killer.combat._submit(killer.combat._definitions[1], victim.global_position, Vector3.FORWARD)
		killer.combat._packet(shot, victim, 3, 0, victim.global_position, Vector3.FORWARD, Vector3.ZERO, 0)
		shot.clear_presentation()
		killer.combat._projectiles.clear()
		_expect(victim.health == 0, "Rebalanced authoritative pistol did not deliver 15 HP.")
	_expect(host._round.finished and host._round.team_scores[1] == 2, "Shared team frag limit failed.")
	await _until(func() -> bool: return client.phase == PortArenaSession.Phase.VICTORY, "Team victory never replicated.")
	host.set_physics_process(false)
	client.set_physics_process(false)
	_expect(client._victory_team == 1 and host.result_message() == client.result_message() \
		and host.result_message().contains(host.team_name(1)), "End scene displays an individual rather than the winning team.")
	await _capture("--capture-team-victory=")
	host._advance_victory(5)
	host.request_results()
	await _until(func() -> bool: return client.phase == PortArenaSession.Phase.RESULTS, "Team victory did not return to lobby.")
	_expect(lobby.status.text == host.result_message(), "Results lobby lost the team victory message.")
	host.configure_room(false, false)
	await _until(func() -> bool: return not client.team_mode(), "Host cannot select legacy FFA for a rematch.")
	_expect(host.result_message().contains(host.team_name(1)), "Changing next-round mode rewrote the previous team result.")
	client.set_ready(true)
	await _until(func() -> bool: return host.roster[remote].ready, "Rematch readiness failed.")
	host.set_physics_process(true)
	client.set_physics_process(true)
	var number := host._round_number
	host.request_start()
	await _until(func() -> bool: return client._round_number > number and client.phase == PortArenaSession.Phase.PLAYING,
		"Legacy FFA rematch failed.")
	_expect(not host.local_player.arena_rebalance and host.local_player.arena_team == 0 \
		and client.local_player.arena_team == 0, "Team tint/rebalance leaked into unchecked FFA.")
	host._connection_closed()
	client._connection_closed()
	lobby.queue_free()
	remote_view.queue_free()
	await _frames(5)
	print("ENet: team choices/bot edits, AI/friendly fire, shared cap/victory/lobby and unchecked FFA rematch.")


func _player(character: int, at: Vector3) -> PortCampaignPlayer:
	var player := PLAYER.instantiate() as PortCampaignPlayer
	player.local_audio_listener = false
	_world.add_child(player)
	player.apply_character(load("res://generated/characters/profiles/%d.tres" % character))
	player.global_position = at
	player.set_physics_process(false)
	player.use_remote_controls()
	player._age_units = 100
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
