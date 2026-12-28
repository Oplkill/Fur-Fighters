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
enum Phase { LOBBY, PLAYING, RESULTS, VICTORY }
## Independent arena lobby settings stored together as a bitmask.
enum EquipmentRule { AMMO_X5 = 1, KEEP = 2, FAST_RETURN = 4, REBALANCE = 8, TEAM = 16 }

const PROTOCOL := 22
const TEAM_SWITCH_COOLDOWN_MS := 5000
const Catalog := preload("res://scripts/arena/arena_catalog.gd")
## The directory handshake is versioned separately from gameplay and direct ENet.
const DIRECTORY_VERSION := 3
const FLAG_TAKEN_SOUND := preload("res://generated/audio/samples/furfighters/sample_0092.wav")
const FLAG_SCORED_SOUND := preload("res://generated/audio/samples/furfighters/sample_0103.wav")
const Rules := preload("res://scripts/arena/match_rules.gd")
const Objectives := preload("res://scripts/arena/arena_objectives.gd")
const Projectile := preload("res://scripts/combat/projectile.gd")
const TeamColors := preload("res://scripts/arena/team_colors.gd")
const VICTORY_SKIP_DELAY := 5.0
const VICTORY_TIMEOUT := 15.0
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
const RelayPeer := preload("res://scripts/arena/relay_peer.gd")
var relay_error := ""
var _peer: MultiplayerPeer
var _api: SceneMultiplayer
var _map: PortArenaMap
var _equipment: PortEquipmentPool
var _round: PortArenaRound
var _round_number := 0
var _arena_key: StringName
var map_error: StringName
var _peer_addons: Dictionary = {}
var _player_name: String
var _character: int
var _seconds := 600
var _score_limit := 10
var _rules := 0
var allow_join_in_progress := true
var objectives: Objectives
# Time and audio are shared by all local viewports, including split test sessions.
static var _previous_rate := Vector2.ZERO
static var _slow_sessions := 0
var _slow_active := false
var _player_skin: StringName
var _preferred_team := 0
var _team_switch_until: Dictionary = {}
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
var _spawn_random := RandomNumberGenerator.new()
var _water_impacts := WaterImpacts.new()
var _menu_suspended := false
var _spectator_camera: Camera3D
var _spectator_free := true
var _spectator_target := 0
var _spectator_first := false
var _spectator_yaw := 0.0
var _spectator_pitch := 0.0
var _spectator_local_left := false
var _fallen_view := false
var _fallen_seconds := 0.0
var _spectator_view_model := false
var _spectator_view_distance := 0.85
var _spectator_follow_distance := 0.0
var _spectator_entries: Dictionary[int, Dictionary] = {}
var _spectator_scores: Dictionary[int, int] = {}
var _follow_backup: Dictionary = {}
var _follow_view_key := ""
var _chat_times: Dictionary[int, int] = {}
var _victory_camera: PortFollowCamera
var _victory_elapsed := 0.0
var _victory_winner := 0
var _victory_name := ""
var _victory_scores: Dictionary = {}
var _victory_focus := Vector3.ZERO
var _victory_heading := 0.0
var _victory_team := 0
var _victory_was_team := false


## Connect the multiplayer lifecycle signals before a lobby can host or join.
func _ready() -> void:
	_identity_random.randomize()
	_spawn_random.randomize()
	_api = SceneMultiplayer.new()
	get_tree().set_multiplayer(_api, get_path())
	_api.peer_disconnected.connect(_remove_player)
	_api.connected_to_server.connect(_send_hello)
	_api.connection_failed.connect(_connection_closed, CONNECT_DEFERRED)
	_api.server_disconnected.connect(_connection_closed, CONNECT_DEFERRED)
	get_window().focus_entered.connect(_capture_pointer)
	_water_impacts.bind(self)


## Create a direct or relayed host, register the local player and publish the initial lobby configuration.
func host(key: StringName, port: int, player_name: String, character: int, seconds: int, limit: int,
		bind_address := "*", rules := 0, skin := &"", team := 0,
		relay_url := "", allow_live_join := true) -> Error:
	if _peer != null or not _map_available(key) or not _usable_port(port) or character not in range(6):
		return ERR_INVALID_PARAMETER
	relay_error = ""
	map_error = &""
	if relay_url.is_empty():
		if OS.has_feature("web"):
			return ERR_UNAVAILABLE
		var peer := ENetMultiplayerPeer.new()
		peer.set_bind_ip(bind_address)
		var result := peer.create_server(port, MAX_PLAYERS - 1, 3)
		if result != OK:
			return result
		_peer = peer
		_api.multiplayer_peer = peer
	else:
		var result := _open_relay(relay_url, {"op": "create", "name": _name(player_name),
			"map": key, "mode": int(Rules.mode(rules))})
		if result != OK:
			return result
	_arena_key = key
	_seconds = clampi(seconds, 0, 3600)
	_score_limit = clampi(limit, 0, 100)
	_rules = Rules.encode(Rules.mode(rules), rules)
	allow_join_in_progress = allow_live_join
	_next_bot_id = -1
	roster[1] = {"name": _name(player_name), "character": character, "slot": 0, "ready": true,
		"skin": PortAddons.skin_entry(character, skin).id, "team": _resolve_team(team)}
	_publish_roster()
	return OK


## Open a client connection. The hello message is sent after the multiplayer connection succeeds.
func join(address: String, port: int, player_name: String, character: int, skin := &"", team := 0,
		directory: WebSocketPeer = null, row := -1) -> Error:
	if _peer != null or character not in range(6):
		return ERR_INVALID_PARAMETER
	if directory == null and (address.strip_edges().is_empty() or not _usable_port(port)):
		return ERR_INVALID_PARAMETER
	relay_error = ""
	map_error = &""
	_player_name = _name(player_name)
	_character = character
	_player_skin = PortAddons.skin_entry(character, skin).id
	_preferred_team = clampi(team, 0, 2)
	if directory != null:
		return _open_relay("", {"op": "join", "row": row}, directory)
	if OS.has_feature("web"):
		return ERR_UNAVAILABLE
	var peer := ENetMultiplayerPeer.new()
	var result := peer.create_client(address.strip_edges(), port, 3)
	if result != OK:
		return result
	_peer = peer
	_api.multiplayer_peer = peer
	return OK


## Keep SceneMultiplayer and the original authoritative RPCs on both transports.
func _open_relay(endpoint: String, request: Dictionary, directory: WebSocketPeer = null) -> Error:
	var peer := RelayPeer.new()
	request.version = PROTOCOL
	request.directory = DIRECTORY_VERSION
	var result := peer.open(endpoint, request, directory)
	if result != OK:
		return result
	peer.admitted.connect(_room_ready)
	peer.failed.connect(_relay_failed)
	_peer = peer
	_api.multiplayer_peer = peer
	return OK


