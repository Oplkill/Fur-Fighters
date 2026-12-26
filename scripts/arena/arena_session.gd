class_name PortArenaSession
extends Node3D
## The host owns movement, combat, spawns and round scores. Clients submit intent.

## Publishes the current lobby roster to its display.
signal roster_changed(roster: Dictionary)
## Reports the updated phase to listeners.
signal phase_changed(phase: int)
## Bind the HUD to the new local avatar at round start and after spectating.
signal local_player_spawned(player: PortCampaignPlayer)
## Reports the round clock, scores and winner state.
signal round_changed(seconds: int, scores: Dictionary, winner: int)
## Notifies listeners of the disconnected event.
signal disconnected
## Delivers a host-approved lobby or in-round chat message.
signal chat_message(player_name: String, text: String, spectator: bool)

## Ordered phases used by the arena session.
enum Phase { LOBBY, PLAYING, RESULTS }
## Independent arena lobby settings stored together as a bitmask.
enum EquipmentRule { AMMO_X5 = 1, KEEP = 2, FAST_RETURN = 4 }

const PROTOCOL := 11
const MAX_PLAYERS := 16
const SNAPSHOT_INTERVAL := 0.05
const INPUT_TIMEOUT := 350
const PLAYER_SCENE := preload("res://scenes/player.tscn")
const MAPS := "res://scenes/arenas/"
const PROFILES := "res://generated/characters/profiles/"
const GameplayPointer := preload("res://scripts/gameplay_pointer.gd")
const ArenaBot := preload("res://scripts/arena/arena_bot.gd")
const BotIdentity := preload("res://scripts/arena/bot_identity.gd")
const WaterImpacts := preload("res://scripts/environment/rain_impacts.gd")

var phase := Phase.LOBBY
var roster: Dictionary[int, Dictionary] = {}
var actors: Dictionary[int, PortCampaignPlayer] = {}
var local_player: PortCampaignPlayer
var _peer: ENetMultiplayerPeer
var _api: SceneMultiplayer
var _map: PortArenaMap
var _equipment: PortEquipmentPool
var _round: PortArenaRound
var _round_number := 0
var _arena_key: StringName
var _player_name: String
var _character: int
var _seconds := 600
var _score_limit := 10
var _rules := 0
var _player_skin: StringName
var _input_sequence := 0
var _input_seen: Dictionary[int, int] = {}
var _input_time: Dictionary[int, int] = {}
var _snapshots: Dictionary = {}
var _step_left := 0.0
var _previous_fire: Dictionary[int, bool] = {}
var _spawn_inventory: Dictionary[int, Dictionary] = {}
var _bots: Dictionary[int, Variant] = {}
var _next_bot_id := -1
var _identity_random := RandomNumberGenerator.new()
var _water_impacts := WaterImpacts.new()
var _menu_suspended := false
var _spectator_camera: Camera3D
var _spectator_free := true
var _spectator_target := 0
var _spectator_first := false
var _spectator_yaw := 0.0
var _spectator_pitch := 0.0
var _spectator_local_left := false
var _spectator_view_model := false
var _spectator_view_distance := 0.85
var _spectator_follow_distance := 0.0
var _spectator_entries: Dictionary[int, Dictionary] = {}
var _spectator_scores: Dictionary[int, int] = {}
var _follow_backup: Dictionary = {}
var _follow_view_key := ""
var _chat_times: Dictionary[int, int] = {}


## Connect the multiplayer lifecycle signals before a lobby can host or join.
func _ready() -> void:
	_identity_random.randomize()
	_api = SceneMultiplayer.new()
	get_tree().set_multiplayer(_api, get_path())
	_api.peer_disconnected.connect(_remove_player)
	_api.connected_to_server.connect(_send_hello)
	_api.connection_failed.connect(_connection_closed, CONNECT_DEFERRED)
	_api.server_disconnected.connect(_connection_closed, CONNECT_DEFERRED)
	get_window().focus_entered.connect(_capture_pointer)
	_water_impacts.bind(self)


## Create an ENet host, register the local player and publish the initial lobby configuration.
func host(key: StringName, port: int, player_name: String, character: int, seconds: int, limit: int,
		bind_address := "*", rules := 0, skin := &"") -> Error:
	if _peer != null or not _map_available(key) or not _usable_port(port) or character not in range(6):
		return ERR_INVALID_PARAMETER
	var peer := ENetMultiplayerPeer.new()
	peer.set_bind_ip(bind_address)
	var result := peer.create_server(port, MAX_PLAYERS - 1, 3)
	if result != OK:
		return result
	_peer = peer
	_api.multiplayer_peer = peer
	_arena_key = key
	_seconds = clampi(seconds, 0, 3600)
	_score_limit = clampi(limit, 0, 100)
	_rules = rules & 7
	_next_bot_id = -1
	roster[1] = {"name": _name(player_name), "character": character, "slot": 0, "ready": true,
		"skin": PortAddons.skin_entry(character, skin).id}
	_publish_roster()
	return OK


