extends "res://scripts/cinematics/cinematic_actor.gd"
## City F52F uses a parent-relative pose, hundredth-scale units and SKL samples.

const Rope := preload("res://scripts/combat/training/range_rope.gd")

## Stable ID of the placement that controls this node.
@export var placement_id: StringName
## Tether ID used to resolve the authored recipient.
@export var tether_id: StringName
## Tether texture used by the city gorilla.
@export var tether_texture: Texture2D

var _parent_pose: Node3D
var _relative_pose: Transform3D
var _size := 0.0
var _size_goal := 0.0
var _size_rate := 0.0


## Connect the city gorilla to the authored world. Return false when its required bindings cannot be
## resolved.
func bind(world: PortAuthoredWorld) -> bool:
	var placement: PortPlacement = world._placements.get(placement_id)
	if placement == null or placement.actor_type != 0xf52f or placement.parameters[3] <= 0:
		return false
	var metadata: Variant = JSON.parse_string(FileAccess.get_file_as_string(model_data_path))
	if not metadata is Dictionary or not metadata.get("clips") is Array or metadata.clips.is_empty():
		return false
	_parent_pose = world.placement_node(placement.parent_id)
	var authored_parent: PortPlacement = world._placements.get(placement.parent_id)
	if _parent_pose == null or authored_parent == null:
		return false
	source_id = placement_id
	actor_type = placement.actor_type
	flags = placement.flags
	parameters = placement.parameters
	global_transform = placement.global_transform
	_relative_pose = authored_parent.global_transform.affine_inverse() * global_transform
	initialise()
	if skeleton == null or animation == null:
		return false
	_select_mesh_group(0)
	clips = metadata.clips
	if not _bind_tether(world):
		return false
	_size = parameters[2]
	_size_goal = _size
	sample_rate = parameters[1] * 0.01 if flags & 2 else 0.0
	advance(0)
	pose_model()
	return world.bind_live_placement(placement_id, self)


## Bind the tether. Return whether the request succeeded. Return [code]false[/code] when there is no
## endpoint.
func _bind_tether(world: PortAuthoredWorld) -> bool:
	var source: PortPlacement = world._placements.get(tether_id)
	if source == null or source.actor_type != 0x966a or source.parent_id != placement_id \
			or source.parameters.size() != 4 or tether_texture == null:
		return false
	var anchor := StringName("apos_%04d" % source.parameters[0])
	var endpoint := world.placement_node(anchor)
	if endpoint == null:
		return false
	var tether := Rope.new()
	tether.name = "Tether"
	tether.source_id = tether_id
	tether.top_id = placement_id
	tether.endpoint = endpoint
	tether.width = source.parameters[1] / 128.0
	tether.texture = tether_texture
	var tint := source.parameters[3]
	tether.tint = Color8(tint & 255, (tint >> 8) & 255, (tint >> 16) & 255)
	add_child(tether)
	return true


## Route an incoming message to the city gorilla.
func receive(message: int, argument: int) -> void:
	match message:
		6: switch_clip(argument, parameters[1] * 0.01, 0.0)
		7:
			_size_goal = parameters[2] * argument
			_size_rate = absf(_size_goal - _size) / parameters[3]
		17: visible = true
		18: visible = false


## Advance the city gorilla by the supplied simulation ticks.
func advance(ticks: int) -> void:
	global_transform = _parent_pose.global_transform * _relative_pose
	_size = move_toward(_size, _size_goal, _size_rate * ticks)
	model.scale = Vector3.ONE * (_size * 0.01)
	if visible:
		for tick in ticks:
			advance_clip()
