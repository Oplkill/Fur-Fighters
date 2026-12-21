extends SceneTree
## Compile the verified common-handler subset as editable Godot physics scenes.

const BODY_MASK := 0x200
const CAMERA_MASK := 0x100
const PROJECTILE_MASK := 0x400
const ROTOR := 0xe4cc
const SLIDER := 0xb679
const HINGE := 0x9a41
const FOLLOW := 0x88e1
const ATTACHED_MESH := 0x832f
const PATH := 0x1a43
const STEP_TURN := 0xa8cc
const STEP_SLIDE := 0xfca4
const GLASS := 0xb814
const SCRIPTED_PUSH := 0xce90
const BUTTON := 0xbffa
const CONVEYOR := 0x76c3
const UV_SCROLL := 0x0b4f
const ROLLING := 0xec19
const REEL := 0xe945
const CONTACT_SPRING := 0xaf22
const VILLAGE_SUBWAY := [21, 22, 23, 24, 28, 44, 67]
const SHARED_DIRECTORY := "res://scenes/shared_machinery/"
const CONTACT_DIRECTORY := "res://scenes/contact_machinery/"
const ROLLING_DIRECTORY := "res://scenes/rolling_sections/"
const ROLLING_ATTACHMENTS_DIRECTORY := "res://scenes/rolling_attachments/"
const REEL_DIRECTORY := "res://scenes/reel_sections/"
const SPRING_DIRECTORY := "res://scenes/contact_springs/"
const ARENA_DIRECTORY := "res://scenes/arena_logic/"
const ArenaLogic := preload("res://scripts/arena/arena_logic.gd")
const RECORDS := preload("res://tools/scene_records.gd")
const DAMAGEABLE := 0x18d9
const ROCKING := 0xf11a
const WORLD_QUACK_ROCKING := [91, 396, 550, 637, 639, 641, 714]
const AUTHORED_SECTIONS := {
	&"newyk_hb": [13, 14, 15, 16, 95, 96, 118, 119],
	&"dam_hb": [21, 23, 81, 82],
	&"dino_hb": [12, 21, 22, 23, 63],
	&"space_hb": [21, 22, 23, 24, 25, 26, 27, 181, 182, 187, 188],
	&"angkr_hb": [34, 35, 44, 45, 78],
	&"final_hb": [10, 13, 34, 35, 36],
	&"newyk_bs": [4, 5, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 62, 63, 76, 84, 98,
		106, 107, 108, 109, 110, 111, 115, 124, 145, 177, 188, 189, 191, 202],
	&"dam_bs": [0, 4, 8, 17, 23, 30, 62, 72],
	&"space_bs": [1, 2, 3, 4, 16, 21, 49, 55, 90, 91, 92, 93, 94, 95, 96, 97, 98,
		137, 138, 139, 140, 141, 142, 143, 144, 145, 146, 147, 148, 152],
	&"dino_bs": [0, 1, 2, 6, 8, 9, 11, 12, 13, 15, 16, 18, 19, 29, 34, 35, 36, 37,
		51, 52, 53, 54, 55, 56, 57, 58, 89, 106, 119, 120],
	&"angkr_bs": [19, 20, 33, 77, 80, 119],
}

## Output layers produced by the build machinery.
enum Layer { CAMPAIGN, SHARED, CONTACT, VILLAGE, ARENA, ROLLING, REEL, SPRING }

const SUPPLEMENTAL := {
	"--rolling": [Layer.ROLLING, ROLLING_DIRECTORY],
	"--reels": [Layer.REEL, REEL_DIRECTORY],
	"--springs": [Layer.SPRING, SPRING_DIRECTORY],
}


## Build machinery from the project’s converted data.
func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() == 1 and args[0] == "--arenas":
		quit(_build_arenas())
		return
	if args.size() >= 2 and args[0] == "--rolling-attachments":
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ROLLING_ATTACHMENTS_DIRECTORY))
		for key in args.slice(1):
			if key == "--no-mouse-capture":
				continue
			if _build(StringName(key), "", Layer.ROLLING, ROLLING_ATTACHMENTS_DIRECTORY) != OK:
				push_error("Cannot build rolling attachments for " + key)
				quit(1)
				return
		quit(0)
		return
	if args.is_empty() or not FileAccess.file_exists(args[0]):
		push_error("Pass the source prototype/original_scene_plan.hpp and optional map keys after --")
		quit(2)
		return
	var plan := FileAccess.get_file_as_string(args[0]).get_slice("inline std::vector<PushPlan>", 0)
	if args.size() == 2 and args[1] == "--shared":
		quit(_build_shared(plan))
		return
	if args.size() == 2 and args[1] == "--contact":
		quit(_build_contact(plan))
		return
	if args.size() == 2 and args[1] == "--village-subway":
		quit(_build(&"homew_hb", plan, Layer.VILLAGE))
		return
	if args.size() == 3 and SUPPLEMENTAL.has(args[1]):
		var group: Array = SUPPLEMENTAL[args[1]]
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(group[1]))
		quit(_build(StringName(args[2]), plan, group[0]))
		return
	var result := OK
	var maps := args.slice(1) if args.size() > 1 else PackedStringArray(["homew_l1", "homew_hb"])
	for key in maps:
		result = _build(StringName(key), plan)
		if result != OK:
			break
	if result != OK:
		push_error("Cannot build machinery: " + error_string(result))
	quit(0 if result == OK else 1)


