extends SceneTree
## Bake source quest placements into separate native level children.

const NODE := preload("res://scripts/quests/quest_items.gd")
const CATALOG := "res://generated/quests/catalog.json"
const DIRECTORY := "res://scenes/quests/"


## Build quests from the project’s converted data.
func _initialize() -> void:
	var catalog: Variant = JSON.parse_string(FileAccess.get_file_as_string(CATALOG))
	if not catalog is Dictionary or catalog.get("format") != "prototype.quests.v1":
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIRECTORY))
	for key: String in catalog.maps:
		var actors: Array = catalog.maps[key]
		var sequences: Array = catalog.sequences.get(key, [])
		if actors.is_empty() and sequences.is_empty():
			continue
		if _bake(key, actors, sequences) != OK:
			push_error("Could not bake source quest actors for " + key)
			quit(1)
			return
	quit()


## Bake the prototype quests from its source records and scene inputs.
func _bake(key: String, actors: Array, sequences: Array) -> Error:
	var path := DIRECTORY + key + ".tscn"
	if FileAccess.file_exists(path):
		return OK
	var layer := NODE.new()
	layer.name = "Quests"
	for row: Dictionary in actors:
		var actor := _new_actor(layer, row)
		actor.actor_type = int(row.type)
		actor.item_id = int(row.item)
		actor.persistent_id = int(row.pid)
		actor.parameters = PackedInt32Array(row.parameters)
		var m: Array = row.pose
		actor.transform = Transform3D(Vector3(m[0], m[1], m[2]), Vector3(m[4], m[5], m[6]),
			Vector3(m[8], m[9], m[10]), Vector3(m[12], m[13], m[14]))
		actor.show_installed_item = key == "newyk_l1" and actor.actor_type == NODE.USE and actor.item_id == 15
		if actor.actor_type in [NODE.PICKUP, NODE.SPAWN] or actor.show_installed_item:
			var path_to_model: String = row.get("model") if not actor.show_installed_item \
				else "res://generated/models/items-plug/items-plug.glb"
			var model := load(path_to_model) as PackedScene
			if model == null:
				layer.free()
				return ERR_FILE_NOT_FOUND
			var visual := model.instantiate()
			visual.name = "Model"
			actor.add_child(visual)
			visual.owner = layer
	for row: Dictionary in sequences:
		var actor := _new_actor(layer, row)
		actor.actor_type = NODE.SEQUENCE
		actor.sequence_text = row.text
	var packed := PackedScene.new()
	var result := packed.pack(layer)
	layer.free()
	if result == OK:
		result = ResourceSaver.save(packed, path)
	if result == OK:
		print("%s: %d quest objects and %d TEXT sequences" % [key, actors.size(), sequences.size()])
	return result


## Return the new actor for the supplied arguments.
func _new_actor(layer: Node3D, row: Dictionary) -> PortQuestActor:
	var actor := PortQuestActor.new()
	actor.name = "Quest_" + String(row.id)
	actor.source_id = StringName(row.id)
	actor.parent_id = &"" if row.parent == null else StringName(row.parent)
	actor.flags = int(row.flags)
	layer.add_child(actor)
	actor.owner = layer
	return actor
