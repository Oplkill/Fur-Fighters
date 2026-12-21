extends RefCounted
## Keep the scene and import baseline recoverable as one local editing operation.

const ROOT := "res://tools/level_baselines/.history/"
const META := "transaction.json"
const FILES := ["scene.tscn", "baseline.json"]

var _key: String
var _directory: String
var _lock: String
var _scene_path: String
var _baseline_path: String


## Initialize the level sync history from the map key, the supplied scene path, and the
## supplied baseline path.
func _init(key: String, scene_path: String, baseline_path: String) -> void:
	_key = key
	_directory = ROOT + key + "/"
	_lock = _directory + "lock/"
	_scene_path = scene_path
	_baseline_path = baseline_path


## Return [code]ERR_BUSY[/code] when [code]not owner.is_valid_int() or
## OS.is_process_running(owner.to_int())[/code].
func acquire() -> Error:
	var result := DirAccess.make_dir_recursive_absolute(_absolute(_directory))
	if result != OK:
		return result
	result = DirAccess.make_dir_absolute(_absolute(_lock))
	if result == ERR_ALREADY_EXISTS:
		var owner := FileAccess.get_file_as_string(_lock + "process").strip_edges()
		if not owner.is_valid_int() or OS.is_process_running(owner.to_int()):
			return ERR_BUSY
		unlock()
		result = DirAccess.make_dir_absolute(_absolute(_lock))
	if result != OK:
		return result
	var file := FileAccess.open(_lock + "process", FileAccess.WRITE)
	if file == null:
		result = FileAccess.get_open_error()
		unlock()
		return result
	file.store_string(str(OS.get_process_id()))
	file.close()
	return OK


## Perform the unlock step for the level sync history.
func unlock() -> void:
	DirAccess.remove_absolute(_absolute(_lock + "process"))
	DirAccess.remove_absolute(_absolute(_lock.trim_suffix("/")))


## Publish the level sync history.
func publish(next_scene: String, next_baseline: String, expected: PackedStringArray) -> Error:
	var active := _latest()
	if not active.is_empty() and active.data.get("state", "") == "prepared":
		push_error("An interrupted refresh is present. Use undo for " + _key + " before applying another.")
		return ERR_BUSY
	if _fingerprints() != expected:
		return ERR_BUSY
	var moment := "%020d" % int(Time.get_unix_time_from_system() * 1000000.0)
	var folder := _directory + moment + "/"
	var result := DirAccess.make_dir_absolute(_absolute(folder.trim_suffix("/")))
	if result != OK:
		return result
	var destinations := [_scene_path, _baseline_path]
	for i in FILES.size():
		result = DirAccess.copy_absolute(_absolute(destinations[i]), _absolute(folder + FILES[i]))
		if result != OK:
			return result
	var final := [FileAccess.get_sha256(next_scene) if not next_scene.is_empty() else expected[0],
		FileAccess.get_sha256(next_baseline)]
	var data := {"state": "prepared", "before": Array(expected), "after": final}
	result = _write_meta(folder, data)
	if result != OK:
		return result
	if _fingerprints() != expected:
		data.state = "abandoned"
		_write_meta(folder, data)
		return ERR_BUSY
	if not next_scene.is_empty():
		result = _replace(next_scene, _scene_path)
	if result == OK:
		result = _replace(next_baseline, _baseline_path)
	if result != OK:
		var rollback := _restore(folder, data)
		if rollback != OK:
			push_error("Refresh interrupted. Use undo for " + _key + " to restore the scene and baseline.")
		return result
	data.state = "applied"
	return _write_meta(folder, data)


## Return [code]ERR_DOES_NOT_EXIST[/code] when [code]transaction.is_empty()[/code].
func undo() -> Error:
	var transaction := _latest()
	if transaction.is_empty():
		return ERR_DOES_NOT_EXIST
	return _restore(transaction.folder, transaction.data)


## Restore the supplied folder for the level sync history.
func _restore(folder: String, data: Dictionary) -> Error:
	var current := _fingerprints()
	var destinations := [_scene_path, _baseline_path]
	var prepared: bool = data.state == "prepared"
	for i in FILES.size():
		if current[i] != data.after[i] and (not prepared or current[i] != data.before[i]):
			push_error("Preserved later edit at " + destinations[i])
			return ERR_BUSY
		if FileAccess.get_sha256(folder + FILES[i]) != data.before[i]:
			return ERR_FILE_CORRUPT
	# Record recovery intent before either replacement so another undo can finish it.
	data.state = "prepared"
	var result := _write_meta(folder, data)
	if result != OK:
		return result
	for i in FILES.size():
		if current[i] == data.before[i]:
			continue
		var pending: String = destinations[i] + ".restore"
		result = DirAccess.copy_absolute(_absolute(folder + FILES[i]), _absolute(pending))
		if result == OK:
			result = _replace(pending, destinations[i])
		if result != OK:
			return result
	data.state = "undone"
	return _write_meta(folder, data)


## Return the latest from the current state.
func _latest() -> Dictionary:
	var directories := DirAccess.get_directories_at(_directory)
	directories.sort()
	directories.reverse()
	for directory in directories:
		if directory == "lock":
			continue
		var folder := _directory + directory + "/"
		if not FileAccess.file_exists(folder + META):
			continue
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder + META))
		if data is Dictionary and data.get("state") in ["prepared", "applied"]:
			return {"folder": folder, "data": data}
	return {}


## Write the meta. Return the reported error code.
func _write_meta(folder: String, data: Dictionary) -> Error:
	var pending := folder + META + ".tmp"
	var file := FileAccess.open(pending, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(data) + "\n")
	var result := file.get_error()
	file.close()
	return _replace(pending, folder + META) if result == OK else result


## Return the fingerprints from the current state.
func _fingerprints() -> PackedStringArray:
	return PackedStringArray([FileAccess.get_sha256(_scene_path), FileAccess.get_sha256(_baseline_path)])


## Return the replace for the supplied arguments.
func _replace(from: String, to: String) -> Error:
	return DirAccess.rename_absolute(_absolute(from), _absolute(to))


## Return the absolute for the supplied arguments.
func _absolute(path: String) -> String:
	return ProjectSettings.globalize_path(path)
