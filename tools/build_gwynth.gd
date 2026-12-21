extends SceneTree
## Bake the source Gwynth cast, animation racks and two bone-space receiver shapes.

const Encounter := preload("res://scripts/bosses/gwynth_encounter.gd")
const Boss := preload("res://scripts/bosses/gwynth_boss.gd")
const Cast := preload("res://scripts/bosses/gwynth_cast.gd")
const Actor := preload("res://scripts/cinematics/cinematic_actor.gd")
const Effects := preload("res://scripts/bosses/gwynth_effects.gd")
const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const OUTPUT := "res://scenes/bosses/newyk_bs.tscn"


## Build gwynth from the project’s converted data.
func _initialize() -> void:
	var result := _bake()
	if result != OK:
		push_error("Gwynth scene bake: " + error_string(result))
	quit(0 if result == OK else 1)


## Bake the prototype Gwynth from its source records and scene inputs.
func _bake() -> Error:
	if FileAccess.file_exists(OUTPUT):
		return ERR_ALREADY_EXISTS
	var path := Encounter.ASSETS
	var data := Dialogue.read_object(path + "manifest.json")
	var skel_path := path + "skeletons/"
	var models := Dialogue.read_object(skel_path + "manifest.json")
	var source := Dialogue.read_object("res://generated/newyk_bs/scene.json")
	if data.get("format") != "prototype.gwynth.v1" or data["source_sha256"] != source.get("source", {}).get("sha256"):
		return ERR_INVALID_DATA
	var encounter := Encounter.new()
	encounter.name = "GwynthEncounter"
	var cast := Node3D.new()
	cast.name = "Cast"
	_add(encounter, encounter, cast)
	for row: Dictionary in source["placements"]:
		var source_id := str(row["id"])
		if not data["models"].has(source_id):
			continue
		var fight := source_id == String(Encounter.BOSS_ID)
		var actor: Actor = Boss.new() if fight else Cast.new()
		actor.name = &"Boss" if fight else StringName(source_id)
		actor.source_id = StringName(source_id)
		actor.source_index = int(row["index"])
		actor.parent_id = StringName(row["parent_key"]) if row["parent_key"] != null else &""
		actor.parameters = PackedInt32Array(row["parameters"])
		actor.parameter_bytes = PackedByteArray(row["parameter_bytes"])
		actor.actor_type = int(row["actor_type"])
		actor.flags = int(row["flags"])
		var pose: Array = data["cast_pose"].get(source_id, row["matrix"])
		actor.transform = Motion.matrix(pose)
		_add(encounter, cast, actor)
		var reference: Dictionary = models["skeletons"][data["models"][source_id]]
		var packed := load(skel_path + str(reference["path"])) as PackedScene
		if packed == null:
			encounter.free()
			return ERR_FILE_MISSING_DEPENDENCIES
		var visual := packed.instantiate() as Node3D
		visual.name = "Model"
		var factor := 5.0 if fight else (1.0 if actor.actor_type == Cast.GENERAL else actor.parameters[2] / 128.0)
		visual.scale = Vector3.ONE * factor
		actor.model_data_path = skel_path + str(reference["metadata"])
		_add(encounter, actor, visual)
		if fight:
			_receiver(encounter, actor, "BodyReceiver", Vector3(8, 13, 6))
			_receiver(encounter, actor, "MouthReceiver", Vector3(6, 3.5, 4))
	var effect := Effects.new()
	effect.name = "Effects"
	_add(encounter, encounter, effect)
	_presentation(encounter)
	var packed := PackedScene.new()
	var result := packed.pack(encounter)
	encounter.free()
	if result == OK:
		result = DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT.get_base_dir()))
	if result == OK:
		result = ResourceSaver.save(packed, OUTPUT)
	if result == OK:
		print("Baked one Gwynth encounter with %d authored cast and two receivers." % data["models"].size())
	return result


## Resolve the damage or message receiver for the current actor.
func _receiver(scene: Node3D, actor: Node3D, name: String, bounds: Vector3) -> void:
	var area := Area3D.new()
	area.name = name
	area.monitoring = false
	area.collision_layer = 0
	area.collision_mask = 0
	_add(scene, actor, area)
	var shape := BoxShape3D.new()
	shape.size = bounds
	var collider := CollisionShape3D.new()
	collider.name = "Box"
	collider.shape = shape
	collider.position.y = bounds.y * 0.5
	_add(scene, area, collider)


## Update name, offset top, and offset bottom.
func _presentation(scene: Node3D) -> void:
	var ui := CanvasLayer.new()
	ui.name = "Presentation"
	_add(scene, scene, ui)
	var label := Label.new()
	label.name = "Subtitle"
	label.hide()
	label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	label.offset_top = -96.0
	label.offset_bottom = -20.0
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 6)
	_add(scene, ui, label)
	var voice := AudioStreamPlayer.new()
	voice.name = "Voice"
	voice.bus = &"Cinematic"
	_add(scene, scene, voice)


## Perform the add step for the build Gwynth.
func _add(scene: Node, parent: Node, child: Node) -> void:
	parent.add_child(child)
	child.owner = scene
