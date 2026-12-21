extends "res://scripts/bosses/battle_cast_actor.gd"
## 5379 follows the parent head or its world-space target through authored water.

## Notifies listeners of the parent notified event.
signal parent_notified(recipient: StringName)
## Requests cue from the owning scene.
signal cue_requested(sample: int, position: Vector3, global_bank: bool)

const Winnie := preload("res://scripts/bosses/winnie_boss.gd")
const MaiCollision := preload("res://scripts/bosses/mai_collision.gd")
const SIGHT_MASK := 128

## Named operating modes of the Mai boss.
enum Mode { DORMANT = 0, RIDING_WINNIE = 1, DIVING = 2, SWIMMING = 3, CHARGING = 4, STAGGERED = 5, FROZEN = 6, HIT = 7, RETURNING = 8, RISING_TO_WINNIE = 9 }

## The clip names describe their use by this model. Values are the unchanged source indices.
enum Clip {
	SWIM = 0,
	SWIM_OUTER_RING = 1,
	RIDE_WINNIE = 2,
	HIT_REACTION = 3,
	DIVE_AND_CHARGE = 5,
}

var health := 4
var _heading := 0.0
var _speed := 0.0
var _winnie: Winnie
var _depth: Callable
var _water_line: Callable
var _collision := MaiCollision.new()

@onready var _receiver: Area3D = $Receiver


## Connect the Mai boss to the active player, the supplied winnie, and the supplied depth. Return
## false when its required bindings cannot be resolved.
func configure(player: PortCampaignPlayer, winnie: Winnie, depth: Callable, water_line: Callable,
		data: Dictionary, surfaces: Array[Node]) -> bool:
	if not _bind_actor(player, data["player_bounds"], 4, 6) or not _collision.configure(surfaces):
		return false
	_winnie = winnie
	_depth = depth
	_water_line = water_line
	_set_mode(Mode.DORMANT, Clip.SWIM, 20)
	return true


## Route an incoming message to the Mai boss.
func receive(message: int) -> void:
	if message != 6:
		return
	if mode == Mode.DORMANT:
		_set_mode(Mode.RIDING_WINNIE, Clip.RIDE_WINNIE, 20)
	elif mode == Mode.RIDING_WINNIE:
		cue_requested.emit(14, global_position, false)
		_set_mode(Mode.DIVING, Clip.DIVE_AND_CHARGE, 20)
		_heading = atan2(global_basis.z.x, global_basis.z.z)
		_speed = 0.0
		velocity = Vector3.ZERO


## Run one simulation update for the Mai boss.
func tick() -> void:
	if mode == Mode.DORMANT:
		return
	_animate(0.44444445 if mode == Mode.HIT else 0.5)
	if mode == Mode.RIDING_WINNIE:
		global_transform = _winnie.head()
	elif mode in [Mode.DIVING, Mode.SWIMMING, Mode.CHARGING, Mode.STAGGERED, Mode.RETURNING, Mode.RISING_TO_WINNIE]:
		var landed := _travel()
		if mode == Mode.DIVING and landed:
			_set_mode(Mode.SWIMMING, Clip.DIVE_AND_CHARGE, 30)
		if mode in [Mode.SWIMMING, Mode.CHARGING, Mode.STAGGERED, Mode.RETURNING]:
			var radius := global_position.distance_to(_winnie.orbit_center.global_position)
			_active_clip = int(Clip.SWIM_OUTER_RING if radius > 55.0 and radius < 75.0 else Clip.SWIM)
		if mode == Mode.RISING_TO_WINNIE and _winnie.head().origin.y > global_position.y:
			health = 4
			_set_mode(Mode.RIDING_WINNIE, Clip.RIDE_WINNIE, 40)
	_receiver.global_transform = _joint(3)
	timer -= 1
	if timer > 0:
		return
	match mode:
		Mode.RIDING_WINNIE: timer = 40
		Mode.SWIMMING:
			if _query(global_position, _player_root(), SIGHT_MASK).is_empty():
				_set_mode(Mode.CHARGING, Clip.DIVE_AND_CHARGE, 20)
			else:
				timer = 10
		Mode.CHARGING, Mode.STAGGERED:
			_set_mode(Mode.SWIMMING, Clip.DIVE_AND_CHARGE, 20)
		Mode.FROZEN, Mode.HIT:
			_set_mode(Mode.RETURNING if health < 1 else Mode.SWIMMING, Clip.RIDE_WINNIE if health < 1 else Clip.DIVE_AND_CHARGE, 20)
		Mode.RETURNING:
			var delta := _winnie.global_position - global_position
			delta.y = 0.0
			if delta.length() < 5.0:
				_set_mode(Mode.RISING_TO_WINNIE, Clip.RIDE_WINNIE, 20)
				parent_notified.emit(parent_id)
			else:
				timer = 20
		Mode.RISING_TO_WINNIE: timer = 20