## Gate the start button until the relay has reserved the host's room.
func _room_ready() -> void:
	# Catch changes made while the host was waiting for admission.
	if is_host():
		_peer.publish_mode(int(Rules.mode(_rules)))
		_sync_relay_admission()
	roster_changed.emit(roster)


func _relay_failed(reason: String) -> void:
	relay_error = reason
	_connection_closed.call_deferred()


func connected() -> bool:
	return _peer != null and _peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func team_mode() -> bool:
	return bool(_rules & EquipmentRule.TEAM)


func team_name(team: int) -> String:
	return tr(&"PORT_ARENA_TEAM_RED") if team == 1 else tr(&"PORT_ARENA_TEAM_BLUE") if team == 2 else tr(&"PORT_ARENA_TEAM_AUTO")


func _resolve_team(requested: int) -> int:
	if requested in [1, 2]:
		return requested
	if not team_mode():
		return 0
	var counts := {1: 0, 2: 0}
	for entry in roster.values():
		var team := int(entry.get("team", 0))
		if counts.has(team):
			counts[team] += 1
	return 1 if counts[1] <= counts[2] else 2


## Host-only room options; live rounds retain the rules selected at round start.
func configure_room(teams_enabled: bool, rebalance: bool, flags := -1) -> void:
	if not is_host() or phase not in [Phase.LOBBY, Phase.RESULTS]:
		return
	var next := Rules.encode(Rules.mode(flags), flags) if flags >= 0 else Rules.encode(
		Rules.Mode.TEAM if teams_enabled else Rules.Mode.FREE,
		(_rules & 7) | (EquipmentRule.REBALANCE if rebalance else 0))
	if next == _rules:
		return
	if _peer is RelayPeer and Rules.mode(next) != Rules.mode(_rules):
		_peer.publish_mode(int(Rules.mode(next)))
	_rules = next
	for id in roster:
		if team_mode() and int(roster[id].get("team", 0)) == 0:
			roster[id].team = _resolve_team(0)
		roster[id].ready = id == 1 or roster[id].get("bot", false)
	_publish_roster()


func set_team(team: int) -> void:
	if phase not in [Phase.LOBBY, Phase.RESULTS, Phase.PLAYING] or team not in range(3) or not connected():
		return
	if is_host():
		_change_team(1, team)
	else:
		_request_team.rpc_id(1, team)


## Admission policy is host-owned and can be changed without restarting a round.
func set_allow_join_in_progress(enabled: bool) -> void:
	if not is_host() or enabled == allow_join_in_progress:
		return
	allow_join_in_progress = enabled
	_publish_roster()


@rpc("any_peer", "call_remote", "reliable", 0)
func _request_team(team: int) -> void:
	if is_host():
		_change_team(_api.get_remote_sender_id(), team)


func _change_team(id: int, team: int) -> void:
	if not is_host() or not roster.has(id) or team not in range(3):
		return
	if phase == Phase.PLAYING:
		if not can_switch_team(id) or team_switch_remaining(id) > 0.0:
			return
		var next_team := _resolve_team(team)
		if next_team == int(roster[id].get("team", 0)):
			return
		# Drop a carried CTF flag at the old location, before changing side/respawning.
		objectives.remove(id)
		_live_team_changed.rpc(_round_number, id, next_team)
		respawn_participant(id)
		_publish_roster()
		return
	if phase not in [Phase.LOBBY, Phase.RESULTS]:
		return
	roster[id].team = _resolve_team(team)
	if id != 1:
		roster[id].ready = false
	_publish_roster()


## Only normal participants in the two explicitly selectable team modes.
func can_switch_team(id: int) -> bool:
	return phase == Phase.PLAYING and Rules.mode(_rules) in [Rules.Mode.TEAM, Rules.Mode.CTF] \
		and _round != null and not _round.finished and roster.has(id) and actors.has(id) \
		and not roster[id].get("bot", false)


## Monotonic wall time: slow-motion modifiers must not stretch the anti-flood interval.
func team_switch_remaining(id: int) -> float:
	return maxf(0.0, float(int(_team_switch_until.get(id, 0)) - Time.get_ticks_msec()) / 1000.0)


@rpc("authority", "call_local", "reliable", 0)
func _live_team_changed(number: int, id: int, team: int) -> void:
	if number != _round_number or not can_switch_team(id) or team not in [1, 2]:
		return
	_team_switch_until[id] = Time.get_ticks_msec() + TEAM_SWITCH_COOLDOWN_MS
	roster[id].team = team
	_round.teams[id] = team
	objectives.equip(id)
	roster_changed.emit(roster)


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


## Return the current round-trip time in milliseconds, or -1 while unavailable.
func round_trip_time() -> float:
	if _peer == null or _peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return -1.0
	if is_host():
		return 0.0
	if _peer is RelayPeer:
		return _peer.round_trip_ms
	if not _peer is ENetMultiplayerPeer:
		return -1.0
	var host := (_peer as ENetMultiplayerPeer).get_peer(1)
	return host.get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME) if host != null else -1.0


## Block local controls while an arena menu is open without pausing network simulation.
func set_input_suspended(suspended: bool) -> void:
	_menu_suspended = suspended
	_sync_local_input()


## Keep movement and weapon input blocked when either a menu or spectator mode owns the view.
func _sync_local_input() -> void:
	if not is_instance_valid(local_player):
		return
	local_player.arena_input_blocked = phase != Phase.PLAYING or _menu_suspended or is_instance_valid(_spectator_camera)
	if local_player.arena_input_blocked and local_player.combat != null:
		local_player.combat.hide_reticle()


## Return whether the local spectator camera is active.
func is_spectator() -> bool:
	return is_instance_valid(_spectator_camera)


## Leave or rejoin the round through the host, keeping the connection alive for spectating.
func set_spectator(enabled: bool) -> void:
	if _fallen_view:
		return # Wave recovery, not manual toggling, restores this retained actor.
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
	if phase != Phase.PLAYING:
		return
	if enabled and not roster.has(id):
		return
	if not enabled and not _spectator_entries.has(id):
		return
	var entry: Dictionary = roster[id].duplicate(true) if enabled else _spectator_entries[id]
	if enabled:
		entry.life = actors[id].arena_life + 1
		# Spectating must not cure infection or revive a survivor in the same wave.
		if id in objectives.infected:
			entry.infected = true
		if objectives.mode == Rules.Mode.SURVIVAL and actors[id].health <= 0:
			entry.fallen_wave = objectives.wave
		_spectator_entries[id] = entry
		_spectator_scores[id] = int(_round.scores.get(id, 0))
	else:
		if entry.get("fallen_wave", -1) == objectives.wave:
			return
		entry = entry.duplicate(true)
		entry.spawn = _random_spawn_index(id)
	_spectator_presence.rpc(id, enabled, entry)
	_publish_roster()
	if not enabled:
		_spectator_entries.erase(id)
		_spectator_scores.erase(id)


