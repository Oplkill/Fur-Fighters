extends SceneTree
## Bake the dedicated 592F query geometry from the original converted face flags.

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const Flight := preload("res://scripts/environment/butterfly_flight.gd")
const KEYS := [&"homew_hb", &"angkr_hb", &"angkr_l1", &"homew_cs", &"angkr_cs", &"angkr_dm"]
const ROOT := "res://scenes/butterfly_surfaces/"


## Build butterfly surfaces from the project’s converted data.
func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ROOT))
	for key in KEYS:
		var status := bake(key)
		if status != OK:
			push_error("Cannot bake original 592F surfaces on %s: %s" % [key, error_string(status)])
			quit(1)
			return
	quit(0)


## Bake the prototype butterfly surfaces from its source records and scene inputs.
static func bake(key: StringName, filter := 0xe700, collision_layer := Flight.FLIGHT_LAYER,
			folder := ROOT, label := "592F flight", root_name := &"ButterflySurfaces",
			owner_script: Script = null) -> Error:
	var assets := "res://generated/%s/" % key
	var record: Variant = JSON.parse_string(FileAccess.get_file_as_string(assets + "collision.json"))
	var scene: Variant = JSON.parse_string(FileAccess.get_file_as_string(assets + "scene.json"))
	if not record is Dictionary or not scene is Dictionary or record.source_sha256 != scene.source.sha256:
		return ERR_FILE_CORRUPT
	var layer := Node3D.new()
	layer.name = root_name
	if owner_script != null:
		layer.set_script(owner_script)
	var static_count := 0
	var dynamic_count := 0
	for row: Dictionary in record.sections:
		var count := _add_section(layer, row, filter, collision_layer)
		if row.dynamic:
			dynamic_count += count
		else:
			static_count += count
	var packed := PackedScene.new()
	var status := packed.pack(layer)
	layer.free()
	if status == OK:
		status = ResourceSaver.save(packed, folder + String(key) + ".scn", ResourceSaver.FLAG_COMPRESS)
	if status == OK:
		print("%s %s geometry: %d static, %d moving faces" % [key, label, static_count, dynamic_count])
	return status


## Add a section. Update sync to physics, name, and transform.
static func _add_section(layer: Node3D, row: Dictionary, filter: int, collision_layer: int) -> int:
	var vertices := PackedVector3Array()
	for source: Array in row.vertices:
		vertices.append(Motion.vector(source))
	var triangles := PackedVector3Array()
	var count := 0
	for face: Array in row.faces:
		if not (int(face[3]) & filter):
			continue
		var a := vertices[int(face[0])]
		var b := vertices[int(face[1])]
		var c := vertices[int(face[2])]
		if (b - a).cross(c - a).length_squared() < 0.000000001:
			continue
		triangles.append(a)
		triangles.append(b)
		triangles.append(c)
		count += 1
	if triangles.is_empty():
		return 0
	var body: PhysicsBody3D
	if bool(row.dynamic):
		var moving := AnimatableBody3D.new()
		moving.sync_to_physics = false
		moving.set_meta(&"source_dynamic_section", StringName(row.id))
		body = moving
	else:
		body = StaticBody3D.new()
	body.name = "Flight_" + String(row.id)
	body.transform = Motion.matrix(row.matrix)
	body.collision_layer = collision_layer
	body.collision_mask = 0
	layer.add_child(body)
	body.owner = layer
	var coll := ConcavePolygonShape3D.new()
	coll.backface_collision = true
	coll.set_faces(triangles)
	var child := CollisionShape3D.new()
	child.name = "Shape"
	child.shape = coll
	body.add_child(child)
	child.owner = layer
	return count
