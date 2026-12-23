class_name PortEnemyPool
extends Node3D
## The selected source ordinary enemy cohort remains editable per level.

const Bear := preload("res://scripts/combat/enemies/ordinary_bear.gd")
const Crocodile := preload("res://scripts/combat/enemies/crocodile.gd")
const Peacock := preload("res://scripts/combat/enemies/peacock.gd")
const Armadillo := preload("res://scripts/combat/enemies/armadillo.gd")
const Chameleon := preload("res://scripts/combat/enemies/chameleon.gd")
const Shrimp := preload("res://scripts/combat/enemies/shrimp.gd")
const Gronda := preload("res://scripts/combat/enemies/gronda.gd")
const OrdinaryFox := preload("res://scripts/combat/enemies/ordinary_fox.gd")
const ViggoClone := preload("res://scripts/combat/enemies/viggo_clone.gd")
const Fauna := preload("res://scripts/combat/enemies/source_fauna.gd")
const Combat := preload("res://scripts/combat/combat_controller.gd")
const DATA := "res://generated/combat/enemies/"
const PATROLS := "res://generated/combat/patrols/"
const CROCODILES := "res://generated/combat/crocodiles/"
const PEACOCKS := "res://generated/combat/peacocks/"
const ARMADILLOS := "res://generated/combat/armadillos/"
const CHAMELEONS := "res://generated/combat/chameleons/"
const SHRIMP := "res://generated/combat/shrimp/"
const GRONDA := "res://generated/combat/gronda/"
const FOXES := "res://generated/combat/foxes/"

## Reports that the enemy has left the active level actors.
signal enemy_retired(source_id: StringName, parent_id: StringName)

## Canonical map key used for resource lookup and campaign routing.
@export var level_key: StringName
## Fingerprint of the source data associated with this resource.
@export var source_sha256: String


## Bake the enemy pool from its source records and scene inputs.
static func bake(level: Node3D, key: StringName) -> PortEnemyPool:
	return _create(level, key, true)


## Bake patrols.
static func bake_patrols(level: Node3D, key: StringName) -> PortEnemyPool:
	return _create(level, key, true, PATROLS)


## Bake crocodiles.
static func bake_crocodiles(level: Node3D, key: StringName) -> PortEnemyPool:
	return _create(level, key, true, CROCODILES)


## Bake peacocks.
static func bake_peacocks(level: Node3D, key: StringName) -> PortEnemyPool:
	return _create(level, key, true, PEACOCKS)


## Bake armadillos.
static func bake_armadillos(level: Node3D, key: StringName) -> PortEnemyPool:
	return _create(level, key, true, ARMADILLOS)


## Bake chameleons.
static func bake_chameleons(level: Node3D, key: StringName) -> PortEnemyPool:
	return _create(level, key, true, CHAMELEONS)


## Bake shrimp.
static func bake_shrimp(level: Node3D, key: StringName) -> PortEnemyPool:
	return _create(level, key, true, SHRIMP)


## Bake gronda.
static func bake_gronda(level: Node3D, key: StringName) -> PortEnemyPool:
	return _create(level, key, true, GRONDA)


## Bake foxes.
static func bake_foxes(level: Node3D, key: StringName) -> PortEnemyPool:
	return _create(level, key, true, FOXES)


## Spawn a for level.
static func spawn_for_level(level: Node3D, key: StringName) -> PortEnemyPool:
	var existing := level.get_node_or_null("Enemies") as PortEnemyPool
	return existing if existing != null else _create(level, key, false)


## Connect the active player to the enemy pool and register its player-dependent behavior.
func bind_player(player: CollisionObject3D, combat: Combat, world_mask: int = Combat.MASK_WORLD,
		resolve := Callable(), depth := Callable(), completed := true) -> bool:
	var success := true
	for bear: Bear in get_children():
		if (bear is Armadillo or bear is Chameleon or bear is Gronda or bear is OrdinaryFox) \
				and bear.source_flags & 1 and not completed:
			bear.hide()
			bear.collision_layer = 0
			continue
		success = bear.bind_player(player, combat, world_mask, resolve, depth) and success
		bear.retired.connect(enemy_retired.emit)
	return success


## Pause for camera.
func pause_for_camera(paused: bool) -> void:
	for bear: Bear in get_children():
		bear.camera_paused = paused