## Hide or restore a participant without disconnecting their ENet peer.
@rpc("authority", "call_local", "reliable", 0)
func _spectator_presence(id: int, spectating: bool, entry: Dictionary) -> void:
	_snapshots.erase(id)
	if spectating:
		objectives.remove(id)
		_spectator_entries[id] = entry.duplicate(true)
		if id == _api.get_unique_id():
			_spectator_local_left = true
			_open_spectator_view()
		var avatar := actors.get(id) as PortCampaignPlayer
		if avatar != null:
			actors.erase(id)
			preload("res://scripts/materials/material_lifetime.gd").retire(avatar)
			if id == _api.get_unique_id():
				local_player = null
		roster.erase(id)
		if _round != null:
			_round.remove_peer(id)
	else:
		if entry.get("infected", false) and id not in objectives.infected:
			objectives.infected.append(id)
		roster[id] = entry.duplicate(true)
		roster[id].erase("infected")
		roster[id].erase("fallen_wave")
		_spectator_entries.erase(id)
		if not actors.has(id):
			_spawn(id)
		if _round != null:
			_round.add_peer(id, int(entry.get("team", 0)))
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
	_fallen_view = false
	_fallen_seconds = 0.0
	_spectator_local_left = false
	_restore_follow_presentation()
	if is_instance_valid(_spectator_camera):
		_spectator_camera.queue_free()
		_spectator_camera = null
	if is_instance_valid(local_player):
		local_player.view.make_current()
	_sync_local_input()


## Add a host-controlled participant to the live round and replicate it to clients.
func add_bot(player_name: String, character: int, skill := 1, skin := &"", team := 0, managed := false) -> int:
	if not is_host() or phase != Phase.PLAYING or character not in range(6):
		return 0
	if roster.size() + _spectator_entries.size() >= MAX_PLAYERS:
		return 0
	if player_name.strip_edges().is_empty():
		var identity := BotIdentity.random_identity(roster, _identity_random)
		player_name = identity.name
		if skin == PortAddons.DEFAULT_SKIN:
			character = identity.character
			skin = identity.skin
	var id := _next_bot_id
	_next_bot_id -= 1
	var slots := PackedInt32Array()
	for participant in roster.values() + _spectator_entries.values():
		slots.append(int(participant.slot))
	var slot := 0
	while slot in slots:
		slot += 1
	var assigned_team := _resolve_team(team)
	var entry := {"name": _name(player_name), "character": character, "slot": slot,
		"ready": true, "bot": true, "managed": managed, "skill": clampi(skill, 0, 2),
		"skin": PortAddons.skin_entry(character, skin).id,
		"team": assigned_team}
	roster[id] = entry
	entry.spawn = _random_spawn_index(id, assigned_team)
	if not _spawn(id):
		roster.erase(id)
		return 0
	_round.add_peer(id, int(entry.team))
	_bot_added.rpc(id, entry)
	_publish_roster()
	return id


## Change a live bot's display name, character model and reaction skill.
func update_bot(id: int, player_name: String, character: int, skill: int, skin := &"", team := -1) -> bool:
	if roster.get(id, {}).get("managed", false):
		return false
	if not is_host() or phase != Phase.PLAYING or not roster.get(id, {}).get("bot", false) \
			or character not in range(6):
		return false
	if player_name.strip_edges().is_empty():
		var identity := BotIdentity.random_identity(roster, _identity_random, id)
		player_name = identity.name
		if skin == PortAddons.DEFAULT_SKIN:
			character = identity.character
			skin = identity.skin
	if load(PROFILES + "%d.tres" % character) as PortCharacterProfile == null:
		return false
	var entry := roster[id].duplicate(true)
	entry.name = _name(player_name)
	entry.character = character
	entry.skin = PortAddons.skin_entry(character, skin).id
	entry.skill = clampi(skill, 0, 2)
	if team in range(3):
		entry.team = _resolve_team(team)
	if character != int(roster[id].character) or entry.skin != roster[id].get("skin", &""):
		entry.spawn = _random_spawn_index(id)
	_bot_updated.rpc(id, entry)
	return true


## Remove a bot from the round on the host and all clients.
func remove_bot(id: int) -> bool:
	if roster.get(id, {}).get("managed", false):
		return false
	if not is_host() or phase != Phase.PLAYING or not roster.get(id, {}).get("bot", false):
		return false
	_bot_removed.rpc(id)
	return true


## Update local readiness on the host or send the requested change to the host.
func set_ready(value: bool) -> void:
	if phase not in [Phase.LOBBY, Phase.RESULTS] or _peer == null:
		return
	if is_host():
		_change_ready(1, value)
	elif _peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
		_request_ready.rpc_id(1, value)


## Start a round only when the host can play and the participants are ready.
func request_start() -> bool:
	if not is_host() or not connected() or phase not in [Phase.LOBBY, Phase.RESULTS] or roster.is_empty():
		return false
	if Rules.mode(_rules) == Rules.Mode.SURVIVAL and roster.size() >= MAX_PLAYERS:
		return false
	for player in roster.values():
		if not player.ready or not player.get("map_ok", true):
			return false
	_begin_round.rpc(_round_number + 1, _arena_key, roster, _seconds, _score_limit, _rules, _spawn_random.randi())
	return true


## Send the local player’s lobby identity and requested character to the host.
func _send_hello() -> void:
	if is_host():
		return
	_join_request.rpc_id(1, PROTOCOL, _player_name, _character, _player_skin, _preferred_team, Catalog.fingerprints())