## Return whether the Mai boss can freeze.
func _can_freeze() -> bool:
	var segment: Dictionary = _water_line.call(global_transform * (Vector3.UP * 1.5), global_position)
	return not segment.is_empty()


## Return whether a shot approaching with the supplied properties can target the current receiver.
func is_shot_target(_direction: Vector3, category: int, _surface_flags: int) -> bool:
	return _can_freeze() if category == 17 else mode == Mode.FROZEN


## Apply an incoming damage packet using the Mai boss’s own damage rules.
func receive_damage(packet: PortDamagePacket) -> void:
	if packet.category == 17:
		if _can_freeze():
			_set_mode(Mode.FROZEN, _active_clip as Clip, 150)
	elif mode == Mode.FROZEN:
		cue_requested.emit(0x46, global_position, true)
		cue_requested.emit(12, global_position, false)
		health -= 1
		_set_mode(Mode.HIT, Clip.HIT_REACTION, 45)
	elif mode in [Mode.SWIMMING, Mode.CHARGING, Mode.STAGGERED]:
		if mode != Mode.STAGGERED:
			cue_requested.emit(11, global_position, false)
		_set_mode(Mode.STAGGERED, _active_clip as Clip, 70)


## Test the travel condition for the supplied state.
func _travel() -> bool:
	var returning := mode in [Mode.RETURNING, Mode.RISING_TO_WINNIE]
	var target := _winnie.global_transform * (Vector3.UP * 25.0) if returning else _player_center()
	var delta := target - global_position
	delta.y = 0.0
	var distance := delta.length()
	var near_distance := 4.0 if returning else 8.0
	var slowest := 0.3 if returning else 0.8
	var fraction := clampf((distance - near_distance) / (16.0 - near_distance), 0.0, 1.0)
	var wanted := lerpf(slowest, 1.0, fraction) * (0.5 if mode == Mode.STAGGERED else 1.0)
	var turn := clampf(_turn_angle(atan2(delta.x, delta.z) - _heading), -0.05, 0.05) if distance > 0.01 else 0.0
	var proposed_heading := _heading + turn
	var proposed_speed := move_toward(_speed, wanted, 0.1)
	var ahead := Vector3(sin(proposed_heading), 0.0, cos(proposed_heading))
	var center := global_transform * (Vector3.UP * 0.75)
	# 00517BD0–00517CE4 casts the proposed velocity after its turn and acceleration.
	var wall := _collision.wall_ray(center, ahead, 8.0 * proposed_speed)
	if not wall.is_empty():
		var normal: Vector3 = wall["normal"]
		normal.y = 0.0
		var direction := 1.0 if ahead.cross(normal.normalized()).y > 0.0 else -1.0
		turn = _turn_angle(direction * 0.05 * (8.0 - float(wall["distance"])) / 8.0)
		wanted = 0.6
	_heading = _turn_angle(_heading + turn)
	_speed = move_toward(_speed, wanted, 0.1)
	velocity.x = sin(_heading) * _speed
	velocity.z = cos(_heading) * _speed
	var depth := float(_depth.call(center))
	var vertical_step := velocity.y
	if depth >= 0.0:
		velocity.y = lerpf(velocity.y, depth - 0.15, 0.1) if depth < 0.3 else velocity.y * 0.9 + 0.01
		vertical_step = velocity.y
	else:
		vertical_step -= 0.025
		velocity.y -= 0.05
	var displacement := Vector3(velocity.x, vertical_step, velocity.z)
	var solved := _collision.move(global_position, displacement, velocity.y)
	velocity.y = solved.vertical_speed
	global_position = solved.position
	_face(Vector3(sin(_heading), 0.0, cos(_heading)))
	return solved.grounded


## Wrap or quantize a turn for the source orientation calculation.
func _turn_angle(angle: float) -> float:
	var code := int((angle + PI) * 65536.0 / TAU) & 0xffff
	return code * TAU / 65536.0 - PI


## Enter the requested mode and initialize its timing and presentation state.
func _set_mode(state: Mode, next: Clip, duration: int) -> void:
	mode = state
	_active_clip = int(next)
	timer = duration
	_show_state(mode != Mode.DORMANT, _receiver)