## Build shared. Read the resource catalog.
func _build_shared(plan: String) -> int:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SHARED_DIRECTORY))
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://generated/navigation.json"))
	if not data is Dictionary:
		return 1
	for file in DirAccess.get_files_at("res://scenes/levels/"):
		var key := StringName(file.get_basename())
		if not file.ends_with(".tscn") or data.get("levels", {}).get(key, {}).get("scene_mode") != "LEVEL" \
				or key in [&"homew_l1", &"newyk_l1", &"newyk_l2"]:
			continue
		if FileAccess.file_exists(SHARED_DIRECTORY + file):
			continue
		var result := _build(key, plan, Layer.SHARED)
		if result != OK:
			push_error("Cannot build shared source mechanisms for %s: %s" % [key, error_string(result)])
			return 1
	return 0


## Build contact.
func _build_contact(plan: String) -> int:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CONTACT_DIRECTORY))
	for file in DirAccess.get_files_at("res://scenes/levels/"):
		if not file.ends_with(".tscn") or FileAccess.file_exists(CONTACT_DIRECTORY + file):
			continue
		var result := _build(StringName(file.get_basename()), plan, Layer.CONTACT)
		if result != OK:
			push_error("Cannot build contact mechanisms for %s: %s" % [file, error_string(result)])
			return 1
	return 0


## Build arenas.
func _build_arenas() -> int:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ARENA_DIRECTORY))
	for file in DirAccess.get_files_at("res://scenes/arenas/"):
		if not file.ends_with(".tscn") or FileAccess.file_exists(ARENA_DIRECTORY + file):
			continue
		var result := _build(StringName(file.get_basename()), "", Layer.ARENA)
		if result != OK:
			push_error("Cannot build arena logic for %s: %s" % [file, error_string(result)])
			return 1
	return 0


