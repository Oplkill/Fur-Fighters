extends SceneTree
## Bake the source-only mirror and downward-probe faces missing from existing masks.

const OUTPUT := "res://scenes/projectile_surfaces/"


## Build probe scenes from the project’s converted data.
func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT))
	for file in DirAccess.get_files_at("res://scenes/levels"):
		if file.get_extension() != "tscn":
			continue
		var key := file.get_basename()
		var result := _bake(key)
		if result != OK:
			push_error("Cannot create projectile surfaces for %s: %s" % [key, error_string(result)])
			quit(1)
			return
	quit()


## Bake the prototype probe scenes from its source records and scene inputs.
func _bake(key: String) -> Error:
	var output := OUTPUT + key + ".tscn"
	if FileAccess.file_exists(output):
		return OK
	var path := "res://generated/%s/collision.json" % key
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary or data.get("level_key") != key:
		return ERR_FILE_CORRUPT
	var layer := Node3D.new()
	layer.name = "ProjectileSurfaces"
	for section: Dictionary in data.sections:
		if not section.dynamic:
			_add_section(layer, section)
	if layer.get_child_count() == 0:
		layer.free()
		return OK
	var packed := PackedScene.new()
	var result := packed.pack(layer)
	layer.free()
	if result == OK:
		result = ResourceSaver.save(packed, output)
	return result


## Add a section.
func _add_section(layer: Node3D, section: Dictionary) -> void:
	var m: Array = section.matrix
	var pose := Transform3D(Vector3(m[0], m[1], m[2]), Vector3(m[4], m[5], m[6]),
		Vector3(m[8], m[9], m[10]), Vector3(m[12], m[13], m[14]))
	var positions := PackedVector3Array()
	for vertex: Array in section.vertices:
		positions.append(pose * Vector3(vertex[0], vertex[1], vertex[2]))
	var mirrors := PackedVector3Array()
	var probes := PackedVector3Array()
	var mirror_flags := PackedInt32Array()
	var probe_flags := PackedInt32Array()
	for face: Array in section.faces:
		var mask := int(face[3])
		var mirror := bool(mask & 0x1000) and not (mask & 0x400)
		var probe := bool(mask & 0xe700) and not (mask & 0x500)
		if not mirror and not probe:
			continue
		var a := positions[int(face[0])]
		var b := positions[int(face[1])]
		var c := positions[int(face[2])]
		if (b - a).cross(c - a).length_squared() < 0.000000001:
			continue
		if mirror:
			mirrors.append_array([a, b, c])
			mirror_flags.append(mask)
		if probe:
			probes.append_array([a, b, c])
			probe_flags.append(mask)
	_add_body(layer, "Mirror_%s" % section.id, mirrors, mirror_flags, 32)
	_add_body(layer, "Probe_%s" % section.id, probes, probe_flags, 64)


## Add a body. Update name, collision layer, and collision mask.
func _add_body(layer: Node3D, name: String, faces: PackedVector3Array, flags: PackedInt32Array, mask: int) -> void:
	if faces.is_empty():
		return
	var body := StaticBody3D.new()
	body.name = name
	body.collision_layer = mask
	body.collision_mask = 0
	body.set_meta(&"prototype_face_flags", flags)
	layer.add_child(body)
	body.owner = layer
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	shape.backface_collision = true
	var collider := CollisionShape3D.new()
	collider.name = "Shape"
	collider.shape = shape
	body.add_child(collider)
	collider.owner = layer
