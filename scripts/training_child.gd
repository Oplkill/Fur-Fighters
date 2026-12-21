extends CharacterBody3D
## Transient Village child with source waiting, approach and follow states.

const ClipName := preload("res://scripts/animation_clip.gd")
const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")

## Lifecycle states of the training child.
enum State {
	WAITING = 0,
	FOLLOWING_CREATOR = 2,
	NEAR_CREATOR = 3,
	MATCHING_PLAYER = 5,
	OTHER_PLAYER = 6,
}

@onready var _model: Node3D = $Model

var creator: PortPlacement
var species: PortRescueChild.Species
var state := State.WAITING
var clip := PortRescueChild.Clip.UNSET
var contact_radius := 0.0
var grounded := false
var _timer := 5
var _animation: AnimationPlayer
var _goal: Vector3
var _filtered: Vector3
var _motion := Vector3.ZERO
var _player: PortCampaignPlayer
var _sample_wait: Callable


## Connect the training child to the source record, the active player, and the supplied sample wait.
func bind(source: PortPlacement, player: PortCampaignPlayer, sample_wait: Callable) -> void:
	creator = source
	_player = player
	_sample_wait = sample_wait
	species = creator.parameters[0] as PortRescueChild.Species
	contact_radius = creator.parameters[1] / 128.0
	global_transform = creator.global_transform
	var start := global_position + Vector3.UP * 1.25
	var ray := PhysicsRayQueryParameters3D.create(start, start + Vector3.DOWN * 100.0, 1 | 2 | 8 | 64, [get_rid()])
	ray.hit_back_faces = true
	var ground := get_world_3d().direct_space_state.intersect_ray(ray)
	if not ground.is_empty() and Vector3(ground.normal).y > 0.0:
		global_position = Vector3(ground.position) + Vector3(ground.normal) * 0.01
		grounded = true
	_goal = global_position
	_filtered = _goal
	PortRescueChild.show_species_model(_model, species)
	var animations := _model.find_children("*", "AnimationPlayer", true, false)
	if not animations.is_empty():
		_animation = animations[0] as AnimationPlayer
	_play(PortRescueChild.Clip.WAITING)


## Advance the training child through the current update.
func advance() -> void:
	var root := global_position
	var player_point := _player.rescue_pose().origin
	var distance := Motion.approximate_distance(root - player_point) if _player.health > 0 else INF
	var matches := PortRescueChild.character_for_species(species) == _player.character_index
	var speed := 0.0
	var damping := 0.65
	var selected := PortRescueChild.Clip.WAITING
	if state in [State.FOLLOWING_CREATOR, State.NEAR_CREATOR]:
		_goal = creator.global_position
		var gap := Motion.approximate_distance(root - _goal)
		if state == State.NEAR_CREATOR and gap > 3.5:
			state = State.FOLLOWING_CREATOR
		elif state == State.FOLLOWING_CREATOR and gap < 2.5:
			state = State.NEAR_CREATOR
		damping = 0.6
		if state == State.FOLLOWING_CREATOR:
			speed = 0.08
			selected = PortRescueChild.Clip.FOLLOW_CREATOR
	elif state in [State.MATCHING_PLAYER, State.OTHER_PLAYER]:
		_goal = player_point
		damping = 0.1
		selected = PortRescueChild.Clip.GREET_RESCUER if state == State.MATCHING_PLAYER else PortRescueChild.Clip.CALL_FOR_HELP

	_filtered = _filtered.lerp(_goal, 0.125)
	var toward := _filtered - root
	toward.y = 0.0
	var lateral := Vector3(_motion.x, 0.0, _motion.z)
	var change := (toward.limit_length(speed) - lateral).limit_length(0.06)
	var step := lateral * damping + change
	_motion.x = step.x
	_motion.z = step.z
	if toward.length_squared() >= 0.0625:
		var forward := global_basis.z
		var turn := angle_difference(atan2(forward.x, forward.z), atan2(toward.x, toward.z))
		rotate_y(clampf(turn, -0.35, 0.35))
	if not step.is_zero_approx():
		move_and_collide(step)
	var hit := move_and_collide(Vector3.UP * (_motion.y - 0.025))
	grounded = hit != null and hit.get_normal().y > 0.0 and _motion.y <= 0.0
	_motion.y = 0.0 if grounded else _motion.y - 0.05
	_play(selected)

	if state in [State.MATCHING_PLAYER, State.OTHER_PLAYER]:
		if state == State.OTHER_PLAYER and matches:
			_timer = 10
		state = State.MATCHING_PLAYER if matches else State.OTHER_PLAYER
		if distance > 21.0:
			state = State.WAITING
			_timer = 1
	elif not creator.flags & 4 and distance < 20.0:
		state = State.MATCHING_PLAYER if matches else State.OTHER_PLAYER
		_timer = 10
	if _timer == 0:
		if state == State.WAITING and creator.flags & 2:
			state = State.FOLLOWING_CREATOR
		elif state in [State.MATCHING_PLAYER, State.OTHER_PLAYER]:
			_timer = _sample_wait.call()
	if _timer >= 0:
		_timer -= 1


## Apply an incoming damage packet using the training child’s own damage rules.
func receive_damage(_packet: PortDamagePacket) -> void:
	if grounded:
		grounded = false
		_motion.y += 0.5


## Start the requested animation clip using this actor’s playback rate.
func _play(index: PortRescueChild.Clip) -> void:
	if _animation != null and clip != index:
		clip = index
		_animation.play(ClipName.numbered(int(index)), 10.0 / 30.0, 0.4)