## Build the prototype machinery from its source records and scene inputs.
func _build(key: StringName, plan: String, layer := Layer.CAMPAIGN, output_folder := "") -> Error:
	var shared := layer in [Layer.SHARED, Layer.VILLAGE]
	var contact := layer == Layer.CONTACT
	var arena := layer == Layer.ARENA
	var rolling := layer == Layer.ROLLING
	var reels := layer == Layer.REEL
	var springs := layer == Layer.SPRING
	var directory := "res://generated/%s/" % key
	var scene: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(directory + "scene.json"))
	var collision: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(directory + "collision.json"))
	if scene.level_key != key or collision.source_sha256 != scene.source.sha256:
		return ERR_FILE_CORRUPT
	var graph: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(directory + "level.gltf"))
	var visual_sections: Dictionary[String, Transform3D] = {}
	for node: Dictionary in graph.nodes:
		if node.get("extras", {}).get("dynamic", false):
			visual_sections[node.name] = _matrix(node.matrix)
	var collision_sections: Dictionary[String, Dictionary] = {}
	for section: Dictionary in collision.sections:
		if section.dynamic:
			collision_sections[section.id] = section
	var marker := 'if(key=="%s")return {' % key
	if not arena and output_folder.is_empty() and not plan.contains(marker):
		return OK if contact else ERR_FILE_CORRUPT
	var map_root := Node3D.new()
	map_root.name = "ContactMachinery" if contact else ("SharedMachinery" if shared else "Machinery")
	if rolling:
		map_root.name = "RollingSections"
	elif reels:
		map_root.name = "ReelSections"
	elif springs:
		map_root.name = "ContactSprings"
	var records: Array[Vector3i] = []
	if arena:
		map_root.free()
		var logic := ArenaLogic.new()
		logic.name = "ArenaLogic"
		logic.script_tracks = RECORDS.tracks(scene.scripts, scene.placements)
		RECORDS.placements(logic, scene.placements)
		map_root = logic
		for row: Dictionary in scene.placements:
			if int(row.actor_type) in [BUTTON, ROTOR, SLIDER, HINGE, FOLLOW, GLASS, UV_SCROLL]:
				records.append(Vector3i(row.index, row.actor_type, 1))
	elif rolling and not output_folder.is_empty():
		for row: Dictionary in scene.placements:
			if int(row.actor_type) == ROLLING and row.parent != null and int(row.parameters[1]) > 0:
				records.append(Vector3i(row.index, ROLLING, 1))
	else:
		var owners := plan.get_slice(marker, 1).get_slice(";", 0)
		var expression := RegEx.create_from_string("\\{([0-9]+),0x([a-fA-F0-9]+),([0-3])\\}")
		for raw in expression.search_all(owners):
			records.append(Vector3i(raw.get_string(1).to_int(), raw.get_string(2).hex_to_int(), raw.get_string(3).to_int()))
	# City-specific F11A recipients validated against the runtime section owners.
	if key == &"newyk_l1" and layer == Layer.CAMPAIGN:
		for index in WORLD_QUACK_ROCKING:
			records.append(Vector3i(index, ROCKING, 1))
	for record in records:
		var index := record.x
		if layer == Layer.VILLAGE and index not in VILLAGE_SUBWAY:
			continue
		var type := record.y
		var kind := record.z
		# The Village sliders are claimed by the subway or story controller.
		var scoped_section: bool = index in AUTHORED_SECTIONS.get(key, []) or key == &"final_bs"
		var hub_gate: bool = scoped_section and kind == 1 and type in [
			HINGE, SLIDER, FOLLOW, ROTOR, PATH, DAMAGEABLE, ROCKING
		]
		var authored_push := not contact and scoped_section and kind == 1 and type == SCRIPTED_PUSH
		var city_rocking: bool = key == &"newyk_l1" and kind == 1 and type == ROCKING \
			and index in WORLD_QUACK_ROCKING
		var city := arena or city_rocking or (shared or key in [&"newyk_l1", &"newyk_l2"]) and kind == 1 \
			and type in [HINGE, SLIDER, FOLLOW, ROTOR, STEP_TURN, STEP_SLIDE, GLASS, SCRIPTED_PUSH, PATH]
		if rolling or reels or springs:
			city = kind == 1 and type == (ROLLING if rolling else (REEL if reels else CONTACT_SPRING))
			if not city:
				continue
		elif contact:
			city = kind == 1 and type in [BUTTON, CONVEYOR]
			if not city or (key == &"newyk_l2" and index == 384):
				continue
		elif not ((key == &"homew_l1" and kind == 0 and type in [ROTOR, SLIDER]) \
				or (key == &"homew_hb" and kind == 1 and type == ROTOR) \
				or hub_gate or city or authored_push):
			continue
		var actor: Dictionary = scene.placements[index]
		var section_id := "dynamic_%04d" % int(actor.parameters[0])
		if int(actor.actor_type) != type or (actor.parent != null and not (hub_gate or city or authored_push)) or not visual_sections.has(section_id):
			map_root.free()
			return ERR_FILE_CORRUPT
		var village_wheel: bool = key == &"homew_hb" and index in [47, 75, 76] \
			and scene.source.sha256 == "0999511fd3c40f69aac74d23c8102b0c38020b2bbd421b53ef8bdcaf9c6f097e"
		var motion := _create_motion(actor, section_id, visual_sections[section_id], village_wheel, hub_gate)
		if key == &"dam_l1" and actor.id == "apos_0224":
			motion.allows_stair_step = true
		if city or authored_push:
			motion.city_mechanism = true
			motion.mechanism_flags = int(actor.flags)
			motion.source_motion_parameters = PackedInt32Array(actor.parameters)
			if type == SCRIPTED_PUSH and key == &"newyk_bs" and motion.mechanism_flags & 0x20:
				# The same little_button_on texture is already exported for Dino Downstairs.
				motion.pressed_texture = load("res://generated/dino_l2/textures/195fdf56ee9d005e25b36a52.png") as Texture2D
			elif type == BUTTON and key == &"newyk_l2" and index in [245, 478]:
				# The BFFA constructor stores world endpoints. Parent IDs route messages.
				motion.world_space_button = true
				motion.follow_parent_id = &""
			elif type == HINGE and key == &"newyk_l2" and index == 244:
				motion.authored_motion_audio = true
			elif type == CONVEYOR:
				motion.belt_requires_stationary_section = key == &"newyk_l1"
			if type == GLASS:
				motion.glass_sound = load("res://generated/audio/samples/furfighters/sample_0070.wav") as AudioStreamWAV
		map_root.add_child(motion)
		motion.owner = map_root
		if collision_sections.has(section_id):
			_add_collision(map_root, motion, collision_sections[section_id], kind == 1, key)
	var count := map_root.get_child_count() - (1 if arena else 0)
	if count == 0 and not arena:
		map_root.free()
		return OK if shared or contact else ERR_FILE_CORRUPT
	var folder := "res://scenes/machinery/"
	match layer:
		Layer.ARENA: folder = ARENA_DIRECTORY
		Layer.SHARED, Layer.VILLAGE: folder = SHARED_DIRECTORY
		Layer.CONTACT: folder = CONTACT_DIRECTORY
		Layer.ROLLING: folder = ROLLING_DIRECTORY
		Layer.REEL: folder = REEL_DIRECTORY
		Layer.SPRING: folder = SPRING_DIRECTORY
	var output := (folder if output_folder.is_empty() else output_folder) + String(key) + ".tscn"
	if FileAccess.file_exists(output):
		map_root.free()
		push_error("Preserve authored scene before rebuilding " + output)
		return ERR_ALREADY_EXISTS
	var packed := PackedScene.new()
	var result := packed.pack(map_root)
	map_root.free()
	if result == OK:
		result = ResourceSaver.save(packed, output)
	if result == OK:
		print("%s: %d editable sections" % [output, count])
	return result


