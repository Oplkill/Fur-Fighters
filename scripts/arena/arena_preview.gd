extends PortLevelEntry
## An arena scene running locally inside the campaign's F2 level preview.

var _arena: PortArenaMap
var _players: Dictionary[int, PortCampaignPlayer] = {}


## Mount an arena under the campaign level preview and use its first marker as the preview entry.
func stage(arena: PortArenaMap) -> void:
	_arena = arena
	level_key = arena.arena_key
	mode = Mode.ARENA
	player_entry = arena.spawns[0]
	add_child(arena)


## Connect the active player to the arena preview and register its player-dependent behavior.
func bind_player(player: PortCampaignPlayer, _collected := PackedStringArray(), _tokens := 0,
		_rescues := PackedStringArray(), _babies := 0, _hub_flags := PackedInt32Array(),
		_completed := PackedStringArray(), _recover_boss_intro := false, _boss_latches := PackedStringArray()) -> void:
	_player = player
	_players[1] = player
	process_physics_priority = -10
	_arena.bind_player_water(player)
	var equipment := _arena.get_node_or_null("ArenaEquipment/Equipment") as PortEquipmentPool
	if equipment != null:
		equipment.logical_player_offset = 0.0
		equipment.bind_arena(_players, 1, 1)


## Run the arena preview update on the physics clock.
func _physics_process(delta: float) -> void:
	if _arena.logic != null and is_instance_valid(_player):
		_arena.logic.advance(delta, _players)
		_arena.logic.advance_visuals(delta, _players, _player.view, false)