## Check the peer version and requested character before admitting the sender to the roster.
@rpc("any_peer", "call_remote", "reliable", 0)
func _join_request(version: int, player_name: String, character: int, skin: StringName, team: int,
		addons: Dictionary = {}) -> void:
	if not is_host():
		return
	var sender := _api.get_remote_sender_id()
	if roster.has(sender) or _spectator_entries.has(sender):
		return
	var live := phase == Phase.PLAYING and allow_join_in_progress and _round != null and not _round.finished
	if version != PROTOCOL or (phase not in [Phase.LOBBY, Phase.RESULTS] and not live) \
			or roster.size() + _spectator_entries.size() >= MAX_PLAYERS or character not in range(6) or team not in range(3):
		_peer.disconnect_peer(sender)
		return
	var slots := PackedInt32Array()
	if addons.size() > 128 or String(addons.get(_arena_key, "")) != Catalog.fingerprint(_arena_key):
		_map_rejected.rpc_id(sender, _arena_key)
		# Allow the reliable rejection to reach ENet/relay before closing the peer.
		var rejected_peer := _peer
		get_tree().create_timer(1.0).timeout.connect(func() -> void:
			if _peer == rejected_peer and _peer != null:
				_peer.disconnect_peer(sender))
		return
	_peer_addons[sender] = addons.duplicate()
	for participant in roster.values() + _spectator_entries.values():
		slots.append(int(participant.slot))
	var slot := 0
	while slot in slots:
		slot += 1
	roster[sender] = {"name": _name(player_name), "character": character, "slot": slot, "ready": live,
		"skin": PortAddons.skin_entry(character, skin).id, "team": _resolve_team(team), "map_ok": true}
	if live:
		roster[sender].spawn = _random_spawn_index(sender, int(roster[sender].team))
		if not _spawn(sender):
			roster.erase(sender)
			_peer.disconnect_peer(sender)
			return
		_round.add_peer(sender, int(roster[sender].team))
		_participant_added.rpc(sender, roster[sender])
	_publish_roster()
	if live:
		# Only the newcomer constructs a world. Existing participants keep their
		# actors, scores, cameras, clocks and ongoing combat.
		var participants := roster.duplicate(true)
		var poses := {}
		for id in actors:
			participants[id].life = actors[id].arena_life
			poses[id] = actors[id].read_arena_pose()
		var state := {"poses": poses, "time_left": _round.time_left,
			"scores": _round.scores, "team_scores": _round.team_scores,
			"objectives": objectives.snapshot(), "spectators": _spectator_entries,
			"sections": _map.logic.snapshot() if _map.logic != null else {},
			"equipment": _equipment.active_state() if _equipment != null else {}}
		_begin_round.rpc_id(sender, _round_number, _arena_key, participants, _seconds, _score_limit, _rules, 0, state)


## Apply a readiness request to the peer that sent it.
@rpc("any_peer", "call_remote", "reliable", 0)
func _request_ready(value: bool) -> void:
	if is_host():
		_change_ready(_api.get_remote_sender_id(), value)


## Update readiness for a known peer and publish the adjusted roster.
func _change_ready(peer_id: int, value: bool) -> void:
	if phase in [Phase.LOBBY, Phase.RESULTS] and roster.has(peer_id):
		if value and not roster[peer_id].get("map_ok", true):
			return
		roster[peer_id]["ready"] = value
		_publish_roster()


## The relay cannot see bots, spectators or round state. Mirror the host's admission
## policy so the public directory only offers rooms that can accept another player.
func _sync_relay_admission() -> void:
	if not _peer is RelayPeer or not is_host() or not connected():
		return
	var full := roster.size() + _spectator_entries.size() >= MAX_PLAYERS
	var locked := full or phase == Phase.VICTORY or (phase == Phase.PLAYING and not allow_join_in_progress)
	if _peer.refuse_new_connections != locked:
		_peer.refuse_new_connections = locked


## Publish the current roster to the lobby and connected clients.
func _publish_roster() -> void:
	_sync_relay_admission()
	roster_changed.emit(roster)
	if not _api.get_peers().is_empty():
		_receive_roster.rpc(roster, _rules, allow_join_in_progress, _arena_key)


## Replace the client roster with the authoritative copy from the host.
@rpc("authority", "call_remote", "reliable", 0)
func _receive_roster(value: Dictionary, rules: int, allow_live_join: bool, key: StringName) -> void:
	_rules = Rules.encode(Rules.mode(rules), rules)
	_arena_key = key
	allow_join_in_progress = allow_live_join
	roster.assign(value)
	roster_changed.emit(roster)


@rpc("authority", "call_remote", "reliable", 0)
func _map_rejected(key: StringName) -> void:
	map_error = key
	_connection_closed()


@rpc("authority", "call_remote", "reliable", 0)
func _participant_added(id: int, entry: Dictionary) -> void:
	if is_host() or phase != Phase.PLAYING or id <= 1 or actors.has(id):
		return
	roster[id] = entry.duplicate(true)
	if _spawn(id):
		_round.add_peer(id, int(entry.get("team", 0)))
		roster_changed.emit(roster)


## Create a client-side replica for a bot added after the round began.
@rpc("authority", "call_remote", "reliable", 0)
func _bot_added(id: int, entry: Dictionary) -> void:
	if is_host() or phase != Phase.PLAYING or id >= 0 or actors.has(id) or not entry.get("bot", false):
		return
	roster[id] = entry
	if _spawn(id):
		_round.add_peer(id, int(entry.get("team", 0)))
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
	var changed_team := int(roster[id].get("team", 0)) != int(entry.get("team", 0))
	if avatar != null and rebuild:
		avatar.character_skins[int(entry.character)] = StringName(entry.get("skin", ""))
		var profile := load(PROFILES + "%d.tres" % int(entry.character)) as PortCharacterProfile
		if not avatar.apply_character(profile):
			return
		avatar.health = 100
		avatar.arena_life += 1
		_snapshots.erase(id)
		avatar.enter(_map.spawn_pose(int(entry.spawn)))
		if is_host():
			_spawn_inventory[id] = avatar.combat.inventory_state()
	roster[id] = entry.duplicate(true)
	if avatar != null:
		objectives.equip(id, rebuild)
	if _round != null and team_mode():
		_round.teams[id] = int(entry.get("team", 0))
	if is_host() and _bots.has(id):
		_bots[id].skill = int(entry.skill)
		if rebuild or changed_team:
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
func _begin_round(number: int, key: StringName, participants: Dictionary, seconds: int, limit: int, rules: int,
		spawn_seed: int, live_state: Dictionary = {}) -> void:
	if not _map_available(key):
		disconnected.emit()
		return
	_clear_world()
	roster.assign(participants)
	_arena_key = key
	_map = Catalog.instantiate(key, Rules.mode(rules) != Rules.Mode.INSTAGIB)
	if _map == null or _map.spawns.is_empty():
		disconnected.emit()
		return
	# Remove the entire pickup subtree before any models, respawn timers or bot targets bind.
	if Rules.mode(rules) == Rules.Mode.INSTAGIB:
		var pickups := _map.get_node_or_null("ArenaEquipment")
		if pickups != null:
			pickups.free()
	add_child(_map)
	var ids: Array[int] = []
	ids.assign(roster.keys())
	ids.sort()
	for id in ids:
		roster[id] = roster[id].duplicate(true)
	var teams := {}
	if rules & EquipmentRule.TEAM:
		for id in ids:
			teams[id] = int(roster[id].team)
	_round = PortArenaRound.new(ids, seconds, limit, teams)
	_round_number = number
	_rules = rules
	objectives = Objectives.new()
	objectives.setup(self, rules, ids)
	if not live_state.is_empty():
		objectives.receive(live_state.objectives)
		_spectator_entries.assign(live_state.spectators)
	var positions := _initial_spawn_indices(_map.spawns.size(), ids, spawn_seed, objectives, teams) if live_state.is_empty() else {}
	for id in ids:
		if live_state.is_empty():
			roster[id].spawn = positions[id]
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
			if not live_state.is_empty():
				_equipment.apply_replica_state(live_state.equipment)
	if not live_state.is_empty():
		_round.time_left = float(live_state.time_left)
		_round.scores.assign(live_state.scores)
		_round.team_scores = live_state.team_scores
		_snapshots = live_state.poses
		for id in actors:
			if _snapshots.has(id):
				actors[id].apply_arena_pose(_snapshots[id], actors[id] == local_player, 1.0, 0.0)
		if _map.logic != null:
			_map.logic.receive_snapshot(live_state.sections)
	phase = Phase.PLAYING
	_sync_relay_admission()
	if _rules & Rules.Modifier.SLOW:
		if _slow_sessions == 0:
			_previous_rate = Vector2(Engine.time_scale, AudioServer.playback_speed_scale)
		_slow_sessions += 1
		_slow_active = true
		Engine.time_scale = 0.5
		AudioServer.playback_speed_scale = 0.5
	if is_host():
		objectives.start()
	phase_changed.emit(phase)
	round_changed.emit(ceili(_round.time_left) if _round.time_left > 0.0 else -1, _round.scores, 0)
	_capture_pointer()