## Create a motion. Update name, placement ID, and geometry section.
func _create_motion(actor: Dictionary, section_id: String, visual_pose: Transform3D,
		village_wheel: bool, hub_gate: bool) -> PortSectionMotion:
	var flags := int(actor.flags)
	var node := PortSectionMotion.new()
	node.name = "Section_" + str(actor.id)
	node.placement_id = StringName(actor.id)
	node.geometry_section = NodePath(section_id)
	node.transform = _matrix(actor.matrix)
	node.section_offset = node.transform.affine_inverse() * visual_pose
	node.accepts_script_commands = not village_wheel and int(actor.actor_type) != ATTACHED_MESH
	node.sync_to_physics = false
	node.collision_layer = 0
	node.collision_mask = 0
	if actor.parent != null:
		node.follow_parent_id = StringName(actor.parent_key)
	if int(actor.actor_type) == ROTOR:
		node.motion = PortSectionMotion.Motion.ROTATION
		node.rotation_axes = Vector3(float(bool(flags & 2)), float(bool(flags & 4)), float(bool(flags & 8)))
		node.degrees_per_second = float(actor.parameters[1]) / 128.0
		node.starts_active = not bool(flags & 16)
		node.argument_sets_speed = bool(flags & 32)
		node.ramps_up = bool(flags & 64)
		node.ramps_down = bool(flags & 128)
	elif int(actor.actor_type) == HINGE:
		node.motion = PortSectionMotion.Motion.HINGE
		node.hinge_angle_degrees = float(actor.parameters[1]) / 128.0
		node.hinge_flags = flags
		node.hinge_close_delay = int(actor.parameters[3])
		node.slide_duration = absf(float(actor.parameters[2])) / 30.0
	elif int(actor.actor_type) in [FOLLOW, ATTACHED_MESH]:
		node.motion = PortSectionMotion.Motion.FOLLOW
		node.follow_flags = flags if int(actor.actor_type) == FOLLOW else 0
	elif int(actor.actor_type) == PATH:
		node.motion = PortSectionMotion.Motion.PATH
	elif int(actor.actor_type) == STEP_TURN:
		node.motion = PortSectionMotion.Motion.STEP_TURN
	elif int(actor.actor_type) == STEP_SLIDE:
		node.motion = PortSectionMotion.Motion.STEP_SLIDE
	elif int(actor.actor_type) == GLASS:
		node.motion = PortSectionMotion.Motion.GLASS
	elif int(actor.actor_type) == SCRIPTED_PUSH:
		node.motion = PortSectionMotion.Motion.SCRIPTED_PUSH
	elif int(actor.actor_type) == BUTTON:
		node.motion = PortSectionMotion.Motion.BUTTON
	elif int(actor.actor_type) == CONVEYOR:
		node.motion = PortSectionMotion.Motion.CONVEYOR
	elif int(actor.actor_type) == UV_SCROLL:
		node.motion = PortSectionMotion.Motion.UV_SCROLL
	elif int(actor.actor_type) == ROLLING:
		node.motion = PortSectionMotion.Motion.ROLLING
		node.rolling_radius = float(actor.parameters[1]) / 128.0
	elif int(actor.actor_type) == REEL:
		node.motion = PortSectionMotion.Motion.REEL
	elif int(actor.actor_type) == CONTACT_SPRING:
		node.motion = PortSectionMotion.Motion.CONTACT_SPRING
	elif int(actor.actor_type) == DAMAGEABLE:
		node.motion = PortSectionMotion.Motion.DAMAGEABLE
		node.mechanism_flags = flags
		node.source_motion_parameters = PackedInt32Array(actor.parameters)
	elif int(actor.actor_type) == ROCKING:
		node.motion = PortSectionMotion.Motion.ROCKING
		node.mechanism_flags = flags
		node.source_motion_parameters = PackedInt32Array(actor.parameters)
	else:
		node.motion = PortSectionMotion.Motion.SLIDE
		node.slide_distance = -float(actor.parameters[1]) / 128.0
		node.slide_duration = absf(float(actor.parameters[2])) / 30.0
		node.eased_slide = hub_gate and bool(flags & 8)
	return node


