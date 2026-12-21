class_name PortProgress
extends RefCounted
## Campaign save model. Stores counters and authored IDs alongside checkpoint and inventory data.

const PATH := "user://campaign.cfg"
const DEBUG_DIRECTORY := "user://debug/"
const FORMAT := 1

var level: StringName
var visited: Dictionary[StringName, bool] = {}
var completed: Dictionary[StringName, bool] = {}
var time_records: Dictionary[StringName, Array] = {}
var time_medals: Dictionary[StringName, int] = {}
var return_poses: Dictionary[StringName, Transform3D] = {}
## Last completed character change per map, identified by its editable sphere.
var changer_checkpoints: Dictionary[StringName, Dictionary] = {}
var collected: Dictionary[StringName, PackedStringArray] = {}
var rescued: Dictionary[StringName, PackedStringArray] = {}
var children_removed: Dictionary[StringName, PackedStringArray] = {}
var hub_memory: Dictionary[StringName, PackedInt32Array] = {}
var quest_items: Dictionary[int, int] = {}
var spent_quests: Dictionary[StringName, PackedStringArray] = {}
var homew_intro_seen := false
var pending: Array[Dictionary] = []
var inventory: Dictionary = {}
var health := 100
var character_index := PortCharacterProfile.Character.ROOFUS
var character_variant := PortCharacterProfile.ModelVariant.STANDARD
var character_health := PackedInt32Array([100, 100, 100, 100, 100, 100])
var checkpoint_pose := Transform3D.IDENTITY
var has_checkpoint_pose := false
## Only used while returning from a cinematic preview in this live session.
var resume_pose := Transform3D.IDENTITY
var has_resume_pose := false
var elapsed_seconds := 0.0
var time_attack_ticks := -1
var powerups := Vector3i.ZERO
var imported_fields: Dictionary = {}
var _path: String
var _saved_text := ""


## Use the requested slot path for subsequent reads and writes.
func _init(profile_path: String = PATH) -> void:
	_path = profile_path


## Return the path of the slot owned by this progress model.
func profile_path() -> String:
	return _path


## Count all collected pyramids, including the offset carried by an imported profile.
func lifetime_tokens() -> int:
	return _total(collected) + int(imported_fields.get("token_offset", 0))


## Count all rescues, including the offset carried by an imported profile.
func lifetime_rescues() -> int:
	return _total(rescued) + int(imported_fields.get("rescue_offset", 0))


## Count rescues credited to this map, including imported credit.
func level_rescues(key: StringName) -> int:
	var records: Dictionary = imported_fields.get("levels", {})
	return rescued.get(key, PackedStringArray()).size() + int(records.get(key, {}).get("credited_babies", 0))


## Return the retained import metadata for a map, or an empty record.
func imported_level(key: StringName) -> Dictionary:
	var levels: Dictionary = imported_fields.get("levels", {})
	return levels.get(key, {})


## Sum the number of recorded stable IDs across all map entries.
func _total(records: Dictionary) -> int:
	var result := 0
	for values: PackedStringArray in records.values():
		result += values.size()
	return result


