extends SceneTree
## Bake one converted data set as a native editable level. Inputs stay reusable.

const LEVEL_SCRIPT := preload("res://scripts/level_entry.gd")
const RECORDS := preload("res://tools/scene_records.gd")
const PICKUP_BAKER := preload("res://tools/build_pickup_scenes.gd")
const RESCUE_BAKER := preload("res://tools/build_rescue_scenes.gd")
const COLLISION_SCENE := preload("res://tools/collision_scene.gd")
const EXIT_SCRIPT := preload("res://scripts/campaign_exit.gd")
const BODY_FACE := 0x200
const PROJECTILE_FACE := 0x400
const CAMERA_FACE := 0x100
const COMPOUND_TOILET_DOORS := [&"apos_0190", &"apos_0195", &"apos_0197",
	&"apos_0626", &"apos_0627", &"apos_0628"]
const TOILET_FLUSH_LEAD := 12


## Build one named level or the playable batch selected by the command-line arguments.
func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		_usage()
		return
	if args[0] == "--all-playable":
		quit(_build_playable())
	elif args[0].is_valid_identifier():
		quit(_build(args[0]))
	else:
		_usage()


## Perform the usage step for the build level.
func _usage() -> void:
	push_error("Usage: --script res://tools/build_level.gd -- LEVEL_KEY|--all-playable")
	quit(2)


## Build only missing playable scenes and preserve existing editor-authored scenes.
func _build_playable() -> int:
	var catalog: Dictionary = _read_object("res://generated/navigation.json").get("levels", {})
	var keys := catalog.keys()
	keys.sort()
	var failures: Array[String] = []
	var built := 0
	var preserved := 0
	for key: String in keys:
		if catalog[key].get("scene_mode") not in ["LEVEL", "SELECT", "BOSS"]:
			continue
		if FileAccess.file_exists("res://scenes/levels/" + key + ".tscn"):
			preserved += 1
			continue
		if not FileAccess.file_exists("res://generated/" + key + "/scene.json"):
			failures.append(key)
			continue
		if _build(key) == 0:
			built += 1
		else:
			failures.append(key)
	print("Playable scene batch: %d built, %d preserved, %d unavailable." % [built, preserved, failures.size()])
	if not failures.is_empty():
		push_warning("Unavailable scenes: " + ", ".join(failures))
	return 1 if built + preserved == 0 else 0


