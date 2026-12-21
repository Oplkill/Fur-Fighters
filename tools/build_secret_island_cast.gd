extends SceneTree
## Bake native encounter owners and presentation cast from the retained Secret Island data.

const DATA := "res://generated/final_l3_story/manifest.json"
const LEVEL := "res://generated/final_l3/scene.json"
const OUTPUT := "res://scenes/secret_island/cast.tscn"
const Actor := preload("res://scripts/cinematics/cinematic_actor.gd")
const GeneralProjection := preload("res://scripts/bosses/gwynth_cast.gd")
const Story := preload("res://scripts/machinery/story_actor.gd")
const Guardian := preload("res://scripts/secret_island/guardian_bear.gd")
const Fox := preload("res://scripts/secret_island/guardian_fox.gd")


## Build secret island cast from the project’s converted data.
func _initialize() -> void:
	call_deferred("_bake")


## Bake the prototype secret island cast from its source records and scene inputs.
func _bake() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DATA))
	var source: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(LEVEL))
	if data.source_sha256 != source.source.sha256 or FileAccess.file_exists(OUTPUT):
		quit(2)
		return
	var scene := Node3D.new()
	scene.name = "Cast"
	var dojo := PortEnemyPool.new()
	dojo.name = "Dojo"
	dojo.level_key = &"final_l3"
	dojo.source_sha256 = data.source_sha256
	_own(scene, scene, dojo)
	for record: Dictionary in data.dojo:
		var bear := PortOrdinaryBear.new()
		bear.name = record.id
		bear.source_id = StringName(record.id)
		bear.parent_id = StringName(record.parent)
		bear.actor_type = 0x7327
		bear.profile = record.profile
		bear.transform = _matrix(record.matrix)
		if not PortEnemyPool.build_enemy(scene, dojo, bear, true):
			scene.free()
			quit(3)
			return
	var encounters := Node3D.new()
	encounters.name = "Encounters"
	_own(scene, scene, encounters)
	for record: Dictionary in data.encounters:
		var placement: Dictionary = source.placements[String(record.id).get_slice("_", 1).to_int()]
		if placement.actor_type == 0xab76:
			if not _add_fox(scene, encounters, record, placement):
				scene.free()
				quit(3)
				return
		else:
			var guardian := Guardian.new()
			guardian.name = record.id
			guardian.source_id = StringName(record.id)
			guardian.parent_id = StringName(placement.parent_key)
			guardian.actor_type = placement.actor_type
			guardian.profile = record.profile
			guardian.transform = _matrix(record.matrix)
			if not PortEnemyPool.build_enemy(scene, encounters, guardian, true):
				scene.free()
				quit(3)
				return
	var story := Node3D.new()
	story.name = "Presentation"
	_own(scene, scene, story)
	for record: Dictionary in data.story:
		if record.type == 0xcfcd:
			continue
		var placement: Dictionary = source.placements[String(record.id).get_slice("_", 1).to_int()]
		if not _add_story(scene, story, record, placement):
			scene.free()
			quit(3)
			return
	var packed := PackedScene.new()
	var result := packed.pack(scene)
	if result == OK:
		result = ResourceSaver.save(packed, OUTPUT)
	scene.free()
	if result == OK:
		print("Secret Island: 10 authored Dojo Blue Bears, 7 special encounter owners and 7 presentation rigs.")
	quit(0 if result == OK else 4)


## Add a fox. Return [code]false[/code] when [code]not _add_model(scene, fox,
## record.profile.resources.scene)[/code].
func _add_fox(scene: Node3D, parent: Node3D, record: Dictionary, placement: Dictionary) -> bool:
	var fox := Fox.new()
	fox.name = record.id
	fox.placement_id = StringName(record.id)
	fox.transform = _matrix(record.matrix)
	fox.constructed_height_offset = fox.transform.origin.y - _matrix(placement.matrix).origin.y
	fox.pistol = load(record.profile.weapon_scene) as PackedScene
	fox.max_health = int(record.profile.health)
	fox.native_config_flags = int(record.profile.native_config_flags)
	fox.native_actor_flags = int(record.profile.native_actor_flags)
	fox.collision_layer = 0
	fox.collision_mask = 1
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(record.profile.resources.clips))
	for clip in data.clips:
		var events := PackedInt32Array()
		for sample: Array in clip.samples:
			events.append(int(sample[1]))
		fox.shot_events[int(clip.source_index)] = events
	_own(scene, parent, fox)
	if not _add_model(scene, fox, record.profile.resources.scene):
		return false
	var target := Area3D.new()
	target.name = "ShotTarget"
	target.collision_mask = 0
	target.collision_layer = 16
	_own(scene, fox, target)
	_add_bounds(scene, target, record.profile.bounds, "SourceBounds")
	_add_bounds(scene, fox, record.profile.bounds, "WorldBounds")
	var voice := AudioStreamPlayer3D.new()
	voice.name = "ShotSound"
	voice.bus = &"Effects"
	_own(scene, fox, voice)
	return fox.pistol != null


## Add a story. Update name, source ID, and transform.
func _add_story(scene: Node3D, parent: Node3D, record: Dictionary, placement: Dictionary) -> bool:
	var actor: Actor = GeneralProjection.new() if record.type == 0x0b30 else Story.new()
	actor.name = record.id
	actor.source_id = StringName(record.id)
	actor.transform = _matrix(record.matrix)
	actor.model_data_path = record.resources.clips
	if actor is GeneralProjection:
		actor.actor_type = record.type
		actor.flags = placement.flags
		actor.parameters = PackedInt32Array(placement.parameters)
	else:
		actor.placement_id = StringName(record.id)
		actor.construction_shift = actor.transform.origin - _matrix(placement.matrix).origin
	_own(scene, parent, actor)
	return _add_model(scene, actor, record.resources.scene)


## Add a model. Return [code]false[/code] when there is no model.
func _add_model(scene: Node, parent: Node3D, path: String) -> bool:
	var model := load(path) as PackedScene
	if model == null:
		return false
	var mesh := model.instantiate() as Node3D
	mesh.name = "Model"
	_own(scene, parent, mesh)
	return true


## Add bounds. Update size, name, and shape.
func _add_bounds(scene: Node3D, parent: CollisionObject3D, bounds: Array, label: String) -> void:
	var low := Vector3(bounds[0], bounds[2], bounds[4])
	var high := Vector3(bounds[1], bounds[3], bounds[5])
	var shape := BoxShape3D.new()
	shape.size = high - low
	var body := CollisionShape3D.new()
	body.name = label
	body.shape = shape
	body.position = (high + low) * 0.5
	_own(scene, parent, body)


## Perform the own step for the build secret island cast.
func _own(scene: Node, parent: Node, child: Node) -> void:
	parent.add_child(child)
	child.owner = scene


## Decode the authored matrix into a Godot transform.
func _matrix(m: Array) -> Transform3D:
	return Transform3D(Vector3(m[0], m[1], m[2]), Vector3(m[4], m[5], m[6]),
		Vector3(m[8], m[9], m[10]), Vector3(m[12], m[13], m[14]))