## Open a client connection. The hello message is sent after the multiplayer connection succeeds.
func join(address: String, port: int, player_name: String, character: int, skin := &"") -> Error:
	if _peer != null or address.strip_edges().is_empty() or not _usable_port(port) or character not in range(6):
		return ERR_INVALID_PARAMETER
	var peer := ENetMultiplayerPeer.new()
	var result := peer.create_client(address.strip_edges(), port, 3)
	if result != OK:
		return result
	_player_name = _name(player_name)
	_character = character
	_player_skin = PortAddons.skin_entry(character, skin).id
	_peer = peer
	_api.multiplayer_peer = peer
	return OK


## Send a bounded chat message through the host's reliable channel.
func send_chat(text: String) -> void:
	var clean := text.strip_edges().left(28)
	if clean.is_empty() or _peer == null:
		return
	if is_host():
		_broadcast_chat.rpc(_api.get_unique_id(), clean, is_spectator())
	else:
		_submit_chat.rpc_id(1, clean, is_spectator())


## Validate the sender identity and rate limit remote chat submissions.
@rpc("any_peer", "call_remote", "reliable", 0)
func _submit_chat(text: String, spectator: bool) -> void:
	if not is_host():
		return
	var sender := _api.get_remote_sender_id()
	var now := Time.get_ticks_msec()
	if now - int(_chat_times.get(sender, -2000)) < 1500:
		return
	_chat_times[sender] = now
	_broadcast_chat.rpc(sender, text, spectator)


## Publish the message using the roster or saved spectator identity.
@rpc("authority", "call_local", "reliable", 0)
func _broadcast_chat(peer: int, text: String, spectator: bool) -> void:
	var clean := text.strip_edges().left(28)
	var entry: Dictionary = roster.get(peer, _spectator_entries.get(peer, {}))
	if clean.is_empty() or entry.is_empty():
		return
	chat_message.emit(String(entry.get("name", tr(&"PORT_ARENA_PLAYER"))), clean, spectator)


## Return whether this session owns the lobby and authoritative round simulation.
func is_host() -> bool:
	return _peer != null and _api.is_server()


## Return the current ENet round-trip time in milliseconds, or -1 while unavailable.
func round_trip_time() -> float:
	if _peer == null or _peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return -1.0
	if is_host():
		return 0.0
	var host := _peer.get_peer(1)
	return host.get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME) if host != null else -1.0


## Block local controls while an arena menu is open without pausing network simulation.
func set_input_suspended(suspended: bool) -> void:
	_menu_suspended = suspended
	_sync_local_input()


## Keep movement and weapon input blocked when either a menu or spectator mode owns the view.
func _sync_local_input() -> void:
	if not is_instance_valid(local_player):
		return
	local_player.arena_input_blocked = _menu_suspended or is_instance_valid(_spectator_camera)
	if local_player.arena_input_blocked and local_player.combat != null:
		local_player.combat.hide_reticle()


## Return whether the local spectator camera is active.
func is_spectator() -> bool:
	return is_instance_valid(_spectator_camera)


## Leave or rejoin the round through the host, keeping the connection alive for spectating.
func set_spectator(enabled: bool) -> void:
	if (enabled and (is_spectator() or phase != Phase.PLAYING)) or (not enabled and not is_spectator() and not _spectator_local_left):
		return
	if is_host():
		_change_spectator(_api.get_unique_id(), enabled)
	else:
		_request_spectator.rpc_id(1, enabled)


## Validate a client's request to leave or rejoin the live round.
@rpc("any_peer", "call_remote", "reliable", 0)
func _request_spectator(enabled: bool) -> void:
	if is_host():
		_change_spectator(_api.get_remote_sender_id(), enabled)


## Apply a spectator transition on the authority and replicate it to every peer.
func _change_spectator(id: int, enabled: bool) -> void:
	if enabled and not roster.has(id):
		return
	if not enabled and not _spectator_entries.has(id):
		return
	var entry: Dictionary = roster[id].duplicate(true) if enabled else _spectator_entries[id]
	if enabled:
		_spectator_entries[id] = entry
		_spectator_scores[id] = int(_round.scores.get(id, 0))
	_spectator_presence.rpc(id, enabled, entry)
	_publish_roster()
	if not enabled:
		_spectator_entries.erase(id)
		_spectator_scores.erase(id)


## Hide or restore a participant without disconnecting their ENet peer.
@rpc("authority", "call_local", "reliable", 0)
func _spectator_presence(id: int, spectating: bool, entry: Dictionary) -> void:
	if spectating:
		if id == _api.get_unique_id():
			_spectator_local_left = true
			_open_spectator_view()
		var avatar := actors.get(id) as PortCampaignPlayer
		if avatar != null:
			actors.erase(id)
			avatar.queue_free()
			if id == _api.get_unique_id():
				local_player = null
		roster.erase(id)
		if _round != null:
			_round.remove_peer(id)
	else:
		roster[id] = entry.duplicate(true)
		if not actors.has(id):
			_spawn(id)
		if _round != null:
			_round.add_peer(id)
			if is_host() and _spectator_scores.has(id):
				_round.scores[id] = _spectator_scores[id]
		if id == _api.get_unique_id():
			_close_spectator_view()
	roster_changed.emit(roster)