## Receive shrimp route. Return [code]false[/code] when [code]message != 6[/code].
func receive_shrimp_route(target: StringName, message: int, _argument: int) -> bool:
	if message != 6:
		return false
	var shrimp := get_node_or_null("%s_95df" % target) as Shrimp
	return shrimp != null and shrimp.begin_forced_route()


## Receive fox route. Return [code]false[/code] when [code]message != 6[/code].
func receive_fox_route(target: StringName, message: int, _argument: int) -> bool:
	if message != 6:
		return false
	var fox := get_node_or_null("%s_f5ba" % target) as OrdinaryFox
	return fox != null and fox.begin_forced_route()


## Create the enemy pool.
static func _create(level: Node3D, key: StringName, save_to_scene: bool, directory := DATA) -> PortEnemyPool:
	var data := Bear._read(directory + String(key) + ".json")
	if data.get("format") != "prototype.ordinary_enemies.v1":
		return null
	var result := PortEnemyPool.new()
	result.name = "PatrolEnemies" if directory == PATROLS else "Enemies"
	result.level_key = key
	result.source_sha256 = data["sha256"]
	level.add_child(result)
	if save_to_scene:
		result.owner = level
	for row: Dictionary in data["placements"]:
		var enemy := make_enemy(int(row["actor_type"]))
		enemy.source_id = StringName(row["source_id"])
		enemy.name = "%s_%04x" % [enemy.source_id, int(row["actor_type"])]
		enemy.actor_type = int(row["actor_type"])
		enemy.authored_patrol = directory == PATROLS or bool(row.get("patrol", false))
		if enemy is Fauna:
			enemy.source_flags = int(row.get("source_flags", 0))
		enemy.parent_id = StringName(row["parent_id"]) if row["parent_id"] != null else &""
		enemy.profile = data["profiles"][str(enemy.actor_type)]
		var m: Array = row["matrix"]
		enemy.transform = Transform3D(Vector3(m[0], m[1], m[2]), Vector3(m[4], m[5], m[6]),
			Vector3(m[8], m[9], m[10]), Vector3(m[12], m[13], m[14]))
		if not build_enemy(level, result, enemy, save_to_scene):
			result.free()
			return null
	return result


## Make enemy.
static func make_enemy(actor_type: int) -> Bear:
	match actor_type:
		0xa957: return Crocodile.new()
		0xfc52: return Peacock.new()
		0x96f2: return Armadillo.new()
		0xb478: return Chameleon.new()
		0x95df: return Shrimp.new()
		0x698a: return Gronda.new()
		0xf5ba: return OrdinaryFox.new()
		0x8f72: return ViggoClone.new()
	return Bear.new()


## Build enemy. Return [code]false[/code] when there is no model.
static func build_enemy(level: Node3D, parent: Node3D, enemy: Bear, save_to_scene := false) -> bool:
	enemy.floor_snap_length = 0.15
	enemy.collision_layer = Combat.MASK_RECEIVERS
	enemy.collision_mask = 1 | 4 | Combat.MASK_RECEIVERS
	_add(level, parent, enemy, save_to_scene)
	var bounds: Array = enemy.profile["bounds"]
	var low := Vector3(bounds[0], bounds[2], bounds[4])
	var high := Vector3(bounds[1], bounds[3], bounds[5])
	var shape := BoxShape3D.new()
	shape.size = high - low
	var collision := CollisionShape3D.new()
	collision.name = "SourceBounds"
	collision.shape = shape
	collision.position = (low + high) * 0.5
	_add(level, enemy, collision, save_to_scene)
	if enemy is Gronda:
		enemy.build_owned_parts(save_to_scene, level)
	var model := load(String(enemy.profile["resources"]["scene"])) as PackedScene
	if model == null:
		return false
	var skinned := model.instantiate() as Node3D
	skinned.name = "Model"
	skinned.scale = Vector3.ONE * float(enemy.profile["scale"])
	_add(level, enemy, skinned, save_to_scene)
	for slot: String in ["weapon", "hat"]:
		var prop_path := str(enemy.profile[slot + "_scene"])
		if prop_path.is_empty():
			continue
		var prop_scene := load(prop_path) as PackedScene
		if prop_scene == null:
			return false
		var prop := prop_scene.instantiate() as Node3D
		prop.name = slot.capitalize()
		_add(level, enemy, prop, save_to_scene)
		prop.top_level = true
	return true


## Perform the add step for the enemy pool.
static func _add(scene: Node, parent: Node, node: Node, save_to_scene: bool) -> void:
	parent.add_child(node)
	if save_to_scene:
		node.owner = scene
