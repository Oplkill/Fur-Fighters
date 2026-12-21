class_name PortTrainingTargetPool
extends Node3D
## Native HomeW_L1 range instances and routing to the authored machinery owner.

## Notifies listeners of the bag burst event.
signal bag_burst(source_id: StringName, recipient_id: StringName)

const Bag := preload("res://scripts/combat/training/flour_bag.gd")
const Counter := preload("res://scripts/combat/training/target_counter.gd")
const Rope := preload("res://scripts/combat/training/range_rope.gd")
const Combat := preload("res://scripts/combat/combat_controller.gd")
const DATA := "res://generated/combat/training/homew_l1.json"

## Fingerprint of the source data associated with this resource.
@export var source_sha256: String
## Hit sample audio resource played by this scene.
@export var hit_sample: AudioStreamWAV
## Burst sample audio resource played by this scene.
@export var burst_sample: AudioStreamWAV
## Audio minimum used by the target pool.
@export var audio_minimum := 32.0
## Audio range used by the target pool.
@export var audio_range := 500.0

var _world_receiver: Callable
var _counter: Counter
var _voices: Array[AudioStreamPlayer3D] = []


## Bake the target pool from its source records and scene inputs.
static func bake(level: Node3D, key: StringName) -> PortTrainingTargetPool:
	return _create(level, key, true)


## Spawn a for level.
static func spawn_for_level(level: Node3D, key: StringName) -> PortTrainingTargetPool:
	var existing := level.get_node_or_null("TrainingTargets") as PortTrainingTargetPool
	return existing if existing != null else _create(level, key, false)


## Bind the world.
func bind_world(receiver: Callable) -> void:
	_world_receiver = receiver


## Initialize the target pool after its scene children become available. Connect scene signals.
func _ready() -> void:
	var bags: Dictionary = {}
	_counter = get_node_or_null("Counter") as Counter
	if _counter != null:
		_counter.forward.connect(_relay)
	for child in get_children():
		var bag := child as Bag
		if bag != null:
			bags[bag.source_id] = bag
			bag.burst.connect(_on_burst)
			bag.cue.connect(_on_cue)
	for child in get_children():
		var rope := child as Rope
		if rope != null:
			rope.endpoint = bags.get(rope.bag_id) as Bag


## Respond to the burst event.
func _on_burst(source_id: StringName, recipient_id: StringName) -> void:
	bag_burst.emit(source_id, recipient_id)
	if _counter != null and recipient_id == _counter.source_id:
		_counter.receive(6, 1)


## Perform the relay step for the target pool.
func _relay(target: StringName, message: int, argument: int) -> void:
	if _world_receiver.is_valid():
		_world_receiver.call(target, message, argument)


## Respond to the cue event.
func _on_cue(_source_id: StringName, position_hint: Vector3, is_burst: bool) -> void:
	var sample := burst_sample if is_burst else hit_sample
	if sample == null or DisplayServer.get_name() == "headless":
		return
	var voice := AudioStreamPlayer3D.new()
	voice.bus = &"Effects"
	voice.stream = sample
	voice.unit_size = audio_minimum
	voice.max_distance = audio_range
	add_child(voice)
	voice.global_position = position_hint
	_voices.append(voice)
	voice.finished.connect(_free_voice.bind(voice))
	voice.play()


## Release owned nodes.
func _free_voice(voice: AudioStreamPlayer3D) -> void:
	_voices.erase(voice)
	voice.queue_free()


## Release resources and restore state when the target pool leaves the scene tree.
func _exit_tree() -> void:
	for voice in _voices:
		if is_instance_valid(voice):
			voice.stop()
			voice.stream = null
	_voices.clear()


## Create the target pool.
static func _create(level: Node3D, key: StringName, save_to_scene: bool) -> PortTrainingTargetPool:
	if key != &"homew_l1" or not FileAccess.file_exists(DATA):
		return null
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA))
	if not raw is Dictionary or raw.get("format") != "prototype.training_targets.v1":
		return null
	var data: Dictionary = raw
	var model := load(String(data["model"])) as PackedScene
	if model == null:
		return null
	var pool := PortTrainingTargetPool.new()
	pool.name = "TrainingTargets"
	pool.source_sha256 = str(data["sha256"])
	pool.hit_sample = load(String(data["sounds"]["hit"])) as AudioStreamWAV
	pool.burst_sample = load(String(data["sounds"]["burst"])) as AudioStreamWAV
	pool.audio_minimum = float(data["minimum"])
	pool.audio_range = float(data["range"])
	if pool.hit_sample == null or pool.burst_sample == null:
		pool.free()
		return null
	var count: Dictionary = data["counter"]
	var counter := Counter.new()
	counter.name = "Counter"
	counter.source_id = StringName(count["source_id"])
	counter.parent_id = StringName(count["parent_id"])
	counter.flags = int(count["flags"])
	counter.threshold = int(count["count"])
	pool.add_child(counter)
	for row: Dictionary in data["bags"]:
		var bag := Bag.new()
		bag.name = String(row["source_id"])
		bag.source_id = StringName(row["source_id"])
		bag.parent_id = StringName(row["parent_id"])
		bag.lower_travel = float(row["travel"])
		bag.sync_to_physics = false
		bag.collision_layer = Combat.MASK_RECEIVERS | 1
		bag.collision_mask = 0
		var m: Array = row["matrix"]
		bag.transform = Transform3D(Vector3(m[0], m[1], m[2]), Vector3(m[4], m[5], m[6]),
			Vector3(m[8], m[9], m[10]), Vector3(m[12], m[13], m[14]))
		var collider := CollisionShape3D.new()
		collider.name = "SourceBounds"
		var box := BoxShape3D.new()
		box.size = Vector3(2.0, 3.0, 1.0)
		collider.shape = box
		collider.position = Vector3(0.0, -1.5, -0.5)
		bag.add_child(collider)
		bag.add_child(model.instantiate())
		pool.add_child(bag)
	for row: Dictionary in data["ropes"]:
		var rope := Rope.new()
		rope.name = String(row["source_id"])
		rope.source_id = StringName(row["source_id"])
		rope.bag_id = StringName(row["bag_id"])
		rope.top_id = StringName(row["top_id"])
		rope.width = float(row["width"])
		var tint: Array = row["tint"]
		rope.tint = Color8(tint[0], tint[1], tint[2])
		rope.texture = load(String(row["texture"])) as Texture2D
		if rope.texture == null:
			rope.free()
			pool.free()
			return null
		var origin: Array = row["top"]
		rope.position = Vector3(origin[0], origin[1], origin[2])
		pool.add_child(rope)
	level.add_child(pool)
	if save_to_scene:
		pool.owner = level
		for child in pool.get_children():
			child.owner = level
			if child is Bag:
				for direct_child in child.get_children():
					direct_child.owner = level
	return pool