## Create and initialize the arena player for a participant.
func _spawn(id: int) -> bool:
	var avatar := PLAYER_SCENE.instantiate() as PortCampaignPlayer
	avatar.name = "Peer_%d" % id
	avatar.arena_life = int(roster[id].get("life", 0))
	var presentation_only := not is_host()
	var local := id == _api.get_unique_id()
	# The player scene defaults to current=true for campaign use. Clear it
	# before entering the viewport, not after it has already stolen the camera.
	avatar.view.current = local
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
	avatar.arena_rebalance = bool(_rules & EquipmentRule.REBALANCE)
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
	avatar.enter(_map.spawn_pose(int(roster[id].spawn)))
	actors[id] = avatar
	if roster[id].get("managed", false) and id not in objectives.infected:
		objectives.infected.append(id)
	objectives.equip(id, true)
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
	if phase == Phase.VICTORY:
		_advance_victory(delta)
		return
	if phase != Phase.PLAYING:
		return
	if _peer == null or _peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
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
	objectives.present()
	_update_fallen_view(delta)
	if _map.logic != null and (is_instance_valid(_spectator_camera) or is_instance_valid(local_player)):
		var view_camera := _spectator_camera if is_instance_valid(_spectator_camera) else local_player.view
		_map.logic.advance_visuals(delta, actors, view_camera, not is_host())


## Advance free camera movement or follow the selected participant.
func _update_fallen_view(delta: float) -> void:
	if objectives == null or objectives.mode != Rules.Mode.SURVIVAL or not is_instance_valid(local_player):
		return
	if local_player.health > 0:
		if _fallen_view:
			_close_spectator_view()
		_fallen_seconds = 0.0
		return
	if is_spectator():
		return
	_fallen_seconds += delta
	if _fallen_seconds >= 3.0:
		_open_spectator_view()
		_fallen_view = true
		_cycle_spectator_target()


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
	var speed := 30.0 if Input.is_physical_key_pressed(KEY_SHIFT) else 10.0
	_spectator_camera.global_position += motion.limit_length() * speed * delta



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
	# Browsers grant pointer lock during a user gesture, including a click after Escape.
	if OS.has_feature("web") and event is InputEventMouseButton and event.pressed:
		_capture_pointer(true)
	if phase == Phase.VICTORY:
		if event.is_action_pressed(&"port_fire") and not event.is_echo():
			request_results()
			get_viewport().set_input_as_handled()
		return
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
		if objectives.can_respawn() and actors[id].can_recover():
			respawn_participant(id)
		_check_bot_spawn(id, delta)
		# Reachability can require path queries; refresh on decision ticks, not
		# fifteen brains times sixty frames per second.
		if _bots[id]._think_left <= delta:
			_bots[id].objective = objectives.bot_goal(id)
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
	objectives.advance(delta)
	if _round.finished:
		var final_poses := {}
		for id in actors:
			final_poses[id] = actors[id].read_arena_pose()
		_show_results.rpc(_round.scores, objectives.winner(), final_poses, _round.team_scores, objectives.snapshot())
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
			# Repeated pose fields compress well enough to keep wave updates below the ENet MTU.
			var frame := var_to_bytes([data, sections, remaining, _round.scores,
				_round.team_scores, objectives.snapshot()])
			var packet := frame.compress(FileAccess.COMPRESSION_DEFLATE)
			if _peer is ENetMultiplayerPeer:
				# An ENet peer can still be listed for one poll after its channels reset.
				for peer_id in _api.get_peers():
					var transport := (_peer as ENetMultiplayerPeer).get_peer(peer_id)
					if transport != null and transport.get_state() == ENetPacketPeer.STATE_CONNECTED:
						_snapshots_sent.rpc_id(peer_id, _round_number, packet)
			else:
				# The relay fans out one snapshot to all connected guests.
				_snapshots_sent.rpc(_round_number, packet)
		round_changed.emit(remaining, _round.scores, 0)


## Apply an authoritative snapshot on a client, ignoring rounds other than the current one.
@rpc("authority", "call_remote", "unreliable_ordered", 2)
func _snapshots_sent(number: int, packet: PackedByteArray) -> void:
	if phase != Phase.PLAYING or number != _round_number:
		return
	var raw := packet.decompress_dynamic(1024 * 1024, FileAccess.COMPRESSION_DEFLATE)
	var frame: Variant = bytes_to_var(raw)
	if not frame is Array or frame.size() != 6:
		return
	_snapshots = frame[0]
	if _map.logic != null:
		_map.logic.receive_snapshot(frame[1])
	_round.scores.assign(frame[3])
	_round.team_scores = frame[4]
	objectives.receive(frame[5])
	round_changed.emit(frame[2], _round.scores, 0)


## Check the fire input edge for a player who can respawn.
func _check_respawn(id: int, fire: bool) -> void:
	var was_held: bool = _previous_fire.get(id, false)
	_previous_fire[id] = fire
	if fire and not was_held and actors[id].can_recover() and objectives.can_respawn():
		respawn_participant(id)


## Resolve the next unoccupied start on the server, including wave revivals.
func respawn_participant(id: int) -> void:
	if is_host() and actors.has(id):
		_respawn.rpc(id, _random_spawn_index(id))


## Restore one peer to a valid spawn pose and apply the configured equipment rules.
@rpc("authority", "call_local", "reliable", 0)
func _respawn(id: int, spawn_index: int) -> void:
	if phase != Phase.PLAYING or not actors.has(id) or spawn_index < 0 or spawn_index >= _map.spawns.size():
		return
	var avatar := actors[id]
	avatar.health = 100
	avatar.arena_life += 1
	_snapshots.erase(id)
	roster[id].spawn = spawn_index
	avatar.enter(_map.spawn_pose(spawn_index))
	if avatar == local_player and _fallen_view:
		_close_spectator_view()
	if is_host() and not (_rules & EquipmentRule.KEEP):
		avatar.combat.restore_inventory(_spawn_inventory[id])
	objectives.equip(id, true)
	if is_host() and _bots.has(id):
		_bots[id].reset()


