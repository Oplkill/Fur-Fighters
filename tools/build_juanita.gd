extends "res://tools/build_gwynth.gd"
## Bake a C749 scene with its shared moving water and native query geometry.

const EncounterJuanita := preload("res://scripts/bosses/juanita_encounter.gd")
const BossJuanita := preload("res://scripts/bosses/juanita_boss.gd")
const Fish := preload("res://scripts/bosses/juanita_fish.gd")
const OUTPUT_JUANITA := "res://scenes/bosses/dam_bs.tscn"
const WATER_SHADER := preload("res://scripts/water_surface.gdshader")


## Build juanita from the project’s converted data.
func _initialize() -> void:
	var result := _bake()
	if result != OK:
		push_error("Juanita scene bake: " + error_string(result))
	quit(0 if result == OK else 1)


## Bake the prototype Juanita from its source records and scene inputs.
func _bake() -> Error:
	if FileAccess.file_exists(OUTPUT_JUANITA):
		return ERR_ALREADY_EXISTS
	var assets := EncounterJuanita.ASSETS
	var data := Dialogue.read_object(assets + "manifest.json")
	var directory := assets + "skeletons/"
	var models := Dialogue.read_object(directory + "manifest.json").get("skeletons", {}) as Dictionary
	var source := Dialogue.read_object("res://generated/dam_bs/scene.json")
	if data.get("format") != "prototype.juanita.v1" or data["source_sha256"] != source.get("source", {}).get("sha256"):
		return ERR_INVALID_DATA
	var encounter := EncounterJuanita.new()
	encounter.name = "JuanitaEncounter"
	var cast := Node3D.new()
	cast.name = "Cast"
	_add(encounter, encounter, cast)
	for row: Dictionary in source["placements"]:
		var source_id := str(row["id"])
		if not data["models"].has(source_id):
			continue
		var active := source_id == "apos_0001"
		var actor: Actor = BossJuanita.new() if active else Cast.new()
		actor.name = &"Boss" if active else StringName(source_id)
		actor.source_id = StringName(source_id)
		actor.source_index = int(row["index"])
		actor.parent_id = StringName(row["parent_key"]) if row["parent_key"] != null else &""
		actor.actor_type = int(row["actor_type"])
		actor.parameters = PackedInt32Array(row["parameters"])
		actor.parameter_bytes = PackedByteArray(row["parameter_bytes"])
		actor.flags = int(row["flags"])
		actor.transform = Motion.matrix(row["matrix"])
		_add(encounter, cast, actor)
		var model: Dictionary = models[data["models"][source_id]]
		if not _add_model(encounter, actor, directory, model, 1.4 if active else actor.parameters[2] / 128.0):
			encounter.free()
			return ERR_FILE_MISSING_DEPENDENCIES
		if active:
			_receiver(encounter, actor, "Receiver", Vector3(10, 4, 22))
			(actor.get_node("Receiver/Box") as CollisionShape3D).position.z = -1.0
	var fish := Node3D.new()
	fish.name = "Fish"
	_add(encounter, encounter, fish)
	var template := _fish_variant(directory, models[data["fish"]])
	if template == null:
		encounter.free()
		return ERR_FILE_MISSING_DEPENDENCIES
	encounter.fish_variant = template
	encounter.fish_metadata_path = directory + str(models[data["fish"]]["metadata"])
	if not _water(encounter, data["water"]):
		encounter.free()
		return ERR_FILE_MISSING_DEPENDENCIES
	_current(encounter, data["current"])
	_spray_and_chase_geometry(encounter)
	_presentation(encounter)
	_health_bar(encounter)
	var packed := PackedScene.new()
	var result := packed.pack(encounter)
	encounter.free()
	if result == OK:
		result = DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT_JUANITA.get_base_dir()))
	if result == OK:
		result = ResourceSaver.save(packed, OUTPUT_JUANITA)
	if result == OK:
		print("Baked Juanita with %d authored cast, an instanced fish rig and two native probe masks." % data["models"].size())
	return result


## Add a model. Return [code]false[/code] when there is no packed.
func _add_model(scene: Node3D, actor: Actor, base: String, model: Dictionary, scale: float) -> bool:
	var packed := load(base + str(model["path"])) as PackedScene
	if packed == null:
		return false
	var visual := packed.instantiate() as Node3D
	visual.name = "Model"
	visual.scale = Vector3.ONE * scale
	actor.model_data_path = base + str(model["metadata"])
	_add(scene, actor, visual)
	return true


