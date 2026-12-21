extends RefCounted
## Keep generated collision triangles in a compact scene, with the same node paths.

const DIRECTORY := "res://scenes/static_collision/"


## Return [code]ERR_FILE_CORRUPT[/code] when there is no stored.
static func externalize(map: Node3D, colliders: Node3D, category: String, key: String) -> Error:
	var output := DIRECTORY + category + "/" + key + ".scn"
	var folder_error := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(output.get_base_dir()))
	if folder_error != OK:
		return folder_error
	var owned: Array[Node] = []
	for child in colliders.find_children("*", "", true, false):
		if child.owner == map:
			owned.append(child)
	var collision_index := colliders.get_index()
	map.remove_child(colliders)
	for child in owned:
		child.owner = colliders
	var scene := PackedScene.new()
	var result := scene.pack(colliders)
	colliders.free()
	if result != OK:
		return result
	result = ResourceSaver.save(scene, output, ResourceSaver.FLAG_COMPRESS)
	if result != OK:
		return result
	var stored := ResourceLoader.load(output, "PackedScene", ResourceLoader.CACHE_MODE_REPLACE) as PackedScene
	if stored == null:
		return ERR_FILE_CORRUPT
	var instance := stored.instantiate()
	map.add_child(instance)
	map.move_child(instance, collision_index)
	instance.owner = map
	return OK