## Create a free camera while the local avatar is absent from the round.
func _open_spectator_view() -> void:
	if is_instance_valid(_spectator_camera) or not is_instance_valid(local_player):
		return
	_spectator_view_model = local_player.combat.view_model_enabled
	_spectator_view_distance = local_player.combat.view_model_distance
	_spectator_camera = Camera3D.new()
	_spectator_camera.far = local_player.view.far
	_spectator_camera.fov = local_player.view.fov
	add_child(_spectator_camera)
	_spectator_camera.global_transform = local_player.view.global_transform
	_spectator_camera.make_current()
	_spectator_free = true
	_spectator_target = 0
	_spectator_yaw = local_player.view.global_rotation.y
	_spectator_pitch = local_player.view.global_rotation.x
	_sync_local_input()


## Restore the local avatar camera and clear follow-view overrides.
func _close_spectator_view() -> void:
	_spectator_local_left = false
	_restore_follow_presentation()
	if is_instance_valid(_spectator_camera):
		_spectator_camera.queue_free()
		_spectator_camera = null
	if is_instance_valid(local_player):
		local_player.view.make_current()
	_sync_local_input()


## Add a host-controlled participant to the live round and replicate it to clients.
func add_bot(player_name: String, character: int, skill := 1, skin := &"") -> int:
	if not is_host() or phase != Phase.PLAYING or character not in range(6) or roster.size() >= MAX_PLAYERS:
		return 0
	if player_name.strip_edges().is_empty():
		var identity := BotIdentity.random_identity(roster, _identity_random)
		player_name = identity.name
		character = identity.character
		skin = identity.skin
	var id := _next_bot_id
	_next_bot_id -= 1
	var slots := PackedInt32Array()
	for participant in roster.values():
		slots.append(int(participant.slot))
	var slot := 0
	while slot in slots:
		slot += 1
	var entry := {"name": _name(player_name), "character": character, "slot": slot,
		"ready": true, "bot": true, "skill": clampi(skill, 0, 2),
		"skin": PortAddons.skin_entry(character, skin).id}
	roster[id] = entry
	if not _spawn(id):
		roster.erase(id)
		return 0
	_round.add_peer(id)
	_bot_added.rpc(id, entry)
	_publish_roster()
	return id


## Change a live bot's display name, character model and reaction skill.
func update_bot(id: int, player_name: String, character: int, skill: int, skin := &"") -> bool:
	if not is_host() or phase != Phase.PLAYING or not roster.get(id, {}).get("bot", false) \
			or character not in range(6):
		return false
	if player_name.strip_edges().is_empty():
		var identity := BotIdentity.random_identity(roster, _identity_random, id)
		player_name = identity.name
		character = identity.character
		skin = identity.skin
	if load(PROFILES + "%d.tres" % character) as PortCharacterProfile == null:
		return false
	var entry := roster[id].duplicate(true)
	entry.name = _name(player_name)
	entry.character = character
	entry.skin = PortAddons.skin_entry(character, skin).id
	entry.skill = clampi(skill, 0, 2)
	_bot_updated.rpc(id, entry)
	return true


## Remove a bot from the round on the host and all clients.
func remove_bot(id: int) -> bool:
	if not is_host() or phase != Phase.PLAYING or not roster.get(id, {}).get("bot", false):
		return false
	_bot_removed.rpc(id)
	return true


## Update local readiness on the host or send the requested change to the host.
func set_ready(value: bool) -> void:
	if phase == Phase.PLAYING or _peer == null:
		return
	if is_host():
		_change_ready(1, value)
	elif _peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
		_request_ready.rpc_id(1, value)


## Start a round only when the host can play and the participants are ready.
func request_start() -> bool:
	if not is_host() or phase == Phase.PLAYING or roster.is_empty():
		return false
	for player in roster.values():
		if not player.ready:
			return false
	_begin_round.rpc(_round_number + 1, _arena_key, roster, _seconds, _score_limit, _rules)
	return true


## Send the local player’s lobby identity and requested character to the host.
func _send_hello() -> void:
	_join_request.rpc_id(1, PROTOCOL, _player_name, _character, _player_skin)


## Check the peer version and requested character before admitting the sender to the roster.
@rpc("any_peer", "call_remote", "reliable", 0)
func _join_request(version: int, player_name: String, character: int, skin: StringName) -> void:
	if not is_host():
		return
	var sender := _api.get_remote_sender_id()
	if roster.has(sender):
		return
	if version != PROTOCOL or phase == Phase.PLAYING or roster.size() >= MAX_PLAYERS or character not in range(6):
		_peer.disconnect_peer(sender)
		return
	var slots := PackedInt32Array()
	for participant in roster.values():
		slots.append(int(participant.slot))
	var slot := 0
	while slot in slots:
		slot += 1
	roster[sender] = {"name": _name(player_name), "character": character, "slot": slot, "ready": false,
		"skin": PortAddons.skin_entry(character, skin).id}
	_publish_roster()


## Apply a readiness request to the peer that sent it.
@rpc("any_peer", "call_remote", "reliable", 0)
func _request_ready(value: bool) -> void:
	if is_host():
		_change_ready(_api.get_remote_sender_id(), value)


