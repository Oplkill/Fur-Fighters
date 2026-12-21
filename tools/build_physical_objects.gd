extends "res://tools/build_machinery.gd"
## Bake editable contact bodies from their source placement and section inventory.

const SourceSection := preload("res://scripts/machinery/source_section.gd")
const SourceBall := preload("res://scripts/rumpus_room/source_ball.gd")
const LooseBody := preload("res://scripts/machinery/source_loose_body.gd")
const BALL := 0x837b
const OUTPUT := "res://scenes/physical_objects/"
const UNOWNED := "res://scenes/unowned_collision/"
const LAYER_ID := "physical_objects"
const LAYER_NODE := "PhysicalObjects"


## Build physical objects from the project’s converted data.
func _initialize() -> void:
	var arguments := OS.get_cmdline_user_args()
	var index := arguments.find("--inventory")
	if index == -1 or index + 1 >= arguments.size():
		push_error("Pass --inventory followed by the source pushable-objects.json report.")
		quit(2)
		return
	var inventory := _read_object(arguments[index + 1])
	if not inventory.has("levels"):
		push_error("Cannot read source contact object inventory.")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(OUTPUT)
	for row: Dictionary in inventory.levels:
		if row.ancillary:
			continue
		var result := _bake_level(row)
		if result != OK:
			push_error("Cannot bake contact bodies for %s: %s" % [row.file, error_string(result)])
			quit(1)
			return
	quit()


## Bake level. Release owned nodes.
func _bake_level(inventory: Dictionary) -> Error:
	var key := StringName(String(inventory.file).get_file().get_basename())
	var scene_path := "res://scenes/levels/%s.tscn" % key
	if not FileAccess.file_exists(scene_path):
		scene_path = "res://scenes/arenas/%s.tscn" % key
		if not FileAccess.file_exists(scene_path):
			return OK
	var records: Array = inventory.objects.filter(func(row: Dictionary) -> bool:
		var type := String(row.type).hex_to_int()
		return type in SourceSection.CONTACT_BODIES or type == BALL or type in LooseBody.TYPES)
	if records.is_empty():
		return OK
	var directory := "res://generated/%s/" % key
	var source := _read_object(directory + "scene.json")
	var collision := _read_object(directory + "collision.json")
	if source.get("level_key") != key or source.source.sha256 != inventory.source_sha256 \
			or collision.get("source_sha256") != inventory.source_sha256:
		return ERR_FILE_CORRUPT
	var existing_scene := (load(scene_path) as PackedScene).instantiate()
	var existing := _bound_placements(existing_scene)
	existing_scene.free()
	var sections: Dictionary[int, Dictionary] = {}
	for section: Dictionary in collision.sections:
		if section.dynamic:
			sections[int(section.index)] = section
	var root_node := Node3D.new()
	root_node.name = LAYER_NODE
	var moved_sections := PackedStringArray()
	for row: Dictionary in records:
		var actor: Dictionary = source.placements[int(row.index)]
		var type := String(row.type).hex_to_int()
		if int(actor.actor_type) != type or int(actor.flags) != int(row.flags) or actor.parameters != row.parameters:
			root_node.free()
			return ERR_FILE_CORRUPT
		if existing.has(StringName(actor.id)):
			continue
		if type in SourceSection.CONTACT_BODIES:
			var section_index := int(row.section.index)
			if int(actor.parameters[0]) != section_index or not sections.has(section_index) or sections[section_index].id in moved_sections:
				root_node.free()
				return ERR_FILE_CORRUPT
			var section := sections[section_index]
			_add_section(root_node, actor, section, type, float(row.section.local_radius), key)
			moved_sections.append(section.id)
		else:
			var result := _add_model(root_node, actor, row.model_reference.name, type)
			if result != OK:
				root_node.free()
				return result
	if root_node.get_child_count() == 0:
		root_node.free()
		return OK
	var count := root_node.get_child_count()
	var physical_path := "%s%s.tscn" % [OUTPUT, key]
	var result := _save_scene(root_node, physical_path)
	if result != OK:
		return result
	result = _remove_stationary_copies(key, moved_sections)
	if result != OK:
		return result
	result = _attach_layer(scene_path, physical_path)
	if result == OK:
		print("%s: %d contact bodies (%d movable sections)" % [key, count, moved_sections.size()])
	return result


## Return the bound placements for the supplied arguments.
func _bound_placements(scene: Node3D) -> Dictionary[StringName, bool]:
	var present: Dictionary[StringName, bool] = {}
	for node in scene.find_children("*", "PhysicsBody3D", true, false):
		if node.scene_file_path.begins_with(OUTPUT):
			continue
		if node is PortSectionMotion or node is SourceBall or node is LooseBody:
			var layer: Node3D = node.get_parent_node_3d()
			if layer == null or layer.name != LAYER_NODE:
				present[node.placement_id] = true
	return present


