extends SceneTree
## Bake source cutscenes as native scenes and configure them without playback.

const Director := preload("res://scripts/cinematics/homew_director.gd")
const SkyLayers := preload("res://scripts/cinematics/homew_sky.gd")
const Actor := preload("res://scripts/cinematics/cinematic_actor.gd")
const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const SourcePath := preload("res://scripts/cinematics/cinematic_path.gd")
const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const FinaleTower := preload("res://scripts/cinematics/finale_tower.gd")
const MODEL_DIRECTORY := "res://generated/skeletons/"
const SCENES := "res://scenes/cinematics/"
const DYNAMIC_OWNER_TYPES := [0x1a43, 0xb679, 0xe4cc, 0x88e1, 0x2e56, 0x5628, 0x832f, 0x0b4f]


## Build cinematic from the project’s converted data.
func _initialize() -> void:
	call_deferred("_build")


## Build the prototype cinematic from its source records and scene inputs.
func _build() -> void:
	var arguments := OS.get_cmdline_user_args()
	var keys: Array[StringName] = []
	for argument in arguments:
		if not argument.begins_with("--"):
			keys.append(StringName(argument))
	if keys.is_empty():
		keys.append(&"homew_cs")
	for key in keys:
		var code := _build_one(key, arguments)
		if code != 0:
			quit(code)
			return
	quit()


