class_name PortEquipmentPool
extends Node3D
## Ordered, scene-owned pool for the recovered health and equipment effects.

## Reports the source pickup and the player who collected it.
signal equipment_collected(source_id: StringName, pickup_id: int, collector: Node3D)
## Reports that a pooled piece of equipment is available again.
signal equipment_returned(source_id: StringName, pickup_id: int)

const Pickup := preload("res://scripts/pickups/equipment_pickup.gd")
const Combat := preload("res://scripts/combat/combat_controller.gd")
const Settings := preload("res://scripts/game_settings.gd")
const DATA := "res://generated/pickups/"
const AMMO_SMALL := 22
const AMMO_BOX := 29
const ARENA_DELAY := 1500

## Canonical map key used for resource lookup and campaign routing.
@export var level_key: StringName
## Fingerprint of the source data associated with this resource.
@export var source_sha256: String
## Logical player offset relative to its local origin.
@export var logical_player_offset := 0.0

var _player: Node3D
var _weapon: Combat
var _arena_players: Dictionary[int, PortCampaignPlayer] = {}
var _items: Array[Pickup] = []
var _by_id: Dictionary[StringName, Pickup] = {}
var _definitions: Dictionary = {}
var _equipment_rules: Dictionary = {}
var _time_fraction := 0.0
var _idle := 0.0
var _respawn_divisor := 0
var _ammo_multiplier := 1
var _stream_cache: Dictionary = {}


## Bake the equipment pool from its source records and scene inputs.
static func bake(level: Node3D, key: StringName) -> PortEquipmentPool:
	return _create(level, key, true)


## Spawn a for level.
static func spawn_for_level(level: Node3D, key: StringName) -> PortEquipmentPool:
	var existing := level.get_node_or_null("Equipment") as PortEquipmentPool
	return existing if existing != null else _create(level, key, false)


## Create the equipment pool.
static func _create(level: Node3D, key: StringName, save_to_scene: bool) -> PortEquipmentPool:
	var record := _read(DATA + String(key) + ".json")
	if record.get("format") != "prototype.equipment.v1":
		return null
	var result := PortEquipmentPool.new()
	result.name = "Equipment"
	result.level_key = key
	result.source_sha256 = record["sha256"]
	result.logical_player_offset = 0.5 if key in [&"homew_hb", &"newyk_hb"] else 0.0
	level.add_child(result)
	if save_to_scene:
		result.owner = level
	for row: Dictionary in record["items"]:
		if not add_record(level, result, row, save_to_scene):
			result.free()
			return null
	return result


## Add a record. Update source ID, name, and actor type.
static func add_record(level: Node3D, pool: PortEquipmentPool, row: Dictionary, save_to_scene: bool) -> bool:
	var scene := load(String(row["model_scene"])) as PackedScene
	if scene == null:
		push_error("Equipment model unavailable for %s/%s." % [pool.level_key, row["source_id"]])
		return false
	var item := Pickup.new()
	item.source_id = StringName(row["source_id"])
	item.name = "%s_item_%02d" % [item.source_id, int(row["pickup_id"])]
	item.actor_type = int(row["actor_type"])
	item.pool_ordinal = int(row["pool_ordinal"])
	item.pickup_id = int(row["pickup_id"])
	item.native_flags = int(row["flags"])
	item.source_ground = str(row["source_ground"])
	item.source_ground_section = int(row["source_ground_section"])
	item.weapon_id = int(row.get("weapon_id", Pickup.Weapon.Id.MELEE)) as Pickup.Weapon.Id
	item.weapon_grant_slot = int(row.get("weapon_grant_slot", -1))
	var position: Array = row["position"]
	var authored: Array = row["authored_position"]
	item.position = Vector3(position[0], position[1], position[2])
	item.authored_position = Vector3(authored[0], authored[1], authored[2])
	pool.add_child(item)
	var model := scene.instantiate() as Node3D
	model.name = "Model"
	item.add_child(model)
	item.prepare_materials()
	if save_to_scene:
		item.owner = level
		model.owner = level
	return true


## Read the path from the requested path. Return an empty record when the data is unavailable.
static func _read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return data if data is Dictionary else {}


## Initialize the equipment pool after its scene children become available.
func _ready() -> void:
	set_physics_process(false)


## Connect the active player to the equipment pool and register its player-dependent behavior.
func bind_player(player: Node3D, weapon: Combat, arena_respawn_divisor: int = 0) -> void:
	_player = player
	_weapon = weapon
	_respawn_divisor = maxi(0, arena_respawn_divisor)
	_prepare()


## Bind the arena. Update arena players, respawn divisor, and ammo multiplier.
func bind_arena(players: Dictionary[int, PortCampaignPlayer], respawn_divisor: int, multiplier := 1) -> void:
	_arena_players = players
	_respawn_divisor = maxi(1, respawn_divisor)
	_ammo_multiplier = multiplier
	_prepare()


## Bind the replica.
func bind_replica() -> void:
	_prepare()


## Initial state for late joiners, without replaying pickup/return sounds.
func active_state() -> Dictionary:
	var result := {}
	for item in _items:
		result[item.source_id] = item.active
	return result


func apply_replica_state(state: Dictionary) -> void:
	for id in state:
		if _by_id.has(id):
			if state[id]:
				_by_id[id].restore()
			else:
				_by_id[id].consume(-1)


