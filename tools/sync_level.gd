extends SceneTree
## Apply a three-way refresh of editable APOS placements and SCPT tracks.

const PROJECT_LEVELS := "res://scenes/levels/"
const SOURCE := "res://generated/"
const BASELINES := "res://tools/level_baselines/"
const History := preload("res://tools/level_sync_history.gd")

var _conflicts := PackedStringArray()
var _updated := 0
var _structure_allowed := false
var _resolutions: Dictionary = {}
var _resolved: Dictionary = {}


## Start the level sync command.
func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2 or args[0] not in ["record", "preview", "apply", "undo"]:
		push_error("Usage: --script res://tools/sync_level.gd -- record|preview|apply|undo LEVEL [scene.json] [--structure] [--resolutions=choices.json]")
		quit(2)
		return
	var mode := args[0]
	var key := args[1]
	if key == "--all" and mode == "record" and args.size() == 2:
		var code := 0
		for file in DirAccess.get_files_at(PROJECT_LEVELS):
			if file.ends_with(".tscn"):
				var current := file.get_basename()
				if not FileAccess.file_exists(_baseline_path(current)):
					code = maxi(code, _run(mode, current, SOURCE + current + "/scene.json"))
		quit(code)
		return
	if not key.is_valid_identifier() or (mode in ["record", "undo"] and args.size() != 2):
		push_error("Invalid level or incoming file for this operation.")
		quit(2)
		return
	if mode == "undo":
		var history := History.new(key, PROJECT_LEVELS + key + ".tscn", _baseline_path(key))
		var result := history.acquire()
		if result == OK:
			result = history.undo()
			history.unlock()
		if result == OK:
			print("Restored scene and import baseline for " + key)
		else:
			push_error("Cannot restore " + key + " (" + error_string(result) + ").")
		quit(0 if result == OK else 1)
	else:
		var incoming := ""
		for option in args.slice(2):
			if option == "--structure":
				_structure_allowed = true
			elif option.begins_with("--resolutions="):
				_resolutions = _read(option.trim_prefix("--resolutions="))
				if _resolutions.is_empty():
					push_error("No resolution choices in " + option)
					quit(2)
					return
			elif not option.begins_with("--") and incoming.is_empty():
				incoming = option
			else:
				push_error("Unrecognized argument: " + option)
				quit(2)
				return
		quit(_run(mode, key, incoming if not incoming.is_empty() else SOURCE + key + "/scene.json"))


## Advance the level sync through the current update. Check removed references.
func _run(mode: String, key: String, incoming_path: String) -> int:
	_conflicts.clear()
	_updated = 0
	_resolved.clear()
	var raw := _read(incoming_path)
	if raw.get("format") != "prototype.level.v1" or raw.get("level_key") != key:
		push_error("Invalid source level at " + incoming_path)
		return 1
	var incoming := _normalized(raw)
	if incoming.is_empty():
		return 1
	var scene_path := PROJECT_LEVELS + key + ".tscn"
	var expected := PackedStringArray([FileAccess.get_sha256(scene_path), FileAccess.get_sha256(_baseline_path(key))])
	var packed := ResourceLoader.load(scene_path, "PackedScene") as PackedScene
	if packed == null:
		return 1
	var root := packed.instantiate() as PortLevelEntry
	if root == null:
		push_error("Expected a native campaign level at " + scene_path)
		return 1
	var editor := _snapshot(root)
	if mode == "record":
		var result := _record(key, incoming, editor)
		root.free()
		return result
	var base := _read(_baseline_path(key))
	if base.is_empty() or base.get("format") != 1:
		root.free()
		push_error("Missing or invalid recorded baseline for " + key)
		return 1
	if editor.is_empty():
		root.free()
		return 1
	var merged := _merge_level(base, editor, incoming)
	for path in _resolutions:
		if not _resolved.has(path):
			_conflicts.append("Resolution did not match a conflict at " + str(path))
	_check_removed_references(root, editor.placements, merged)
	if not _conflicts.is_empty():
		root.free()
		for item in _conflicts:
			print("CONFLICT ", item)
		print("%s: %d conflict(s); scene and baseline preserved." % [key, _conflicts.size()])
		return 3
	print("%s: %d source updates, %s." % [key, _updated, mode])
	if mode == "preview":
		root.free()
		return 0
	var result := OK
	if _updated > 0 or not _equal(base, incoming):
		result = _commit_refresh(key, root, merged, incoming, expected)
	root.free()
	if result != OK:
		push_error("Cannot finish refresh: " + error_string(result))
	return 0 if result == OK else 1


