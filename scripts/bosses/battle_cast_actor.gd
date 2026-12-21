extends "res://scripts/cinematics/cinematic_actor.gd"
## Authored pose clock and unscaled model joint basis for boss contact recipients.

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")

var _player: PortCampaignPlayer
var _profiles: Array
var _active_clip := 0


## Bind the actor. Update player and profiles.
func _bind_actor(player: PortCampaignPlayer, profiles: Array, bones: int, clip_count: int) -> bool:
	initialise()
	clips = Dialogue.read_object(model_data_path).get("clips", [])
	_player = player
	_profiles = profiles
	return skeleton != null and animation != null and skeleton.get_bone_count() >= bones and clips.size() >= clip_count


## Advance the active model animation and return its authored events.
func _animate(rate: float) -> int:
	if _active_clip != clip or sample_rate == 0.0:
		switch_clip(_active_clip, rate, 10.0)
	sample_rate = rate
	return advance_clip()


## Resolve the requested model joint transform.
func _joint(index: int) -> Transform3D:
	var pose := skeleton.global_transform * skeleton.get_bone_global_pose(index)
	return Transform3D(pose.basis.orthonormalized(), pose.origin)


## Return the result of [code]_player.global_position + Vector3.UP * 0.5[/code].
func _player_root() -> Vector3:
	return _player.global_position + Vector3.UP * 0.5


## Return the player center from the current state.
func _player_center() -> Vector3:
	var bounds: Array = _profiles[_player.character_index]
	var center := Vector3(bounds[0] + bounds[1], bounds[2] + bounds[3], bounds[4] + bounds[5]) * 0.5
	return _player.rescue_pose() * center


## Orient the actor toward the supplied direction.
func _face(direction: Vector3) -> void:
	global_basis = Motion.facing(direction, Vector3.UP, global_basis)


## Trace the supplied segment against the relevant physics layers. An empty result means the trace
## found no contact.
func _query(from: Vector3, to: Vector3, layer: int) -> Dictionary:
	if from.is_equal_approx(to):
		return {}
	var parameters := PhysicsRayQueryParameters3D.create(from, to, layer)
	parameters.hit_back_faces = true
	return get_world_3d().direct_space_state.intersect_ray(parameters)


## Show the state.
func _show_state(active: bool, receiver: Area3D) -> void:
	visible = active
	receiver.set_deferred(&"collision_layer", 16 if active else 0)
