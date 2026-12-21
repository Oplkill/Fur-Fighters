extends "res://scripts/cinematics/cinematic_actor.gd"
## E195 and 9A02 skeleton states with editable parent links.

## Named operating modes of the story actor.
enum Mode { IDLE = 0, STARTS_ACTIVE = 1, SCRIPTED = 2, MOVING_TO_PARENT = 3, ATTACHED_TO_PARENT = 4, HIDDEN = 6 }

## Stable ID of the placement that controls this node.
@export var placement_id: StringName
## Keep the editable scene transform when binding to the source placement.
@export var use_scene_pose := false
## Construction shift used by the story actor.
@export var construction_shift: Vector3

var _placement: PortPlacement
var _live_parent: Node3D
var _relative: Transform3D
var _state_before_hide := Mode.IDLE


## Resolve the source messages and model. Scene-authored actors can retain their edited initial pose.
func bind(world: PortAuthoredWorld) -> bool:
	_placement = world._placements.get(placement_id)
	if _placement == null or _placement.actor_type not in [0xe195, 0x9a02]:
		return false
	var metadata: Variant = JSON.parse_string(FileAccess.get_file_as_string(model_data_path))
	if not metadata is Dictionary or not metadata.get("clips") is Array or metadata.clips.is_empty():
		return false
	source_id = placement_id
	actor_type = _placement.actor_type
	flags = _placement.flags
	parameters = _placement.parameters
	if not use_scene_pose:
		global_transform = _placement.global_transform
	global_position += construction_shift
	initialise()
	if skeleton == null or animation == null:
		return false
	clips = metadata.clips
	if actor_type == 0xe195:
		_state_before_hide = Mode.ATTACHED_TO_PARENT if flags & 0x100 else (Mode.STARTS_ACTIVE if flags & 1 else Mode.IDLE)
		mode = Mode.HIDDEN if flags & 0x200 else _state_before_hide
		clip = parameters[2]
		sample_rate = parameters[3] / 128.0
		var group_index := 0
		for i in range(4):
			if flags & (2 << i):
				group_index = i + 1
				break
		_select_mesh_group(group_index)
	else:
		mode = Mode.HIDDEN if flags & 0x100 else Mode.IDLE
		sample = parameters[3]
		sample_rate = parameters[1] / 128.0 if flags & 8 else 0.0
		model.scale = Vector3.ONE * parameters[2] / 128.0
	if not _placement.parent_id.is_empty():
		_live_parent = world.placement_node(_placement.parent_id)
		var source_parent: PortPlacement = world._placements.get(_placement.parent_id)
		if _live_parent == null or source_parent == null:
			return false
		_relative = source_parent.global_transform.affine_inverse() * global_transform
	visible = mode != Mode.HIDDEN
	pose_model()
	return true


## Return whether the current animation repeats according to this actor’s clip data.
func clip_loops() -> bool:
	return bool(int(clips[clip]["flags"]) & 1) if actor_type == 0xe195 else super.clip_loops()


## Route an incoming message to the story actor.
func receive(message: int, argument: int) -> void:
	match message:
		6:
			if actor_type == 0x9a02:
				switch_clip(argument, parameters[1] / 128.0, 15.0 if flags & 0x8000 else 0.0)
			else:
				if mode == Mode.IDLE:
					mode = Mode.SCRIPTED
				if mode in [Mode.SCRIPTED, Mode.ATTACHED_TO_PARENT]:
					switch_clip(argument, parameters[3] / 128.0, 10.0)
		7:
			if actor_type == 0x9a02:
				sample_rate = 0.0
		17: mode = _state_before_hide
		18:
			if mode != Mode.HIDDEN:
				_state_before_hide = mode as Mode
			mode = Mode.HIDDEN
	visible = mode != Mode.HIDDEN


## Advance the story actor through one update. The tick count is supplied by the caller.
func step(ticks: int, world: PortAuthoredWorld) -> void:
	if _live_parent != null and ((actor_type == 0x9a02 and flags & 1) or (actor_type == 0xe195 and mode == Mode.ATTACHED_TO_PARENT)):
		global_transform = _live_parent.global_transform * _relative
	_placement.global_transform = global_transform
	if actor_type == 0xe195 and not visible:
		return
	for tick in ticks:
		var events := advance_clip()
		if actor_type == 0x9a02 and events & 0x800000:
			if flags & 2 and not _placement.parent_id.is_empty():
				world._receive(_placement.parent_id, 6, 0)
			if flags & 0x200:
				visible = false