## Assemble a native level with editable placements and external resource references.
func _build(key: String) -> int:
	var directory := "res://generated/" + key
	var source := _read_object(directory + "/scene.json")
	var navigation: Dictionary = _read_object("res://generated/navigation.json").get("levels", {}).get(key, {})
	var collision := _read_object(directory + "/collision.json")
	var music_map: Dictionary = _read_object("res://generated/audio/manifest.json").get("level_music", {})
	var geometry := load(directory + "/level.gltf") as PackedScene
	if source.get("format") != "prototype.level.v1" or source.get("level_key") != key \
			or source.get("entries", []).is_empty() or geometry == null or collision.is_empty():
		push_error("Incomplete level inputs for " + key)
		return 1

	var level := LEVEL_SCRIPT.new() as PortLevelEntry
	level.name = key
	level.level_key = key
	level.mode = PortLevelEntry.mode_from_source(StringName(str(navigation.get("scene_mode", ""))))
	level.intro_key = StringName(str(navigation.get("intro_key", "")))
	var slots: Array = music_map.get(key, {}).get("character_slots", [])
	if not slots.is_empty():
		var track := str(slots[0].get("exported", ""))
		var track_path := "res://generated/audio/" + track
		if not track.is_empty() and ResourceLoader.exists(track_path):
			level.music = load(track_path) as AudioStreamOggVorbis
	var environment := WorldEnvironment.new()
	environment.name = "Environment"
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color(0.12, 0.14, 0.16)
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color.WHITE
	_add(level, environment)
	var imported := geometry.instantiate()
	imported.name = "Geometry"
	_add(level, imported)

	var start := Marker3D.new()
	start.name = "PlayerEntry"
	var native_pose := _matrix(source.entries[0].matrix)
	var heading := native_pose.basis.z
	heading.y = 0.0
	if heading.is_zero_approx():
		level.free()
		push_error("Invalid horizontal LPTS heading for " + key)
		return 1
	start.transform = Transform3D(Basis.looking_at(heading), native_pose.origin)
	_add(level, start)
	level.player_entry = start
	level.script_tracks = RECORDS.tracks(source.get("scripts", []), source.get("placements", []))
	if key == "dam_l1":
		_sequence_compound_toilets(level.script_tracks)
	level.source_text = PackedStringArray(source.get("text", []))
	_add_paths(level, source.get("paths", []))
	var pickup_path := "res://scenes/pickups/%s.tscn" % key
	var pickup_layer: Node
	if ResourceLoader.exists(pickup_path, "PackedScene"):
		pickup_layer = (load(pickup_path) as PackedScene).instantiate()
		_add(level, pickup_layer)
		if pickup_layer.has_node("Tokens"):
			level.set_editable_instance(pickup_layer, true)
	var token_data := _read_object(directory + "/tokens.json")
	if (pickup_layer == null or not pickup_layer.has_node("Tokens")) \
			and token_data.get("source_sha256") == source.source.sha256:
		level.tokens = PICKUP_BAKER.add_tokens(level, token_data.get("tokens", []))

	RECORDS.placements(level, source.get("placements", []))

	_add_exits(level, navigation.get("exits", []))

	var collision_root := Node3D.new()
	collision_root.name = "Collision"
	_add(level, collision_root)
	var face_count := 0
	for section: Dictionary in collision.get("sections", []):
		if bool(section.dynamic):
			continue
		var basis := _matrix(section.matrix)
		var vertices := PackedVector3Array()
		for vertex: Array in section.vertices:
			vertices.append(basis * _vector(vertex))
		var body_faces := PackedVector3Array()
		var shared_faces := PackedVector3Array()
		var projectile_faces := PackedVector3Array()
		var body_flags := PackedInt32Array()
		var movement_flags := PackedInt32Array()
		var projectile_flags := PackedInt32Array()
		var camera_faces := PackedVector3Array()
		for face: Array in section.faces:
			var a := vertices[int(face[0])]
			var b := vertices[int(face[1])]
			var c := vertices[int(face[2])]
			if (b - a).cross(c - a).length_squared() < 0.000000001:
				continue
			var flags := int(face[3])
			if flags & BODY_FACE and flags & PROJECTILE_FACE:
				shared_faces.append_array([a, b, c])
				body_flags.append(flags)
			elif flags & BODY_FACE:
				body_faces.append_array([a, b, c])
				movement_flags.append(flags)
			elif flags & PROJECTILE_FACE:
				projectile_faces.append_array([a, b, c])
				projectile_flags.append(flags)
			if flags & CAMERA_FACE:
				camera_faces.append_array([a, b, c])
		face_count += (body_faces.size() + shared_faces.size()) / 3
		var suffix := str(section.id).validate_node_name()
		_add_collision(level, collision_root, "Body_" + suffix, shared_faces, 1 | 8, body_flags)
		_add_collision(level, collision_root, "Movement_" + suffix, body_faces, 1, movement_flags)
		_add_collision(level, collision_root, "Projectile_" + suffix, projectile_faces, 8, projectile_flags)
		_add_collision(level, collision_root, "Camera_" + suffix, camera_faces, 2)
	if face_count == 0:
		level.free()
		push_error("No static movement faces for " + key)
		return 1
	var collision_error := COLLISION_SCENE.externalize(level, collision_root, "levels", key)
	if collision_error != OK:
		level.free()
		push_error("Cannot save collision for %s: %s" % [key, error_string(collision_error)])
		return 1
	collision_root = level.get_node("Collision") as Node3D
	var unowned_path := "res://scenes/unowned_collision/%s.tscn" % key
	if ResourceLoader.exists(unowned_path, "PackedScene"):
		var unowned := (load(unowned_path) as PackedScene).instantiate()
		collision_root.add_child(unowned)
		unowned.owner = level
	var machinery_path := "res://scenes/machinery/%s.tscn" % key
	if ResourceLoader.exists(machinery_path, "PackedScene"):
		var machinery := (load(machinery_path) as PackedScene).instantiate()
		_add(level, machinery)
		if key == "dam_l2":
			var rolling_path := "res://scenes/rolling_sections/dam_l2.tscn"
			if ResourceLoader.exists(rolling_path, "PackedScene"):
				var wheels := (load(rolling_path) as PackedScene).instantiate()
				machinery.add_child(wheels)
				wheels.owner = level
	var shared_machinery := "res://scenes/shared_machinery/%s.tscn" % key
	if ResourceLoader.exists(shared_machinery, "PackedScene"):
		_add(level, (load(shared_machinery) as PackedScene).instantiate())
	var rolling_attachments := "res://scenes/rolling_attachments/%s.tscn" % key
	var vehicle_parts := "res://scenes/vehicle_parts/%s.tscn" % key
	var attachment_layer: Node3D
	if ResourceLoader.exists(rolling_attachments, "PackedScene"):
		attachment_layer = (load(rolling_attachments) as PackedScene).instantiate() as Node3D
		attachment_layer.name = "RollingAttachments"
		_add(level, attachment_layer)
	if ResourceLoader.exists(vehicle_parts, "PackedScene"):
		if attachment_layer == null:
			attachment_layer = Node3D.new()
			attachment_layer.name = "RollingAttachments"
			_add(level, attachment_layer)
		var parts := (load(vehicle_parts) as PackedScene).instantiate()
		attachment_layer.add_child(parts)
		parts.owner = level
	var story_npcs := "res://scenes/story_npcs/%s.tscn" % key
	if ResourceLoader.exists(story_npcs, "PackedScene"):
		_add(level, (load(story_npcs) as PackedScene).instantiate())
	var actors_path := "res://scenes/actors/%s.tscn" % key
	if ResourceLoader.exists(actors_path, "PackedScene"):
		_add(level, (load(actors_path) as PackedScene).instantiate())
	if key == "homew_l1" and ResourceLoader.exists("res://scenes/undermill/lessons.tscn", "PackedScene"):
		_add(level, (load("res://scenes/undermill/lessons.tscn") as PackedScene).instantiate())
	if key == "newyk_l1" and ResourceLoader.exists("res://scenes/world_quack/briefing.tscn", "PackedScene"):
		_add(level, (load("res://scenes/world_quack/briefing.tscn") as PackedScene).instantiate())
	var patrols_path := "res://scenes/patrols/%s.tscn" % key
	if ResourceLoader.exists(patrols_path, "PackedScene"):
		_add(level, (load(patrols_path) as PackedScene).instantiate())
	for path in ["res://scenes/crocodiles/%s.tscn" % key, "res://scenes/peacocks/%s.tscn" % key,
			"res://scenes/armadillos/%s.tscn" % key,
			"res://scenes/chameleons/%s.tscn" % key,
			"res://scenes/shrimp/%s.tscn" % key,
			"res://scenes/gronda/%s.tscn" % key,
			"res://scenes/foxes/%s.tscn" % key,
			"res://scenes/water_contact_surfaces/%s.scn" % key,
			"res://scenes/enemy_surfaces/%s.scn" % key]:
		if ResourceLoader.exists(path, "PackedScene"):
			_add(level, (load(path) as PackedScene).instantiate())
	var additional_changers := "res://scenes/additional_changers/%s.tscn" % key
	if ResourceLoader.exists(additional_changers, "PackedScene"):
		_add(level, (load(additional_changers) as PackedScene).instantiate())
	var water_path := "res://scenes/water/%s.tscn" % key
	if ResourceLoader.exists(water_path, "PackedScene"):
		_add(level, (load(water_path) as PackedScene).instantiate())
	var ocean_path := "res://scenes/water_motion/%s.tscn" % key
	if ResourceLoader.exists(ocean_path, "PackedScene"):
		_add(level, (load(ocean_path) as PackedScene).instantiate())
	var ambience_path := "res://scenes/ambience/%s.tscn" % key
	if ResourceLoader.exists(ambience_path, "PackedScene"):
		_add(level, (load(ambience_path) as PackedScene).instantiate())
	var probes_path := "res://scenes/projectile_surfaces/%s.tscn" % key
	if ResourceLoader.exists(probes_path, "PackedScene"):
		_add(level, (load(probes_path) as PackedScene).instantiate())
	var rescues_path := "res://scenes/rescues/%s.tscn" % key
	RESCUE_BAKER.add_to_level(level, rescues_path)
	var additional_rescues := "res://scenes/additional_rescues/%s.tscn" % key
	RESCUE_BAKER.add_to_level(level, additional_rescues)
	var digs_path := "res://scenes/dig_passages/%s.tscn" % key
	if ResourceLoader.exists(digs_path, "PackedScene"):
		_add(level, (load(digs_path) as PackedScene).instantiate())
	var quests_path := "res://scenes/quests/%s.tscn" % key
	if ResourceLoader.exists(quests_path, "PackedScene"):
		_add(level, (load(quests_path) as PackedScene).instantiate())
	var court_path := "res://scenes/minigames/%s_basketball.tscn" % key
	if ResourceLoader.exists(court_path, "PackedScene"):
		_add(level, (load(court_path) as PackedScene).instantiate())

	var output := "res://scenes/levels/" + key + ".tscn"
	if FileAccess.file_exists(output):
		level.free()
		push_error("Level already exists. Preserve edits or explicitly move it before rebuilding: " + output)
		return 1
	var packed := PackedScene.new()
	var result := packed.pack(level)
	level.free()
	if result == OK:
		result = ResourceSaver.save(packed, output)
	if result != OK:
		push_error("Cannot save " + output + ": " + error_string(result))
		return 1
	print("Built %s with %d placements and %d static body faces" % [output, source.get("placements", []).size(), face_count])
	return 0