## The host sends a fresh seed each round; every peer derives the same initial
## permutation. Lobby/HUD slots never choose positions. Refill only when necessary.
static func _initial_spawn_indices(count: int, ids: Array[int], seed_value: int,
		goals: Objectives = null, teams: Dictionary = {}) -> Dictionary:
	var random := RandomNumberGenerator.new()
	random.seed = seed_value
	var available: Array[int] = []
	var result := {}
	for id in ids:
		if available.is_empty():
			available.assign(range(count))
		var choices := goals.spawn_choices(teams.get(id, 0), available) if goals != null else available
		var marker := choices[random.randi_range(0, choices.size() - 1)]
		result[id] = marker
		available.erase(marker)
	return result


## Only the authority rolls later spawns, then replicates the concrete index.
## Prefer unoccupied markers, but never block respawn when all points are busy.
## Bot eligibility is filtered before occupancy, so a busy reachable marker is
## preferable to an empty platform with no walking connection.
func _bot_spawn_targets(id: int) -> Array[PortCampaignPlayer]:
	var humans: Array[PortCampaignPlayer] = []
	var bots: Array[PortCampaignPlayer] = []
	var side := objectives.side_for(id)
	var zombies := objectives.mode in [Rules.Mode.INFECTION, Rules.Mode.SURVIVAL]
	for other in actors:
		var actor := actors[other]
		if other == id or actor.health <= 0:
			continue
		if zombies:
			# A helper on an isolated island must not pull the wave away from
			# the surviving human-controlled players.
			if objectives.side_for(other) == 1:
				continue
		elif side != 0 and objectives.side_for(other) == side:
			continue
		if roster.get(other, {}).get("bot", false):
			bots.append(actor)
		else:
			humans.append(actor)
	return humans if not humans.is_empty() else bots


func _bot_position_reachable(id: int, at: Vector3) -> bool:
	var navigation := _map.bot_navigation
	if navigation.route(at, at).is_empty():
		return false
	var targets := _bot_spawn_targets(id)
	if targets.is_empty():
		return true
	for target in targets:
		if not navigation.route(at, target.global_position).is_empty():
			return true
	return false


func _bot_spawn_choices(id: int, candidates: Array[int]) -> Array[int]:
	var navigation := _map.bot_navigation
	if not is_instance_valid(navigation) or not navigation.ready_for_paths():
		return candidates
	var walkable: Array[int] = []
	var connected: Array[int] = []
	var targets := _bot_spawn_targets(id)
	for index in candidates:
		var at := _map.spawn_pose(index).origin - Vector3.UP * 0.5
		if navigation.route(at, at).is_empty():
			continue
		walkable.append(index)
		if targets.is_empty():
			connected.append(index)
			continue
		for target in targets:
			if not navigation.route(at, target.global_position).is_empty():
				connected.append(index)
				break
	if not connected.is_empty():
		return connected
	# All players may be airborne or standing outside the walking mesh.
	# Stay on a valid floor and retry after they return, rather than invent a
	# teleport destination on a roof for which no authored marker exists.
	return walkable if not walkable.is_empty() else candidates


## Validate pre-bake starts once navigation synchronizes. Managed zombies also
## get a slow, host-only stranded check; ordinary combat recovery still uses input.
func _check_bot_spawn(id: int, delta: float) -> void:
	var brain: ArenaBot = _bots[id]
	brain._spawn_check_left -= delta
	if brain._spawn_check_left > 0.0:
		return
	brain._spawn_check_left = 2.0
	var actor := actors[id]
	if not actor.arena_zombie_climb.is_zero_approx() and actor.velocity.y > 0.5:
		brain._unreachable_time = 0.0
		return
	var navigation := _map.bot_navigation
	if actor.health <= 0 or actor._frozen_units > 0.0 or not is_instance_valid(navigation) \
			or not navigation.ready_for_paths():
		return
	var managed := bool(roster[id].get("managed", false)) \
		and objectives.mode in [Rules.Mode.INFECTION, Rules.Mode.SURVIVAL]
	if brain._spawn_checked and not managed:
		return
	if _bot_position_reachable(id, actor.global_position):
		brain._spawn_checked = true
		brain._unreachable_time = 0.0
		return
	brain._unreachable_time += 2.0
	if brain._spawn_checked:
		if brain._unreachable_time < 8.0:
			return
		for other in actors.values():
			if other.health > 0 and other != actor and not actor.is_teammate(other) \
					and actor.global_position.distance_squared_to(other.global_position) < 64.0:
				return
	var marker := _random_spawn_index(id)
	var at := _map.spawn_pose(marker).origin - Vector3.UP * 0.5
	if actor.global_position.distance_squared_to(at) < 1.0 or not _bot_position_reachable(id, at):
		return
	_relocate_bot.rpc(id, marker, actor.health)
	brain._spawn_checked = true
	brain._spawn_check_left = 2.0


## Rescue is not a death/respawn: retain HP, ammo, scores and spawn-protection age.
@rpc("authority", "call_local", "reliable", 0)
func _relocate_bot(id: int, marker: int, hp: int) -> void:
	if phase != Phase.PLAYING or not actors.has(id) or not roster.get(id, {}).get("bot", false) \
			or marker < 0 or marker >= _map.spawns.size():
		return
	var actor := actors[id]
	var age := actor._age_units
	actor.health = maxi(1, hp)
	actor.arena_life += 1
	_snapshots.erase(id)
	roster[id].spawn = marker
	actor.combat._end_melee()
	actor.enter(_map.spawn_pose(marker))
	actor._age_units = age
	objectives.equip(id)
	if is_host() and _bots.has(id):
		_bots[id].reset()


func _random_spawn_index(id: int, team := 0) -> int:
	var candidates: Array[int] = []
	candidates.assign(range(_map.spawns.size()))
	if roster.get(id, {}).get("bot", false):
		candidates = _bot_spawn_choices(id, candidates)
	var available: Array[int] = []
	for index in candidates:
		var position := _map.spawn_pose(index).origin - Vector3.UP * 0.5
		var occupied := false
		for other in actors:
			if other != id and actors[other].health > 0 and actors[other].global_position.distance_squared_to(position) < 9.0:
				occupied = true
				break
		if not occupied:
			available.append(index)
	if available.is_empty():
		available = candidates
	if objectives != null:
		var entry: Dictionary = roster.get(id, _spectator_entries.get(id, {}))
		available = objectives.spawn_choices(entry.get("team", team), available)
	return available[_spawn_random.randi_range(0, available.size() - 1)]


## Credit the attacker when applicable and record the victim for respawn.
func _death(attacker: Node3D, victim: int) -> void:
	if not is_host() or phase != Phase.PLAYING:
		return
	var owner := 0
	for id in actors:
		if actors[id] == attacker:
			owner = id
			break
	objectives.death(victim, owner)