## Update definitions and equipment rules.
func _prepare() -> void:
	_definitions = _read(DATA + "manifest.json")
	_equipment_rules = _read(Combat.CATALOG_PATH).get("ammo", {})
	_items.clear()
	_by_id.clear()
	for child in get_children():
		var item := child as Pickup
		if item != null:
			item.prepare_materials()
			_items.append(item)
			_by_id[item.source_id] = item
	_items.sort_custom(func(a: Pickup, b: Pickup) -> bool: return a.pool_ordinal < b.pool_ordinal)
	set_physics_process(not _items.is_empty() and not _definitions.is_empty() and not _equipment_rules.is_empty())


## Run the equipment pool update on the physics clock.
func _physics_process(delta: float) -> void:
	var units := delta * 30.0
	_time_fraction += units
	var ticks := floori(_time_fraction + 0.0000001)
	_time_fraction -= ticks
	_idle += units
	for item in _items:
		if not item.active:
			if item.advance(ticks):
				equipment_returned.emit(item.source_id, item.pickup_id)
				_play_return(item.pickup_id)
			continue
		item.rotation.y = _idle * 0.03333333507180214
		if is_instance_valid(_player):
			if _apply_contact(item, _player, _weapon) < 0:
				return
		else:
			for peer in _arena_players:
				var player: PortCampaignPlayer = _arena_players[peer]
				if is_instance_valid(player) and _apply_contact(item, player, player.combat) > 0:
					break


## Return currently collectible items for host-side bot decisions.
func available_items() -> Array[Pickup]:
	var result: Array[Pickup] = []
	for item in _items:
		if item.active and item.visible:
			result.append(item)
	return result


## Set the replica active.
func set_replica_active(id: StringName, enabled: bool, collector: Combat = null, at := Vector3.INF) -> void:
	if not _by_id.has(id):
		return
	var item := _by_id[id]
	if enabled:
		if not item.active:
			_play_return(item.pickup_id)
		item.restore()
	else:
		if item.active and collector != null:
			if item.pickup_id in range(1, 5):
				collector.play_health_pickup(at)
			else:
				collector.play_equipment_pickup(_collection_sample(item.pickup_id))
		item.consume(-1)


## Play the return.
func _play_return(effect: int) -> void:
	if effect <= 4 or not Settings.mute_equipment_return:
		_play(0x68)


## Apply the contact.
func _apply_contact(item: Pickup, player: Node3D, weapon: Combat) -> int:
	var health := int(player.get("health"))
	if health <= 0 or not item.touched(player.global_position + Vector3.UP * logical_player_offset):
		return 0
	if _reject(item, health, weapon):
		# 0048E42E stops the campaign pickup update on a near, rejected item.
		return -1
	if not _apply(item, player, health, weapon):
		return 0
	var delay := -1
	if _respawn_divisor > 0 and item.native_flags & 4:
		delay = ARENA_DELAY if item.pickup_id <= 4 else floori(float(ARENA_DELAY) / _respawn_divisor)
	item.consume(delay)
	equipment_collected.emit(item.source_id, item.pickup_id, player)
	return 1


## Test the reject condition for the supplied state.
func _reject(item: Pickup, health: int, weapon: Combat) -> bool:
	var effect := item.pickup_id
	if effect in range(1, 4):
		return health >= 100
	if effect in range(AMMO_SMALL, 36) and is_instance_valid(weapon):
		return weapon.ammo_at_capacity((effect - AMMO_SMALL) % 7)
	return false


## Apply the supplied item for the equipment pool.
func _apply(item: Pickup, player: Node3D, health: int, weapon: Combat) -> bool:
	var effect := item.pickup_id
	if effect in range(1, 5):
		var amount: Array = _definitions["health_grants"]
		match effect:
			1, 2:
				player.set("health", mini(100, health + int(amount[effect - 1])))
			3:
				player.set("health", 100)
			4:
				player.set("health", 200)
		if is_instance_valid(weapon):
			weapon.play_health_pickup()
		return true
	if not is_instance_valid(weapon):
		return false
	if effect in [19, 20, 21] and player is PortCampaignPlayer:
		return player.powerups.collect(effect)
	if effect in range(5, 19) and item.weapon_grant_slot >= 0:
		if not weapon.grant_weapon(item.weapon_id, _ammo_grant("weapon", item.weapon_grant_slot)):
			return false
	elif effect in range(AMMO_SMALL, 36):
		var family := (effect - AMMO_SMALL) % 7
		var size := "small" if effect < AMMO_BOX else "big"
		weapon.grant_ammo(family, _ammo_grant(size, family))
	else:
		return false
	weapon.play_equipment_pickup(_collection_sample(effect))
	return true


## 0048DE6C selects the cue by equipment effect. Health and powerups own their
## sound requests outside this route.
static func _collection_sample(effect: int) -> int:
	if effect in range(5, 14) or effect in range(22, 26) or effect in range(29, 33):
		return 0x30
	if effect in range(14, 19) or effect in range(26, 29) or effect in range(33, 36):
		return 0x31
	return 0


## Return the ammo grant for the supplied arguments.
func _ammo_grant(size: String, index: int) -> int:
	return mini(32767, int(_equipment_rules[size][index]) * _ammo_multiplier)


## Start the requested animation clip using this actor’s playback rate.
func _play(index: int) -> void:
	var path := str(_definitions["samples"].get(str(index), ""))
	if DisplayServer.get_name() == "headless" or path.is_empty() or not ResourceLoader.exists(path, "AudioStreamWAV"):
		return
	if not _stream_cache.has(path):
		_stream_cache[path] = load(path) as AudioStreamWAV
	var voice := AudioStreamPlayer.new()
	voice.bus = &"Effects"
	voice.stream = _stream_cache[path]
	add_child(voice)
	voice.finished.connect(voice.queue_free)
	voice.play()
