extends Node3D
## Live powerup state and its player-owned presentations.

const Math := preload("res://scripts/combat/shot_math.gd")
const Shield := preload("res://scripts/powerups/shield_beetles.gd")
const Helpers := preload("res://scripts/powerups/helper_squad.gd")
const Combat := preload("res://scripts/combat/combat_controller.gd")
const BOX := "res://generated/models/bearbox/bearbox.glb"
const RIG := "res://generated/powerups/disguise.json"
const SAMPLES := "res://generated/audio/samples/furfighters/sample_%04d.wav"

## Detached box record owned by the player powerups.
class DetachedBox:
	var model: Node3D
	var materials: Array[StandardMaterial3D]
	var velocity: Vector3
	var remaining := 60

var shield_points := 0
var shield_capacity := 40
var disguise_ticks := 0
var helper_ticks := 0
var world_paused := false
var _clock := 0.0
var _presentation: Node3D
var _skeleton: Skeleton3D
var _character := 0
var _rig: Dictionary = {}
var _box_scene: PackedScene
var _box: Node3D
var _detached: Array[DetachedBox] = []
var _random := Math.new()
var _shield := Shield.new()
var _helpers := Helpers.new()
var _root_pose: Callable
var _shield_height := 1.0
var _audio_random := 1


## Initialize the player powerups after its scene children become available.
func _ready() -> void:
	_shield.bind(self, Callable())


## Bind the model. Update presentation, root pose, and character.
func bind_model(presentation: Node3D, model: Node3D, character: int, body_center_height: float) -> void:
	_presentation = presentation
	_root_pose = Callable(get_parent(), &"rescue_pose")
	_character = character
	_shield_height = body_center_height
	var skeletons := model.find_children("*", "Skeleton3D", true, false)
	_skeleton = null if skeletons.is_empty() else skeletons.front() as Skeleton3D
	shield_capacity = 40
	_update_box(disguise_ticks)


## Bind the detachment particles.
func bind_detachment_particles(callback: Callable) -> void:
	_shield.bind(self, callback)


## Return the shield pose for the supplied arguments.
func _shield_pose(root: Transform3D) -> Transform3D:
	# The actor root is half a unit above the feet. Center the orbit on the body.
	root.origin.y += _shield_height - 0.5
	return root


## Collect the supplied effect for the player powerups.
func collect(effect: int) -> bool:
	match effect:
		19:
			if helper_ticks == 0:
				if not _root_pose.is_valid() or not _helpers.spawn(self, _root_pose.call()):
					return false
				_play(0x5a)
			helper_ticks = 900
		20:
			shield_capacity = 50
			shield_points = 49
		21:
			disguise_ticks = 900
			_update_box(disguise_ticks)
		_:
			return false
	return true


## Return the absorb for the supplied arguments.
func absorb(amount: int) -> int:
	if shield_points == 0:
		return amount
	var old_segments := ceili(3.0 * shield_points / shield_capacity)
	var overflow := maxi(0, amount - shield_points)
	shield_points = maxi(0, shield_points - amount)
	var current_segments := ceili(3.0 * shield_points / shield_capacity)
	_play(0x70)
	var detachments := old_segments - current_segments
	if _root_pose.is_valid():
		_shield.absorb(_shield_pose(_root_pose.call()), detachments)
	for lost_segment in detachments:
		_play(0x33)
	return -1 if shield_points > 0 else overflow


## Report whether the rejects enemy condition is satisfied.
func rejects_enemy(type: int) -> bool:
	return disguise_ticks > 0 and type in [0xc258, 0xe11d, 0x7327]


## Return the live state from the current state.
func live_state() -> Vector3i:
	return Vector3i(shield_points, disguise_ticks, helper_ticks)


## Restore live state.
func restore_live_state(state: Vector3i) -> void:
	shield_points = state.x
	disguise_ticks = state.y
	helper_ticks = state.z
	shield_capacity = 40
	_update_box(disguise_ticks)


