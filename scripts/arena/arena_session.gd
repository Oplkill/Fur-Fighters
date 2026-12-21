class_name PortArenaSession
extends Node3D
## The host owns movement, combat, spawns and round scores. Clients submit intent.

## Publishes the current lobby roster to its display.
signal roster_changed(roster: Dictionary)
## Reports the updated phase to listeners.
signal phase_changed(phase: int)
## Reports the round clock, scores and winner state.
signal round_changed(seconds: int, scores: Dictionary, winner: int)
## Notifies listeners of the disconnected event.
signal disconnected

## Ordered phases used by the arena session.
enum Phase { LOBBY, PLAYING, RESULTS }
## Independent arena lobby settings stored together as a bitmask.
enum EquipmentRule { AMMO_X5 = 1, KEEP = 2, FAST_RETURN = 4 }

const PROTOCOL := 4
const MAX_PLAYERS := 16
const SNAPSHOT_INTERVAL := 0.05
const INPUT_TIMEOUT := 350
const PLAYER_SCENE := preload("res://scenes/player.tscn")
const MAPS := "res://scenes/arenas/"
const PROFILES := "res://generated/characters/profiles/"
const GameplayPointer := preload("res://scripts/gameplay_pointer.gd")
const ArenaBot := preload("res://scripts/arena/arena_bot.gd")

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
var _input_sequence := 0
var _input_seen: Dictionary[int, int] = {}
var _input_time: Dictionary[int, int] = {}
var _snapshots: Dictionary = {}
var _step_left := 0.0
var _previous_fire: Dictionary[int, bool] = {}
var _spawn_inventory: Dictionary[int, Dictionary] = {}
var _bots: Dictionary[int, Variant] = {}
var _next_bot_id := -1


## Connect the multiplayer lifecycle signals before a lobby can host or join.
func _ready() -> void:
	_api = SceneMultiplayer.new()
	get_tree().set_multiplayer(_api, get_path())
	_api.peer_disconnected.connect(_remove_player)
	_api.connected_to_server.connect(_send_hello)
	_api.connection_failed.connect(_connection_closed, CONNECT_DEFERRED)
	_api.server_disconnected.connect(_connection_closed, CONNECT_DEFERRED)
	get_window().focus_entered.connect(_capture_pointer)


## Create an ENet host, register the local player and publish the initial lobby configuration.
func host(key: StringName, port: int, player_name: String, character: int, seconds: int, limit: int,
		bind_address := "*", rules := 0) -> Error:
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
	roster[1] = {"name": _name(player_name), "character": character, "slot": 0, "ready": true}
	_publish_roster()
	return OK


## Open a client connection. The hello message is sent after the multiplayer connection succeeds.
func join(address: String, port: int, player_name: String, character: int) -> Error:
	if _peer != null or address.strip_edges().is_empty() or not _usable_port(port) or character not in range(6):
		return ERR_INVALID_PARAMETER
	var peer := ENetMultiplayerPeer.new()
	var result := peer.create_client(address.strip_edges(), port, 3)
	if result != OK:
		return result
	_player_name = _name(player_name)
	_character = character
	_peer = peer
	_api.multiplayer_peer = peer
	return OK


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
	if not is_instance_valid(local_player):
		return
	local_player.arena_input_blocked = suspended
	if suspended and local_player.combat != null:
		local_player.combat.hide_reticle()


## Add a host-controlled participant to the live round and replicate it to clients.
func add_bot(player_name: String, character: int, skill := 1) -> int:
	if not is_host() or phase != Phase.PLAYING or character not in range(6) or roster.size() >= MAX_PLAYERS:
		return 0
	var id := _next_bot_id
	_next_bot_id -= 1
	var slots := PackedInt32Array()
	for participant in roster.values():
		slots.append(int(participant.slot))
	var slot := 0
	while slot in slots:
		slot += 1
	var entry := {"name": _name(player_name), "character": character, "slot": slot,
		"ready": true, "bot": true, "skill": clampi(skill, 0, 2)}
	roster[id] = entry
	if not _spawn(id):
		roster.erase(id)
		return 0
	_round.add_peer(id)
	_bot_added.rpc(id, entry)
	_publish_roster()
	return id


