class_name PortLegacySaveImport
extends RefCounted
## Read-only adapter for PC banks and FFCAMP01 campaign records.

const BANK_SIZE := 188228
const SLOT_SIZE := 0x24c0
const NATIVE_LEVEL_BYTES := 0x80
const PORTABLE_LEVEL_BYTES := 100
const PORTABLE_QUEUE := 78 + 72 * PORTABLE_LEVEL_BYTES
const BonusUnlocks := preload("res://scripts/bonus/unlocks.gd")

var _level_names: Dictionary[int, StringName] = {}
var _playable: Dictionary[int, StringName] = {}
var _tokens: Dictionary[StringName, Array] = {}
var _baby_totals: Dictionary[StringName, int] = {}
var _babies: Dictionary = {}
var _quest_actors: Dictionary = {}


## Initialize the legacy save import and its runtime defaults.
func _init() -> void:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://generated/navigation.json"))
	if not data is Dictionary:
		return
	for key: String in data.get("levels", {}):
		var level: Dictionary = data.levels[key]
		if level.get("level_id") == null:
			continue
		var index := int(level.level_id)
		_level_names[index] = StringName(key)
		if level.scene_mode in ["LEVEL", "SELECT", "BOSS"]:
			_playable[index] = StringName(key)
			_baby_totals[StringName(key)] = int(level.get("settings", {}).get("babies", 0))
	var rescue_catalog := _read_data("res://generated/rescues/catalog.json")
	_babies = rescue_catalog.get("levels", {})
	for key: String in rescue_catalog.get("special", {}):
		_babies[key] = _babies.get(key, []) + rescue_catalog.special[key]
	_quest_actors = _read_data("res://generated/quests/catalog.json").get("maps", {})


## Return the inspect for the supplied arguments.
func inspect(path: String) -> Array[Dictionary]:
	var results: Array[Dictionary] = []
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() < PORTABLE_QUEUE + 4 or file.get_length() > BANK_SIZE:
		return results
	var bytes := file.get_buffer(file.get_length())
	if bytes.size() == BANK_SIZE and bytes.decode_u32(0) == 0xf0cc:
		for slot in range(20):
			var base := 0x44 + slot * SLOT_SIZE
			if bytes.decode_u16(base) != 0:
				continue
			var entry := _read_bank_slot(bytes, base, slot)
			if not entry.is_empty():
				entry.bonus_unlocks = bytes.decode_u32(0x10)
				results.append(entry)
	elif bytes.slice(0, 8) == "FFCAMP01".to_ascii_buffer():
		var entry := _read_portable(bytes)
		if not entry.is_empty():
			results.append(entry)
	return results


## Save entry. Return the reported error code. Return [code]ERR_ALREADY_EXISTS[/code] when
## [code]target.is_empty() or FileAccess.file_exists(target)[/code].
func save_entry(entry: Dictionary, target: String) -> Error:
	if target.is_empty() or FileAccess.file_exists(target):
		return ERR_ALREADY_EXISTS
	var destination := PortProgress.new(target)
	destination.level = entry.level
	destination.health = entry.health
	destination.inventory = entry.inventory
	destination.character_index = int(entry.character) as PortCharacterProfile.Character
	destination.character_health = entry.character_health
	destination.visited.assign(entry.visited)
	destination.completed.assign(entry.completed)
	destination.return_poses.assign(entry.poses)
	destination.collected.assign(entry.collected)
	destination.children_removed.assign(entry.children_removed)
	destination.hub_memory.assign(entry.hub_memory)
	destination.spent_quests.assign(entry.spent_quests)
	var quest_bytes: PackedByteArray = entry.details.get("quest", PackedByteArray())
	for index in range(quest_bytes.size()):
		if quest_bytes[index] > 0 and quest_bytes[index] < 128:
			destination.quest_items[index] = int(quest_bytes[index])
	destination.pending.assign(entry.pending)
	if destination.return_poses.has(destination.level):
		destination.has_checkpoint_pose = true
		destination.checkpoint_pose = destination.return_poses[destination.level]
	destination.imported_fields = entry.details
	destination.imported_fields["token_offset"] = maxi(0, int(entry.details.get("life_tokens", 0)) - destination.lifetime_tokens())
	destination.imported_fields["rescue_offset"] = maxi(0, int(entry.details.get("life_rescues", 0)) - destination.lifetime_rescues())
	var result := destination.save_profile()
	if result == OK and entry.has("bonus_unlocks"):
		var bonus_result := BonusUnlocks.merge(int(entry.bonus_unlocks))
		if bonus_result != OK:
			push_warning("Imported campaign slot, but shared PC bonus bits could not be saved: %s." % error_string(bonus_result))
	return result


