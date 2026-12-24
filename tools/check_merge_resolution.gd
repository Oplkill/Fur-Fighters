extends SceneTree
## Exercise the actual merged lobby/player, not a sanitized copy of their scripts.

const LOBBY := preload("res://scenes/arena_lobby.tscn")

var _failures := 0


func _initialize() -> void:
	call_deferred("_check")


func _check() -> void:
	var baseline := _filter_counts()
	var lobby := LOBBY.instantiate()
	root.add_child(lobby)
	await _frames(3)
	_expect(lobby.has_node("Chat") and lobby.get_node("Chat")._arena == lobby.arena,
		"Merged lobby did not bind its chat to the arena.")
	_expect(not lobby.has_node("Overlay/PlayerHud"), "Old campaign HUD still duplicates the minimal arena HUD.")
	_expect(not lobby.health_label.visible and not lobby.ammo_label.visible, "In-round labels are visible in the lobby.")
	var port := 42000 + OS.get_process_id() % 10000
	var result: Error = lobby.arena.host(&"homew_dm", port, "MergeCheck", 0, 0, 0, "127.0.0.1")
	_expect(result == OK, "Could not host the focused lobby check.")
	if result != OK:
		lobby.queue_free()
		quit(1)
		return
	_expect(lobby.arena.request_start(), "Merged lobby failed to start its arena.")
	var player := lobby.arena.local_player as PortCampaignPlayer
	_expect(is_instance_valid(player), "No local player was created.")
	if not is_instance_valid(player):
		lobby.queue_free()
		quit(1)
		return
	player.set_physics_process(false)
	_protection(player)
	_underwater(player)
	player.health = 73
	lobby._update_round(-1, {1: 0}, 0)
	_expect(lobby.health_label.visible and lobby.health_label.text == "73", "Minimal health label was not updated.")
	_expect(lobby.ammo_label.visible and lobby.ammo_label.text == str(player.combat.rounds_for(player.combat.selected_weapon)),
		"Minimal ammunition label was not updated.")
	_expect(not lobby.scoreboard.text.is_empty(), "Merged scoreboard is empty.")
	player.health = 64
	lobby._process(0.0)
	_expect(lobby.health_label.text == "64", "Health label waits for score/network updates.")
	lobby._apply_saved_options(load("res://scripts/game_settings.gd").read())
	lobby.arena.set_spectator(true)
	lobby._process(0.0)
	_expect(lobby.arena.is_spectator() and not lobby.health_label.visible and not lobby.ammo_label.visible,
		"Spectator sees stale local HP/ammunition.")
	await _frames(3)
	lobby.arena.set_spectator(false)
	lobby._process(0.0)
	_expect(lobby.health_label.visible and lobby.ammo_label.visible,
		"Minimal HUD did not follow the newly spawned local avatar.")
	lobby.arena._connection_closed()
	_expect(not lobby.health_label.visible and not lobby.ammo_label.visible,
		"Disconnect retained in-round HUD labels.")
	lobby.queue_free()
	await _frames(5)
	_expect(_filter_counts() == baseline, "Player cleanup leaked underwater audio filters.")
	if _failures == 0:
		print("PASS: actual lobby/chat/minimal HUD, spectator/rejoin/disconnect, arena/campaign protection and shifted underwater filters.")
	quit(0 if _failures == 0 else 1)


func _protection(player: PortCampaignPlayer) -> void:
	var packet := PortDamagePacket.new()
	packet.amount = 10
	packet.category = 1
	_expect(not player.campaign_spawn_protection, "Arena avatar uses the campaign entry protection setting.")
	player.health = 100
	player._age_units = 0.0
	player.receive_damage(packet)
	_expect(player.health == 100, "Arena avatar has no initial spawn protection.")
	player._age_units = PortCampaignPlayer.SPAWN_PROTECTION_UNITS
	player.receive_damage(packet)
	_expect(player.health == 100, "Arena protection ended before the one-second boundary.")
	player._age_units = PortCampaignPlayer.SPAWN_PROTECTION_UNITS + 0.01
	player.receive_damage(packet)
	_expect(player.health == 90, "Arena protection remains active after one second.")
	# The merge must not shorten the campaign's existing 64-unit entry grace period.
	player.health = 100
	player.campaign_spawn_protection = true
	player._age_units = 45.0
	player.receive_damage(packet)
	_expect(player.health == 100, "Arena's shorter protection changed campaign behavior.")
	player._age_units = 64.01
	player.receive_damage(packet)
	_expect(player.health == 90, "Original campaign entry protection does not expire.")
	player.campaign_spawn_protection = false


func _underwater(player: PortCampaignPlayer) -> void:
	var bus := AudioServer.get_bus_index(&"Effects")
	var extra := AudioEffectAmplify.new()
	AudioServer.add_bus_effect(bus, extra, 0)
	var depth := [2.0]
	player._water_query = func(_point: Vector3) -> float: return depth[0]
	player._update_underwater()
	_expect(player._underwater_tint.visible, "Submerged local avatar has no tint.")
	for row in player._underwater_filters:
		var slot := player._underwater_slot(row)
		_expect(slot >= 0 and AudioServer.is_bus_effect_enabled(row.bus, slot),
			"Underwater filter did not follow its shifted bus slot.")
	depth[0] = -1.0
	player._update_underwater()
	_expect(not player._underwater_tint.visible, "Underwater tint remained after resurfacing.")
	for row in player._underwater_filters:
		var slot := player._underwater_slot(row)
		_expect(slot >= 0 and not AudioServer.is_bus_effect_enabled(row.bus, slot),
			"Underwater filter remained enabled after resurfacing.")
	# Remote replicas have no local tint/filter nodes and must return before accessing them.
	player.local_audio_listener = false
	depth[0] = 2.0
	player._update_underwater()
	_expect(not player._underwater_tint.visible, "Remote replica changed local underwater effects.")
	player.local_audio_listener = true
	player._water_query = Callable()
	for slot in AudioServer.get_bus_effect_count(bus):
		if AudioServer.get_bus_effect(bus, slot) == extra:
			AudioServer.remove_bus_effect(bus, slot)
			break


func _filter_counts() -> Array[int]:
	return [AudioServer.get_bus_effect_count(AudioServer.get_bus_index(&"Effects")),
		AudioServer.get_bus_effect_count(AudioServer.get_bus_index(&"Gunfire"))]


func _frames(count: int) -> void:
	for frame in count:
		await physics_frame


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error(message)