## Update readiness for a known peer and publish the adjusted roster.
func _change_ready(peer_id: int, value: bool) -> void:
	if phase != Phase.PLAYING and roster.has(peer_id):
		roster[peer_id]["ready"] = value
		_publish_roster()


## Publish the current roster to the lobby and connected clients.
func _publish_roster() -> void:
	roster_changed.emit(roster)
	if not _api.get_peers().is_empty():
		_receive_roster.rpc(roster)


## Replace the client roster with the authoritative copy from the host.
@rpc("authority", "call_remote", "reliable", 0)
func _receive_roster(value: Dictionary) -> void:
	roster.assign(value)
	roster_changed.emit(roster)


## Create a client-side replica for a bot added after the round began.
@rpc("authority", "call_remote", "reliable", 0)
func _bot_added(id: int, entry: Dictionary) -> void:
	if is_host() or phase != Phase.PLAYING or id >= 0 or actors.has(id) or not entry.get("bot", false):
		return
	roster[id] = entry
	if _spawn(id):
		_round.add_peer(id)
		roster_changed.emit(roster)
	else:
		roster.erase(id)


## Apply host-approved bot settings on every peer.
@rpc("authority", "call_local", "reliable", 0)
func _bot_updated(id: int, entry: Dictionary) -> void:
	if phase != Phase.PLAYING or not roster.get(id, {}).get("bot", false):
		return
	var avatar := actors.get(id) as PortCampaignPlayer
	var rebuild := int(roster[id].character) != int(entry.character) \
		or StringName(roster[id].get("skin", "")) != StringName(entry.get("skin", ""))
	if avatar != null and rebuild:
		avatar.character_skins[int(entry.character)] = StringName(entry.get("skin", ""))
		var profile := load(PROFILES + "%d.tres" % int(entry.character)) as PortCharacterProfile
		if not avatar.apply_character(profile):
			return
		avatar.health = 100
		avatar.enter(_map.spawn_pose(int(entry.slot)))
		if is_host():
			_spawn_inventory[id] = avatar.combat.inventory_state()
	roster[id] = entry.duplicate(true)
	if is_host() and _bots.has(id):
		_bots[id].skill = int(entry.skill)
		if rebuild:
			_bots[id].reset()
	roster_changed.emit(roster)


## Remove a bot replica and its score on every peer.
@rpc("authority", "call_local", "reliable", 0)
func _bot_removed(id: int) -> void:
	if phase != Phase.PLAYING or not roster.get(id, {}).get("bot", false):
		return
	_remove_player(id)
	if not is_host() and _round != null:
		_round.remove_peer(id)


## Initialize the next round from the supplied participants and rules.
@rpc("authority", "call_local", "reliable", 0)
func _begin_round(number: int, key: StringName, participants: Dictionary, seconds: int, limit: int, rules: int) -> void:
	if not _map_available(key):
		disconnected.emit()
		return
	_clear_world()
	roster.assign(participants)
	var scene := load(MAPS + String(key) + ".tscn") as PackedScene
	_map = scene.instantiate() as PortArenaMap
	if _map == null or _map.spawns.is_empty():
		disconnected.emit()
		return
	add_child(_map)
	var ids: Array[int] = []
	ids.assign(roster.keys())
	_round = PortArenaRound.new(ids, seconds, limit)
	_round_number = number
	_rules = rules
	for id in ids:
		if not _spawn(id):
			disconnected.emit()
			return
	if is_instance_valid(local_player):
		local_player.view.make_current()
	_equipment = _map.get_node_or_null("ArenaEquipment/Equipment") as PortEquipmentPool
	if _equipment != null:
		_equipment.logical_player_offset = 0.0
		if is_host():
			var respawn_divisor := 5 if _rules & EquipmentRule.FAST_RETURN else 1
			_equipment.bind_arena(actors, respawn_divisor, _ammo_multiplier())
			_equipment.equipment_collected.connect(_publish_pickup)
			_equipment.equipment_returned.connect(_publish_pickup_return)
		else:
			_equipment.bind_replica()
	phase = Phase.PLAYING
	phase_changed.emit(phase)
	round_changed.emit(ceili(_round.time_left) if _round.time_left > 0.0 else -1, _round.scores, 0)
	_capture_pointer()


