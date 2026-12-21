extends SceneTree
## Bake the exact collision subset used by the source 8803 splash ray.

const Baker := preload("res://tools/build_butterfly_surfaces.gd")
const Rain := preload("res://scripts/environment/rain_field.gd")


## Build rain surfaces from the project’s converted data.
func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(Rain.SURFACE_FOLDER))
	for key: StringName in [&"angkr_hb", &"angkr_l1", &"angkr_l2", &"dino_l1", &"space_l3"]:
		var status := Baker.bake(key, 0x800, Rain.SURFACE_LAYER, Rain.SURFACE_FOLDER,
			"8803 rain", &"RainSurfaces")
		if status != OK:
			push_error("Cannot bake %s source 8803 surfaces: %s" % [key, error_string(status)])
			quit(1)
			return
	quit(0)
