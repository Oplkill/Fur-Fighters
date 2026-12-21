@tool
class_name PortRescueChild
extends Node3D

## Model groups and voices have a different order from playable character slots.
enum Species { ROOFUS = 0, JULIETTE = 1, RICO = 2, CHANG = 3, BUNGALOW = 4, TWEEK = 5 }
## Optional character override. Automatic follows the selected child species.
enum Rescuer {
	AUTOMATIC = -1,
	ROOFUS = PortCharacterProfile.Character.ROOFUS,
	JULIETTE = PortCharacterProfile.Character.JULIETTE,
	BUNGALOW = PortCharacterProfile.Character.BUNGALOW,
	TWEEK = PortCharacterProfile.Character.TWEEK,
	RICO = PortCharacterProfile.Character.RICO,
	CHANG = PortCharacterProfile.Character.CHANG,
}
## Ordered phases used by the rescue child.
enum Phase { CAPTURE, LIFT, HOVER, DEPARTURE, COMPLETE }

## The clip names describe their use by this model. Values are the unchanged source indices.
enum Clip {
	UNSET = -1,
	GREET_RESCUER = 0,
	CALL_FOR_HELP = 1,
	FOLLOW_CREATOR = 2,
	WAITING = 3,
	RESCUE_LIFT = 4,
	RESCUE_HOVER = 5,
}

const ClipName := preload("res://scripts/animation_clip.gd")

const PHASE_DURATION := [60, 60, 30, 90]
# Maximum idle yaw change per 30 Hz gameplay tick.
const IDLE_TURN_STEP := PI / 15.0
const SPECIES_TO_CHARACTER := {
	Species.ROOFUS: PortCharacterProfile.Character.ROOFUS,
	Species.JULIETTE: PortCharacterProfile.Character.JULIETTE,
	Species.RICO: PortCharacterProfile.Character.RICO,
	Species.CHANG: PortCharacterProfile.Character.CHANG,
	Species.BUNGALOW: PortCharacterProfile.Character.BUNGALOW,
	Species.TWEEK: PortCharacterProfile.Character.TWEEK,
}

## Reports the updated phase to listeners.
signal phase_changed(child: PortRescueChild, phase: Phase)

## Stable placement ID used to bind authored messages and saved progress.
@export var source_id: StringName
## Serialized source ordinal used to associate progress with this placement.
@export var persistent_id: int
## Species used by the rescue child.
@export var species: Species = Species.ROOFUS:
	set(value):
		species = value
		if is_node_ready():
			_show_species()
## Automatic uses the character associated with Species.
@export var required_character: Rescuer = Rescuer.AUTOMATIC
## Authored flags interpreted by this actor family.
@export var flags: int
## Stable ID of the authored parent or recipient, as defined by this actor family.
@export var parent_id: StringName
## Enable the follows parent behavior.
@export var follows_parent := false
## Enable the checks idle support behavior.
@export var checks_idle_support := false

var retired := false
var _phase := Phase.CAPTURE
var _elapsed := 0
var _spin := 0
var _velocity := Vector3.ZERO
var _animation: AnimationPlayer
var _clip := Clip.UNSET
var _parent_pose: Node3D
var _parent_relative := Transform3D.IDENTITY
var _support_speed := 0.0
var _model: Node3D
var _model_rest_basis := Basis.IDENTITY
var _idle_yaw := 0.0


## Show the selected child model in the editor. Initialize its idle animation when the scene is
## running.
func _ready() -> void:
	_show_species()
	if Engine.is_editor_hint():
		return
	_model = $Model
	_model_rest_basis = _model.basis
	var animations := _model.find_children("*", "AnimationPlayer", true, false)
	if not animations.is_empty():
		_animation = animations[0] as AnimationPlayer
	_play(Clip.WAITING)


## Apply the species preview to the child’s model instance.
func _show_species() -> void:
	var model := get_node_or_null(^"Model")
	if model == null:
		return
	show_species_model(model, species)


## Select meshes by source group so the child preview and training child use the same model mapping.
static func show_species_model(model: Node, value: Species) -> void:
	var prefix := "SourceGroup%02d" % value
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		mesh.visible = String(mesh.name).begins_with(prefix)


## Resolve a child species to its playable character slot.
static func character_for_species(value: Species) -> PortCharacterProfile.Character:
	return SPECIES_TO_CHARACTER[value]


## Remove this instance from active updates and release its presentation.
func retire() -> void:
	retired = true
	hide()
	if _animation != null:
		_animation.stop()


## Capture the child’s current transform relative to its live parent when attachment is enabled.
func attach_to(pose_node: Node3D) -> void:
	if follows_parent and is_instance_valid(pose_node):
		_parent_pose = pose_node
		_parent_relative = pose_node.global_transform.affine_inverse() * global_transform


