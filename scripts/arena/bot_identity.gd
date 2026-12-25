extends RefCounted
## Host resolves random identities once; clients receive concrete names, characters and stable skin IDs.

const NAMES_PATH := "user://bot_names.txt"
const DEFAULT_NAMES := "res://assets/bot_names.txt"


static func names() -> PackedStringArray:
	var source := FileAccess.get_file_as_string(DEFAULT_NAMES)
	if not FileAccess.file_exists(NAMES_PATH):
		var output := FileAccess.open(NAMES_PATH, FileAccess.WRITE)
		if output != null:
			output.store_string(source)
			output.close()
	else:
		source = FileAccess.get_file_as_string(NAMES_PATH)
	var result := PackedStringArray()
	var used := {}
	for row in source.split("\n"):
		var line := row.strip_edges().left(24)
		if not line.is_empty() and not line.begins_with("#") and not used.has(line.to_lower()):
			result.append(line)
			used[line.to_lower()] = true
	if result.is_empty():
		result.append("Captain Misfire")
	return result


static func random_identity(roster: Dictionary, random: RandomNumberGenerator, excluding := 0) -> Dictionary:
	var used := PackedStringArray()
	for id in roster:
		if id != excluding:
			used.append(String(roster[id].name).to_lower())
	var available := PackedStringArray()
	for candidate in names():
		if not candidate.to_lower() in used:
			available.append(candidate)
	var nickname: String = available[random.randi_range(0, available.size() - 1)] if not available.is_empty() else "Fluff %d" % random.randi_range(100, 999)
	var character := random.randi_range(0, 5)
	var skins := PortAddons.skins_for(character)
	var skin: StringName = skins[random.randi_range(0, skins.size() - 1)].id
	return {"name": nickname, "character": character, "skin": skin}
