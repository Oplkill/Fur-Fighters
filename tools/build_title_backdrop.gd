extends "res://tools/build_machinery.gd"
## Build the retained Front APOS/SCPT system as a Godot viewport scene.

const Title := preload("res://scripts/interface/title_backdrop.gd")
const SOURCE := "res://generated/front/"
const OUTPUT := "res://scenes/title_backdrop.tscn"
const OWNERS := [0xb679, 0x9a41, 0xe4cc, 0xf11a, 0x88e1, 0x0b4f]


## Build title backdrop from the project’s converted data.
func _initialize() -> void:
	if FileAccess.file_exists(OUTPUT) and "--replace" not in OS.get_cmdline_user_args():
		push_error("Preserve editable Front before rebuilding.")
		quit(2)
		return
	var source: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SOURCE + "scene.json"))
	var graph: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SOURCE + "level.gltf"))
	if source.level_key != "front":
		quit(1)
		return
	var title := Title.new()
	title.name = "TitleBackdrop"
	title.script_tracks = RECORDS.tracks(source.scripts, source.placements)
	RECORDS.placements(title, source.placements)
	var data := load(SOURCE + "level.gltf") as PackedScene
	var geometry := data.instantiate() as Node3D
	geometry.name = "Geometry"
	title.add_child(geometry)
	geometry.owner = title
	var screen := Camera3D.new()
	screen.name = "Camera"
	screen.current = true
	screen.fov = rad_to_deg(2.0 * atan(240.0 / 640.0))
	title.add_child(screen)
	screen.owner = title
	var machinery := Node3D.new()
	machinery.name = "Machinery"
	title.add_child(machinery)
	machinery.owner = title
	var transforms: Dictionary[String, Transform3D] = {}
	for section in graph.nodes:
		if section.get("extras", {}).get("dynamic", false):
			transforms[section.name] = _matrix(section.matrix)
	for actor in source.placements:
		if int(actor.actor_type) not in OWNERS:
			continue
		var section := "dynamic_%04d" % int(actor.parameters[0])
		if not transforms.has(section):
			continue
		var part := _create_motion(actor, section, transforms[section], false, false)
		part.source_motion_parameters = PackedInt32Array(actor.parameters)
		part.mechanism_flags = int(actor.flags)
		machinery.add_child(part)
		part.owner = title
	var packed := PackedScene.new()
	var result := packed.pack(title)
	title.free()
	if result == OK:
		result = ResourceSaver.save(packed, OUTPUT)
	quit(0 if result == OK else 1)