## Create and initialize the arena player for a participant.
func _spawn(id: int) -> bool:
	var avatar := PLAYER_SCENE.instantiate() as PortCampaignPlayer
	avatar.name = "Peer_%d" % id
	var presentation_only := not is_host()
	var local := id == _api.get_unique_id()
	avatar.local_audio_listener = local
	avatar.campaign_spawn_protection = false
	# Clients need the same aim targets, but only the host simulates body contacts.
	avatar.collision_layer = PortCombatController.MASK_RECEIVERS
	if not presentation_only:
		avatar.collision_layer |= 4
	add_child(avatar)
	avatar.character_skins[int(roster[id].character)] = StringName(roster[id].get("skin", ""))
	var profile := load(PROFILES + "%d.tres" % int(roster[id].character)) as PortCharacterProfile
	if not avatar.apply_character(profile):
		avatar.queue_free()
		return false
	_map.bind_player_water(avatar)
	avatar.combat.ammo_multiplier = _ammo_multiplier()
	if local:
		local_player = avatar
		avatar.combat.reticle_camera = avatar.view
		avatar.forward_weapon_input = not is_host()
		if avatar.forward_weapon_input:
			avatar.weapon_choice_requested.connect(_request_weapon_on_host)
	else:
		avatar.use_remote_controls()
	avatar.set_physics_process(not presentation_only)
	avatar.view.current = local
	avatar.enter(_map.spawn_pose(int(roster[id].slot)))
	actors[id] = avatar
	if local:
		local_player_spawned.emit(avatar)
	if is_host():
		if roster[id].get("bot", false):
			_bots[id] = ArenaBot.new(id, int(roster[id].get("skill", 1)))
			_bots[id].bind(avatar, _map.ensure_bot_navigation())
		_spawn_inventory[id] = avatar.combat.inventory_state()
		avatar.defeated.connect(_death.bind(id))
		avatar.ground_jump_accepted.connect(_publish_jump.bind(id))
		avatar.blood_hit.connect(_publish_blood)
		avatar.gib_requested.connect(_publish_gibs.bind(id))
		avatar.combat.projectile_detonated.connect(_publish_detonation)
		avatar.combat.weapon_visual_fired.connect(_publish_weapon_visual.bind(id))
		avatar.combat.water_impacted.connect(_publish_water_impact)
	return true


## Return the ammo multiplier from the current state.
func _ammo_multiplier() -> int:
	return 5 if _rules & EquipmentRule.AMMO_X5 else 1


## Run the arena session update on the physics clock.
func _physics_process(delta: float) -> void:
	if phase != Phase.PLAYING:
		return
	_water_impacts.advance(delta * 30.0)
	_advance_spectator(delta)
	if is_host():
		_advance_host(delta)
	else:
		if not is_spectator() and is_instance_valid(local_player):
			_input_sequence += 1
			var input := local_player.read_arena_input(delta)
			_receive_input.rpc_id(1, _input_sequence, input[0], input[1], input[2], input[3])
		for id in actors:
			if _snapshots.has(id):
				actors[id].apply_arena_pose(_snapshots[id], actors[id] == local_player,
					1.0 - exp(-15.0 * delta), delta)
	if _map.logic != null and (is_instance_valid(_spectator_camera) or is_instance_valid(local_player)):
		var view_camera := _spectator_camera if is_instance_valid(_spectator_camera) else local_player.view
		_map.logic.advance_visuals(delta, actors, view_camera, not is_host())


## Advance free camera movement or follow the selected participant.
func _advance_spectator(delta: float) -> void:
	if not is_instance_valid(_spectator_camera):
		return
	# Spectators use the viewer's preferences, never the followed player's/current FOV.
	const ViewSettings := preload("res://scripts/game_settings.gd")
	_spectator_camera.fov = ViewSettings.first_person_fov if _spectator_free or _spectator_first else ViewSettings.follow_fov
	if not _spectator_free:
		var target := actors.get(_spectator_target) as PortCampaignPlayer
		if not is_instance_valid(target):
			_cycle_spectator_target()
			target = actors.get(_spectator_target) as PortCampaignPlayer
		if is_instance_valid(target):
			_update_follow_presentation(target)
			if _spectator_first:
				_spectator_camera.global_position = target.rescue_pose().origin + Vector3.UP * 1.2
				_spectator_camera.global_rotation = target.view.global_rotation
			else:
				var direction := -target.view.global_basis.z
				var focus := target.rescue_pose().origin + Vector3.UP
				_spectator_camera.global_position = focus - direction * (8.0 + _spectator_follow_distance) + Vector3.UP * 0.5
				_spectator_camera.look_at(focus, Vector3.UP)
		return
	if _menu_suspended:
		return
	var stick := Input.get_vector(&"look_left", &"look_right", &"look_up", &"look_down")
	_spectator_yaw -= stick.x * 2.8 * delta
	_spectator_pitch = clampf(_spectator_pitch - stick.y * 2.0 * delta, -1.45, 1.45)
	var basis := Basis.from_euler(Vector3(_spectator_pitch, _spectator_yaw, 0.0))
	_spectator_camera.global_basis = basis
	var input := Input.get_vector(&"move_left", &"move_right", &"move_back", &"move_forward")
	var motion := basis * Vector3(input.x, 0.0, -input.y)
	var rise := Input.get_axis(&"port_walk", &"jump")
	motion.y += rise
	var speed := 10.0
	_spectator_camera.global_position += motion * speed * delta



