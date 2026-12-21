extends "res://tools/build_juanita.gd"
## Build the editable authored late-boss encounter scenes.

const EncounterClaude := preload("res://scripts/bosses/claude_encounter.gd")
const BossClaude := preload("res://scripts/bosses/claude_boss.gd")
const EncounterEsmerelda := preload("res://scripts/bosses/esmerelda_encounter.gd")
const BossEsmerelda := preload("res://scripts/bosses/esmerelda_boss.gd")
const EncounterWinnieMai := preload("res://scripts/bosses/winnie_mai_encounter.gd")
const BossWinnie := preload("res://scripts/bosses/winnie_boss.gd")
const BossMai := preload("res://scripts/bosses/mai_boss.gd")
const EncounterViggo := preload("res://scripts/bosses/viggo_encounter.gd")
const BossViggo := preload("res://scripts/bosses/viggo_boss.gd")
const Valve := preload("res://scripts/bosses/viggo_valve.gd")
const CLAUDE_MASKS := {128: 0x8000, 256: 0x20400, 512: 0xe700}
const ANGKR_MASKS := {128: 0x8000, 512: 0xe700, 1024: 0x2000}


## Build late bosses from the project’s converted data.
func _initialize() -> void:
	var arguments := OS.get_cmdline_user_args()
	var result := _build_chapter(arguments[0]) if arguments.size() == 1 else ERR_INVALID_PARAMETER
	if result != OK:
		push_error("Late boss scene bake: " + error_string(result))
	quit(0 if result == OK else 1)


## Build chapter. Return [code]ERR_ALREADY_EXISTS[/code] when
## [code]FileAccess.file_exists(output)[/code].
func _build_chapter(key: String) -> Error:
	if key not in ["space_bs", "dino_bs", "angkr_bs", "final_bs"]:
		return ERR_INVALID_PARAMETER
	var output := "res://scenes/bosses/%s.tscn" % key
	if FileAccess.file_exists(output):
		return ERR_ALREADY_EXISTS
	var data := Dialogue.read_object(EncounterClaude.ASSETS % key)
	var model_dir := (EncounterClaude.ASSETS % key).get_base_dir() + "/skeletons/"
	var models := Dialogue.read_object(model_dir + "manifest.json").get("skeletons", {}) as Dictionary
	var source := Dialogue.read_object("res://generated/%s/scene.json" % key)
	if data.get("format") != "prototype.late_boss.v1" or data.get("source_sha256") != source.get("source", {}).get("sha256"):
		return ERR_INVALID_DATA
	var encounter: Node3D
	match key:
		"space_bs": encounter = EncounterClaude.new()
		"dino_bs": encounter = EncounterEsmerelda.new()
		"angkr_bs": encounter = EncounterWinnieMai.new()
		"final_bs": encounter = EncounterViggo.new()
	encounter.name = &"LateBossEncounter"
	encounter.level_key = StringName(key)
	var cast := Node3D.new()
	cast.name = &"Cast"
	_add(encounter, encounter, cast)
	for row: Dictionary in source["placements"]:
		var source_id := str(row["id"])
		if not data["models"].has(source_id):
			continue
		var actor: Actor
		var actor_name := StringName(source_id)
		var scale := float(row["parameters"][2]) / 128.0
		match int(row["actor_type"]):
			0x9047:
				actor = BossClaude.new()
				actor_name = &"Boss"
				scale = 1.0
			0x66b6:
				actor = BossEsmerelda.new()
				actor_name = &"Boss"
				scale = 5.0
			0xb909:
				actor = BossWinnie.new()
				actor_name = &"Winnie"
				scale = 20.0
			0x5379:
				actor = BossMai.new()
				actor_name = &"Mai"
				scale = 10.0
			0x4152:
				actor = BossViggo.new()
				actor_name = &"LastArena" if int(row["flags"]) & 1 else &"FirstArena"
				scale = 1.5
			_:
				actor = Cast.new()
				if int(row["actor_type"]) in [0xe195, 0x0b30]:
					scale = 1.0
		actor.name = actor_name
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
		if not _add_model(encounter, actor, model_dir, model, scale):
			encounter.free()
			return ERR_FILE_MISSING_DEPENDENCIES
		if actor is BossClaude:
			_receiver(encounter, actor, "Receiver", Vector3(4, 6, 4))
			var prop := load(data["dome"]["path"]) as PackedScene
			if prop == null:
				encounter.free()
				return ERR_FILE_MISSING_DEPENDENCIES
			var dome := prop.instantiate() as Node3D
			dome.name = &"Dome"
			_add(encounter, actor, dome)
		elif actor is BossWinnie:
			_receiver(encounter, actor, "Receiver", Vector3(8.0, 16.0, 8.0))
			(actor.get_node("Receiver/Box") as CollisionShape3D).position = Vector3(0.0, 24.0, -4.0)
		elif actor is BossMai:
			_receiver(encounter, actor, "Receiver", Vector3(3.0, 4.0, 3.0))
			(actor.get_node("Receiver/Box") as CollisionShape3D).position.y = 1.0
		elif actor is BossViggo:
			_receiver(encounter, actor, "Receiver", Vector3(3.0, 7.5, 3.0))
			if actor.flags & 1 and not _add_valves(encounter, actor, data["valves"]):
				encounter.free()
				return ERR_FILE_MISSING_DEPENDENCIES
	if key == "space_bs" and not _claude_presentation(encounter, data):
		encounter.free()
		return ERR_FILE_MISSING_DEPENDENCIES
	if key == "dino_bs" and not _esmerelda_shells(encounter as EncounterEsmerelda, data):
		encounter.free()
		return ERR_FILE_MISSING_DEPENDENCIES
	_presentation(encounter)
	if key == "space_bs":
		_static_queries(encounter, key, CLAUDE_MASKS)
	elif key == "angkr_bs":
		_static_queries(encounter, key, ANGKR_MASKS)
	var packed := PackedScene.new()
	var result := packed.pack(encounter)
	encounter.free()
	if result == OK:
		result = ResourceSaver.save(packed, output)
	if result == OK:
		print("%s: %d authored cast placements and editable encounter resources" % [key, data["models"].size()])
	return result


