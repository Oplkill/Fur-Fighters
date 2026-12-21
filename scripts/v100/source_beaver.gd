extends "res://scripts/machinery/story_actor.gd"
## APOS86 moves toward the live APOS91 point using the authored follower thresholds.

## The movement clip used when following the authored route or parent.
enum Clip { WALK_TO_PARENT = 0 }

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")

@onready var _body: CharacterBody3D = $Body

var _smooth := Vector3.ZERO
var _base_clip := int(Clip.WALK_TO_PARENT)
var _player: PortCampaignPlayer
var _bounds := PackedFloat32Array()
var _lower: CollisionShape3D
var _upper: CollisionShape3D


## Connect the source beaver to the authored world. Return false when its required bindings cannot be
## resolved.
func bind(world: PortAuthoredWorld) -> bool:
	if not super.bind(world) or flags != 0x42 or _live_parent == null:
		return false
	_lower = CollisionShape3D.new()
	_upper = CollisionShape3D.new()
	_body.add_child(_lower)
	_body.add_child(_upper)
	_lower.shape = SphereShape3D.new()
	_upper.shape = SphereShape3D.new()
	_base_clip = parameters[2]
	_state_before_hide = Mode.MOVING_TO_PARENT
	_smooth = _placement.global_position + _placement.global_basis.z
	mode = Mode.MOVING_TO_PARENT
	return true


## Set the movement player.
func set_movement_player(player: PortCampaignPlayer) -> void:
	_player = player


## Route an incoming message to the source beaver.
func receive(message: int, argument: int) -> void:
	super.receive(message, argument)
	if message == 6 and mode == Mode.SCRIPTED:
		_base_clip = argument


## Advance the source beaver through one update. The tick count is supplied by the caller.
func step(ticks: int, world: PortAuthoredWorld) -> void:
	if _player == null or _player.authored_damage_bounds.size() != 6:
		return
	var bounds := PackedFloat32Array(_player.authored_damage_bounds)
	if bounds != _bounds:
		_bounds = bounds
		_update_bounds()
	for tick in ticks:
		_follow()
		super.step(1, world)


## Update this instance from its target or live parent transform.
func _follow() -> void:
	var old := global_position
	var target := _live_parent.global_position
	var difference := target - old
	var distance := maxf(absf(difference.x), absf(difference.z)) + 0.5 * minf(absf(difference.x), absf(difference.z))
	if mode == Mode.SCRIPTED and distance > 3.0:
		mode = Mode.MOVING_TO_PARENT
	if mode == Mode.MOVING_TO_PARENT and distance < 2.0:
		mode = Mode.SCRIPTED
		switch_clip(_base_clip, parameters[3] / 128.0, 10.0)
	if mode not in [Mode.SCRIPTED, Mode.MOVING_TO_PARENT]:
		return
	_smooth = _smooth.lerp(target, 1.0 / 32.0)
	var horizontal := Vector3(velocity.x, 0.0, velocity.z)
	velocity.x *= 0.65
	velocity.z *= 0.65
	if mode == Mode.MOVING_TO_PARENT:
		var intent := _smooth - old
		var intent_length := Motion.approximate_distance(intent)
		var target_speed := minf(intent_length, parameters[1] / 128.0)
		var aim := intent * (target_speed / intent_length) if intent_length > 0.000001 else Vector3.ZERO
		var error := aim - horizontal
		error.y = 0.0
		var error_length := Motion.approximate_distance(error)
		if error_length > 0.000001:
			var applied := error * (minf(error_length, 0.06) / error_length)
			velocity.x += applied.x
			velocity.z += applied.z
		if intent.x * intent.x + intent.z * intent.z >= 0.0625:
			var yaw := atan2(global_basis.z.x, global_basis.z.z)
			var goal := atan2(intent.x, intent.z)
			yaw += clampf(wrapf(goal - yaw, -PI, PI), -0.35, 0.35)
			global_basis = Motion.facing(Vector3(sin(yaw), 0.0, cos(yaw)), Vector3.UP, global_basis)
		if clip != int(Clip.WALK_TO_PARENT):
			switch_clip(int(Clip.WALK_TO_PARENT), 0.28, 10.0)
	velocity.y -= 0.05
	_body.global_transform = global_transform
	var remaining := velocity
	for attempt in 2:
		var hit := _body.move_and_collide(remaining)
		if hit == null:
			break
		var normal := hit.get_normal()
		if normal.y > 0.6:
			velocity.y = 0.0
		remaining = hit.get_remainder().slide(normal)
	global_position = _body.global_position
	if mode == Mode.MOVING_TO_PARENT:
		sample_rate = Motion.approximate_distance(global_position - old) * 5.0



## Update the bounds. Update Y and disabled.
func _update_bounds() -> void:
	# C++ follower uses the active player's default movement spheres at the native root.
	var lower_radius := (_bounds[1] - _bounds[0]) * 0.5
	var upper_radius := lower_radius * 1.25
	var lower_center := _bounds[2] + lower_radius + 0.5
	var upper_center := _bounds[3] - upper_radius
	(_lower.shape as SphereShape3D).radius = lower_radius
	(_upper.shape as SphereShape3D).radius = upper_radius
	_lower.position.y = lower_center
	_upper.position.y = upper_center
	_upper.disabled = upper_center - lower_center <= upper_radius - lower_radius