## One reliable, ordered event per pickup or score. All participants hear the
## same cue, including spectators and the host, even if a pose snapshot is lost.
@rpc("authority", "call_local", "reliable", 0)
func flag_cue(number: int, scored: bool, returned := false) -> void:
	if number != _round_number or phase != Phase.PLAYING or objectives.mode != Rules.Mode.CTF:
		return
	var sound := AudioStreamPlayer.new()
	sound.stream = FLAG_SCORED_SOUND if scored else FLAG_TAKEN_SOUND
	sound.pitch_scale = 0.8 if returned else 1.0
	sound.bus = &"Effects"
	_map.add_child(sound)
	sound.finished.connect(sound.queue_free, CONNECT_ONE_SHOT)
	sound.play()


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
		var actor: PortCampaignPlayer = actors[id]
		var pose := var_to_bytes(actor._gib_pose).compress(FileAccess.COMPRESSION_DEFLATE)
		_gibs.rpc(_round_number, id, at, direction, strength, actor._gib_seed, actor.read_arena_pose(), pose)


@rpc("authority", "call_remote", "reliable", 0)
func _gibs(number: int, id: int, at: Vector3, direction: Vector3, strength: float,
		seed_value: int, death_pose: Array, packet: PackedByteArray) -> void:
	if phase == Phase.PLAYING and number == _round_number and actors.has(id) \
			and at.is_finite() and direction.is_finite() and is_finite(strength):
		var actor: PortCampaignPlayer = actors[id]
		if death_pose.size() < 11 or int(death_pose[10]) != actor.arena_life:
			return
		var pose: Variant = bytes_to_var(packet.decompress_dynamic(1024 * 1024, FileAccess.COMPRESSION_DEFLATE))
		if not pose is Dictionary:
			return
		_snapshots.erase(id)
		actor.apply_arena_pose(death_pose, actor == local_player, 1.0, 0.0)
		actor.present_gibs(at, direction, strength, seed_value, pose)


## Replicate a detonation so every peer presents the same blast position and radius.
func _publish_detonation(shot: Projectile, position: Vector3, radius: float) -> void:
	if is_host() and phase == Phase.PLAYING:
		if radius > 0.0 and _rules & (Rules.Modifier.BLAST | Rules.Modifier.ROCKET):
			for avatar: PortCampaignPlayer in actors.values():
				var jump := avatar == shot.source and bool(_rules & Rules.Modifier.ROCKET)
				if avatar.health <= 0 or (not jump and not (_rules & Rules.Modifier.BLAST)):
					continue
				var center := avatar.arena_aim_point()
				var falloff := 1.0 - center.distance_to(position) / radius
				if falloff <= 0.0:
					continue
				var ray := PhysicsRayQueryParameters3D.create(position, center, 1)
				if get_world_3d().direct_space_state.intersect_ray(ray).is_empty():
					avatar.arena_blast(position, falloff * (40.0 if jump else 28.0), jump)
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
func _show_results(scores: Dictionary, winner: int, final_poses: Dictionary = {}, team_scores: Dictionary = {},
		goals: Dictionary = {}) -> void:
	if phase != Phase.PLAYING:
		return
	objectives.receive(goals)
	_restore_rate()
	_close_spectator_view()
	phase = Phase.VICTORY
	_sync_relay_admission()
	_victory_elapsed = 0.0
	_victory_winner = winner
	_victory_was_team = team_mode()
	if _round != null:
		_round.team_scores = team_scores.duplicate()
	_victory_team = _round.winning_team() if team_mode() and _round != null else 0
	_victory_scores = scores.duplicate()
	_victory_name = String(roster.get(winner, _spectator_entries.get(winner, {})).get("name", ""))
	for id in final_poses:
		if actors.has(id):
			actors[id].apply_arena_pose(final_poses[id], false, 1.0, 0.0)
	for actor in actors.values():
		actor.combat.hide_reticle()
		actor.set_physics_process(false)
		actor.set_process_unhandled_input(false)
		actor.arena_input_blocked = true
		actor.combat._weapon_pose.release_pose()
		actor.combat._pose_weapon = {}
		actor.combat._mounted.hide()
		actor.combat._update_view_model(false, true)
		for shot in actor.combat._projectiles:
			shot.clear_presentation()
		actor.combat._projectiles.clear()
	if _equipment != null:
		_equipment.set_physics_process(false)
	_open_victory_view(winner)
	phase_changed.emit(phase)
	round_changed.emit(0, scores, winner)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func result_message() -> String:
	if objectives != null and not objectives.outcome.is_empty():
		return tr(objectives.outcome)
	if _victory_was_team:
		return tr(&"PORT_ARENA_TEAM_WINNER").format({"team": team_name(_victory_team)}) \
			if _victory_team != 0 else tr(&"PORT_ARENA_TIE")
	return tr(&"PORT_ARENA_WINNER").format({"name": _victory_name}) \
		if not _victory_name.is_empty() else tr(&"PORT_ARENA_TIE")


func victory_skip_remaining() -> int:
	return maxi(0, ceili(VICTORY_SKIP_DELAY - _victory_elapsed))


func _open_victory_view(winner: int) -> void:
	var actor := actors.get(winner) as PortCampaignPlayer
	_victory_focus = _map.spawn_pose(0).origin + Vector3.UP
	_victory_heading = 0.0
	if actor != null:
		# Presentation-only: final health/score remain authoritative and unchanged.
		actor.first_person = false
		actor._was_gibbed = false
		actor._frozen_units = 0
		actor._sync_frozen_visual()
		if is_instance_valid(actor._ice_water_shell):
			preload("res://scripts/materials/material_lifetime.gd").retire(actor._ice_water_shell)
			actor._ice_water_shell = null
		if actor.health <= 0:
			actor.global_position = _map.spawn_pose(int(roster[winner].spawn)).origin - Vector3.UP * 0.5
		actor.presentation.position = Vector3.ZERO
		actor.presentation.rotation = Vector3(0, actor.arena_look().x + PI, 0)
		actor.presentation.show()
		actor._model.show()
		actor._current_clip = &"idle"
		actor._animation.play(&"idle")
		actor._animation.advance(0.0)
		_victory_focus = actor.global_position + Vector3.UP * 1.2
		_victory_heading = actor.arena_look().x
	_victory_camera = PortFollowCamera.new()
	add_child(_victory_camera)
	if is_instance_valid(local_player):
		_victory_camera.far = local_player.view.far
	else:
		_victory_camera.far = 4000
	_victory_camera.fov = preload("res://scripts/game_settings.gd").follow_fov
	_victory_camera.orbit_defeat(_victory_focus, _victory_heading)
	_victory_camera.make_current()