## Test the claude presentation condition for the supplied state.
func _claude_presentation(encounter: Node3D, data: Dictionary) -> bool:
	var audio := load(data["stream"]["path"]) as AudioStreamOggVorbis
	if audio == null:
		return false
	var ambient := AudioStreamPlayer.new()
	ambient.name = &"SuitStream"
	ambient.stream = audio
	ambient.volume_db = -80.0
	_add(encounter, encounter, ambient)
	return true


## Test the esmerelda shells condition for the supplied state.
func _esmerelda_shells(encounter: EncounterEsmerelda, data: Dictionary) -> bool:
	encounter.shell_scene = load(data["shell"]["path"]) as PackedScene
	if encounter.shell_scene == null:
		return false
	var shells := Node3D.new()
	shells.name = &"Shells"
	_add(encounter, encounter, shells)
	return true


## Add valves. Return [code]false[/code] when [code]off == null or on == null[/code].
func _add_valves(scene: Node3D, actor: Actor, data: Dictionary) -> bool:
	var off := load(data["off"]) as PackedScene
	var on := load(data["on"]) as PackedScene
	if off == null or on == null:
		return false
	for index in range(4):
		var valve := Valve.new()
		valve.name = "Valve_%02d" % index
		valve.ordinal = index
		valve.source_offset = Motion.vector(data["offsets"][index])
		valve.source_forward = Motion.vector(data["directions"][index])
		valve.monitoring = false
		valve.collision_layer = 0
		valve.collision_mask = 0
		_add(scene, actor, valve)
		var active := on.instantiate() as Node3D
		active.name = &"On"
		_add(scene, valve, active)
		var inactive := off.instantiate() as Node3D
		inactive.name = &"Off"
		_add(scene, valve, inactive)
		var shape := BoxShape3D.new()
		shape.size = Vector3.ONE * 2.0
		var collision := CollisionShape3D.new()
		collision.name = &"SourceBounds"
		collision.shape = shape
		_add(scene, valve, collision)
	return true


## Perform the static queries step for the build late bosses.
func _static_queries(scene: Node3D, key: String, masks: Dictionary) -> void:
	var collision := Dialogue.read_object("res://generated/%s/collision.json" % key)
	var faces: Dictionary[int, PackedVector3Array] = {}
	for layer: int in masks:
		faces[layer] = PackedVector3Array()
	for row: Dictionary in collision["sections"]:
		if row["dynamic"]:
			continue
		var pose := Motion.matrix(row["matrix"])
		var vertices := PackedVector3Array()
		for local: Array in row["vertices"]:
			vertices.append(pose * Motion.vector(local))
		for face: Array in row["faces"]:
			var flags := int(face[3])
			var a := vertices[int(face[0])]
			var b := vertices[int(face[1])]
			var c := vertices[int(face[2])]
			if (b - a).cross(c - a).length_squared() <= 0.000000001:
				continue
			for layer: int in masks:
				if flags & masks[layer]:
					faces[layer].append_array([a, b, c])
	for layer: int in masks:
		_query_shape(scene, StringName("SourceQuery_%04x" % masks[layer]), layer, faces[layer])