## Apply the viewer's weapon settings and hide the followed body only in first-person view.
func _update_follow_presentation(target: PortCampaignPlayer) -> void:
	var key := "%d:%s" % [_spectator_target, _spectator_first]
	if key != _follow_view_key:
		_restore_follow_presentation()
		_follow_view_key = key
		_follow_backup = {
			"target": target, "visible": target.presentation.visible,
			"camera": target.combat.reticle_camera, "enabled": target.combat.view_model_enabled,
			"distance": target.combat.view_model_distance, "first": target.first_person,
		}
		target.presentation.visible = not _spectator_first and not target.gibbed_body_hidden()
		target.combat.reticle_camera = _spectator_camera if _spectator_first else null
		target.combat.view_model_enabled = _spectator_view_model and _spectator_first
		target.combat.view_model_distance = _spectator_view_distance
		target.first_person = _spectator_first
	if _spectator_first:
		target.combat._update_reticle(get_world_3d().direct_space_state, true, -target.view.global_basis.z)


## Restore a followed replica's previous presentation and weapon settings.
func _restore_follow_presentation() -> void:
	var target := _follow_backup.get("target") as PortCampaignPlayer
	if is_instance_valid(target):
		target.presentation.visible = _follow_backup.visible and not target.gibbed_body_hidden()
		target.combat.reticle_camera = _follow_backup.camera
		target.combat.view_model_enabled = _follow_backup.enabled
		target.combat.view_model_distance = _follow_backup.distance
		target.first_person = _follow_backup.first
	_follow_backup.clear()
	_follow_view_key = ""


## Cycle through other participants for follow view.
func _cycle_spectator_target() -> void:
	_restore_follow_presentation()
	var ids: Array[int] = []
	for id in actors:
		if id != _api.get_unique_id():
			ids.append(id)
	ids.sort()
	if ids.is_empty():
		_spectator_free = true
		_spectator_target = 0
		return
	var next := ids.find(_spectator_target) + 1
	_spectator_target = ids[posmod(next, ids.size())]
	_spectator_free = false


## Handle free-look and follow-view spectator controls.
func _unhandled_input(event: InputEvent) -> void:
	if not is_instance_valid(_spectator_camera):
		return
	if event is InputEventMouseMotion and _spectator_free and not _menu_suspended \
			and GameplayPointer.accepts_input(get_window()):
		_spectator_yaw -= event.relative.x * 0.002
		_spectator_pitch = clampf(_spectator_pitch - event.relative.y * 0.002, -1.45, 1.45)
	elif event is InputEventMouseButton and event.pressed and not _spectator_free \
			and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		_spectator_follow_distance = clampf(_spectator_follow_distance \
			+ (1.0 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0), 0.0, 20.0)
		_follow_view_key = ""
	elif event.is_action_pressed(&"port_fire"):
		_cycle_spectator_target()
	elif event.is_action_pressed(&"port_leave_activity"):
		_restore_follow_presentation()
		_spectator_free = true
		_spectator_target = 0
	elif event.is_action_pressed(&"port_toggle_view"):
		_spectator_first = not _spectator_first
	else:
		return
	get_viewport().set_input_as_handled()


## Accept a newer input sample for the sending peer. The host applies it on its own physics tick.
@rpc("any_peer", "call_remote", "unreliable_ordered", 1)
func _receive_input(sequence: int, motion: Vector2, yaw: float, pitch: float, buttons: int) -> void:
	if not is_host() or phase != Phase.PLAYING or not motion.is_finite() or not is_finite(yaw) or not is_finite(pitch):
		return
	var sender := _api.get_remote_sender_id()
	if not actors.has(sender) or sequence <= int(_input_seen.get(sender, 0)):
		return
	_input_seen[sender] = sequence
	_input_time[sender] = Time.get_ticks_msec()
	actors[sender].set_arena_input(motion, yaw, pitch, buttons)
	_check_respawn(sender, bool(buttons & PortCampaignPlayer.ARENA_FIRE))


## Forward the local weapon choice to the host when the client owns the input.
func _request_weapon_on_host(command: int) -> void:
	if phase == Phase.PLAYING:
		_receive_weapon_choice.rpc_id(1, command)


## Route the sender’s weapon choice to the corresponding host-owned player.
@rpc("any_peer", "call_remote", "reliable", 0)
func _receive_weapon_choice(command: int) -> void:
	if not is_host() or phase != Phase.PLAYING:
		return
	var avatar: PortCampaignPlayer = actors.get(_api.get_remote_sender_id())
	if avatar != null:
		avatar.apply_weapon_command(command)


## Advance bot decisions and recover defeated bots without waiting for player input.
func _advance_bots(delta: float) -> void:
	for id in _bots:
		if not actors.has(id):
			continue
		if actors[id].can_recover():
			_respawn.rpc(id)
		_bots[id].advance(delta, id, actors, _equipment)


## Advance the authoritative arena and publish the resulting player, section and score state.
func _advance_host(delta: float) -> void:
	_advance_bots(delta)
	if _map.logic != null:
		_map.logic.advance(delta, actors)
	for id in _input_time:
		if Time.get_ticks_msec() - _input_time[id] > INPUT_TIMEOUT and actors.has(id):
			var look := actors[id].arena_look()
			actors[id].set_arena_input(Vector2.ZERO, look.x, look.y, 0)
	if actors.has(1):
		_check_respawn(1, bool(int(local_player.read_arena_input()[3]) & PortCampaignPlayer.ARENA_FIRE))
	_round.advance(delta)
	if _round.finished:
		_show_results.rpc(_round.scores, _round.winner())
		return
	_step_left -= delta
	if _step_left <= 0.0:
		_step_left = SNAPSHOT_INTERVAL
		var remaining := ceili(_round.time_left) if _round.time_left > 0.0 else -1
		if not _api.get_peers().is_empty():
			var data: Dictionary = {}
			for id in actors:
				data[id] = actors[id].read_arena_pose()
			var sections := _map.logic.snapshot() if _map.logic != null else {}
			_snapshots_sent.rpc(_round_number, data, sections, remaining, _round.scores)
		round_changed.emit(remaining, _round.scores, 0)


