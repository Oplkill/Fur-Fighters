extends RefCounted
## Original arenas keep their scenes. Addons are bounded JSON data, never scripts/scenes.

const AddonMap := preload("res://scripts/arena/addon_arena.gd")
const MAPS := "res://scenes/arenas/"
const MAX_FILE := 2 * 1024 * 1024
static var _addons: Dictionary = {}
static var _loaded := false
static var errors: PackedStringArray = []


static func refresh(extra_roots: PackedStringArray = []) -> void:
	_addons.clear()
	errors.clear()
	_loaded = true
	var roots := PackedStringArray(["user://addons/levels"])
	if not OS.has_feature("editor") and not OS.has_feature("web"):
		roots.append(OS.get_executable_path().get_base_dir().path_join("addons/levels"))
	roots.append("res://addons/levels")
	roots.append_array(extra_roots)
	for root in roots:
		if not DirAccess.dir_exists_absolute(root):
			continue
		var directories := DirAccess.get_directories_at(root)
		directories.sort()
		for folder in directories:
			if _addons.size() >= 128:
				break
			var path := root.path_join(folder)
			var entry := _read_addon(path)
			if entry.is_empty():
				errors.append(path)
				continue
			if not _addons.has(entry.id):
				_addons[entry.id] = entry


static func _ensure() -> void:
	if not _loaded:
		refresh()


static func _json(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > MAX_FILE:
		return {}
	var value: Variant = JSON.parse_string(file.get_as_text())
	return value if value is Dictionary else {}


static func _vector(value: Variant, positive := false) -> bool:
	if not value is Array or value.size() != 3:
		return false
	for number in value:
		if not (number is int or number is float) or not is_finite(float(number)) \
				or absf(float(number)) > 4096 or (positive and float(number) <= 0):
			return false
	return true


static func _read_addon(path: String) -> Dictionary:
	# Fixed filenames deliberately exclude traversal, external URIs and ResourceLoader scripts.
	var manifest := _json(path.path_join("level.json"))
	var geometry := _json(path.path_join("geometry.json"))
	var gameplay := _json(path.path_join("gameplay.json"))
	var id := String(manifest.get("id", ""))
	if manifest.get("format") != "fur.level.v1" or not id.begins_with("addon_") \
			or not id.is_valid_identifier() or id.to_utf8_buffer().size() != id.length() or id.length() > 32 \
			or String(manifest.get("title", "")).is_empty() \
			or geometry.get("format") != "fur.geometry.v1" or gameplay.get("format") != "fur.gameplay.v1":
		return {}
	for field in ["title", "title_ru", "author", "version"]:
		var text: Variant = manifest.get(field, "")
		if not text is String or text.length() > 80 or "\n" in text or "\r" in text:
			return {}
	var palette: Variant = geometry.get("palette", {})
	var parts: Variant = geometry.get("parts", [])
	var spawns: Variant = gameplay.get("spawns", [])
	var pickups: Variant = gameplay.get("pickups", [])
	if not palette is Dictionary or palette.is_empty() or palette.size() > 64 \
			or not parts is Array or parts.is_empty() or parts.size() > 3500 \
			or not spawns is Array or spawns.size() < 2 or spawns.size() > 128 \
			or not pickups is Array or pickups.size() > 256:
		return {}
	for color in palette.values():
		if not color is String or not Color.html_is_valid(color):
			return {}
	var light_count := 0
	var expanded_parts := 0
	for part in parts:
		if not part is Dictionary or not _vector(part.get("at")) \
				or not palette.has(part.get("material", "")) \
				or part.get("kind") not in ["box", "cylinder", "sphere", "stairs", "label", "light"]:
			return {}
		if part.has("rotation") and not _vector(part.rotation):
			return {}
		if part.kind == "light":
			light_count += 1
			for field in ["range", "energy"]:
				if not (part.get(field, 1) is int or part.get(field, 1) is float) \
						or not is_finite(float(part.get(field, 1))):
					return {}
			if light_count > 16 or float(part.get("range", 12)) <= 0 or float(part.get("range", 12)) > 64 \
					or float(part.get("energy", 1)) < 0 or float(part.get("energy", 1)) > 4:
				return {}
		elif part.kind == "label":
			if not part.get("text") is String or part.text.length() > 80:
				return {}
		elif not _vector(part.get("size"), true):
			return {}
		if part.kind == "stairs" and (part.size[1] > 16 or part.size[2] > 128):
			return {}
		expanded_parts += ceili(float(part.size[1]) / 0.28) if part.kind == "stairs" else 1
		if expanded_parts > 6000:
			return {}
	for spawn in spawns:
		if not spawn is Dictionary or not _vector(spawn.get("at")) \
				or not (spawn.get("yaw", 0) is int or spawn.get("yaw", 0) is float) \
				or not is_finite(float(spawn.get("yaw", 0))):
			return {}
	for pickup in pickups:
		if not pickup is Dictionary or not _vector(pickup.get("at")) \
				or not (pickup.get("type") is int or pickup.get("type") is float) \
				or float(pickup.type) != floorf(float(pickup.type)) or pickup.type < 1 or pickup.type > 35:
			return {}
	var bases: Variant = gameplay.get("bases", [])
	if not bases is Array or bases.size() != 2 or not _vector(bases[0]) or not _vector(bases[1]):
		return {}
	var kill_y: Variant = gameplay.get("kill_y", -32)
	if not (kill_y is int or kill_y is float) or not is_finite(float(kill_y)) or absf(float(kill_y)) > 4096:
		return {}
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	for name_id in ["level.json", "geometry.json", "gameplay.json"]:
		digest.update(FileAccess.get_file_as_bytes(path.path_join(name_id)))
	return {"id": StringName(id), "manifest": manifest, "geometry": geometry, "gameplay": gameplay,
		"fingerprint": digest.finish().hex_encode(), "directory": path}


static func available(key: StringName) -> bool:
	_ensure()
	return _addons.has(key) or (String(key).is_valid_identifier() \
		and ResourceLoader.exists(MAPS + String(key) + ".tscn", "PackedScene"))


static func instantiate(key: StringName, include_equipment := true) -> PortArenaMap:
	_ensure()
	if _addons.has(key):
		return AddonMap.create(_addons[key], include_equipment)
	var path := MAPS + String(key) + ".tscn"
	return (load(path) as PackedScene).instantiate() as PortArenaMap if available(key) else null


static func entries() -> Array[Dictionary]:
	_ensure()
	var result: Array[Dictionary] = []
	var navigation := _json("res://generated/navigation.json")
	for key in navigation.get("levels", {}):
		var record: Dictionary = navigation.levels[key]
		if record.scene_mode == "DMATCH" and ResourceLoader.exists(MAPS + key + ".tscn"):
			result.append({"id": StringName(key), "title": str(record.settings.get("title", key))})
	for entry in _addons.values():
		var title: String = entry.manifest.title
		if TranslationServer.get_locale().begins_with("ru"):
			title = entry.manifest.get("title_ru", title)
		result.append({"id": entry.id, "title": title + " · Addon"})
	return result


static func fingerprints() -> Dictionary:
	_ensure()
	var result := {}
	for id in _addons:
		result[id] = _addons[id].fingerprint
	return result


static func fingerprint(key: StringName) -> String:
	_ensure()
	return _addons.get(key, {}).get("fingerprint", "")
