extends RefCounted
## PC shared unlock bits. Kept separately from active modifiers and campaign slots.

const PATH := "user://bonus.cfg"
const SELECTORS := [
	0x000001, 0x000002, 0x000008, 0x000010, 0x000004, 0x000020, 0x000040, 0x000080,
	0x000100, 0x000200, 0x000400, 0x000800, 0x001000, 0x002000, 0x004000, 0x008000,
	0x400000,
]
const WORD_MASK := 0xffffffff


## Read the path from the requested path.
static func read(path := PATH) -> int:
	var file := ConfigFile.new()
	return _bits(file) if file.load(path) == OK else 0


## Test the unlock condition for the supplied state.
static func unlock(selector: int, path := PATH) -> bool:
	if selector < 0 or selector >= SELECTORS.size():
		return false
	var file := ConfigFile.new()
	var status := file.load(path)
	if status != OK and status != ERR_FILE_NOT_FOUND:
		push_warning("Could not read bonus records: %s." % error_string(status))
		return false
	var bit := int(SELECTORS[selector])
	var existing := _bits(file)
	if existing & bit:
		return false
	status = _write(file, path, existing | bit)
	if status != OK:
		push_warning("Could not write bonus records: %s." % error_string(status))
	return status == OK


## Return the merge for the supplied arguments.
static func merge(imported: int, path := PATH) -> Error:
	if imported & WORD_MASK == 0:
		return OK
	var file := ConfigFile.new()
	var status := file.load(path)
	if status != OK and status != ERR_FILE_NOT_FOUND:
		return status
	var existing := _bits(file)
	var combined := existing | (imported & WORD_MASK)
	return OK if combined == existing else _write(file, path, combined)


## Return the bits for the supplied arguments.
static func _bits(file: ConfigFile) -> int:
	return int(file.get_value("bonus", "unlocked", 0)) & WORD_MASK


## Write the supplied file to its destination.
static func _write(file: ConfigFile, path: String, bits: int) -> Error:
	file.set_value("bonus", "unlocked", bits)
	var pending := path + ".pending"
	var status := file.save(pending)
	if status != OK:
		return status
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(pending), ProjectSettings.globalize_path(path))