func _advance_victory(delta: float) -> void:
	_victory_elapsed += delta
	if is_instance_valid(_victory_camera):
		_victory_camera.orbit_defeat(_victory_focus, _victory_heading + _victory_elapsed * 0.4)
	if is_host() and _victory_elapsed >= VICTORY_TIMEOUT:
		_finish_victory.rpc(_round_number)


## Any participant can dismiss the shared victory view after five seconds.
func request_results() -> void:
	if phase != Phase.VICTORY or _victory_elapsed < VICTORY_SKIP_DELAY:
		return
	if is_host():
		_finish_victory.rpc(_round_number)
	else:
		_request_results.rpc_id(1, _round_number)


@rpc("any_peer", "call_remote", "reliable", 0)
func _request_results(number: int) -> void:
	var sender := _api.get_remote_sender_id()
	if is_host() and number == _round_number and (roster.has(sender) or _spectator_entries.has(sender)):
		request_results()


@rpc("authority", "call_local", "reliable", 0)
func _finish_victory(number: int) -> void:
	if phase != Phase.VICTORY or number != _round_number:
		return
	_close_victory_view()
	for id in _spectator_entries:
		roster[id] = _spectator_entries[id].duplicate(true)
		roster[id].erase("infected")
		roster[id].erase("fallen_wave")
	_spectator_entries.clear()
	_spectator_scores.clear()
	for id in roster.keys():
		if roster[id].get("managed", false):
			roster.erase(id)
	phase = Phase.RESULTS
	_sync_relay_admission()
	roster_changed.emit(roster)
	phase_changed.emit(phase)
	round_changed.emit(0, _victory_scores, _victory_winner)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _close_victory_view() -> void:
	if is_instance_valid(_victory_camera):
		_victory_camera.queue_free()
		_victory_camera = null


func select_map(key: StringName) -> void:
	if not is_host() or phase not in [Phase.LOBBY, Phase.RESULTS] or not _map_available(key) or key == _arena_key:
		return
	_arena_key = key
	for id in roster:
		roster[id].ready = id == 1 or roster[id].get("bot", false)
		roster[id].map_ok = id == 1 or roster[id].get("bot", false) \
			or String(_peer_addons.get(id, {}).get(key, "")) == Catalog.fingerprint(key)
	if _peer is RelayPeer and _peer.has_method("publish_map"):
		_peer.publish_map(key)
	_publish_roster()


func return_room_to_lobby() -> void:
	if is_host() and phase in [Phase.PLAYING, Phase.VICTORY]:
		_return_room.rpc()


@rpc("authority", "call_local", "reliable", 0)
func _return_room() -> void:
	if phase not in [Phase.PLAYING, Phase.VICTORY]:
		return
	for id in _spectator_entries:
		roster[id] = _spectator_entries[id].duplicate(true)
	for id in roster.keys():
		if roster[id].get("managed", false):
			roster.erase(id)
		else:
			roster[id].erase("fallen_wave")
			roster[id].erase("infected")
			roster[id].ready = id == 1 or roster[id].get("bot", false)
	phase = Phase.LOBBY
	_spectator_local_left = false
	_clear_world()
	_round = null
	_victory_scores.clear()
	_victory_name = ""
	_victory_was_team = false
	_menu_suspended = false
	_sync_relay_admission()
	roster_changed.emit(roster)
	phase_changed.emit(phase)
	round_changed.emit(0, {}, 0)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


## Send the collected pickup ID and its collector to the remote participants.
func _publish_pickup(id: StringName, _kind: int, collector: Node3D) -> void:
	var peer: Variant = actors.find_key(collector)
	if peer is int:
		_apply_pickup.rpc(id, false, peer, collector.global_position)


## Publish the return of an item that can be collected again.
func _publish_pickup_return(id: StringName, _kind: int) -> void:
	_apply_pickup.rpc(id, true, 0, Vector3.ZERO)


## Update the replica of a pooled item after a host event.
@rpc("authority", "call_remote", "reliable", 0)
func _apply_pickup(id: StringName, enabled: bool, collector: int, at: Vector3) -> void:
	if phase == Phase.PLAYING and _equipment != null and at.is_finite():
		var actor := actors.get(collector) as PortCampaignPlayer
		_equipment.set_replica_active(id, enabled, actor.combat if actor != null else null, at)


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
	_team_switch_until.erase(id)
	_peer_addons.erase(id)
	if objectives != null:
		objectives.remove(id)
	roster.erase(id)
	_bots.erase(id)
	if actors.has(id):
		preload("res://scripts/materials/material_lifetime.gd").retire(actors[id])
		actors.erase(id)
	_input_seen.erase(id)
	_input_time.erase(id)
	_previous_fire.erase(id)
	_spawn_inventory.erase(id)
	if is_host():
		if _round != null and phase == Phase.PLAYING:
			_round.remove_peer(id)
		_publish_roster()


## Restore both simulation and mixer rates on victory, disconnect or scene teardown.
func _restore_rate() -> void:
	if not _slow_active:
		return
	_slow_active = false
	_slow_sessions -= 1
	if _slow_sessions == 0:
		Engine.time_scale = _previous_rate.x
		AudioServer.playback_speed_scale = _previous_rate.y
		_previous_rate = Vector2.ZERO


## Release the previous round’s players, map and transient replication state.
func _clear_world() -> void:
	_restore_rate()
	_close_victory_view()
	_victory_elapsed = 0
	if _spectator_local_left:
		set_spectator(false)
	else:
		_close_spectator_view()
	_equipment = null
	if _map != null:
		# A rematch can instantiate the same mesh before the previous frame has drawn.
		preload("res://scripts/materials/material_lifetime.gd").retire(_map)
		remove_child(_map)
		_map = null
	for actor in actors.values():
		preload("res://scripts/materials/material_lifetime.gd").retire(actor)
		remove_child(actor)
	actors.clear()
	objectives = null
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
func _capture_pointer(from_click := false) -> void:
	if OS.has_feature("web") and not from_click:
		return
	if not GameplayPointer.capture_disabled and phase == Phase.PLAYING and get_window().has_focus() \
			and (is_instance_valid(local_player) or is_instance_valid(_spectator_camera)) \
			and not _menu_suspended and DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## Report whether the map available condition is satisfied.
func _map_available(key: StringName) -> bool:
	return Catalog.available(key)


## Report whether the usable port condition is satisfied.
func _usable_port(port: int) -> bool:
	return port >= 1024 and port <= 65535


## Return the name for the supplied arguments.
func _name(value: String) -> String:
	var candidate := value.strip_edges().replace("\n", " ").replace("\r", " ").left(24)
	return candidate if not candidate.is_empty() else tr(&"PORT_ARENA_PLAYER")


## Update peer, multiplayer peer, and round.
func _connection_closed() -> void:
	_team_switch_until.clear()
	_peer_addons.clear()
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
	_restore_rate()
	if _peer != null:
		_peer.close()
	get_tree().set_multiplayer(null, get_path())
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
