extends "res://scripts/placement.gd"
## Authored APOS content and its isolated per-instance state.

## Contact arming state of a cinematic trigger volume.
enum VolumeState { ARMED = -1, WAITING_FOR_EXIT = 0 }
## Movement and endpoint states of a sliding or hinged section.
enum SlideState { CLOSING = 0, CLOSED = 1, OPENING = 2, OPEN = 3 }

## Local translation, rotation and scale of a sampled skeleton joint.
class BonePose:
	var position: Vector3
	var rotation: Quaternion
	var scale: Vector3

## Placement or path index in the imported source table.
@export var source_index: int
## Model data path relative to the owning scene when a node path is expected.
@export var model_data_path: String
## Path to the dynamic section node in this scene.
@export var dynamic_section: NodePath

var source := Transform3D.IDENTITY
var reference := Transform3D.IDENTITY
var initial_position := Vector3.ZERO
var previous := Vector3.ZERO
var path_offset := Vector3.ZERO
var move_target: StringName
var turn_target: StringName
var move_speed := 0.0
var copy_orientation := false
var turn_speed := 0.0
var direction := 1
var cursor := 0.0
var frame := 0
var selector := 0
var counter := 0
var mode := 0
var saved_controller := Vector3i.ZERO
var priority := 128
var volume_state := VolumeState.ARMED
var enabled := true
var running := false
var waiting := false
var camera_remaining := 0.0
var animation: AnimationPlayer
var skeleton: Skeleton3D
var clips: Array = []
var mesh_group_bound := false
var clip := 0
var sample := 0.0
var sample_rate := 0.0
var pose_blend := 1.0
var pose_step := 1.0
var old_pose: Array[BonePose] = []
var slider_state := SlideState.CLOSED
var phase := 0.0
var timer := -1
var angular_phase := Vector3.ZERO
var angular_speed := 0.0
var angular_rate := 0.0
var angular_multiplier := 1.0
var anchor := Vector3.ZERO
var rope_length := 0.0
var guide := Vector3.ZERO
var velocity := Vector3.ZERO
var sound_override := -1
var motion_samples := PackedInt32Array([-1, -1, -1])
var sway_amplitude := 0.0
var sway_tilt := 0.0
var fire_timer := -1

@onready var model: Node3D = get_node_or_null("Model") as Node3D
@onready var shot: Camera3D = get_node_or_null("Shot") as Camera3D


## Perform the initialise step for the cinematic actor.
func initialise() -> void:
	source = transform
	reference = source
	initial_position = source.origin
	previous = initial_position
	enabled = (flags & 2) == 0
	if model != null:
		animation = model.find_child("AnimationPlayer", true, false) as AnimationPlayer
		skeleton = _find_skeleton(model)
		var group_index := 0
		for i in range(4):
			if actor_type != 0xe195 and flags & (16 << i):
				group_index = i + 1
				break
		_select_mesh_group(group_index)


## Select the mesh group. Update visibility.
func _select_mesh_group(index: int) -> void:
	var selected := "SourceGroup%02d" % index
	mesh_group_bound = false
	# The importer can move split skinned meshes beside their source group.
	for group: Node3D in model.find_children("SourceGroup*", "Node3D", true, false):
		var active := String(group.name).get_slice("_", 0) == selected
		group.visible = active
		mesh_group_bound = mesh_group_bound or active


## Find the skeleton.
func _find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node
	for child in node.get_children():
		var match_node := _find_skeleton(child)
		if match_node != null:
			return match_node
	return null


## Publish a 5CC4 attachment using its authored translation scale. The section
## must bind against this same coordinate frame before animation begins.
func update_joint_pose(joint: PortPlacement) -> void:
	var pose := skeleton.get_bone_global_pose(joint.parameters[0])
	pose.origin *= joint.parameters[2] / 128.0
	joint.global_transform = global_transform * pose


## Perform the pose model step for the cinematic actor.
func pose_model() -> void:
	if animation == null or clips.is_empty():
		return
	var metadata: Dictionary = clips[clip]
	var frames: Array = metadata["samples"]
	if frames.is_empty():
		return
	var at := fposmod(sample, float(frames.size())) if clip_loops() else minf(sample, frames.size() - 1.0)
	var name_in_library := StringName(metadata["animation_names"][0])
	if animation.assigned_animation != name_in_library:
		animation.play(name_in_library)
	animation.seek(at / float(metadata["samples_per_second"]), true)
	animation.pause()
	if skeleton != null and pose_blend < 1.0 and old_pose.size() == skeleton.get_bone_count():
		for i in range(old_pose.size()):
			var previous_pose := old_pose[i]
			# Some authored clips collapse hidden bones to zero scale.
			# Use the separate pose channels so rotation stays defined.
			skeleton.set_bone_pose_position(i, previous_pose.position.lerp(skeleton.get_bone_pose_position(i), pose_blend))
			skeleton.set_bone_pose_rotation(i, previous_pose.rotation.slerp(skeleton.get_bone_pose_rotation(i), pose_blend))
			skeleton.set_bone_pose_scale(i, previous_pose.scale.lerp(skeleton.get_bone_pose_scale(i), pose_blend))


## Return whether the current animation repeats according to this actor’s clip data.
func clip_loops() -> bool:
	return ((int(clips[clip]["flags"]) & 1) != 0 or (flags & 0x2000) != 0) and (flags & 0x4000) == 0


## Switch clip. Update position, rotation, and scale.
func switch_clip(next: int, rate_override := -1.0, blend_override := -1.0) -> void:
	if next < 0 or next >= clips.size() or clips[next]["samples"].is_empty():
		return
	old_pose.clear()
	if skeleton != null:
		for i in range(skeleton.get_bone_count()):
			var pose := BonePose.new()
			pose.position = skeleton.get_bone_pose_position(i)
			pose.rotation = skeleton.get_bone_pose_rotation(i)
			pose.scale = skeleton.get_bone_pose_scale(i)
			old_pose.append(pose)
	clip = next
	sample = 0.0
	sample_rate = rate_override if rate_override >= 0.0 else maxf(0.0, parameters[1] / 128.0)
	pose_blend = 0.0
	var ticks := blend_override if blend_override > 0.0 else (15.0 if flags & 0x8000 else 1.0)
	pose_step = 1.0 / ticks


## Advance the clip.
func advance_clip() -> int:
	var samples: Array = clips[clip]["samples"]
	if samples.is_empty():
		return 0
	var before := floori(sample)
	sample += sample_rate
	var after := floori(sample)
	var mask := 0
	if clip_loops():
		before %= samples.size()
		after %= samples.size()
	else:
		before = mini(before, samples.size() - 1)
		if after >= samples.size():
			after = samples.size() - 1
			mask = 0x800000
	while before != after:
		mask |= int(samples[before][1])
		before += 1
		if before == samples.size():
			before = 0
			mask |= 0x800000
	pose_blend = minf(1.0, pose_blend + pose_step)
	pose_model()
	return mask
