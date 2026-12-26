extends SkeletonModifier3D
## Layer the imported ready-arm pose onto locomotion, then aim the arm and weapon as one unit.
## The exported SKL rigs use absolute sibling joints, not a hierarchical arm IK chain.

const Animations := preload("res://scripts/player_animations.gd")

var controller: Node3D
var _poses: Dictionary[int, Transform3D] = {}
var _shoulder := -1
var _weapon := -1
var _socket_rotation := Basis.IDENTITY
var _base_poses: Dictionary[int, Transform3D] = {}
var _written_poses: Dictionary[int, Transform3D] = {}


func configure(owner_controller: Node3D, animator: AnimationPlayer, character: int) -> void:
	controller = owner_controller
	_shoulder = controller._shoulder_bone
	_weapon = controller._weapon_bone
	# These source rigs use the opposite roll convention for their weapon joint.
	# Normalize the socket, not the whole flipper/arm or the first-person model.
	_socket_rotation = Basis(Vector3.UP, PI) if int(controller._profile.get("flip_guide", 0)) != 0 else Basis.IDENTITY
	var skeleton := get_skeleton()
	var name := Animations.track_name(character, Animations.WEAPON_HOLD_CLIPS[character])
	if skeleton == null or not animator.has_animation(name):
		return
	var indices: Array[int] = []
	for source_index: int in controller._profile["arm"]:
		var bone := skeleton.find_bone("joint_%02d" % source_index)
		if bone >= 0:
			indices.append(bone)
	if not indices.has(_weapon):
		indices.append(_weapon)
	var clip := animator.get_animation(name)
	for bone in indices:
		var pose := skeleton.get_bone_rest(bone)
		for track in clip.get_track_count():
			var path := clip.track_get_path(track)
			if path.get_subname_count() == 0 or path.get_subname(0) != skeleton.get_bone_name(bone):
				continue
			match clip.track_get_type(track):
				Animation.TYPE_POSITION_3D:
					pose.origin = clip.position_track_interpolate(track, 0.0)
				Animation.TYPE_ROTATION_3D:
					pose.basis = Basis(clip.rotation_track_interpolate(track, 0.0)).scaled(pose.basis.get_scale())
				Animation.TYPE_SCALE_3D:
					pose.basis = pose.basis.orthonormalized().scaled(clip.scale_track_interpolate(track, 0.0))
		_poses[bone] = pose


func holds_weapon() -> bool:
	return is_instance_valid(controller) and _poses.has(_shoulder) and _poses.has(_weapon) \
		and controller.selected_weapon != 0 and not controller.owns_melee_animation() \
		and controller._shooter.has_method(&"allows_weapon_pose") \
		and controller._shooter.allows_weapon_pose()


## Physics firing uses the same authored ready anchor as the rendered hand, without writing bones.
func source_anchor(hold: bool) -> Transform3D:
	var skeleton := get_skeleton()
	var pose := skeleton.get_bone_global_pose(_weapon)
	if hold and _poses.has(_weapon):
		pose = _poses[_weapon]
		pose.origin += skeleton.get_bone_global_pose(_shoulder).origin - _poses[_shoulder].origin
	pose.basis *= _socket_rotation
	var world := skeleton.global_transform * pose
	return Transform3D(world.basis.orthonormalized(), world.origin)


## Run after AnimationPlayer so it cannot overwrite the aimed hand later in the render frame.
func _process_modification_with_delta(_delta: float) -> void:
	release_pose()
	if not is_instance_valid(controller) or controller._pose_weapon.is_empty() \
			or not is_instance_valid(controller._mounted):
		return
	var skeleton := get_skeleton()
	var hold := holds_weapon()
	var source := source_anchor(hold)
	var anchor := source
	if hold and controller._pose_aim:
		var pivot := (skeleton.global_transform * skeleton.get_bone_global_pose(_shoulder)).origin
		# Aim is solved on the physics clock. Render-time animation only needs the same
		# rigid rotation around its current shoulder, not another iterative ray/aim solve.
		anchor.basis = controller._pose_rotation * source.basis
		anchor.origin = pivot + controller._pose_rotation * (source.origin - pivot)
	if hold:
		var offset := skeleton.get_bone_global_pose(_shoulder).origin - _poses[_shoulder].origin
		var rotation := anchor * source.affine_inverse()
		var inverse := skeleton.global_transform.affine_inverse()
		for bone in _poses:
			_base_poses[bone] = skeleton.get_bone_pose(bone)
			var pose := _poses[bone]
			pose.origin += offset
			skeleton.set_bone_global_pose(bone, inverse * rotation * skeleton.global_transform * pose)
			_written_poses[bone] = skeleton.get_bone_pose(bone)
	controller._position_mount(anchor, controller._pose_weapon)


## Static/omitted animation tracks may retain our last frame's writes. Restore
## only unchanged outputs, never a new pose supplied by AnimationPlayer or melee.
func release_pose() -> void:
	var skeleton := get_skeleton()
	if skeleton != null:
		for bone in _written_poses:
			if skeleton.get_bone_pose(bone).is_equal_approx(_written_poses[bone]):
				skeleton.set_bone_pose(bone, _base_poses[bone])
	_base_poses.clear()
	_written_poses.clear()
