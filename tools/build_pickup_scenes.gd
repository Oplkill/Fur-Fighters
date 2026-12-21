extends SceneTree
## Bake the campaign pickup nodes into editable child scenes.

const TOKEN := preload("res://scenes/pyramid_pickup.tscn")
const LAYERS := "res://scenes/pickups/"
const PILOT_TOKENS := [&"homew_l1", &"homew_hb"]


## Build pickup scenes from the project’s converted data.
func _initialize() -> void:
	var update_powerups := "--powerups" in OS.get_cmdline_user_args()
	var manifest := _read("res://generated/pickups/manifest.json")
	if manifest.get("format") != "prototype.equipment_manifest.v1":
		push_error("Generate the equipment manifest before baking pickup scenes.")
		quit(1)
		return
	for row: Dictionary in manifest.levels:
		var key := StringName(row.key)
		if not FileAccess.file_exists("res://scenes/levels/%s.tscn" % key) \
				and not FileAccess.file_exists("res://generated/%s/tokens.json" % key):
			continue
		var result := _add_powerups(key) if update_powerups else _bake(key)
		if result != OK:
			push_error("Cannot bake pickups for %s (%s)." % [key, error_string(result)])
			quit(1)
			return
	quit(0)


## Add powerups. Return [code]ERR_FILE_MISSING_DEPENDENCIES[/code] when there is no existing.
static func _add_powerups(key: StringName) -> Error:
	var path := LAYERS + String(key) + ".tscn"
	var data := _read("res://generated/pickups/%s.json" % key)
	var additions: Array[Dictionary] = []
	for row: Dictionary in data.get("items", []):
		if int(row.pickup_id) in [19, 20, 21]:
			additions.append(row)
	if additions.is_empty():
		return OK
	var existing := load(path) as PackedScene
	if existing == null:
		return ERR_FILE_MISSING_DEPENDENCIES
	var layer := existing.instantiate() as Node3D
	var pool := layer.get_node_or_null("Equipment") as PortEquipmentPool
	if pool == null or pool.source_sha256 != data.sha256:
		layer.free()
		return ERR_FILE_CORRUPT
	var ids := PackedStringArray()
	for item: PortEquipmentPickup in pool.get_children():
		ids.append(String(item.source_id))
	var added := 0
	for row in additions:
		if row.source_id not in ids:
			if not PortEquipmentPool.add_record(layer, pool, row, true):
				layer.free()
				return ERR_FILE_MISSING_DEPENDENCIES
			added += 1
	if added == 0:
		layer.free()
		return OK
	var packed := PackedScene.new()
	var result := packed.pack(layer)
	layer.free()
	if result == OK:
		result = ResourceSaver.save(packed, path)
		print("%s: added %d authored powerups" % [key, added])
	return result


## Bake the prototype pickup scenes from its source records and scene inputs.
func _bake(key: StringName) -> Error:
	var output := LAYERS + String(key) + ".tscn"
	if FileAccess.file_exists(output):
		return OK
	var records := _read("res://generated/%s/tokens.json" % key)
	if records.get("format") != "prototype.tokens.v1":
		return ERR_FILE_MISSING_DEPENDENCIES
	var layer := Node3D.new()
	layer.name = "Pickups"
	var equipment := PortEquipmentPool.bake(layer, key)
	if equipment == null or equipment.source_sha256 != records.source_sha256:
		layer.free()
		return ERR_FILE_CORRUPT
	var tokens: Array = [] if key in PILOT_TOKENS else records.tokens
	var baked_tokens := add_tokens(layer, tokens)
	if baked_tokens.size() != tokens.size():
		layer.free()
		return ERR_FILE_MISSING_DEPENDENCIES
	var equipment_count := equipment.get_child_count()
	var packed := PackedScene.new()
	var result := packed.pack(layer)
	layer.free()
	if result == OK:
		result = ResourceSaver.save(packed, output)
	if result == OK:
		print("%s: %d equipment and %d tokens" % [key, equipment_count, baked_tokens.size()])
	return result


## Add tokens. Update name, owner, and source ID.
static func add_tokens(level: Node3D, records: Array) -> Array[PortTokenPickup]:
	var result: Array[PortTokenPickup] = []
	if records.is_empty():
		return result
	var container := Node3D.new()
	container.name = "Tokens"
	level.add_child(container)
	container.owner = level
	for record: Dictionary in records:
		var token := TOKEN.instantiate() as PortTokenPickup
		token.name = "Token_" + str(record.source_id)
		token.source_id = StringName(record.source_id)
		token.persistent_id = int(record.persistent_id)
		var point: Array = record.position
		token.position = Vector3(point[0], point[1], point[2])
		container.add_child(token)
		token.owner = level
		result.append(token)
	return result


## Read the path from the requested path. Return an empty record when the data is unavailable.
static func _read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return value if value is Dictionary else {}
