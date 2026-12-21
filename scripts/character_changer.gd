class_name PortCharacterChanger
extends Node3D
## Character sphere that offers a profile, guides the player to its center and completes the change.

const START_CUE := preload("res://generated/audio/samples/furfighters/sample_0057.wav")
const FINISH_CUE := preload("res://generated/audio/samples/furfighters/sample_0059.wav")

## Stable placement ID used to bind authored messages and saved progress.
@export var source_id: StringName
## Stable ID of the authored parent placement.
@export var source_parent_id: StringName
## Character profile offered by this sphere.
@export var target: PortCharacterProfile
## Apply the character change immediately when the player enters range.
@export var immediate := false
## Notify the authored parent after the sphere completes its cooldown.
@export var notify_parent := false
## Sphere model rotation per source time unit.
@export var rotation_per_unit: Vector3

## Notifies listeners of the parent notified event.
signal parent_notified(source_parent: StringName)

## Lifecycle states of the character changer.
enum State { READY, GUIDING, COOLDOWN }

var _state := State.READY
var _delay := -1
var _time := 0.0
var _scale := 2.0
var _attached_parent: Node3D
var _relative := Transform3D.IDENTITY
var _waiting_for_departure := false


## Attach to. Update attached parent and relative.
func attach_to(parent_pose: Node3D) -> void:
	if is_instance_valid(parent_pose):
		_attached_parent = parent_pose
		_relative = parent_pose.global_transform.affine_inverse() * global_transform


## Suppress activation until the current player leaves the sphere’s contact range.
func wait_for_departure() -> void:
	_waiting_for_departure = true


## Guide the eligible player to the sphere, apply the profile and handle its cooldown.
func advance(player: PortCampaignPlayer, units: float, ticks: int) -> bool:
	if target == null:
		return false
	if is_instance_valid(_attached_parent):
		global_transform = _attached_parent.global_transform * _relative
	var changed := false
	var different := player.character_index != target.character_index or player.character_variant != target.variant
	if _waiting_for_departure:
		_waiting_for_departure = _within_range(player)
	if _state == State.READY and not _waiting_for_departure and different and player.available_for_changer() and _within_range(player):
		if immediate:
			changed = player.apply_character(target)
		else:
			_state = State.GUIDING
			_delay = 30
			_play_cue(START_CUE)
			player.guide_character_to(global_position)
	var target_scale := 2.0 if _state == State.GUIDING else (0.0 if _state == State.COOLDOWN or not different else 1.1)
	_scale = move_toward(_scale, target_scale, 0.1 * units)
	_update_presentation(player, different, units)
	for _tick in range(ticks):
		if _delay == 0:
			if _state == State.GUIDING:
				changed = player.apply_character(target)
				if changed:
					_play_cue(FINISH_CUE)
				player.finish_character_guidance()
				_state = State.COOLDOWN
				_delay = 60
			else:
				if _state == State.COOLDOWN and notify_parent and not source_parent_id.is_empty():
					parent_notified.emit(source_parent_id)
				_state = State.READY
		if _delay >= 0:
			_delay -= 1
	return changed


## Play a temporary positional voice and release it when playback ends.
func _play_cue(sample: AudioStream) -> void:
	var voice := AudioStreamPlayer3D.new()
	voice.stream = sample
	voice.bus = &"Effects"
	add_child(voice)
	voice.finished.connect(voice.queue_free)
	voice.play()


## Test the player against the sphere’s source distance limit.
func _within_range(player: PortCampaignPlayer) -> bool:
	var delta := (player.global_position + Vector3.UP * 0.5 - global_position).abs()
	var components := [delta.x, delta.y, delta.z]
	components.sort()
	return components[2] + 0.5 * (components[0] + components[1]) < 3.0


## Update the presentation. Update time, basis, and Y.
func _update_presentation(player: PortCampaignPlayer, different: bool, units: float) -> void:
	if immediate:
		return
	_time += units
	var pulse := 1.0 + sin(_time * 0.1) * 0.1
	var shell := $Shell as Node3D
	shell.basis = Basis.from_euler(-rotation_per_unit * _time, EULER_ORDER_YXZ).scaled(Vector3.ONE * pulse)
	var face := $Face as Node3D
	var toward := player.global_position - global_position
	toward.y = 0.0
	if toward.length_squared() < 0.01:
		toward = Vector3.BACK
	face.global_basis = Basis.looking_at(toward, Vector3.UP, true).scaled(Vector3.ONE * pulse)
	face.global_position = global_position - Vector3.UP - face.global_basis.z.normalized() * 0.3
	$Face/Portrait.visible = different
	$Expansion.visible = _scale > 1.1
	$Expansion.scale = Vector3.ONE * _scale
