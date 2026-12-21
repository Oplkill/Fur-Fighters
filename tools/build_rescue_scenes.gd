extends SceneTree
## Build command for rescue child placements, rubble passages and rescue animation references.

const DIRECTORY := "res://scenes/rescues/"
const ADDITIONAL := "res://scenes/additional_rescues/"
const DIG_DIRECTORY := "res://scenes/dig_passages/"
const CHILD := preload("res://scenes/rescue_child.tscn")
const RELEASED_CHILD := preload("res://scenes/museum/released_child.tscn")
const DIG_MODEL := "res://generated/models/rubble/rubble.glb"
const DIG_AUDIO := "res://generated/audio/samples/furfighters/sample_0026.wav"


## Build rescue scenes from the project’s converted data.
func _initialize() -> void:
	var path := "res://generated/rescues/catalog.json"
	var catalog: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not catalog is Dictionary or catalog.get("format") != "prototype.rescues.v1":
		push_error("The rescue catalog or child model is unavailable.")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIRECTORY))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ADDITIONAL))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIG_DIRECTORY))
	for index in range(catalog.profiles.size()):
		var profile_path := "res://generated/characters/profiles/%d.tres" % index
		var profile := load(profile_path) as PortCharacterProfile
		if profile == null:
			quit(1)
			return
		var updated := false
		if profile.rescue_animation.is_empty():
			profile.rescue_animation = StringName(catalog.profiles[index])
			updated = true
		if index == 0 and profile.dig_animations.is_empty():
			for action: Dictionary in catalog.dig_animations:
				profile.dig_animations.append(StringName(action.clip))
				profile.dig_rates.append(float(action.rate))
			updated = true
		if updated and ResourceSaver.save(profile, profile_path) != OK:
			quit(1)
			return
	for key: String in catalog.levels:
		if _build(DIRECTORY + key + ".tscn", &"Rescues", catalog.levels[key], key) != OK:
			push_error("Cannot bake ordinary rescues for " + key)
			quit(1)
			return
	for key: String in catalog.get("special", {}):
		if _build(ADDITIONAL + key + ".tscn", &"AdditionalRescues", catalog.special[key], key) != OK:
			push_error("Cannot bake specialized rescues for " + key)
			quit(1)
			return
	for key: String in catalog.get("dig_passages", {}):
		if _build_digs(key, catalog.dig_passages[key]) != OK:
			push_error("Cannot bake rubble passages for " + key)
			quit(1)
			return
	quit()


## Build the prototype rescue scenes from its source records and scene inputs.
func _build(output: String, node_name: StringName, placements: Array, key: String) -> Error:
	if FileAccess.file_exists(output):
		return OK
	var layer := Node3D.new()
	layer.name = node_name
	for entry: Dictionary in placements:
		var species_index := int(entry.species)
		if not species_index in PortRescueChild.Species.values():
			layer.free()
			return ERR_FILE_CORRUPT
		var template := RELEASED_CHILD if key == "newyk_l3" and entry.id == "apos_0124" else CHILD
		var child := template.instantiate() as PortRescueChild
		child.source_id = StringName(entry.id)
		child.name = "Child_" + str(entry.id)
		child.persistent_id = int(entry.pid)
		child.species = species_index as PortRescueChild.Species
		if int(entry.character) != PortRescueChild.character_for_species(child.species):
			child.required_character = int(entry.character) as PortRescueChild.Rescuer
		child.flags = int(entry.get("flags", 0))
		child.parent_id = &"" if entry.get("parent") == null else StringName(entry.parent)
		child.follows_parent = bool(entry.get("attached", false))
		var m: Array = entry.matrix
		child.transform = Transform3D(Vector3(m[0], m[1], m[2]), Vector3(m[4], m[5], m[6]),
			Vector3(m[8], m[9], m[10]), Vector3(m[12], m[13], m[14]))
		layer.add_child(child)
		child.owner = layer
	var scene := PackedScene.new()
	var result := scene.pack(layer)
	layer.free()
	if result == OK:
		result = ResourceSaver.save(scene, output)
	if result == OK:
		print("%s: %d rescues" % [output, placements.size()])
	return result


## Add a to level. Update scene file path and owner.
static func add_to_level(level: Node3D, path: String) -> void:
	if not ResourceLoader.exists(path, "PackedScene"):
		return
	var layer := (load(path) as PackedScene).instantiate()
	# Keep the folder and placements local while each child's own scene stays instanced.
	layer.scene_file_path = ""
	level.add_child(layer)
	layer.owner = level
	for node in layer.find_children("*", "", true, false):
		if node.owner == layer:
			node.owner = level


## Build digs. Return [code]ERR_FILE_MISSING_DEPENDENCIES[/code] when [code]model == null or effect
## == null[/code].
func _build_digs(key: String, placements: Array) -> Error:
	var output := DIG_DIRECTORY + key + ".tscn"
	if FileAccess.file_exists(output):
		return OK
	var model := load(DIG_MODEL) as PackedScene
	var effect := load(DIG_AUDIO) as AudioStreamWAV
	if model == null or effect == null:
		return ERR_FILE_MISSING_DEPENDENCIES
	var sites := PortDigPassages.new()
	sites.name = "DigPassages"
	sites.effect = effect
	var sound := AudioStreamPlayer.new()
	sound.name = "Sound"
	sites.add_child(sound)
	sound.owner = sites
	var screen := CanvasLayer.new()
	screen.name = "Overlay"
	screen.layer = 4
	sites.add_child(screen)
	screen.owner = sites
	var fade := ColorRect.new()
	fade.name = "Fade"
	fade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fade.color = Color(0, 0, 0, 0)
	screen.add_child(fade)
	fade.owner = sites
	for entry: Dictionary in placements:
		var node := PortDigPassage.new()
		node.name = "Rubble_" + str(entry.id)
		node.source_id = StringName(entry.id)
		node.destination_id = &"" if entry.target == null else StringName(entry.target)
		var m: Array = entry.matrix
		node.transform = Transform3D(Vector3(m[0], m[1], m[2]), Vector3(m[4], m[5], m[6]),
			Vector3(m[8], m[9], m[10]), Vector3(m[12], m[13], m[14]))
		sites.add_child(node)
		node.owner = sites
		var mesh := model.instantiate()
		mesh.name = "Rubble"
		node.add_child(mesh)
		mesh.owner = sites
	var packed := PackedScene.new()
	var result := packed.pack(sites)
	sites.free()
	if result == OK:
		result = ResourceSaver.save(packed, output)
	if result == OK:
		print("%s: %d authored dig sites" % [key, placements.size()])
	return result