## Add paths. Update name, curve, and owner.
func _add_paths(level: PortLevelEntry, records: Array) -> void:
	if records.is_empty():
		return
	var container := Node3D.new()
	container.name = "AuthoredPaths"
	_add(level, container)
	for record: Dictionary in records:
		var path := Path3D.new()
		path.name = str(record.get("id", "Path_" + str(container.get_child_count()))).validate_node_name()
		path.curve = Curve3D.new()
		for point: Array in record.get("points", []):
			path.curve.add_point(_vector(point))
		container.add_child(path)
		path.owner = level


## Keep the six spatial flush cues at their authored times and start the hinges 12 ticks later.
func _sequence_compound_toilets(tracks: Array[PortScriptTrack]) -> void:
	for track in tracks:
		if track.source_id != &"scpt_0004":
			continue
		for command in track.commands:
			if command.message == 6 and command.target_id in COMPOUND_TOILET_DOORS:
				command.frame += TOILET_FLUSH_LEAD
				track.last_frame = maxi(track.last_frame, command.frame)
		return


## Add exits. Update name, source ID, and destination.
func _add_exits(level: PortLevelEntry, records: Array) -> void:
	var container := Node3D.new()
	container.name = "Exits"
	_add(level, container)
	for record: Dictionary in records:
		if record.get("conditions", {}).get("initialization_disabled_outside_mode_604320_2", false):
			continue
		var portal := EXIT_SCRIPT.new() as PortCampaignExit
		portal.name = "Exit_" + str(record.placement_id)
		portal.source_id = StringName(str(record.placement_id))
		portal.destination = StringName(str(record.destination_key))
		portal.initially_active = bool(record.active)
		portal.contact_enabled = bool(record.contact)
		portal.flags = int(record.flags)
		var required: Variant = record.get("conditions", {}).get("require_private_cumulative_tokens_at_least")
		portal.cumulative_tokens_required = int(required) if required != null else 0
		portal.transform = _matrix(record.matrix)
		var bounds: Array = record.local_bounds
		portal.bounds_min = Vector3(bounds[0], bounds[2], bounds[4])
		portal.bounds_max = Vector3(bounds[1], bounds[3], bounds[5])
		var reference: Variant = record.get("parent_record")
		if reference is Dictionary and reference.get("parent") == null:
			var type: String = reference.get("type", "")
			portal.has_return_reference = type == "0xDF05" or (type == "0x6DE3" and not (int(reference.flags) & 7))
			if portal.has_return_reference:
				portal.return_reference = _vector(reference.position)
		container.add_child(portal)
		portal.owner = level
		level.exits.append(portal)