## Apply an authoritative snapshot on a client, ignoring rounds other than the current one.
@rpc("authority", "call_remote", "unreliable_ordered", 2)
func _snapshots_sent(number: int, data: Dictionary, sections: Dictionary, seconds: int, scores: Dictionary) -> void:
	if phase == Phase.PLAYING and number == _round_number:
		_snapshots = data
		if _map.logic != null:
			_map.logic.receive_snapshot(sections)
		round_changed.emit(seconds, scores, 0)


## Check the fire input edge for a player who can respawn.
func _check_respawn(id: int, fire: bool) -> void:
	var was_held: bool = _previous_fire.get(id, false)
	_previous_fire[id] = fire
	if fire and not was_held and actors[id].can_recover():
		_respawn.rpc(id)


## Restore one peer to a valid spawn pose and apply the configured equipment rules.
@rpc("authority", "call_local", "reliable", 0)
func _respawn(id: int) -> void:
	if phase != Phase.PLAYING or not actors.has(id):
		return
	var avatar := actors[id]
	avatar.health = 100
	avatar.enter(_map.spawn_pose(int(roster[id].slot)))
	if is_host() and not (_rules & EquipmentRule.KEEP):
		avatar.combat.restore_inventory(_spawn_inventory[id])
	if is_host() and _bots.has(id):
		_bots[id].reset()


## Credit the attacker when applicable and record the victim for respawn.
func _death(attacker: Node3D, victim: int) -> void:
	if not is_host() or phase != Phase.PLAYING:
		return
	var owner := 0
	for id in actors:
		if actors[id] == attacker:
			owner = id
			break
	_round.death(victim, owner)


## Replicate a water contact and apply its shader impulse on every peer.
func _publish_water_impact(position: Vector3, normal: Vector3, tag: int) -> void:
	if not is_host() or phase != Phase.PLAYING:
		return
	if _map != null:
		_map.impose_water_impulse(position, 0.4 if tag >= 0 else 0.1)
	_water_impact.rpc(position, normal, tag)


## Present a client-side water contact received from the host.
@rpc("authority", "call_remote", "reliable", 0)
func _water_impact(position: Vector3, normal: Vector3, tag: int) -> void:
	if phase != Phase.PLAYING or not position.is_finite():
		return
	_water_impacts.start(position, normal)
	if _map != null:
		_map.impose_water_impulse(position, 0.4 if tag >= 0 else 0.1)


## Replicate the actual sampled launch positions/velocities, not a second random shot simulation.
func _publish_weapon_visual(weapon: int, rounds: Array, target: Node3D, id: int) -> void:
	if not is_host() or phase != Phase.PLAYING or _api.get_peers().is_empty():
		return
	var target_id: Variant = actors.find_key(target) if is_instance_valid(target) else null
	_weapon_visual.rpc(_round_number, id, weapon, rounds, int(target_id) if target_id != null else 0)


## A client can draw a shot, but these cosmetic projectiles cannot deliver a damage packet.
@rpc("authority", "call_remote", "reliable", 0)
func _weapon_visual(number: int, id: int, weapon: int, rounds: Array, target_id: int) -> void:
	if phase != Phase.PLAYING or number != _round_number or not actors.has(id):
		return
	actors[id].combat.present_replica_fire(weapon, rounds, actors.get(target_id))


## Every client chooses its own blood setting; the host only approves real damage events.
func _publish_blood(at: Vector3, direction: Vector3, amount: int) -> void:
	if is_host() and phase == Phase.PLAYING and not _api.get_peers().is_empty():
		_blood_hit.rpc(_round_number, at, direction, amount)


@rpc("authority", "call_remote", "reliable", 0)
func _blood_hit(number: int, at: Vector3, direction: Vector3, amount: int) -> void:
	if phase == Phase.PLAYING and number == _round_number and at.is_finite() and direction.is_finite():
		preload("res://scripts/combat/blood_effect.gd").present(self, at, direction, amount)


func _publish_gibs(at: Vector3, direction: Vector3, strength: float, id: int) -> void:
	if is_host() and phase == Phase.PLAYING and not _api.get_peers().is_empty():
		_gibs.rpc(_round_number, id, at, direction, strength)


@rpc("authority", "call_remote", "reliable", 0)
func _gibs(number: int, id: int, at: Vector3, direction: Vector3, strength: float) -> void:
	if phase == Phase.PLAYING and number == _round_number and actors.has(id) \
			and at.is_finite() and direction.is_finite() and is_finite(strength):
		actors[id].present_gibs(at, direction, strength)