## Return the commit refresh for the supplied arguments.
func _commit_refresh(key: String, level: PortLevelEntry, merged: Dictionary,
		incoming: Dictionary, expected: PackedStringArray) -> Error:
	var history := History.new(key, PROJECT_LEVELS + key + ".tscn", _baseline_path(key))
	var result := history.acquire()
	if result != OK:
		return result
	var candidate_scene := ""
	var candidate_baseline := _baseline_path(key) + ".refresh"
	result = _save_baseline(candidate_baseline, incoming)
	if result == OK and _updated > 0:
		_write_to_nodes(level, merged)
		var refreshed := PackedScene.new()
		result = refreshed.pack(level)
		if result == OK:
			candidate_scene = PROJECT_LEVELS + "." + key + ".sync-pending.tscn"
			result = ResourceSaver.save(refreshed, candidate_scene)
	if result == OK:
		result = history.publish(candidate_scene, candidate_baseline, expected)
	if not candidate_scene.is_empty() and FileAccess.file_exists(candidate_scene):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(candidate_scene))
	if FileAccess.file_exists(candidate_baseline):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(candidate_baseline))
	history.unlock()
	return result


## Return the record for the supplied arguments.
func _record(key: String, incoming: Dictionary, editor: Dictionary) -> int:
	if FileAccess.file_exists(_baseline_path(key)):
		push_error("Existing baseline must stay available for three-way refresh.")
		return 1
	for table: String in ["placements", "tracks"]:
		for id: String in incoming[table]:
			if not editor.get(table, {}).has(id):
				push_error("Cannot record %s without its native %s ID %s" % [key, table, id])
				return 1
	if _write_baseline(key, incoming) != OK:
		return 1
	print("Recorded %s (%d placements, %d tracks)" % [key, incoming.placements.size(), incoming.tracks.size()])
	return 0


## Return the normalized for the supplied arguments.
func _normalized(data: Dictionary) -> Dictionary:
	var placements := {}
	var actor_rows: Array = data.get("placements", [])
	for row: Dictionary in actor_rows:
		var id := String(row.id)
		if id.is_empty() or placements.has(id) or row.matrix.size() != 16:
			push_error("Invalid source placement: " + id)
			return {}
		var m: Array = row.matrix
		placements[id] = {
			"kind": int(row.actor_type), "parent": String(row.parent_key) if row.parent_key != null else "",
			"parameters": Array(PackedInt32Array(row.get("parameters", []))),
			"bytes": Array(PackedByteArray(row.get("parameter_bytes", []))),
			"flags": int(row.flags),
			"pose": [m[0], m[1], m[2], m[4], m[5], m[6], m[8], m[9], m[10], m[12], m[13], m[14]],
		}
	var tracks := {}
	for row: Dictionary in data.get("scripts", []):
		var id := String(row.id)
		if id.is_empty() or tracks.has(id):
			push_error("Invalid source script: " + id)
			return {}
		var commands: Array[Dictionary] = []
		for raw: Array in row.commands:
			if raw.size() != 5:
				push_error("Invalid command width in " + id)
				return {}
			var index := int(raw[3])
			commands.append({
				"frame": int(raw[0]), "message": int(raw[1]), "argument": int(raw[2]),
				"target_index": index, "selector": int(raw[4]),
				"target": String(actor_rows[index].id) if index >= 0 and index < actor_rows.size() else "",
			})
		tracks[id] = {"last_frame": int(row.last_frame), "commands": commands}
	return {"format": 1, "placements": placements, "tracks": tracks}