## Read the object from the requested path. Return an empty record when the data is unavailable.
func _read_object(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return data if data is Dictionary else {}


## Perform the add step for the build level.
func _add(level: Node3D, node: Node) -> void:
	level.add_child(node)
	node.owner = level


## Add a collision. Update backface collision, name, and collision layer.
func _add_collision(level: Node3D, parent: Node3D, key: String,
		faces: PackedVector3Array, layer: int, face_flags := PackedInt32Array()) -> void:
	if faces.is_empty():
		return
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	shape.backface_collision = true
	var body := StaticBody3D.new()
	body.name = key
	body.collision_layer = layer
	body.collision_mask = 0
	if not face_flags.is_empty():
		body.set_meta(&"prototype_face_flags", face_flags)
	parent.add_child(body)
	body.owner = level
	var collider := CollisionShape3D.new()
	collider.name = "Shape"
	collider.shape = shape
	body.add_child(collider)
	collider.owner = level


## Decode the authored matrix into a Godot transform.
func _matrix(values: Array) -> Transform3D:
	return Transform3D(Basis(_vector(values, 0), _vector(values, 4), _vector(values, 8)), _vector(values, 12))


## Return the vector for the supplied arguments.
func _vector(values: Array, offset: int = 0) -> Vector3:
	return Vector3(values[offset], values[offset + 1], values[offset + 2])
