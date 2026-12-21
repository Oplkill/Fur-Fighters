extends SceneTree
## Bake the all-face query mask used before testing a character's water crossing.

const Baker := preload("res://tools/build_butterfly_surfaces.gd")
const Surfaces := preload("res://scripts/combat/enemies/enemy_surfaces.gd")
const ROOT := "res://scenes/water_contact_surfaces/"
const QUERY_LAYER := 1 << 19


## Build water contact surfaces from the project’s converted data.
func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ROOT))
	for file in DirAccess.get_files_at("res://scenes/levels/"):
		if not file.ends_with(".tscn"):
			continue
		var key := StringName(file.get_basename())
		if FileAccess.file_exists(ROOT + String(key) + ".scn"):
			continue
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://generated/%s/scene.json" % key))
		if not data is Dictionary:
			push_error("Missing source placements for %s" % key)
			quit(1)
			return
		if not data.placements.any(func(actor: Dictionary) -> bool: return int(actor.actor_type) == 0x8b1f and not int(actor.flags) & 0x200):
			continue
		var status := Baker.bake(key, -1, QUERY_LAYER, ROOT, "water crossing", &"WaterContactSurfaces", Surfaces)
		if status != OK:
			push_error("Cannot bake water crossing surfaces for %s: %s" % [key, error_string(status)])
			quit(1)
			return
	quit()
