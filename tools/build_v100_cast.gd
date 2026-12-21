extends SceneTree
## Bake confirmed Final_L2 cast roles, meshes, and bounded follower geometry.

const CAST := "res://generated/final_l2_story/manifest.json"
const LEVEL := "res://generated/final_l2/scene.json"
const OUTPUT := "res://scenes/v100/cast.tscn"
const StoryActor := preload("res://scripts/machinery/story_actor.gd")
const Beaver := preload("res://scripts/v100/source_beaver.gd")
const Bear := preload("res://scripts/combat/enemies/ordinary_bear.gd")


## Build V-100 cast from the project’s converted data.
func _initialize() -> void:
	call_deferred("_bake")


## Bake the prototype V-100 cast from its source records and scene inputs.
func _bake() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CAST))
	var source: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(LEVEL))
	if data.source_sha256 != source.source.sha256 or FileAccess.file_exists(OUTPUT):
		quit(2)
		return
	var cast := Node3D.new()
	cast.name = "Cast"
	var enemies := PortEnemyPool.new()
	enemies.name = "GateBears"
	enemies.level_key = &"final_l2"
	enemies.source_sha256 = data.source_sha256
	cast.add_child(enemies)
	enemies.owner = cast
	for record: Dictionary in data.bears:
		var bear := Bear.new()
		bear.name = record.id
		bear.source_id = StringName(record.id)
		bear.parent_id = StringName(record.parent_id)
		bear.actor_type = 0xc258
		bear.profile = record.profile
		bear.transform = _matrix(record.matrix)
		if not PortEnemyPool.build_enemy(cast, enemies, bear, true):
			cast.free()
			quit(3)
			return
	for record: Dictionary in data.actors:
		_add_story(cast, record, source.placements)
	var scene := PackedScene.new()
	var result := scene.pack(cast)
	if result == OK:
		result = ResourceSaver.save(scene, OUTPUT)
	cast.free()
	if result == OK:
		print("The V-100: 2 editable E195 actor rigs and 3 exact C258 A52E producers.")
	quit(0 if result == OK else 4)


## Add a story. Update name, placement ID, and transform.
func _add_story(cast: Node3D, record: Dictionary, placements: Array) -> void:
	var source_id := StringName(record.id)
	var is_beaver := source_id == &"apos_0086"
	var actor: StoryActor = Beaver.new() if is_beaver else StoryActor.new()
	var source: Dictionary = placements[String(source_id).get_slice("_", 1).to_int()]
	actor.name = "Beaver" if is_beaver else "Viggo"
	actor.placement_id = source_id
	actor.transform = _matrix(record.matrix)
	actor.construction_shift = actor.transform.origin - _matrix(source.matrix).origin
	actor.model_data_path = "res://generated/" + record.metadata
	cast.add_child(actor)
	actor.owner = cast
	var mesh_scene := load("res://generated/" + record.model) as PackedScene
	var model := mesh_scene.instantiate() as Node3D
	model.name = "Model"
	actor.add_child(model)
	model.owner = cast
	if not is_beaver:
		return
	var body := CharacterBody3D.new()
	body.name = "Body"
	body.top_level = true
	body.transform = actor.transform
	body.collision_layer = 0
	body.collision_mask = 1
	actor.add_child(body)
	body.owner = cast


## Decode the authored matrix into a Godot transform.
func _matrix(m: Array) -> Transform3D:
	return Transform3D(Vector3(m[0], m[1], m[2]), Vector3(m[4], m[5], m[6]),
		Vector3(m[8], m[9], m[10]), Vector3(m[12], m[13], m[14]))