## Return the fish variant for the supplied arguments.
func _fish_variant(base: String, model: Dictionary) -> PackedScene:
	var fish := Fish.new()
	fish.name = "Fish"
	if not _add_model(fish, fish, base, model, 6.0):
		fish.free()
		return null
	_receiver(fish, fish, "Receiver", Vector3(2, 1, 2))
	var area := fish.get_node("Receiver") as Area3D
	area.collision_layer = 16
	(area.get_node("Box") as CollisionShape3D).position = Vector3.ZERO
	var result := PackedScene.new()
	var error := result.pack(fish)
	fish.free()
	return result if error == OK else null


## Test the water condition for the supplied state.
func _water(scene: Node3D, source: Dictionary) -> bool:
	var texture := load(source["texture"]) as Texture2D
	if texture == null:
		return false
	var water := PortWaterArea.new()
	water.name = "MovingWater"
	water.source_id = &"apos_0002"
	water.footprint = Vector2(source["size"][0], source["size"][1])
	water.water_tag = int(source["tag"])
	water.transform = Motion.matrix(source["matrix"])
	_add(scene, scene, water)
	var material := ShaderMaterial.new()
	material.shader = WATER_SHADER
	material.set_shader_parameter(&"surface_texture", texture)
	material.set_shader_parameter(&"surface_opacity", 192.0 / 255.0)
	var mesh := PlaneMesh.new()
	mesh.size = water.footprint
	mesh.center_offset = Vector3(water.footprint.x * 0.5, 0.0, water.footprint.y * 0.5)
	mesh.material = material
	var view := MeshInstance3D.new()
	view.name = "Surface"
	view.mesh = mesh
	_add(scene, water, view)
	return true


## Update name, source ID, and footprint.
func _current(scene: Node3D, source: Dictionary) -> void:
	var current := PortCurrentVolume.new()
	current.name = "Current"
	current.source_id = &"apos_0016"
	current.footprint = Motion.vector(source["size"])
	current.strength = source["strength"]
	current.transform = Motion.matrix(source["matrix"])
	_add(scene, scene, current)


## Perform the spray and chase geometry step for the build Juanita.
func _spray_and_chase_geometry(scene: Node3D) -> void:
	var collision := Dialogue.read_object("res://generated/dam_bs/collision.json")
	var probes: Array[PackedVector3Array] = [PackedVector3Array(), PackedVector3Array()]
	for row: Dictionary in collision["sections"]:
		if row["dynamic"]:
			continue
		var pose := Motion.matrix(row["matrix"])
		var vertices := PackedVector3Array()
		for local: Array in row["vertices"]:
			vertices.append(pose * Motion.vector(local))
		for face: Array in row["faces"]:
			var mask := int(face[3])
			var a := vertices[int(face[0])]
			var b := vertices[int(face[1])]
			var c := vertices[int(face[2])]
			if (b - a).cross(c - a).length_squared() <= 0.000000001:
				continue
			if mask & 0x8000:
				probes[0].append_array([a, b, c])
			if mask & 0x20400:
				probes[1].append_array([a, b, c])
	_query_shape(scene, &"SpraySight", 128, probes[0])
	_query_shape(scene, &"ChaseWalls", 256, probes[1])


## Update name, collision layer, and collision mask.
func _query_shape(scene: Node3D, name: StringName, layer: int, faces: PackedVector3Array) -> void:
	var body := StaticBody3D.new()
	body.name = name
	body.collision_layer = layer
	body.collision_mask = 0
	_add(scene, scene, body)
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	shape.backface_collision = true
	var collider := CollisionShape3D.new()
	collider.name = &"SourceFaces"
	collider.shape = shape
	_add(scene, body, collider)


## Update name, position, and size.
func _health_bar(scene: Node3D) -> void:
	var health := ProgressBar.new()
	health.name = &"ExposedHealth"
	health.position = Vector2(40, 60)
	health.size = Vector2(300, 30)
	health.max_value = 300
	health.custom_minimum_size = Vector2(300, 30)
	health.show_percentage = false
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color.RED
	health.add_theme_stylebox_override(&"fill", fill)
	health.mouse_filter = Control.MOUSE_FILTER_IGNORE
	health.hide()
	_add(scene, scene.get_node("Presentation"), health)
