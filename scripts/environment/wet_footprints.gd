extends RefCounted
## Stamp authored left/right foot contacts for a short time after wading or swimming.

const Ground := preload("res://scripts/climb_motion.gd")
const CAPACITY := 100
const WET_UNITS := 60.0
const RIG_CATALOG := "res://generated/player/manifest.json"
const PRINT_TEXTURE := preload("res://generated/hud/wet-footprint.png")
const CONTACT_CLIPS := [&"forward", &"forward_fast", &"backward", &"strafe_left", &"strafe_right"]
# Contact joint table used by the two foot events in the source skeletons.
const FOOT_JOINTS := [[32, 31, 28, 32, 30, 32], [37, 36, 24, 36, 26, 37]]

var _player: PortCampaignPlayer
var _depth: Callable
var _rig: Node3D
var _animation: AnimationPlayer
var _skeleton: Skeleton3D
var _rig_records: Dictionary = {}
var _clips: Dictionary = {}
var _wet := 0.0
var _was_grounded := false
var _last_clip: StringName
var _last_position := 0.0
var _quad: QuadMesh
var _marks: Array[MeshInstance3D] = []
var _next := 0


## Connect the wet footprints to the active player and the supplied depth.
func bind(player: PortCampaignPlayer, depth: Callable) -> void:
	_player = player
	_depth = depth
	var material := StandardMaterial3D.new()
	material.albedo_texture = PRINT_TEXTURE
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_quad = QuadMesh.new()
	_quad.size = Vector2(0.5, 0.5)
	_quad.material = material


## Advance the wet footprints by the supplied source time interval.
func advance(units: float) -> void:
	_wet = maxf(0.0, _wet - units)
	if _player.health <= 0:
		_wet = 0.0
		_was_grounded = false
		return
	var grounded := _player.is_on_floor()
	var landed := grounded and not _was_grounded
	_was_grounded = grounded
	if _player.is_swimming() or float(_depth.call(_player.global_position + Vector3.UP * 0.08)) >= 0.0:
		_wet = WET_UNITS
	if not grounded:
		_last_clip = &""
		return
	var rig := _player.motion_rig()
	if rig != _rig:
		_bind_rig(rig)
	if _animation == null or _skeleton == null:
		return
	var clip := _animation.current_animation
	var at := _animation.current_animation_position
	var events := 3 if landed else 0
	if clip == _last_clip and _clips.has(clip):
		var frames: Dictionary = _clips[clip]
		for frame: float in frames:
			var crossed := (_last_position < frame and frame <= at) if _last_position <= at \
				else (_last_position < frame or frame <= at)
			if crossed:
				events |= int(frames[frame])
	for foot in 2:
		if events & (1 << foot):
			_contact(foot)
	_last_clip = clip
	_last_position = at


## Bind the rig. Update rig, last clip, and animation.
func _bind_rig(rig: Node3D) -> void:
	_rig = rig
	_clips.clear()
	_last_clip = &""
	_animation = null
	_skeleton = null
	if rig == null:
		return
	var players := rig.find_children("*", "AnimationPlayer", true, false)
	var skeletons := rig.find_children("*", "Skeleton3D", true, false)
	if players.is_empty() or skeletons.is_empty():
		return
	_animation = players[0] as AnimationPlayer
	_skeleton = skeletons[0] as Skeleton3D
	if _rig_records.is_empty():
		var catalog: Variant = JSON.parse_string(FileAccess.get_file_as_string(RIG_CATALOG))
		if catalog is Dictionary:
			for record: Dictionary in catalog.get("players", []):
				_rig_records["res://generated/player/" + String(record.path)] = record
	var record: Dictionary = _rig_records.get(rig.scene_file_path, {})
	for clip: Dictionary in record.get("clips", []):
		for name: String in clip.animation_names:
			if StringName(name) not in CONTACT_CLIPS:
				continue
			var contacts: Dictionary = {}
			var frequency := float(clip.samples_per_second)
			for index in clip.samples.size():
				var flags := int(clip.samples[index][1]) & 3
				if flags != 0:
					contacts[index / frequency] = flags
			_clips[StringName(name)] = contacts


## Perform the contact step for the wet footprints.
func _contact(foot: int) -> void:
	var joint_id: int = FOOT_JOINTS[foot][_player.character_index]
	var bone := _skeleton.find_bone("joint_%02d" % joint_id)
	if bone < 0:
		return
	var pose := _skeleton.global_transform * _skeleton.get_bone_global_pose(bone)
	var from := pose.origin + Vector3.UP * 0.45
	var floor := Ground.trace(_player, from, pose.origin - Vector3.UP * 1.0)
	if floor.is_empty() or floor.normal.dot(Vector3.UP) < 0.45:
		return
	var point: Vector3 = floor.position
	var material := int(floor.flags) & 15
	if material == 3 or float(_depth.call(point + Vector3.UP * 0.02)) >= 0.0:
		_wet = WET_UNITS
		return
	if _wet <= 0.0 or not int(floor.flags) & 0x800:
		return
	if material not in [0, 6, 9, 10, 11]:
		_wet = 0.0
		return
	var normal: Vector3 = floor.normal
	var forward := _player.rescue_pose().basis.z.slide(normal).normalized()
	var side := normal.cross(forward).normalized()
	_stamp(floor.collider, Transform3D(Basis(side, forward, normal), point + normal * 0.02))


## Update name, mesh, and material override.
func _stamp(owner: Node3D, pose: Transform3D) -> void:
	if _next == _marks.size():
		_marks.append(null)
	var mark := _marks[_next]
	if not is_instance_valid(mark):
		mark = MeshInstance3D.new()
		mark.name = "WetFootprint"
		mark.mesh = _quad
		mark.material_override = _quad.material.duplicate()
		mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		owner.add_child(mark)
		_marks[_next] = mark
	elif mark.get_parent() != owner:
		mark.reparent(owner)
	mark.global_transform = pose
	mark.material_override.albedo_color = Color(1.0, 1.0, 1.0, _wet * 3.0 / 255.0)
	_next = (_next + 1) % CAPACITY