## Advance the player powerups by the supplied source time interval.
func advance(units: float, combat: Combat = null, helper_fire := false,
		aim_pitch := 0.0, helper_search := false) -> void:
	_clock += units
	var ticks := int(_clock)
	_clock -= ticks
	if _root_pose.is_valid():
		var pose: Transform3D = _root_pose.call()
		_shield.advance(_shield_pose(pose), shield_points, shield_capacity, units, ticks)
		var body := get_parent() as CharacterBody3D
		for tick in ticks:
			if not world_paused:
				helper_ticks = maxi(0, helper_ticks - 1)
			if _helpers.step(pose, body, combat, helper_ticks, helper_fire and not world_paused, aim_pitch, helper_search):
				_audio_random = (_audio_random * 214013 + 2531011) & 0xffffffff
				_play(0x59, (240.0 + ((_audio_random >> 16) & 31)) / 256.0)
	for index in range(_detached.size() - 1, -1, -1):
		var effect := _detached[index]
		if ticks > 0:
			effect.remaining -= ticks
			for step in ticks:
				effect.model.global_position += effect.velocity
				effect.model.global_basis *= Math.procedural_basis(Vector3(0.1, 0.15, 0.2))
			if effect.remaining <= 0:
				effect.model.queue_free()
				_detached.remove_at(index)
			elif effect.remaining < 10:
				for material in effect.materials:
					material.albedo_color.a = effect.remaining / 10.0
	if disguise_ticks > 0 and not world_paused and ticks > 0:
		disguise_ticks = maxi(0, disguise_ticks - ticks)
		if disguise_ticks == 0:
			_expire_disguise()
	if disguise_ticks > 0:
		_update_box(disguise_ticks)


## Update the box. Return [code]false[/code] when the skeleton reference is unavailable.
func _update_box(ticks: int) -> bool:
	if ticks <= 0:
		if is_instance_valid(_box):
			_box.hide()
		return false
	if not is_instance_valid(_skeleton):
		return false
	if _rig.is_empty():
		var source: Variant = JSON.parse_string(FileAccess.get_file_as_string(RIG))
		if not source is Dictionary:
			return false
		_rig = source
	if not is_instance_valid(_box):
		_box_scene = load(BOX) as PackedScene
		if _box_scene == null:
			return false
		_box = _box_scene.instantiate() as Node3D
		_presentation.add_child(_box)
	var settings: Dictionary = _rig.rigs[_character]
	var bone := _skeleton.find_bone("joint_%02d" % int(settings.bone))
	if bone < 0:
		return false
	var angles := Math.vector(settings.rotation)
	var warning := float(_rig.warning)
	if ticks < warning:
		var frequency := Math.vector(_rig.frequency) * ticks
		var wave := Vector3(sin(frequency.x), sin(frequency.y), sin(frequency.z))
		angles += (1.0 - ticks / warning) * wave * Math.vector(_rig.amplitude)
	var anchor := _skeleton.global_transform * _skeleton.get_bone_global_pose(bone)
	var rotation := Math.procedural_basis(angles).scaled(Vector3.ONE * float(settings.scale))
	_box.global_transform = anchor * Transform3D(rotation, Vector3.ZERO)
	_box.show()
	return true


## Update model, top level, and origin.
func _expire_disguise() -> void:
	if not _update_box(int(_rig.get("warning", 120))):
		return
	var detached := DetachedBox.new()
	detached.model = _box_scene.instantiate() as Node3D
	detached.model.top_level = true
	add_child(detached.model)
	var pose := _box.global_transform
	var settings: Dictionary = _rig.rigs[_character]
	pose.origin = pose * (Math.vector(settings.offset) / float(settings.scale))
	detached.model.global_transform = pose
	var sine := sin(_random.draw() * 9.58738019107841e-05)
	detached.velocity = Vector3(sine * 0.2, 0.35, sine * 0.25)
	for element in detached.model.find_children("*", "MeshInstance3D", true, false):
		var mesh := element as MeshInstance3D
		for surface in mesh.get_surface_override_material_count():
			var material := mesh.get_active_material(surface) as StandardMaterial3D
			if material == null:
				continue
			var unique := material.duplicate() as StandardMaterial3D
			unique.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			mesh.set_surface_override_material(surface, unique)
			detached.materials.append(unique)
	_detached.append(detached)
	_box.hide()


## Start the requested animation clip using this actor’s playback rate.
func _play(index: int, pitch := 1.0) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var voice := AudioStreamPlayer3D.new()
	voice.bus = &"Effects"
	voice.stream = load(SAMPLES % index)
	voice.pitch_scale = pitch
	voice.unit_size = 64.0
	voice.max_distance = 500.0
	add_child(voice)
	voice.finished.connect(voice.queue_free)
	voice.play()
