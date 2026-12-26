class_name PortAddons
extends RefCounted
## Runtime catalog for character-skin addons. Legacy weapon-balance addons are not loaded.

const SKIN_DIRECTORY := "res://addons/skins/"
const PROFILES := "res://generated/characters/profiles/"
const DEFAULT_SKIN := &""
const TEMPLE_SKIN := &"variant_1"
const SPACE_SKIN := &"variant_3"
const PREFIXES := {
	"roofus_": 0, "cat_": 1, "juliette_": 1, "bungalow_": 2,
	"tweak_": 3, "tweek_": 3, "rico_": 4, "rico1_": 4, "chang_": 5,
}

static var _skins: Dictionary = {}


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


## Scan every flat skin filename once, including distinct names ending in _hands.
static func _load_skins() -> void:
	var cast := preload("res://scripts/arena/cast_catalog.gd").choices()
	for character in 6:
		var entries: Array = [{"id": DEFAULT_SKIN, "kind": "default", "title": &"PORT_SKIN_DEFAULT"}]
		for variant in [TEMPLE_SKIN, SPACE_SKIN]:
			if ResourceLoader.exists(PROFILES + "%s/%d.tres" % [variant, character]):
				entries.append({"id": variant, "kind": "variant", "title": &"PORT_SKIN_TEMPLE" \
					if variant == TEMPLE_SKIN else &"PORT_SKIN_SPACESUIT"})
		entries.append_array(cast)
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