## Capture the current state for the receiving system.
func _snapshot(level: PortLevelEntry) -> Dictionary:
	var placements := {}
	for node in level.get_node("Placements").get_children():
		var actor := node as PortPlacement
		if actor == null:
			continue
		var id := String(actor.source_id)
		if id.is_empty() or placements.has(id):
			push_error("Duplicate or empty placement ID in editor scene: " + id)
			return {}
		var t := actor.transform
		placements[id] = {
			"kind": actor.actor_type, "parent": String(actor.parent_id),
			"parameters": Array(actor.parameters), "bytes": Array(actor.parameter_bytes),
			"flags": actor.flags,
			"pose": [t.basis.x.x, t.basis.x.y, t.basis.x.z, t.basis.y.x, t.basis.y.y, t.basis.y.z,
				t.basis.z.x, t.basis.z.y, t.basis.z.z, t.origin.x, t.origin.y, t.origin.z],
		}
	var tracks := {}
	for track in level.script_tracks:
		if track == null or track.source_id.is_empty() or tracks.has(String(track.source_id)):
			push_error("Duplicate, empty or invalid script ID in editor scene.")
			return {}
		var commands: Array[Dictionary] = []
		for command in track.commands:
			if command == null:
				push_error("Invalid command in " + String(track.source_id))
				return {}
			commands.append({
				"frame": command.frame, "message": command.message, "argument": command.argument,
				"target_index": command.target_index, "selector": command.selector,
				"target": String(command.target_id),
			})
		tracks[String(track.source_id)] = {"last_frame": track.last_frame, "commands": commands}
	return {"format": 1, "placements": placements, "tracks": tracks}


## Merge level.
func _merge_level(base: Dictionary, editor: Dictionary, incoming: Dictionary) -> Dictionary:
	var merged := editor.duplicate(true)
	for table: String in ["placements", "tracks"]:
		var base_rows: Dictionary = base[table]
		var incoming_rows: Dictionary = incoming[table]
		var current_rows: Dictionary = editor[table]
		if not _same_source_ids(base_rows, incoming_rows):
			_review_structure(table, base_rows, current_rows, incoming_rows, merged[table])
		for id: String in base_rows:
			if not incoming_rows.has(id):
				continue
			var old: Dictionary = base_rows[id]
			var new: Dictionary = incoming_rows[id]
			if table == "placements" and int(old.kind) != int(new.kind):
				_conflicts.append("placement " + id + " changed actor type. Verify source ID identity.")
				continue
			if _equal(old, new):
				continue
			if not editor[table].has(id):
				_conflicts.append(table + "/" + id + " removed locally and modified by source.")
				continue
			var current: Dictionary = editor[table][id]
			merged[table][id] = _merge_row(old, current, new, table + "/" + id)
	return merged


## Perform the review structure step for the level sync.
func _review_structure(table: String, base: Dictionary, editor: Dictionary, incoming: Dictionary,
		merged: Dictionary) -> void:
	for id in incoming:
		if not base.has(id):
			print("ADD %s/%s" % [table, id])
	for id in base:
		if not incoming.has(id):
			print("REMOVE %s/%s" % [table, id])
	var prefix := "apos_" if table == "placements" else "scpt_"
	if not _structure_allowed or not _is_contiguous(base, prefix) or not _is_contiguous(incoming, prefix):
		_conflicts.append(table + " source IDs changed. Review correspondence before using --structure.")
		return
	if table == "tracks":
		for id in editor:
			if not base.has(id):
				_conflicts.append("Resolve local track indices before adding or removing source scripts.")
				return
	for id in incoming:
		if base.has(id):
			continue
		if editor.has(id) and not _equal(editor[id], incoming[id]):
			_conflicts.append("%s/%s is already used by a local record." % [table, id])
			continue
		merged[id] = incoming[id]
		_updated += int(not editor.has(id))
	for id in base:
		if not incoming.has(id) and editor.has(id):
			if not _equal(base[id], editor[id]):
				_conflicts.append("%s/%s was changed locally and deleted by the source." % [table, id])
				continue
			merged.erase(id)
			_updated += 1


## Return whether the level sync is contiguous.
func _is_contiguous(rows: Dictionary, prefix: String) -> bool:
	for index in rows.size():
		if not rows.has("%s%04d" % [prefix, index]):
			return false
	return true


