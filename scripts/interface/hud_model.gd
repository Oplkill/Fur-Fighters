extends SubViewportContainer
## Small isolated 3D preview for inventory and character presentation.

const HudEnergyGlow := preload("res://scripts/materials/hud_energy_glow.gdshader")

@onready var turntable: Node3D = $Viewport/Turntable

var _scene: PackedScene
var _model: Node3D
const ClipName := preload("res://scripts/animation_clip.gd")

## The clip names describe their use by this model. Values are the unchanged source indices.
enum PortraitClip {
	HEALTH = 0,
	HURT = 1,
	PICKUP = 2,
}

var _animation: AnimationPlayer
var _pose := -1.0
var _pose_clip := &""
var _idle_turn := 0.0
var _idle_speed := 0.0
var _rest_roll := 0.0
var _bob_time := 0.0
var _bob := false


## Update scene, model, and rotation degrees.
func display(scene: PackedScene, orientation := Vector3.ZERO, idle_speed := 0.0, bob := false,
		material: Material = null, source_scale := 0.0, force := false) -> void:
	if _scene == scene and not force:
		return
	if is_instance_valid(_model):
		preload("res://scripts/materials/material_lifetime.gd").retire(_model)
	_scene = scene
	_model = scene.instantiate() as Node3D
	turntable.add_child(_model)
	turntable.rotation_degrees = orientation
	_idle_turn = turntable.rotation.y
	_idle_speed = idle_speed
	_rest_roll = turntable.rotation.z
	_bob_time = 0.0
	_bob = bob
	_pose = -1.0
	_pose_clip = &""
	var players := _model.find_children("*", "AnimationPlayer", true, false)
	_animation = players[0] as AnimationPlayer if not players.is_empty() else null
	if source_scale > 0.0:
		_model.scale *= source_scale
		_apply_hud_glow(material)
		return
	var bounds := AABB()
	var has_bounds := false
	for mesh: MeshInstance3D in _model.find_children("*", "MeshInstance3D", true, false):
		if material != null:
			mesh.material_override = material
		var local_bounds := (turntable.global_transform.affine_inverse() * mesh.global_transform) * mesh.get_aabb()
		bounds = bounds.merge(local_bounds) if has_bounds else local_bounds
		has_bounds = true
	if has_bounds:
		var extent := bounds.get_longest_axis_size()
		var factor := 1.64 / maxf(extent, 0.001)
		_model.scale *= factor
		_model.position -= bounds.get_center() * factor


## Compose the energy cell's source glow through the transparent HUD viewport.
func _apply_hud_glow(material: Material) -> void:
	for mesh: MeshInstance3D in _model.find_children("*", "MeshInstance3D", true, false):
		if material != null:
			mesh.material_override = material
			continue
		for surface in mesh.mesh.get_surface_count():
			var source := mesh.get_active_material(surface) as StandardMaterial3D
			if source == null or not bool(source.get_meta(&"extras", {}).get("native_additive", false)):
				continue
			var glow := ShaderMaterial.new()
			glow.shader = HudEnergyGlow
			glow.set_shader_parameter(&"glow_texture", source.albedo_texture)
			mesh.set_surface_override_material(surface, glow)


## Rotation-independent picker lighting without changing shared gameplay materials.
func set_preview_unshaded() -> void:
	for mesh: MeshInstance3D in _model.find_children("*", "MeshInstance3D", true, false):
		for surface in mesh.mesh.get_surface_count():
			var source := mesh.get_active_material(surface) as StandardMaterial3D
			if source == null:
				continue
			var material := source.duplicate() as StandardMaterial3D
			material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mesh.set_surface_override_material(surface, material)


## Start the requested animation clip using this actor’s playback rate.
func play(clip: StringName) -> void:
	if is_instance_valid(_animation) and _animation.has_animation(clip):
		_animation.play(clip)


## Set the expression.
func set_expression(health: int) -> void:
	sample_portrait(PortraitClip.HEALTH, 1.0 - clampf((float(health) - 15.0) / 60.0, 0.0, 1.0))


## Sample the pose.
func sample_pose(clip: StringName, pose: float) -> void:
	if not is_instance_valid(_animation) or not _animation.has_animation(clip):
		return
	if clip == _pose_clip and is_equal_approx(pose, _pose):
		return
	if clip != _pose_clip:
		_animation.play(clip)
		_animation.pause()
	_pose_clip = clip
	_pose = pose
	var duration := _animation.get_animation(clip).length
	_animation.seek(pose * duration, true)


## Update the HUD model once per rendered frame.
func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	if not is_zero_approx(_idle_speed):
		_idle_turn = wrapf(_idle_turn + delta * _idle_speed, -PI, PI)
		turntable.rotation.y = _idle_turn
	if _bob:
		_bob_time = fmod(_bob_time + delta * 1.5, TAU)
		turntable.rotation.z = _rest_roll + sin(_bob_time) * 0.05


## Sample a named character portrait clip at the requested normalized position.
func sample_portrait(clip: PortraitClip, pose: float) -> void:
	sample_pose(ClipName.numbered(int(clip)), pose)