## Read the saved slot and validate its format, character roster and checkpoint data.
func load_profile() -> Error:
	var data := ConfigFile.new()
	var result := data.load(_path)
	if result != OK:
		return result
	if data.get_value("campaign", "format", 0) != FORMAT:
		return ERR_FILE_UNRECOGNIZED
	level = StringName(str(data.get_value("campaign", "level", "")))
	visited.assign(data.get_value("campaign", "visited", {}))
	completed.assign(data.get_value("campaign", "completed", {}))
	time_records.assign(data.get_value("campaign", "time_records", {}))
	time_medals.assign(data.get_value("campaign", "time_medals", {}))
	return_poses.assign(data.get_value("campaign", "return_poses", {}))
	changer_checkpoints.clear()
	var saved_changers: Variant = data.get_value("campaign", "changer_checkpoints", {})
	if saved_changers is Dictionary:
		for key in saved_changers:
			var record: Variant = saved_changers[key]
			if record is Dictionary and record.get("pose") is Transform3D and record.pose.is_finite() \
					and record.get("source_id") is StringName:
				changer_checkpoints[StringName(str(key))] = record
	collected.assign(data.get_value("campaign", "collected", {}))
	rescued.assign(data.get_value("campaign", "rescued", {}))
	children_removed.assign(data.get_value("campaign", "children_removed", {}))
	hub_memory.assign(data.get_value("campaign", "hub_memory", {}))
	quest_items.assign(data.get_value("campaign", "quest_items", {}))
	spent_quests.assign(data.get_value("campaign", "spent_quests", {}))
	pending.assign(data.get_value("campaign", "pending", []))
	homew_intro_seen = bool(data.get_value("campaign", "homew_intro_seen", false))
	var saved_inventory: Variant = data.get_value("player", "inventory", {})
	if not saved_inventory is Dictionary:
		return ERR_FILE_CORRUPT
	inventory = saved_inventory
	health = int(data.get_value("player", "health", 100))
	var saved_character := int(data.get_value("player", "character_index", 0))
	var saved_variant := int(data.get_value("player", "character_variant", 0))
	if saved_variant not in PortCharacterProfile.ModelVariant.values():
		return ERR_FILE_CORRUPT
	var roster: Variant = data.get_value("player", "character_health", character_health)
	if saved_character not in PortCharacterProfile.Character.values() \
			or not roster is PackedInt32Array or roster.size() != PortCharacterProfile.Character.size():
		return ERR_FILE_CORRUPT
	character_index = saved_character as PortCharacterProfile.Character
	character_variant = saved_variant as PortCharacterProfile.ModelVariant
	character_health = roster
	var saved_pose: Variant = data.get_value("player", "checkpoint") if data.has_section_key("player", "checkpoint") else null
	has_checkpoint_pose = saved_pose is Transform3D and saved_pose.is_finite()
	if has_checkpoint_pose:
		checkpoint_pose = saved_pose
	has_resume_pose = false
	elapsed_seconds = maxf(0.0, float(data.get_value("campaign", "elapsed_seconds", 0.0)))
	time_attack_ticks = maxi(-1, int(data.get_value("campaign", "time_attack_ticks", -1)))
	var saved_powerups: Variant = data.get_value("player", "powerups", Vector3i.ZERO)
	powerups = saved_powerups.max(Vector3i.ZERO) if saved_powerups is Vector3i else Vector3i.ZERO
	var previous_import: Variant = data.get_value("import", "fields", {})
	if previous_import is Dictionary:
		imported_fields = previous_import
	_saved_text = data.encode_to_text()
	return OK


## Serialize the slot and replace it through a temporary file. Skip the write when the existing data
## is unchanged.
func save_profile() -> Error:
	var data := ConfigFile.new()
	data.set_value("campaign", "format", FORMAT)
	data.set_value("campaign", "level", String(level))
	data.set_value("campaign", "visited", visited)
	data.set_value("campaign", "completed", completed)
	data.set_value("campaign", "time_records", time_records)
	data.set_value("campaign", "time_medals", time_medals)
	data.set_value("campaign", "return_poses", return_poses)
	data.set_value("campaign", "changer_checkpoints", changer_checkpoints)
	data.set_value("campaign", "collected", collected)
	data.set_value("campaign", "rescued", rescued)
	data.set_value("campaign", "children_removed", children_removed)
	data.set_value("campaign", "hub_memory", hub_memory)
	data.set_value("campaign", "quest_items", quest_items)
	data.set_value("campaign", "spent_quests", spent_quests)
	data.set_value("campaign", "pending", pending)
	data.set_value("campaign", "homew_intro_seen", homew_intro_seen)
	data.set_value("campaign", "elapsed_seconds", elapsed_seconds)
	data.set_value("campaign", "time_attack_ticks", time_attack_ticks)
	data.set_value("player", "inventory", inventory)
	data.set_value("player", "health", health)
	data.set_value("player", "character_index", character_index)
	data.set_value("player", "character_variant", character_variant)
	data.set_value("player", "character_health", character_health)
	data.set_value("player", "powerups", powerups)
	if has_checkpoint_pose:
		data.set_value("player", "checkpoint", checkpoint_pose)
	if not imported_fields.is_empty():
		data.set_value("import", "fields", imported_fields)
	var text := data.encode_to_text()
	if text == _saved_text and FileAccess.file_exists(_path):
		return OK
	var directory := ProjectSettings.globalize_path(_path.get_base_dir())
	var directory_error := DirAccess.make_dir_recursive_absolute(directory)
	if directory_error != OK:
		return directory_error
	var temp := "%s.%d.tmp" % [_path, OS.get_process_id()]
	var error := data.save(temp)
	if error != OK:
		return error
	error = DirAccess.rename_absolute(ProjectSettings.globalize_path(temp), ProjectSettings.globalize_path(_path))
	if error == OK:
		_saved_text = text
	return error