## Check removed references.
func _check_removed_references(level: PortLevelEntry, before: Dictionary, merged: Dictionary) -> void:
	var deleted := {}
	for id in before:
		if not merged.placements.has(id):
			deleted[id] = true
	if deleted.is_empty():
		return
	for id in merged.placements:
		if deleted.has(merged.placements[id].parent):
			_conflicts.append("placements/%s still uses the parent %s." % [id, merged.placements[id].parent])
	for id in merged.tracks:
		for values: Dictionary in merged.tracks[id].commands:
			if deleted.has(values.target):
				_conflicts.append("tracks/%s still sends to %s." % [id, values.target])
	var references := [&"source_id", &"placement_id", &"parent_id", &"source_parent_id", &"follow_parent_id"]
	var placements := level.get_node("Placements")
	for node in level.find_children("*", "Node", true, false):
		if node.get_parent() == placements:
			continue
		for property: Dictionary in node.get_property_list():
			var field: StringName = property.name
			if field in references and deleted.has(str(node.get(field))):
				_conflicts.append("%s still uses %s at %s." % [level.get_path_to(node), node.get(field), field])


## Merge row.
func _merge_row(base: Dictionary, editor: Dictionary, incoming: Dictionary, path: String) -> Dictionary:
	var merged := editor.duplicate()
	for field: String in base:
		var key := path + "/" + field
		if field == "commands":
			merged[field] = _merge_commands(base[field], editor[field], incoming[field], key)
		else:
			merged[field] = _merge_value(base[field], editor[field], incoming[field], key)
	return merged


## Merge commands. Update target and target index.
func _merge_commands(base: Array, editor: Array, incoming: Array, path: String) -> Variant:
	if _equal(base, editor) or _equal(base, incoming) or _equal(editor, incoming):
		return _merge_value(base, editor, incoming, path)
	if not _matches_command_order(base, editor) or not _matches_command_order(base, incoming):
		return _merge_value(base, editor, incoming, path)
	var merged: Array[Dictionary] = []
	for index in base.size():
		var b: Dictionary = base[index]
		var e: Dictionary = editor[index]
		var n: Dictionary = incoming[index]
		var key := path + "/" + str(index)
		var command := {}
		# The stable target ID and its old native index are one reference.
		var target: Array = _merge_value([b.target, b.target_index], [e.target, e.target_index],
			[n.target, n.target_index], key + "/target")
		command.target = target[0]
		command.target_index = target[1]
		for field: String in ["frame", "message", "argument", "selector"]:
			command[field] = _merge_value(b[field], e[field], n[field], key + "/" + field)
		merged.append(command)
	return merged


## Test the matches command order condition for the supplied state.
func _matches_command_order(base: Array, other: Array) -> bool:
	if base.size() != other.size():
		return false
	# Commands use source order rather than independent file IDs. Changed order anchors
	# require an explicit choice whenever both sides also changed the track.
	for index in base.size():
		if int(base[index].frame) != int(other[index].frame) or int(base[index].message) != int(other[index].message):
			return false
	return true


## Test the same source IDs condition for the supplied state.
func _same_source_ids(base: Dictionary, incoming: Dictionary) -> bool:
	var old_ids := base.keys()
	var new_ids := incoming.keys()
	old_ids.sort()
	new_ids.sort()
	return old_ids == new_ids


## Merge value.
func _merge_value(base: Variant, editor: Variant, incoming: Variant, path: String) -> Variant:
	if _equal(editor, incoming) or _equal(base, incoming):
		return editor
	if _equal(base, editor):
		_updated += 1
		return incoming
	if _resolutions.get(path) in ["editor", "source"]:
		_resolved[path] = true
		if _resolutions[path] == "source":
			_updated += 1
			return incoming
		return editor
	_conflicts.append(path + " was edited in both versions.")
	return editor