## Build one. Release owned nodes and connect scene signals.
func _build_one(key: StringName, arguments: PackedStringArray) -> int:
	if not Director.MOVIE_LEVELS.has(key):
		push_error("Unrecognized cinematic " + String(key))
		return 2
	var output := SCENES + String(key) + ".tscn"
	var check_only := "--check" in arguments
	if not check_only and FileAccess.file_exists(output) and "--replace" not in arguments:
		push_error("%s native scene already exists. Preserve editor changes or explicitly pass --replace." % key)
		return 2
	var build_result := _create(key, output) if not check_only else OK
	if build_result != OK:
		push_error("%s scene bake failed with error %d." % [key, build_result])
		return 1
	var packed := ResourceLoader.load(output, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if packed == null:
		return 1
	var cinematic := packed.instantiate() as Director
	root.add_child(cinematic)
	cinematic.playback_fault.connect(func(detail: String): push_error(detail))
	var result := cinematic.configure("en", 0)
	if result == OK:
		print("%s scene loaded and prepared without playback: %d APOS, %d SCPT, %d WPTS." % [
			key, cinematic.get_node("Actors").get_child_count(), cinematic.script_tracks.size(),
			cinematic.get_node("Paths").get_child_count(),
		])
	cinematic.free()
	return 0 if result == OK else 1


## Create the build cinematic.
func _create(key: StringName, output: String) -> Error:
	var directory := Dialogue.ROOT + String(key) + "/"
	var source := Dialogue.read_object(directory + "scene.json")
	var models := Dialogue.read_object(MODEL_DIRECTORY + "manifest.json")
	var geometry := load(directory + "level.gltf") as PackedScene
	if source.get("level_key") != String(key) or geometry == null:
		return ERR_FILE_CORRUPT
	var director := Director.new()
	director.name = key
	director.level_key = key
	director.section_level_id = int(Director.MOVIE_LEVELS[key])
	_add_environment(director)
	if not _add_sky(director, key):
		director.free()
		return ERR_FILE_NOT_FOUND
	var imported := geometry.instantiate()
	imported.name = "Geometry"
	_add(director, director, imported)
	director.script_tracks = _tracks(source["scripts"], source["placements"])
	var paths := Node3D.new()
	paths.name = "Paths"
	_add(director, director, paths)
	for i in range(source["paths"].size()):
		var record: Dictionary = source["paths"][i]
		var path := SourcePath.new()
		path.name = "Path_%04d" % i
		path.source_index = i
		for point: Array in record["points"]:
			path.points.append(Motion.vector(point))
		_add(director, paths, path)
	var actors := Node3D.new()
	actors.name = "Actors"
	_add(director, director, actors)
	var bindings: Dictionary = models.get("actor_bindings", {}).get(String(key), {})
	var owners := _section_owners(key, source["placements"])
	var seen := {}
	for record: Dictionary in source["placements"]:
		var result := _actor(director, actors, imported, record, models, bindings, owners, seen)
		if result != OK:
			director.free()
			return result
	if seen.size() != owners.size():
		push_error("%s dynamic section ownership did not match source." % key)
		director.free()
		return ERR_FILE_CORRUPT
	if key == &"homew_bs":
		var finale := _add_finale_geometry(director, actors)
		if finale != OK:
			director.free()
			return finale
	_add_presentation(director)
	var packed := PackedScene.new()
	var result := packed.pack(director)
	director.free()
	if result != OK:
		return result
	return ResourceSaver.save(packed, output)


## Return the section owners for the supplied arguments.
func _section_owners(key: StringName, placements: Array) -> Dictionary:
	var owners := {}
	for record: Dictionary in placements:
		var actor_type := int(record["actor_type"])
		var binds := actor_type in DYNAMIC_OWNER_TYPES
		binds = binds or (key != &"homew_cs" and actor_type == 0x9a41)
		binds = binds or (key not in [&"homew_cs", &"newyk_cs"] and actor_type == 0xf11a)
		if binds:
			owners[int(record["parameters"][0])] = StringName(record["id"])
	return owners


## Return [code]ERR_FILE_NOT_FOUND[/code] when [code]model_info.is_empty()[/code].
func _actor(director: Director, actors: Node3D, geometry: Node, record: Dictionary, models: Dictionary, bindings: Dictionary, owners: Dictionary, seen: Dictionary) -> Error:
	var actor := Actor.new()
	actor.source_id = StringName(record["id"])
	actor.source_index = int(record["index"])
	actor.name = "%s_%04x" % [actor.source_id, int(record["actor_type"])]
	actor.parent_id = StringName(record["parent_key"]) if record["parent_key"] != null else &""
	actor.actor_type = int(record["actor_type"])
	actor.flags = int(record["flags"])
	actor.parameters = PackedInt32Array(record["parameters"])
	actor.parameter_bytes = PackedByteArray(record["parameter_bytes"])
	actor.transform = Motion.matrix(record["matrix"])
	_add(director, actors, actor)
	if owners.get(actor.parameters[0], &"") == actor.source_id:
		var section_key := "dynamic_%04d" % actor.parameters[0]
		var section := geometry.find_child(section_key, true, false)
		if section == null or seen.has(section_key):
			push_error("Missing or duplicate dynamic section " + section_key)
			return ERR_FILE_CORRUPT
		seen[section_key] = true
		actor.dynamic_section = director.get_path_to(section)
	if actor.actor_type == Director.Family.MODEL or bindings.has(record["id"]):
		var reference := str(bindings.get(record["id"], ""))
		var model_info: Dictionary = models.get("skeletons", {}).get(reference, {})
		if model_info.is_empty():
			return ERR_FILE_NOT_FOUND
		var packed_model := load(MODEL_DIRECTORY + str(model_info["path"])) as PackedScene
		if packed_model == null:
			return ERR_FILE_NOT_FOUND
		var model := packed_model.instantiate() as Node3D
		model.name = "Model"
		model.scale = Vector3.ONE if actor.actor_type == Director.Family.FINALE_NPC else Vector3.ONE * actor.parameters[2] / 128.0
		actor.model_data_path = MODEL_DIRECTORY + str(model_info["metadata"])
		_add(director, actor, model)
		actor.visible = (actor.flags & 0x100) == 0
	if actor.actor_type == Director.Family.SHOT:
		var shot := Camera3D.new()
		shot.name = "Shot"
		# Original view multiplies the inverse shot by diag(1,-1,-1).
		shot.rotation_degrees.x = 180.0
		shot.fov = rad_to_deg(2.0 * atan(240.0 / 640.0))
		shot.near = 0.2
		shot.far = 20000.0
		_add(director, actor, shot)
	return OK


## Return the tracks for the supplied arguments.
func _tracks(records: Array, placements: Array) -> Array[PortScriptTrack]:
	var tracks: Array[PortScriptTrack] = []
	for record: Dictionary in records:
		var track := PortScriptTrack.new()
		track.source_id = StringName(record["id"])
		track.last_frame = int(record["last_frame"])
		for row: Array in record["commands"]:
			var command := PortScriptCommand.new()
			command.frame = int(row[0])
			command.message = int(row[1])
			command.argument = int(row[2])
			command.target_index = int(row[3])
			if command.target_index >= 0:
				command.target_id = StringName(placements[command.target_index]["id"])
			command.selector = int(row[4])
			track.commands.append(command)
		tracks.append(track)
	return tracks


## Add a finale geometry. Return [code]ERR_FILE_MISSING_DEPENDENCIES[/code] when
## [code]tower_source.is_empty() or water_source.is_empty() or water_shader == null[/code].
func _add_finale_geometry(director: Director, actors: Node3D) -> Error:
	var media := Dialogue.read_object(SCENES + "homew_bs_media.json")
	var tower_source: Dictionary = media.get("tower", {})
	var water_source: Array = media.get("water", [])
	var water_shader := load("res://scripts/water_surface.gdshader") as Shader
	if tower_source.is_empty() or water_source.is_empty() or water_shader == null:
		return ERR_FILE_MISSING_DEPENDENCIES
	var tower_actor: Actor
	for actor: Actor in actors.get_children():
		if actor.source_id == StringName(tower_source["source_id"]):
			tower_actor = actor
			break
	var texture := load(tower_source["texture"]) as Texture2D
	if tower_actor == null or tower_actor.actor_type != Director.Family.TOWER or texture == null:
		return ERR_FILE_MISSING_DEPENDENCIES
	var tower := FinaleTower.new()
	tower.name = "Tower"
	tower.source_id = tower_actor.source_id
	tower.profile_scale = tower_source["scale"]
	tower.scroll_texture = texture
	tower.outside = _profiles(tower_source["outside"])
	tower.inside = _profiles(tower_source["inside"])
	_add(director, tower_actor, tower)
	var water := Node3D.new()
	water.name = "Water"
	_add(director, director, water)
	for row: Dictionary in water_source:
		var area := PortWaterArea.new()
		area.source_id = StringName(row["source_id"])
		area.name = area.source_id
		area.transform = Motion.matrix(row["matrix"])
		area.footprint = Vector2(row["size"][0], row["size"][1])
		area.water_tag = int(row["tag"])
		_add(director, water, area)
		if row["texture"] == null:
			continue
		var surface_texture := load(row["texture"]) as Texture2D
		if surface_texture == null:
			return ERR_FILE_MISSING_DEPENDENCIES
		var size := area.footprint
		var flags := int(row["flags"])
		var opacity := 0x70 if flags & 0x100 else (0xff if flags & 0x80 else 0xc0)
		var material := ShaderMaterial.new()
		material.shader = water_shader
		material.set_shader_parameter(&"surface_opacity", opacity / 255.0)
		material.set_shader_parameter(&"surface_texture", surface_texture)
		var mesh := PlaneMesh.new()
		mesh.size = size
		mesh.center_offset = Vector3(size.x * 0.5, 0, size.y * 0.5)
		mesh.material = material
		var instance := MeshInstance3D.new()
		instance.name = "Surface"
		instance.mesh = mesh
		_add(director, area, instance)
	return OK


## Return the profiles for the supplied arguments.
func _profiles(rows: Array) -> Array[PackedVector3Array]:
	var profiles: Array[PackedVector3Array] = []
	for row: Array in rows:
		var points := PackedVector3Array()
		for v: Array in row:
			points.append(Motion.vector(v))
		profiles.append(points)
	return profiles


## Add a sky. Return [code]false[/code] when there is no packed.
func _add_sky(director: Director, key: StringName) -> bool:
	var sky := SkyLayers.new()
	sky.name = "SkyLayers"
	var media := SCENES + String(key) + "_media.json"
	var source: Dictionary = Dialogue.read_object(media).get("sky", {})
	if source.is_empty():
		sky.free()
		return false
	sky.rotation_per_tick = Motion.vector(source["rotation"])
	var rgb: Array = source["fog_rgb"]
	sky.fog_color = Color8(rgb[0], rgb[1], rgb[2])
	sky.fog_radius = source["radius"]
	sky.fog_density = source["fog_density"]
	var slots: Array = source.get("slots", ["sky2", "sky"])
	sky.rotating_layer = slots.find("sky")
	sky.separate_views = key == &"newyk_cs"
	_add(director, director, sky)
	for file: String in source["paths"]:
		var packed := load(Dialogue.ROOT + file) as PackedScene
		if packed == null:
			return false
		_add(director, sky, packed.instantiate())
	return true


## Add an environment. Update name, environment, and background mode.
func _add_environment(director: Director) -> void:
	var node := WorldEnvironment.new()
	node.name = "Environment"
	node.environment = Environment.new()
	node.environment.background_mode = Environment.BG_COLOR
	node.environment.background_color = Color.BLACK
	node.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	node.environment.ambient_light_color = Color.WHITE
	_add(director, director, node)


## Add a presentation. Update name, color, and mouse filter.
func _add_presentation(director: Director) -> void:
	var presentation := CanvasLayer.new()
	presentation.name = "Presentation"
	_add(director, director, presentation)
	var blank := ColorRect.new()
	blank.name = "Blank"
	blank.color = Color.BLACK
	blank.mouse_filter = Control.MOUSE_FILTER_IGNORE
	blank.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_add(director, presentation, blank)
	if director.level_key == &"homew_bs":
		var fade := ColorRect.new()
		fade.name = "Fade"
		fade.color = Color(192.0 / 255.0, 192.0 / 255.0, 192.0 / 255.0, 0.0)
		fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
		fade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_add(director, presentation, fade)
	var subtitle := Label.new()
	subtitle.name = "Subtitle"
	subtitle.anchor_left = 60.0 / 640.0
	subtitle.anchor_right = 565.0 / 640.0
	subtitle.anchor_top = 378.0 / 480.0
	subtitle.anchor_bottom = 448.0 / 480.0
	subtitle.add_theme_color_override("font_color", Color(1.0, 1.0, 0.85))
	subtitle.add_theme_color_override("font_outline_color", Color.BLACK)
	subtitle.add_theme_constant_override("outline_size", 5)
	subtitle.hide()
	_add(director, presentation, subtitle)
	var voice := AudioStreamPlayer.new()
	voice.name = "VoiceOutput"
	voice.bus = Dialogue.BUS
	_add(director, director, voice)


## Perform the add step for the build cinematic.
func _add(root_node: Node, ancestor: Node, node: Node) -> void:
	ancestor.add_child(node)
	node.owner = root_node