## Add a collision. Update name, sync to physics, and collision mask.
func _add_collision(root_node: Node3D, motion: PortSectionMotion,
		section: Dictionary, bound: bool, key: StringName, physical_object := false) -> void:
	var to_actor := motion.transform.affine_inverse() * _matrix(section.matrix)
	var vertices := PackedVector3Array()
	for vector: Array in section.vertices:
		vertices.append(to_actor * _vector(vector))
	var faces_by_layer: Dictionary[int, PackedVector3Array] = {}
	var flags_by_layer: Dictionary[int, PackedInt32Array] = {}
	for face: Array in section.faces:
		var flags := int(face[3])
		if not bound and not (flags & PROJECTILE_MASK):
			continue
		var a := vertices[int(face[0])]
		var b := vertices[int(face[1])]
		var c := vertices[int(face[2])]
		if (b - a).cross(c - a).length_squared() < 0.000000001:
			continue
		var layer := int(bool(flags & BODY_MASK)) | (2 * int(bool(flags & CAMERA_MASK))) \
			| (8 * int(bool(flags & PROJECTILE_MASK)))
		if physical_object:
			layer |= 32 * int(bool(flags & 0x1000))
			layer |= 64 * int(bool(flags & 0xe700) and not bool(flags & 0x500))
			layer |= 1024 * int(bool(flags & 0x2000))
		if key in [&"dam_bs", &"space_bs", &"angkr_bs"]:
			layer |= 128 * int(bool(flags & 0x8000)) | 256 * int(bool(flags & 0x20400))
		if key in [&"space_bs", &"angkr_bs"]:
			layer |= 512 * int(bool(flags & 0xe700))
		if key == &"angkr_bs":
			layer |= 1024 * int(bool(flags & 0x2000))
		if layer != 0:
			var faces: PackedVector3Array = faces_by_layer.get(layer, PackedVector3Array())
			faces.append_array([a, b, c])
			faces_by_layer[layer] = faces
			if layer & 9:
				var face_flags: PackedInt32Array = flags_by_layer.get(layer, PackedInt32Array())
				face_flags.append(flags)
				flags_by_layer[layer] = face_flags
	for layer in faces_by_layer:
		# Split differing masks so a face remains queryable only on its source layers.
		var body: AnimatableBody3D = motion
		if motion.collision_layer != 0:
			body = AnimatableBody3D.new()
			body.name = "FacesLayer_%d" % layer
			body.sync_to_physics = false
			body.collision_mask = 0
			motion.add_child(body)
			body.owner = root_node
		_add_shape(root_node, body, faces_by_layer[layer], layer)
		if flags_by_layer.has(layer):
			body.set_meta(&"prototype_face_flags", flags_by_layer[layer])


## Add a shape. Update collision layer, backface collision, and name.
func _add_shape(root_node: Node3D, body: AnimatableBody3D, faces: PackedVector3Array, layer: int) -> void:
	body.collision_layer = layer
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	shape.backface_collision = true
	var node := CollisionShape3D.new()
	node.name = "Shape"
	node.shape = shape
	body.add_child(node)
	node.owner = root_node


## Decode the authored matrix into a Godot transform.
func _matrix(values: Array) -> Transform3D:
	return Transform3D(Basis(_vector(values, 0), _vector(values, 4), _vector(values, 8)), _vector(values, 12))


## Return the vector for the supplied arguments.
func _vector(values: Array, offset: int = 0) -> Vector3:
	return Vector3(values[offset], values[offset + 1], values[offset + 2])