## Test the equal condition for the supplied state.
func _equal(a: Variant, b: Variant) -> bool:
	if a is Dictionary and b is Dictionary:
		if a.size() != b.size():
			return false
		for key: Variant in a:
			if not b.has(key) or not _equal(a[key], b[key]):
				return false
		return true
	if a is Array and b is Array:
		if a.size() != b.size():
			return false
		for index in a.size():
			if not _equal(a[index], b[index]):
				return false
		return true
	if (a is float or a is int) and (b is float or b is int):
		# TSCN transforms are stored as float32 and JSON parses numbers as doubles.
		return absf(float(a) - float(b)) <= maxf(1.0, absf(float(b))) * 0.000001 \
			if a is float and b is float else float(a) == float(b)
	return a == b


## Write the to nodes. Update name, source ID, and owner.
func _write_to_nodes(level: PortLevelEntry, merged: Dictionary) -> void:
	var current := _snapshot(level)
	var layer := level.get_node("Placements")
	var existing := {}
	for node in layer.get_children():
		var actor := node as PortPlacement
		if actor == null:
			continue
		var id := String(actor.source_id)
		if not merged.placements.has(id):
			actor.free()
		else:
			existing[id] = actor
	for id in merged.placements:
		var actor := existing.get(id) as PortPlacement
		var row: Dictionary = merged.placements[id]
		if actor == null:
			actor = PortPlacement.new()
			actor.name = "Placement_%s" % id
			actor.source_id = StringName(id)
			layer.add_child(actor)
			actor.owner = level
		var m: Array = row.pose
		actor.transform = Transform3D(Vector3(m[0], m[1], m[2]), Vector3(m[3], m[4], m[5]),
			Vector3(m[6], m[7], m[8]), Vector3(m[9], m[10], m[11]))
		actor.actor_type = row.kind
		actor.parent_id = StringName(row.parent)
		actor.parameters = PackedInt32Array(row.parameters)
		actor.parameter_bytes = PackedByteArray(row.bytes)
		actor.flags = row.flags
	# Reconstruct only resources whose merged values changed. Preserve authored resource
	# paths, custom properties and local-only tracks on all untouched resources.
	var written: Array[PortScriptTrack] = []
	for old in level.script_tracks:
		var id := String(old.source_id)
		if not merged.tracks.has(id):
			continue
		var row: Dictionary = merged.tracks[id]
		if _equal(current.tracks[id], row):
			written.append(old)
			continue
		var edited := old.duplicate() as PortScriptTrack
		edited.last_frame = row.last_frame
		if not _equal(current.tracks[id].commands, row.commands):
			edited.commands = _make_commands(row.commands)
		written.append(edited)
	var added: Array = merged.tracks.keys()
	added.sort()
	for id in added:
		if current.tracks.has(id):
			continue
		var track := PortScriptTrack.new()
		track.source_id = StringName(id)
		track.last_frame = merged.tracks[id].last_frame
		track.commands = _make_commands(merged.tracks[id].commands)
		written.append(track)
	level.script_tracks = written


## Make commands. Update frame, message, and argument.
func _make_commands(rows: Array) -> Array[PortScriptCommand]:
	var commands: Array[PortScriptCommand] = []
	for values: Dictionary in rows:
		var command := PortScriptCommand.new()
		command.frame = values.frame
		command.message = values.message
		command.argument = values.argument
		command.target_index = values.target_index
		command.target_id = StringName(values.target)
		command.selector = values.selector
		commands.append(command)
	return commands


## Read the path from the requested path. Return an empty record when the data is unavailable.
func _read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return data if data is Dictionary else {}


## Return the result of [code]BASELINES + key + ".json"[/code].
func _baseline_path(key: String) -> String:
	return BASELINES + key + ".json"


## Write the baseline. Return the reported error code.
func _write_baseline(key: String, values: Dictionary) -> Error:
	var result := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(BASELINES))
	if result != OK:
		return result
	var path := _baseline_path(key)
	var pending := path + ".tmp"
	result = _save_baseline(pending, values)
	return _publish(pending, path) if result == OK else result


## Save baseline. Return the reported error code.
func _save_baseline(path: String, values: Dictionary) -> Error:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(values, "", true, true) + "\n")
	var result := file.get_error()
	file.close()
	return result


## Publish the level sync.
func _publish(pending: String, destination: String) -> Error:
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(pending), ProjectSettings.globalize_path(destination))
