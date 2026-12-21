extends "res://scripts/cinematics/cinematic_actor.gd"
## F52F growth and 9A02 pose sampling for the authored downstairs rigs.

## Stable ID of the placement that controls this node.
@export var placement_id: StringName

var source_actor: PortPlacement
var _scale_units := 0.0
var _scale_target := 0.0
var _live_parent: Node3D
var _parent_offset: Transform3D
var _scale_step := 0.0


## Connect the story rig to the source actor and the live parent. Return false when its required
## bindings cannot be resolved.
func bind(actor: PortPlacement, parent: Node3D = null) -> bool:
	if actor == null or actor.actor_type not in [0xf52f, 0x9a02] or actor.parameters.size() != 4:
		return false
	var metadata: Variant = JSON.parse_string(FileAccess.get_file_as_string(model_data_path))
	if not metadata is Dictionary or not metadata.get("clips") is Array or metadata.clips.is_empty():
		return false
	source_actor = actor
	source_id = actor.source_id
	actor_type = actor.actor_type
	flags = actor.flags
	parameters = actor.parameters
	global_transform = actor.global_transform
	if parent != null and flags & 1 and actor_type == 0x9a02:
		_live_parent = parent
		_parent_offset = parent.global_transform.affine_inverse() * global_transform
	initialise()
	if skeleton == null or animation == null:
		return false
	clips = metadata.clips
	_scale_units = parameters[2]
	_scale_target = _scale_units
	sample = parameters[3] if actor_type == 0x9a02 else 0.0
	sample_rate = parameters[1] / 128.0 if flags & (2 if actor_type == 0xf52f else 8) else 0.0
	visible = actor_type == 0xf52f or not bool(flags & 0x100)
	model.scale = Vector3.ONE * (_scale_units / 128.0)
	pose_model()
	return true


## Route an incoming message to the story rig.
func receive(message: int, argument: int) -> void:
	match message:
		6:
			switch_clip(argument, parameters[1] / 128.0, 15.0 if flags & 0x8000 else 1.0)
		7:
			if actor_type == 0xf52f and parameters[3] > 0:
				_scale_target = parameters[2] * argument
				_scale_step = absf(_scale_units - _scale_target) / parameters[3]
			elif actor_type == 0x9a02:
				sample_rate = 0.0
		17: visible = true
		18: visible = false


## Advance the story rig by the supplied simulation ticks.
func advance(ticks: int, send: Callable) -> void:
	if _live_parent != null:
		global_transform = _live_parent.global_transform * _parent_offset
	for tick in ticks:
		if actor_type == 0xf52f:
			_scale_units = move_toward(_scale_units, _scale_target, _scale_step)
			model.scale = Vector3.ONE * (_scale_units / 128.0)
		var events := advance_clip()
		if actor_type != 0x9a02:
			continue
		if events & 0x800000:
			if flags & 2 and not source_actor.parent_id.is_empty():
				send.call(source_actor.parent_id, 6, 0)
			if flags & 0x200:
				visible = false
		if flags & 0x1000 and not source_actor.parent_id.is_empty():
			for bit in range(4):
				if events & (1 << bit):
					send.call(source_actor.parent_id, 6, bit + 1)
