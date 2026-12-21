extends SceneTree
## Editor build command that creates playable arena scenes from the converted navigation and map
## data.

const DIRECTORY := "res://scenes/arenas/"
const EQUIPMENT_DIRECTORY := "res://scenes/arena_equipment/"
const COLLISION_SCENE := preload("res://tools/collision_scene.gd")


## Build arena scenes from the project’s converted data.
func _initialize() -> void:
	var navigation := _read("res://generated/navigation.json")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIRECTORY))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(EQUIPMENT_DIRECTORY))
	var count := 0
	for key: String in navigation.get("levels", {}):
		var record: Dictionary = navigation.levels[key]
		if record.scene_mode != "DMATCH":
			continue
		var result := _bake_equipment(key)
		if result == OK:
			result = _bake(key, str(record.settings.get("title", key)))
		if result != OK:
			push_error("Arena bake failed for %s: %s" % [key, error_string(result)])
			quit(1)
			return
		count += 1
	if count == 0:
		push_error("Arena catalog is empty.")
	quit(0 if count > 0 else 1)


## Bake equipment. Release owned nodes and write generated resources.
func _bake_equipment(key: String) -> Error:
	var path := EQUIPMENT_DIRECTORY + key + ".tscn"
	if FileAccess.file_exists(path) or not FileAccess.file_exists("res://generated/pickups/%s.json" % key):
		return OK
	var root_node := Node3D.new()
	root_node.name = "ArenaEquipment"
	var pool := PortEquipmentPool.bake(root_node, StringName(key))
	if pool == null:
		root_node.free()
		return ERR_FILE_MISSING_DEPENDENCIES
	var count := pool.get_child_count()
	var packed := PackedScene.new()
	var result := packed.pack(root_node)
	root_node.free()
	if result == OK:
		result = ResourceSaver.save(packed, path)
	if result == OK:
		print("%s: %d authored arena equipment placements" % [key, count])
	return result


## Bake the prototype arena scenes from its source records and scene inputs.
func _bake(key: String, title: String) -> Error:
	var output := DIRECTORY + key + ".tscn"
	if FileAccess.file_exists(output):
		return OK
	var folder := "res://generated/%s/" % key
	var source := _read(folder + "scene.json")
	var collision := _read(folder + "collision.json")
	var geometry := load(folder + "level.gltf") as PackedScene
	if source.get("level_key") != key or source.get("entries", []).is_empty() \
			or geometry == null or collision.get("source_sha256") != source.source.sha256:
		return ERR_FILE_CORRUPT
	var arena := PortArenaMap.new()
	arena.name = key
	arena.arena_key = StringName(key)
	arena.arena_title = title
	var imported := geometry.instantiate()
	imported.name = "Geometry"
	_add(arena, arena, imported)
	var logic := "res://scenes/arena_logic/%s.tscn" % key
	if ResourceLoader.exists(logic, "PackedScene"):
		_add(arena, arena, (load(logic) as PackedScene).instantiate())
	var water := "res://scenes/water/%s.tscn" % key
	if ResourceLoader.exists(water, "PackedScene"):
		_add(arena, arena, (load(water) as PackedScene).instantiate())
	var environment := WorldEnvironment.new()
	environment.name = "Environment"
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color(0.12, 0.14, 0.16)
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color.WHITE
	_add(arena, arena, environment)
	var equipment := EQUIPMENT_DIRECTORY + key + ".tscn"
	if ResourceLoader.exists(equipment, "PackedScene"):
		_add(arena, arena, (load(equipment) as PackedScene).instantiate())
	var starts := Node3D.new()
	starts.name = "Spawns"
	_add(arena, arena, starts)
	for entry: Dictionary in source.entries:
		var m: Array = entry.matrix
		var heading := Vector3(m[8], 0.0, m[10])
		if heading.is_zero_approx():
			arena.free()
			return ERR_FILE_CORRUPT
		var marker := Marker3D.new()
		marker.name = str(entry.id)
		marker.transform = Transform3D(Basis.looking_at(heading), Vector3(m[12], m[13], m[14]))
		_add(arena, starts, marker)
		arena.spawns.append(marker)
	var colliders := Node3D.new()
	colliders.name = "Collision"
	_add(arena, arena, colliders)
	for section: Dictionary in collision.sections:
		if not section.dynamic:
			_add_shapes(arena, colliders, section)
	var collision_error := COLLISION_SCENE.externalize(arena, colliders, "arenas", key)
	if collision_error != OK:
		arena.free()
		return collision_error
	colliders = arena.get_node("Collision") as Node3D
	var unowned_path := "res://scenes/unowned_collision/%s.tscn" % key
	if ResourceLoader.exists(unowned_path, "PackedScene"):
		_add(arena, colliders, (load(unowned_path) as PackedScene).instantiate())
	var scene := PackedScene.new()
	var result := scene.pack(arena)
	var spawn_count := arena.spawns.size()
	arena.free()
	if result == OK:
		result = ResourceSaver.save(scene, output)
	if result == OK:
		print("%s: %d authored arena spawns" % [key, spawn_count])
	return result


## Add shapes. Update backface collision, name, and collision layer.
func _add_shapes(arena: Node3D, parent: Node3D, section: Dictionary) -> void:
	var m: Array = section.matrix
	var pose := Transform3D(Vector3(m[0], m[1], m[2]), Vector3(m[4], m[5], m[6]),
		Vector3(m[8], m[9], m[10]), Vector3(m[12], m[13], m[14]))
	var points := PackedVector3Array()
	for vertex: Array in section.vertices:
		points.append(pose * Vector3(vertex[0], vertex[1], vertex[2]))
	var faces: Dictionary[int, PackedVector3Array] = {}
	var masks: Dictionary[int, PackedInt32Array] = {}
	for triangle: Array in section.faces:
		var flags := int(triangle[3])
		var layer := int(bool(flags & 0x200)) | (2 * int(bool(flags & 0x100))) \
			| (8 * int(bool(flags & 0x400))) | (32 * int(bool(flags & 0x1000)))
		if layer == 0:
			continue
		var a := points[int(triangle[0])]
		var b := points[int(triangle[1])]
		var c := points[int(triangle[2])]
		if (b - a).cross(c - a).length_squared() < 0.000000001:
			continue
		var packed_faces: PackedVector3Array = faces.get(layer, PackedVector3Array())
		packed_faces.append_array([a, b, c])
		faces[layer] = packed_faces
		var face_masks: PackedInt32Array = masks.get(layer, PackedInt32Array())
		face_masks.append(flags)
		masks[layer] = face_masks
	for layer in faces:
		var mesh := ConcavePolygonShape3D.new()
		mesh.set_faces(faces[layer])
		mesh.backface_collision = true
		var body := StaticBody3D.new()
		body.name = "Section_%s_Layer%d" % [section.id, layer]
		body.collision_layer = layer
		body.collision_mask = 0
		body.set_meta(&"prototype_face_flags", masks[layer])
		_add(arena, parent, body)
		var shape := CollisionShape3D.new()
		shape.name = "Shape"
		shape.shape = mesh
		_add(arena, body, shape)


## Perform the add step for the build arena scenes.
func _add(arena: Node, parent: Node, child: Node) -> void:
	parent.add_child(child)
	child.owner = arena


## Read the filename.
func _read(filename: String) -> Dictionary:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(filename))
	return data if data is Dictionary else {}
