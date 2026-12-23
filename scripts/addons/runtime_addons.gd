class_name PortAddons
extends RefCounted
## Runtime catalog for data-only weapon and character-skin addons.

const WEAPON_BALANCE := "res://addons/zarr_wep_balance/settings.txt"
const SKIN_DIRECTORY := "res://addons/skins/"
const PROFILES := "res://generated/characters/profiles/"
const DEFAULT_SKIN := &""
const TEMPLE_SKIN := &"variant_1"
const SPACE_SKIN := &"variant_3"
const PREFIXES := {
	"roofus_": 0, "cat_": 1, "juliette_": 1, "bungalow_": 2,
	"tweak_": 3, "tweek_": 3, "rico_": 4, "rico1_": 4, "chang_": 5,
}
const WEAPON_FIELDS := {
	"Pistol Shot Time": [1, "cooldown_ticks", 1.0], "Pistol Damage": [1, "damage", 1.0],
	"Pistol Spread": [1, "spread", 0.01], "MachGun Shot Time": [2, "cooldown_ticks", 1.0],
	"MachGun Damage": [2, "damage", 1.0], "MachGun Spread": [2, "spread", 0.01],
	"Heavy MachGun Shot Time": [3, "cooldown_ticks", 1.0], "Heavy MachGun Damage": [3, "damage", 1.0],
	"Heavy MachGun Spread": [3, "spread", 0.01], "Shotgun Shot Time": [4, "cooldown_ticks", 1.0],
	"Shotgun Damage": [4, "damage", 1.0], "Shotgun Spread": [4, "spread", 0.01],
	"Shotgun Pellets": [4, "pellets", 1.0], "Auto Shotgun Spread": [5, "spread", 0.01],
	"Auto Shotgun Shot Time": [5, "cooldown_ticks", 1.0], "Auto Shotgun Damage": [5, "damage", 1.0],
	"Auto Shotgun Pellets": [5, "pellets", 1.0], "Grenade Shot Time": [6, "cooldown_ticks", 1.0],
	"Grenade Damage": [6, "damage", 1.0], "Cluster Shot Time": [7, "cooldown_ticks", 1.0],
	"Cluster Damage": [7, "damage", 1.0], "Rocket Shot Time": [8, "cooldown_ticks", 1.0],
	"Rocket Damage": [8, "damage", 1.0], "Rocket Shot Speed": [8, "speed", 0.01],
	"Seeker Shot Time": [9, "cooldown_ticks", 1.0], "Seeker Shot Speed": [9, "speed", 0.01],
	"Seeker Damage": [9, "damage", 1.0], "Laser Shot Time": [10, "cooldown_ticks", 1.0],
	"Laser Damage": [10, "damage", 1.0], "Beam Laser Shot Time": [11, "cooldown_ticks", 1.0],
	"Beam Laser Damage": [11, "damage", 1.0], "FreezeGun Shot Time": [12, "cooldown_ticks", 1.0],
	"FreezeGun Damage": [12, "damage", 1.0], "FireGun Shot Time": [14, "cooldown_ticks", 1.0],
	"FireGun Damage": [14, "damage", 1.0],
}

static var _skins: Dictionary = {}
static var _legacy_sections: Dictionary = {}


## Return the default, authored variant and user texture choices for one character.
static func skins_for(character: int) -> Array:
	if _skins.is_empty():
		_load_skins()
	return _skins.get(character, [])


## Resolve a stable skin ID, falling back to the standard model when it is unavailable locally.
static func skin_entry(character: int, id: StringName) -> Dictionary:
	for entry: Dictionary in skins_for(character):
		if entry.id == id:
			return entry
	return skins_for(character)[0] if not skins_for(character).is_empty() else {}


## Load the profile associated with a skin choice.
static func profile_for(character: int, id: StringName) -> PortCharacterProfile:
	var entry := skin_entry(character, id)
	var path := PROFILES + "%d.tres" % character
	if entry.get("kind", "default") == "variant":
		path = PROFILES + "%s/%d.tres" % [entry.id, character]
	return load(path) as PortCharacterProfile


## Replace character materials with a user texture while retaining the original rig and animations.
static func apply_skin(model: Node3D, character: int, id: StringName) -> void:
	var entry := skin_entry(character, id)
	if entry.get("kind", "") != "texture":
		return
	var texture := load(String(entry.path)) as Texture2D
	if texture == null:
		return
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		for surface in mesh.mesh.get_surface_count():
			var source := mesh.get_active_material(surface) as StandardMaterial3D
			if source == null:
				continue
			var material := source.duplicate() as StandardMaterial3D
			material.albedo_texture = texture
			mesh.set_surface_override_material(surface, material)


## Apply the enabled legacy weapon section to a private copy of the arsenal catalog.
static func apply_weapon_balance(catalog: Dictionary, path := WEAPON_BALANCE) -> void:
	var values := legacy_section(path, "Weapons")
	for key in WEAPON_FIELDS:
		if not values.has(key):
			continue
		var binding: Array = WEAPON_FIELDS[key]
		for weapon: Dictionary in catalog.get("weapons", []):
			if int(weapon.get("id", -1)) == binding[0]:
				weapon[binding[1]] = roundi(float(values[key]) * binding[2]) if binding[1] in \
						["cooldown_ticks", "damage", "pellets"] else float(values[key]) * binding[2]


## Return whether the default arena rebalance addon is present.
static func weapon_balance_available() -> bool:
	return FileAccess.file_exists(WEAPON_BALANCE)


## Parse [Key]=value entries from one legacy settings section.
static func legacy_section(path: String, section: String) -> Dictionary:
	var cache_key := path + "#" + section
	if _legacy_sections.has(cache_key):
		return _legacy_sections[cache_key]
	var result: Dictionary = {}
	var active := false
	for source in FileAccess.get_file_as_string(path).split("\n"):
		var line := source.strip_edges()
		if line.begins_with("//") or line.is_empty():
			continue
		if line.begins_with("<") and line.ends_with(">"):
			active = line == "<%s>" % section
			continue
		if not active or not line.begins_with("["):
			continue
		var separator := line.find("]=")
		if separator > 1:
			result[line.substr(1, separator - 1)] = line.substr(separator + 2).to_float()
	_legacy_sections[cache_key] = result
	return result


## Scan every flat skin filename once, including distinct names ending in _hands.
static func _load_skins() -> void:
	for character in 6:
		var entries: Array = [{"id": DEFAULT_SKIN, "kind": "default", "title": &"PORT_SKIN_DEFAULT"}]
		for variant in [TEMPLE_SKIN, SPACE_SKIN]:
			if ResourceLoader.exists(PROFILES + "%s/%d.tres" % [variant, character]):
				entries.append({"id": variant, "kind": "variant", "title": &"PORT_SKIN_TEMPLE" \
					if variant == TEMPLE_SKIN else &"PORT_SKIN_SPACESUIT"})
		_skins[character] = entries
	for filename in ResourceLoader.list_directory(SKIN_DIRECTORY):
		if not filename.to_lower().ends_with(".png"):
			continue
		var basename := filename.get_basename().to_lower()
		for prefix in PREFIXES:
			if not basename.begins_with(prefix):
				continue
			var character: int = PREFIXES[prefix]
			var title := basename.trim_prefix(prefix).capitalize()
			_skins[character].append({"id": StringName(basename), "kind": "texture",
				"title": title, "path": SKIN_DIRECTORY + filename})
			break