## Read the bank slot. Return an empty record when the data is unavailable.
func _read_bank_slot(bytes: PackedByteArray, base: int, slot: int) -> Dictionary:
	var player := base + 0x38
	var entry := _entry(bytes.decode_s16(base + 0xb8), bytes.decode_s16(player),
		bytes.decode_s32(player + 8), bytes.decode_s16(player + 0x24))
	if entry.is_empty():
		return {}
	var name := bytes.slice(base + 2, base + 21)
	var terminator := name.find(0)
	if terminator >= 0:
		name = name.slice(0, terminator)
	entry.name = name.get_string_from_ascii()
	entry.slot = slot + 1
	_player_data(entry, bytes, player + 0x20, player + 0x2c, player + 0xe)
	entry.details = {"format": "PC", "name": entry.name, "slot": slot + 1,
		"lives": bytes.decode_s16(player + 0xc), "quest": bytes.slice(player + 0x3a, player + 0x76),
		"life_tokens": bytes.decode_s16(player + 0x76), "life_rescues": bytes.decode_s16(player + 0x78)}
	if not _levels(entry, bytes, base + 0xc0, NATIVE_LEVEL_BYTES, 0x20, 0x60, true):
		return {}
	return entry


## Read the portable. Return an empty record when the data is unavailable.
func _read_portable(bytes: PackedByteArray) -> Dictionary:
	var entry := _entry(bytes.decode_s32(8), bytes.decode_s32(58), bytes.decode_s32(62), bytes.decode_s16(18))
	if entry.is_empty():
		return {}
	entry.name = "FFCAMP01"
	entry.slot = 0
	_player_data(entry, bytes, 12, 22, 66)
	entry.details = {"format": "FFCAMP01", "life_tokens": bytes.decode_s16(38),
		"life_rescues": bytes.decode_s16(55)}
	if not _levels(entry, bytes, 78, PORTABLE_LEVEL_BYTES, 4, 68, false):
		return {}
	var count := bytes.decode_u32(PORTABLE_QUEUE)
	var end := PORTABLE_QUEUE + 4 + count * 8
	if count > 8 or bytes.size() < end:
		return {}
	var queued: Array = []
	for index in range(count):
		var offset := PORTABLE_QUEUE + 4 + index * 8
		var kind := bytes.decode_s32(offset)
		var value := bytes.decode_s32(offset + 4)
		match kind:
			4:
				if not _playable.has(value):
					return {}
				queued.append({"section": &"level", "key": _playable[value]})
			5:
				if not _level_names.has(value):
					return {}
				queued.append({"section": &"intro", "key": _level_names[value]})
			6: queued.append({"section": &"credits", "argument": value})
			8: queued.append({"section": &"results", "elapsed": maxf(0.0, float(value) / 30.0)})
			_: return {}
	entry.pending = queued
	if bytes.size() == end + 68 and bytes.slice(end, end + 8) == "FFQUEST1".to_ascii_buffer():
		entry.details.quest = bytes.slice(end + 8, end + 68)
	elif bytes.size() != end:
		return {}
	return entry


## Return [code]{}[/code] when [code]not _playable.has(level) or character not in range(6) or
## selected not in range(15)[/code].
func _entry(level: int, character: int, health: int, selected: int) -> Dictionary:
	if not _playable.has(level) or character not in range(6) or selected not in range(15):
		return {}
	return {"level": _playable[level], "character": character, "health": health,
		"inventory": {"selected": selected}, "visited": {}, "completed": {}, "poses": {}, "collected": {},
		"children_removed": {}, "hub_memory": {}, "spent_quests": {}, "pending": []}