## Change a live bot's display name, character model and reaction skill.
func update_bot(id: int, player_name: String, character: int, skill: int) -> bool:
	if not is_host() or phase != Phase.PLAYING or not roster.get(id, {}).get("bot", false) \
			or character not in range(6):
		return false
	if load(PROFILES + "%d.tres" % character) as PortCharacterProfile == null:
		return false
	var entry := roster[id].duplicate(true)
	entry.name = _name(player_name)
	entry.character = character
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
	_join_request.rpc_id(1, PROTOCOL, _player_name, _character)


## Check the peer version and requested character before admitting the sender to the roster.
@rpc("any_peer", "call_remote", "reliable", 0)
func _join_request(version: int, player_name: String, character: int) -> void:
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
	roster[sender] = {"name": _name(player_name), "character": character, "slot": slot, "ready": false}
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
	if avatar != null and int(roster[id].character) != int(entry.character):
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
	avatar.collision_layer = 0 if presentation_only else 4 | 16
	add_child(avatar)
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
	if is_host():
		if roster[id].get("bot", false):
			_bots[id] = ArenaBot.new(id, int(roster[id].get("skill", 1)))
		_spawn_inventory[id] = avatar.combat.inventory_state()
		avatar.defeated.connect(_death.bind(id))
		avatar.ground_jump_accepted.connect(_publish_jump.bind(id))
	return true


## Return the ammo multiplier from the current state.
func _ammo_multiplier() -> int:
	return 5 if _rules & EquipmentRule.AMMO_X5 else 1


## Run the arena session update on the physics clock.
func _physics_process(delta: float) -> void:
	if phase != Phase.PLAYING or local_player == null:
		return
	if is_host():
		_advance_host(delta)
	else:
		_input_sequence += 1
		var input := local_player.read_arena_input(delta)
		_receive_input.rpc_id(1, _input_sequence, input[0], input[1], input[2], input[3])
		for id in actors:
			if _snapshots.has(id):
				actors[id].apply_arena_pose(_snapshots[id], actors[id] == local_player,
					1.0 - exp(-15.0 * delta), delta)
	if _map.logic != null:
		_map.logic.advance_visuals(delta, actors, local_player.view, not is_host())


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
		_bots[id].advance(delta, id, actors)


## Advance the authoritative arena and publish the resulting player, section and score state.
func _advance_host(delta: float) -> void:
	_advance_bots(delta)
	if _map.logic != null:
		_map.logic.advance(delta, actors)
	for id in _input_time:
		if Time.get_ticks_msec() - _input_time[id] > INPUT_TIMEOUT and actors.has(id):
			var pose := actors[id].read_arena_pose()
			actors[id].set_arena_input(Vector2.ZERO, float(pose[2]), float(pose[3]), 0)
	_check_respawn(1, bool(int(local_player.read_arena_input()[3]) & PortCampaignPlayer.ARENA_FIRE))
	_round.advance(delta)
	if _round.finished:
		_show_results.rpc(_round.scores, _round.winner())
		return
	_step_left -= delta
	if _step_left <= 0.0:
		_step_left = SNAPSHOT_INTERVAL
		var data: Dictionary = {}
		for id in actors:
			data[id] = actors[id].read_arena_pose()
		var sections := _map.logic.snapshot() if _map.logic != null else {}
		var remaining := ceili(_round.time_left) if _round.time_left > 0.0 else -1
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


## Enter the results phase and expose the final score and winner.
@rpc("authority", "call_local", "reliable", 0)
func _show_results(scores: Dictionary, winner: int) -> void:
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
			and is_instance_valid(local_player) and not local_player.arena_input_blocked \
			and DisplayServer.get_name() != "headless":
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