## Replicate a detonation so every peer presents the same blast position and radius.
func _publish_detonation(_shot: RefCounted, position: Vector3, radius: float) -> void:
	if is_host() and phase == Phase.PLAYING:
		_detonate.rpc(position, radius)


## Create the local visual effect for an authoritative detonation.
@rpc("authority", "call_remote", "reliable", 0)
func _detonate(position: Vector3, radius: float) -> void:
	if phase != Phase.PLAYING or not position.is_finite():
		return
	var effect := PortExplosionEffect.new()
	add_child(effect)
	effect.global_position = position
	effect.start(radius)


## Enter the results phase and expose the final score and winner.
@rpc("authority", "call_local", "reliable", 0)
func _show_results(scores: Dictionary, winner: int) -> void:
	_close_spectator_view()
	phase = Phase.RESULTS
	for actor in actors.values():
		actor.combat.hide_reticle()
		actor.set_physics_process(false)
		actor.set_process_unhandled_input(false)
	if _equipment != null:
		_equipment.set_physics_process(false)
	phase_changed.emit(phase)
	round_changed.emit(0, scores, winner)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


## Send the collected pickup ID and its collector to the remote participants.
func _publish_pickup(id: StringName, _kind: int, collector: Node3D) -> void:
	var peer: Variant = actors.find_key(collector)
	if peer is int:
		_apply_pickup.rpc(id, false, peer)


## Publish the return of an item that can be collected again.
func _publish_pickup_return(id: StringName, _kind: int) -> void:
	_apply_pickup.rpc(id, true, 0)


## Update the replica of a pooled item after a host event.
@rpc("authority", "call_remote", "reliable", 0)
func _apply_pickup(id: StringName, enabled: bool, collector: int) -> void:
	if _equipment != null:
		var listener := local_player.combat if collector == _api.get_unique_id() and is_instance_valid(local_player) else null
		_equipment.set_replica_active(id, enabled, listener)


## Publish a jump sound event for the player who triggered it.
func _publish_jump(grunt: bool, id: int) -> void:
	_play_remote_jump.rpc(id, grunt)


## Play the jump cue on the replica of the specified player.
@rpc("authority", "call_remote", "reliable", 0)
func _play_remote_jump(id: int, grunt: bool) -> void:
	var actor: PortCampaignPlayer = actors.get(id)
	if phase == Phase.PLAYING and is_instance_valid(actor) and actor.combat != null:
		actor.combat.play_movement_jump(actor.character_index, grunt)


## Remove the player. Release owned nodes.
func _remove_player(id: int) -> void:
	roster.erase(id)
	_bots.erase(id)
	if actors.has(id):
		actors[id].queue_free()
		actors.erase(id)
	_input_seen.erase(id)
	_input_time.erase(id)
	_previous_fire.erase(id)
	_spawn_inventory.erase(id)
	if is_host():
		if _round != null and phase == Phase.PLAYING:
			_round.remove_peer(id)
		_publish_roster()


## Release the previous round’s players, map and transient replication state.
func _clear_world() -> void:
	if _spectator_local_left:
		set_spectator(false)
	else:
		_close_spectator_view()
	_equipment = null
	if _map != null:
		remove_child(_map)
		_map.queue_free()
		_map = null
	for actor in actors.values():
		remove_child(actor)
		actor.queue_free()
	actors.clear()
	_bots.clear()
	_spectator_entries.clear()
	_spectator_scores.clear()
	local_player = null
	_snapshots.clear()
	_input_seen.clear()
	_input_time.clear()
	_previous_fire.clear()
	_spawn_inventory.clear()
	_step_left = 0.0


## Apply the pointer policy for a live arena round.
func _capture_pointer() -> void:
	if not GameplayPointer.capture_disabled and phase == Phase.PLAYING and get_window().has_focus() \
			and (is_instance_valid(local_player) or is_instance_valid(_spectator_camera)) \
			and not _menu_suspended and DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## Report whether the map available condition is satisfied.
func _map_available(key: StringName) -> bool:
	return String(key).is_valid_identifier() and ResourceLoader.exists(MAPS + String(key) + ".tscn", "PackedScene")


## Report whether the usable port condition is satisfied.
func _usable_port(port: int) -> bool:
	return port >= 1024 and port <= 65535


## Return the name for the supplied arguments.
func _name(value: String) -> String:
	var candidate := value.strip_edges().replace("\n", " ").replace("\r", " ").left(24)
	return candidate if not candidate.is_empty() else tr(&"PORT_ARENA_PLAYER")


## Update peer, multiplayer peer, and round.
func _connection_closed() -> void:
	if _peer == null:
		return
	_peer.close()
	_peer = null
	_api.multiplayer_peer = OfflineMultiplayerPeer.new()
	_clear_world()
	roster.clear()
	_round = null
	phase = Phase.LOBBY
	disconnected.emit()


## Release resources and restore state when the arena session leaves the scene tree.
func _exit_tree() -> void:
	if _peer != null:
		_peer.close()
	get_tree().set_multiplayer(null, get_path())
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