## Follow the supporting world surface while the idle child can fall.
func advance_idle_support(ticks: int) -> void:
	if not checks_idle_support or retired:
		return
	var space := get_world_3d().direct_space_state
	for tick in ticks:
		var start := global_position
		var finish := start + Vector3.UP * (_support_speed - 0.025)
		var query := PhysicsRayQueryParameters3D.create(start + Vector3.UP * 0.1, finish, 2 | 8 | 64)
		query.hit_back_faces = false
		var floor_hit := space.intersect_ray(query)
		if floor_hit.is_empty():
			global_position = finish
			_support_speed -= 0.05
		else:
			global_position = floor_hit.position + Vector3.UP * 0.01
			_support_speed = 0.0


## Start a rescue if the eligible character is in range. Otherwise select the waiting or
## wrong-character animation.
func inspect_contact(player: PortCampaignPlayer, ticks: int) -> bool:
	if retired:
		return false
	if is_instance_valid(_parent_pose):
		global_transform = _parent_pose.global_transform * _parent_relative
	var offset := player.global_position + Vector3.UP * 0.5 - global_position
	var separation := offset.abs()
	var coordinates: Array[float] = [separation.x, separation.y, separation.z]
	coordinates.sort()
	var distance := coordinates[2] + (coordinates[0] + coordinates[1]) * 0.5
	var rescuer := character_for_species(species) if required_character == Rescuer.AUTOMATIC \
		else required_character as PortCharacterProfile.Character
	var matching := player.character_index == rescuer
	var horizontal := offset.slide(Vector3.UP)
	if matching and distance < 2.5 and not flags & 0x40 and player.available_for_rescue():
		_model.basis = _model_rest_basis
		_idle_yaw = 0.0
		player.begin_rescue(-horizontal if not horizontal.is_zero_approx() else global_basis.z)
		global_transform = player.rescue_pose().translated_local(Vector3(0.0, -1.0, 2.0))
		return true
	if distance < 20.0 and not horizontal.is_zero_approx():
		_face_player(horizontal, ticks)
	if distance < 20.0 and not flags & 4 and not follows_parent:
		_play(Clip.GREET_RESCUER if matching else Clip.CALL_FOR_HELP)
	elif distance > 21.0:
		_play(Clip.WAITING)
	return false


## Turn the visual rig while preserving the child's placement, support and parent attachment.
func _face_player(direction: Vector3, ticks: int) -> void:
	var local := _model_rest_basis.inverse() * global_basis.inverse() * direction
	var target_yaw := atan2(local.x, local.z)
	_idle_yaw = rotate_toward(_idle_yaw, target_yaw, IDLE_TURN_STEP * ticks)
	_model.basis = _model_rest_basis * Basis(Vector3.UP, _idle_yaw)


## Advance the capture, lift, hover and departure phases. Return true when the child has retired.
func advance(player: PortCampaignPlayer, ticks: int) -> bool:
	var source := player.rescue_pose()
	for _tick in range(ticks):
		match _phase:
			Phase.CAPTURE:
				_play(Clip.WAITING)
				global_transform = source.translated_local(Vector3(0.0, -1.0, 1.8))
			Phase.LIFT:
				_play(Clip.RESCUE_LIFT)
				var lift := minf(float(_elapsed) / 60.0, 1.0)
				for _ease in range(2):
					lift = (cos(lift * PI + PI) + 1.0) * 0.5
				var height := lift * 1.5 - 1.0 + sin(_spin * 0.243) * lift * 0.1
				global_transform = source.translated_local(Vector3(0.0, height, 1.8))
				_spin += 1
			Phase.HOVER:
				_play(Clip.RESCUE_HOVER)
				global_transform = source.translated_local(Vector3(0.0, 0.5 + sin(_spin * 0.243) * 0.1, 1.8))
				_spin += 1
			Phase.DEPARTURE:
				_depart(source)
		_elapsed += 1
		if _elapsed >= PHASE_DURATION[_phase]:
			_elapsed = 0
			_phase = (_phase + 1) as Phase
			if _phase == Phase.COMPLETE:
				retire()
				return true
			phase_changed.emit(self, _phase)
	return false


## Perform the depart step for the rescue child.
func _depart(source: Transform3D) -> void:
	var blend := pow(maxf(0.0, 1.0 - float(_elapsed) / 90.0), 2.0)
	var target := source * Vector3(6.0 - 7.0 * blend, 3.3 - 3.8 * blend, 11.0 - 9.0 * blend)
	var desired := (target - global_position).limit_length(0.4)
	var acceleration := (desired - _velocity).limit_length(0.007)
	_velocity += acceleration
	global_position += _velocity
	var direction := Vector3(_velocity.x, 0.0, _velocity.z).normalized()
	var forward := (global_basis.z * 0.9 + direction * 0.1).normalized()
	var candidate_up := Vector3(acceleration.x * 50.0, 1.0, acceleration.z * 50.0).normalized()
	var up := (global_basis.y * 0.9 + candidate_up * 0.1).normalized()
	if not forward.is_zero_approx():
		global_basis = Basis.looking_at(forward, up, true)


## Start the requested animation clip using this actor’s playback rate.
func _play(clip: Clip) -> void:
	if _animation != null and clip != _clip:
		_clip = clip
		_animation.play(ClipName.numbered(int(clip)), 10.0 / 30.0, 0.4)
