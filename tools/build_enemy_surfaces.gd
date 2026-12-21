extends SceneTree
## Bake original reach, visibility, and 0x4000 route queries separately.

const Fauna := preload("res://scripts/combat/enemies/source_fauna.gd")
const Surfaces := preload("res://scripts/combat/enemies/enemy_surfaces.gd")
const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const ROOT := "res://scenes/enemy_surfaces/"


## Build enemy surfaces from the project’s converted data.
func _initialize() -> void:
	var pending := _read("res://generated/combat/generators/manifest.json")
	var keys: Dictionary[String, bool] = {}
	for family: String in ["crocodiles", "peacocks", "armadillos", "chameleons", "shrimp", "gronda", "foxes", "fox_generators", "viggo_clones"]:
		var routes := family in ["chameleons", "shrimp", "foxes", "fox_generators"]
		var placed := _read("res://generated/combat/%s/manifest.json" % family)
		for row: Dictionary in placed.get("maps", []):
			keys[row.key] = keys.get(row.key, false) or routes
	for row: Dictionary in pending.get("maps", []):
		if row.key in keys:
			continue
		var catalog := _read("res://generated/combat/generators/%s.json" % row.key)
		var profiles: Dictionary = catalog.get("profiles", {})
		if profiles.has(str(0xa957)) or profiles.has(str(0xfc52)) or profiles.has(str(0x96f2)):
			keys[row.key] = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ROOT))
	var update_routes := OS.get_cmdline_user_args().has("--update-routes")
	for key in keys:
		if FileAccess.file_exists(ROOT + key + ".scn") and not (update_routes and keys[key]):
			continue
		var status := _bake(key, keys[key])
		if status != OK:
			push_error("Cannot build enemy query geometry for %s: %s" % [key, error_string(status)])
			quit(1)
			return
	quit(0 if not keys.is_empty() else 1)


## Bake the prototype enemy surfaces from its source records and scene inputs.
func _bake(key: String, bake_routes: bool) -> Error:
	var folder := "res://generated/%s/" % key
	var source := _read(folder + "collision.json")
	var actors := _read(folder + "scene.json")
	if source.is_empty() or actors.is_empty() or source.source_sha256 != actors.source.sha256:
		return ERR_FILE_CORRUPT
	var parent := Surfaces.new()
	parent.name = "EnemySurfaces"
	var counts := Vector3i.ZERO
	for section: Dictionary in source.sections:
		var vertices := PackedVector3Array()
		for value in section.vertices:
			vertices.append(Motion.vector(value))
		var sight := PackedVector3Array()
		var reach := PackedVector3Array()
		var route := PackedVector3Array()
		for face: Array in section.faces:
			if not int(face[3]) & 0xe700:
				continue
			var a := vertices[int(face[0])]
			var b := vertices[int(face[1])]
			var c := vertices[int(face[2])]
			if (b - a).cross(c - a).length_squared() < 0.000000001:
				continue
			if int(face[3]) & 0x8000:
				sight.append_array([a, b, c])
			else:
				reach.append_array([a, b, c])
			if bake_routes and int(face[3]) & 0x4000:
				route.append_array([a, b, c])
		_add(parent, section, sight, Fauna.SIGHT_LAYER)
		_add(parent, section, reach, Fauna.REACH_LAYER)
		_add(parent, section, route, Fauna.ROUTE_LAYER)
		counts += Vector3i(int(sight.size() / 3.0), int(reach.size() / 3.0), int(route.size() / 3.0))
	var packed := PackedScene.new()
	var status := packed.pack(parent)
	parent.free()
	if status == OK:
		status = ResourceSaver.save(packed, ROOT + key + ".scn", ResourceSaver.FLAG_COMPRESS)
	if status == OK:
		print("%s: %d sight + %d reach-only faces, %d exact 0x4000 faces" % [key, counts.x, counts.y, counts.z])
	return status


## Update sync to physics, name, and transform.
func _add(parent: Node3D, section: Dictionary, faces: PackedVector3Array, layer: int) -> void:
	if faces.is_empty():
		return
	var body: PhysicsBody3D
	if section.dynamic:
		var motion := AnimatableBody3D.new()
		motion.sync_to_physics = false
		motion.set_meta(&"source_section", StringName(section.id))
		body = motion
	else:
		body = StaticBody3D.new()
	body.name = "%d_%s" % [layer, String(section.id)]
	body.transform = Motion.matrix(section.matrix)
	body.collision_mask = 0
	body.collision_layer = layer
	parent.add_child(body)
	body.owner = parent
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	var collider := CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)
	collider.owner = parent


## Read the path from the requested path.
func _read(path: String) -> Dictionary:
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return value if value is Dictionary else {}
