extends SceneTree
## Compile authored-object meshes on top of imported PGMS data and attach them
## as an editable instance. The owning map retains any local transform edits.

const Parts := preload("res://tools/asset_pipeline/map_geometry_parts.gd")
const INPUT_ROOT := "res://generated/"
const MAP_ROOT := "res://scenes/"
const OUTPUT_ROOT := MAP_ROOT + "geometry_parts/"


## Build editable geometry from the project’s converted data.
func _initialize() -> void:
	var arguments := OS.get_cmdline_user_args()
	var requested := PackedStringArray()
	for argument in arguments:
		if argument != "--no-mouse-capture":
			requested.append(argument)
	if requested.size() != 1 or (requested[0] != "--all" and not requested[0].is_valid_identifier()):
		push_error("Usage: --script res://tools/build_editable_geometry.gd -- LEVEL_KEY|--all")
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT_ROOT))
	var count := 0
	for directory: String in ["levels", "arenas", "cinematics"]:
		for file: String in DirAccess.get_files_at(MAP_ROOT + directory):
			if file.get_extension() != "tscn":
				continue
			var key := file.get_basename()
			if requested[0] != "--all" and requested[0] != key:
				continue
			var input := INPUT_ROOT + key + "/level.gltf"
			if not ResourceLoader.exists(input, "PackedScene"):
				continue
			var path := MAP_ROOT + directory + "/" + file
			if not _build(key, input, path):
				quit(1)
				return
			count += 1
	print("Editable geometry built for %d maps." % count)
	quit(0 if count > 0 else 1)


## Build the editable geometry from its source records and scene inputs.
func _build(key: String, input: String, path: String) -> bool:
	var asset := load(input) as PackedScene
	var imported := asset.instantiate() as Node3D
	if imported == null:
		push_error("Missing geometry for " + key)
		return false
	var pieces := Parts.new().build(key, imported)
	var count := pieces.get_child_count()
	imported.free()
	if count == 0:
		pieces.free()
		push_error("No static geometry pieces for " + key)
		return false
	if not _keeps_overrides(path, pieces):
		pieces.free()
		return false
	var scene := PackedScene.new()
	var result := scene.pack(pieces)
	pieces.free()
	var output := OUTPUT_ROOT + key + ".scn"
	if result == OK:
		result = ResourceSaver.save(scene, output, ResourceSaver.FLAG_COMPRESS)
	if result != OK:
		push_error("Unable to save %s: %s" % [output, error_string(result)])
		return false
	if not _attach(path, output):
		return false
	print("%s: %d editable parts" % [key, count])
	return true


## Test the keeps overrides condition for the supplied state.
func _keeps_overrides(path: String, pieces: Node3D) -> bool:
	var node_name := RegEx.create_from_string('^\\[node name="([^"]+)"')
	for line in FileAccess.get_file_as_string(path).split("\n"):
		if not line.begins_with("[node ") or not line.contains('parent="GeometryParts"') \
				or line.contains("type=") or line.contains("instance="):
			continue
		var match_record := node_name.search(line)
		if match_record != null and not pieces.has_node(NodePath(match_record.get_string(1))):
			push_error("Geometry rebuild would orphan a local edit in %s: %s" % [path, match_record.get_string(1)])
			return false
	return true


## Test the attach condition for the supplied state.
func _attach(path: String, output: String) -> bool:
	var original := FileAccess.get_file_as_string(path)
	if original.contains('name="GeometryParts"'):
		return true
	var resources := original.find("\n[ext_resource ")
	if resources == -1:
		push_error("Missing external resources in " + path)
		return false
	var body := original.insert(resources, '\n[ext_resource type="PackedScene" path="%s" id="editable_geometry_parts"]\n' % output)
	var placement := body.length()
	for marker in ["\n[connection ", "\n[editable "]:
		var offset := body.find(marker)
		if offset >= 0:
			placement = mini(placement, offset)
	body = body.insert(placement, '\n[node name="GeometryParts" parent="." instance=ExtResource("editable_geometry_parts")]\n')
	body += '\n[editable path="GeometryParts"]\n'
	var temporary := path + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		push_error("Unable to update " + path)
		return false
	file.store_string(body)
	file.close()
	var result := DirAccess.rename_absolute(ProjectSettings.globalize_path(temporary), ProjectSettings.globalize_path(path))
	if result != OK:
		push_error("Unable to replace %s: %s" % [path, error_string(result)])
	return result == OK