## Update owned, ammo, and character health.
func _player_data(entry: Dictionary, bytes: PackedByteArray, owned: int, ammo: int, health: int) -> void:
	entry.inventory.owned = bytes.decode_u32(owned)
	entry.inventory.ammo = []
	for i in range(7):
		entry.inventory.ammo.append(bytes.decode_s16(ammo + i * 2))
	var roster := PackedInt32Array()
	for i in range(6):
		roster.append(bytes.decode_s16(health + i * 2))
	entry.character_health = roster


## Test the levels condition for the supplied state.
func _levels(entry: Dictionary, bytes: PackedByteArray, begin: int, stride: int,
		pose_offset: int, persistent_offset: int, native: bool) -> bool:
	var detail: Dictionary = {}
	for index in _playable:
		var base := begin + index * stride
		var flags := bytes.decode_u16(base)
		if not (flags & 1):
			continue
		var key := _playable[index]
		var source := base + pose_offset
		var position := Vector3(bytes.decode_float(source + 48), bytes.decode_float(source + 52), bytes.decode_float(source + 56))
		var heading := Vector3(bytes.decode_float(source + 32), 0.0, bytes.decode_float(source + 40))
		if not position.is_finite() or not heading.is_finite():
			return false
		entry.visited[key] = true
		if flags & 2:
			entry.completed[key] = true
		if not heading.is_zero_approx():
			entry.poses[key] = Transform3D(Basis.looking_at(heading), position)
		var bits := base + persistent_offset
		var tokens := _token_ids(key, bool(flags & 2), bytes, bits)
		if not tokens.is_empty():
			entry.collected[key] = tokens
		var children := PackedStringArray()
		for child: Dictionary in _babies.get(String(key), []):
			if _bit_cleared(bytes, bits, int(child.pid)):
				children.append(child.id)
		if not children.is_empty():
			entry.children_removed[key] = children
		var gates := _read_data("res://generated/%s/gates.json" % key)
		var memory := PackedInt32Array()
		for pid: Variant in gates.get("memories", {}).values():
			if _bit_cleared(bytes, bits, int(pid)) and int(pid) not in memory:
				memory.append(int(pid))
		if not memory.is_empty():
			entry.hub_memory[key] = memory
		var quest_ids := PackedStringArray()
		for actor: Dictionary in _quest_actors.get(String(key), []):
			if _bit_cleared(bytes, bits, int(actor.pid)):
				quest_ids.append(actor.id)
		if not quest_ids.is_empty():
			entry.spent_quests[key] = quest_ids
		var data := {"flags": flags, "persistent": bytes.slice(bits, bits + 32)}
		data["remaining_tokens"] = int(bytes[base + (3 if native else 2)])
		data["remaining_babies"] = int(bytes[base + (2 if native else 3)])
		data["credited_babies"] = maxi(0, _baby_totals.get(key, 0) - int(data.remaining_babies))
		if native:
			data["timed_results"] = bytes.slice(base + 4, base + 0x1c)
			data["time_ticks"] = bytes.decode_u32(base + 0x1c)
		detail[key] = data
	entry.details["levels"] = detail
	return true


## Return the token IDs for the supplied arguments.
func _token_ids(key: StringName, completed: bool, bytes: PackedByteArray, bits: int) -> PackedStringArray:
	if not _tokens.has(key):
		var path := "res://generated/%s/tokens.json" % key
		_tokens[key] = _read_data(path).get("tokens", [])
	var saved := PackedStringArray()
	for record: Dictionary in _tokens[key]:
		var identifier := int(record.completed_persistent_id if completed else record.persistent_id)
		if _bit_cleared(bytes, bits, identifier):
			saved.append(record.source_id)
	return saved


## Report whether the bit cleared condition is satisfied.
func _bit_cleared(bytes: PackedByteArray, offset: int, identifier: int) -> bool:
	return identifier >= 0 and identifier < 256 \
		and not (bytes.decode_u32(offset + 4 * (identifier >> 5)) & (1 << (identifier & 31)))


## Read the data from the requested path. Return an empty record when the data is unavailable.
func _read_data(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return data if data is Dictionary else {}