## Add a section. Update name, placement ID, and geometry section.
func _add_section(root_node: Node3D, actor: Dictionary, section: Dictionary, type: int, radius: float,
		key: StringName) -> void:
	var motion := SourceSection.new()
	motion.name = "Section_" + str(actor.id)
	motion.placement_id = StringName(actor.id)
	motion.geometry_section = NodePath(section.id)
	motion.transform = _matrix(actor.matrix)
	motion.section_offset = motion.transform.affine_inverse() * _matrix(section.matrix)
	motion.sync_to_physics = false
	motion.collision_layer = 0
	motion.collision_mask = 0
	motion.contact_radius = radius
	var flags := int(actor.flags)
	var follows := type == SourceSection.TILTING_SUPPORT or (type == SourceSection.FREE_CRATE and bool(flags & 16)) \
		or (type == SourceSection.PUSH_HINGE and bool(flags & 32)) or (type == SourceSection.PUSH_SLIDER and bool(flags & 1))
	if follows and actor.parent != null:
		motion.follow_parent_id = StringName(actor.parent_key)
	root_node.add_child(motion)
	motion.owner = root_node
	_add_collision(root_node, motion, section, true, key, true)


## Add a model. Return [code]ERR_FILE_NOT_FOUND[/code] when there is no model.
func _add_model(root_node: Node3D, actor: Dictionary, reference: String, type: int) -> Error:
	var model_key := reference.replace("\\", "/").get_basename().replace("/", "-").to_lower()
	var path := "res://generated/models/%s/%s.glb" % [model_key, model_key]
	var model := load(path) as PackedScene
	if model == null:
		return ERR_FILE_NOT_FOUND
	var body: RigidBody3D = SourceBall.new() if type == BALL else LooseBody.new()
	body.name = "Body_" + str(actor.id)
	body.set(&"placement_id", StringName(actor.id))
	body.transform = _matrix(actor.matrix).orthonormalized()
	body.collision_layer = 1 | 8
	body.collision_mask = 1 | (4 if type == BALL and (int(actor.flags) & 1) else 0)
	body.gravity_scale = 0.0
	body.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	body.linear_damp = 0.0
	body.continuous_cd = true
	body.contact_monitor = true
	body.max_contacts_reported = 4
	body.lock_rotation = type != BALL
	root_node.add_child(body)
	body.owner = root_node
	var collision_shape := CollisionShape3D.new()
	collision_shape.name = "Sphere"
	var sphere := SphereShape3D.new()
	sphere.radius = actor.parameters[1] / 128.0 if type == BALL else 1.0
	collision_shape.shape = sphere
	body.add_child(collision_shape)
	collision_shape.owner = root_node
	var visual := model.instantiate()
	visual.name = "Model"
	body.add_child(visual)
	visual.owner = root_node
	return OK


## Remove the stationary copies. Release owned nodes.
func _remove_stationary_copies(key: StringName, sections: PackedStringArray) -> Error:
	var path := "%s%s.tscn" % [UNOWNED, key]
	if sections.is_empty() or not FileAccess.file_exists(path):
		return OK
	var root_node := (load(path) as PackedScene).instantiate()
	var changed := false
	for body in root_node.get_children():
		for section in sections:
			if String(body.name).begins_with("Unowned_%s_" % section):
				body.free()
				changed = true
				break
	if not changed:
		root_node.free()
		return OK
	return _save_scene(root_node, path)


## Attach layer. Return [code]ERR_FILE_CORRUPT[/code] when [code]position == -1[/code].
func _attach_layer(path: String, physical_path: String) -> Error:
	var scene := FileAccess.get_file_as_string(path)
	if scene.contains('id="%s"' % LAYER_ID):
		return OK
	var position := scene.find("\n\n[sub_resource ")
	if position == -1:
		position = scene.find("\n\n[node ")
	if position == -1:
		return ERR_FILE_CORRUPT
	var resource := '\n[ext_resource type="PackedScene" path="%s" id="%s"]' % [physical_path, LAYER_ID]
	scene = scene.insert(position, resource)
	var instance := '\n\n[node name="%s" parent="." instance=ExtResource("%s")]\n' % [LAYER_NODE, LAYER_ID]
	var end := scene.find("\n[editable ")
	if end == -1:
		scene = scene.strip_edges(false, true) + instance
	else:
		scene = scene.insert(end, instance)
	var output := FileAccess.open(path, FileAccess.WRITE)
	return OK if output != null and output.store_string(scene) else ERR_FILE_CANT_WRITE


## Save scene. Return the reported error code. Release owned nodes and write generated resources.
func _save_scene(node: Node, path: String) -> Error:
	var packed := PackedScene.new()
	var result := packed.pack(node)
	if result == OK:
		result = ResourceSaver.save(packed, path)
	node.free()
	return result


## Read the object from the requested path.
func _read_object(path: String) -> Dictionary:
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return value if value is Dictionary else {}
