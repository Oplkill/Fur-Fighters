class_name PortSwimState
extends RefCounted
## Fixed-mode swimming controller that integrates strokes, currents and transitions near the water
## surface.

## Named operating modes of the swim state.
enum Mode { DRY, SURFACE, TREAD, DIVE, UNDERWATER_IDLE }

var mode := Mode.DRY
var wet := false
var velocity := Vector3.ZERO
var _stroke_units := 0
var _clock := 0.0


## Report whether the active condition is satisfied.
func active() -> bool:
	return mode != Mode.DRY


## Report whether the submerged condition is satisfied.
func submerged() -> bool:
	return mode == Mode.DIVE or mode == Mode.UNDERWATER_IDLE


## Advance the swim state through one update. The interval is expressed in source time units.
func step(units: float, desired: Vector3, drive: Vector2, pitch: float, yaw: float,
		depth: float, root_depth: float, character: PortCharacterProfile.Character, fresh_dive: bool,
		current := Vector3.ZERO, speed_multiplier := 1.0) -> Vector3:
	var previously_submerged := submerged()
	if not active():
		velocity = desired
	velocity += current * units
	if active():
		velocity *= pow(0.9, units)
		var strength := (1.0 - absf(_stroke_units - 16.0) / 16.0) * 0.05
		var side := -0.01 if drive.x < -0.1 else (0.01 if drive.x > 0.1 else 0.0)
		if drive.y < -0.1:
			strength -= 0.01
		var aim := 0.0 if mode == Mode.SURFACE else clampf(pitch, -PI * 0.5, PI * 0.5)
		var stroke := Vector3(side, strength * sin(aim), -strength * cos(aim))
		velocity += stroke.rotated(Vector3.UP, yaw) * units * speed_multiplier
		if _stroke_units == 0 and drive.y > 0.1:
			_stroke_units = 30
	wet = depth > 0.0
	_transition(drive.y, character, fresh_dive, root_depth)
	if depth < 0.0:
		velocity.y -= 0.04 * units
	elif not previously_submerged:
		if depth < 0.3:
			velocity.y = lerpf(velocity.y, (depth - 0.15) / units, 0.1)
		else:
			velocity.y = velocity.y * pow(0.9, units) + 0.01
	_clock += units
	var ticks := floori(_clock)
	_clock -= ticks
	_stroke_units = maxi(0, _stroke_units - ticks)
	return velocity


## Perform the transition step for the swim state.
func _transition(forward: float, character: PortCharacterProfile.Character, fresh_dive: bool, root_depth: float) -> void:
	if wet and (mode == Mode.DRY or mode == Mode.TREAD):
		_change_mode(Mode.SURFACE)
	match mode:
		Mode.SURFACE:
			if not wet:
				_change_mode(Mode.DRY)
				return
			if forward <= 0.1:
				_change_mode(Mode.TREAD)
			if character == PortCharacterProfile.Character.RICO:
				if fresh_dive:
					_change_mode(Mode.DIVE)
					velocity.y -= 0.4
				elif root_depth > 2.3:
					_change_mode(Mode.DIVE)
		Mode.TREAD:
			if not wet:
				_change_mode(Mode.DRY)
			elif forward > 0.1:
				_change_mode(Mode.SURFACE)
			if wet and character == PortCharacterProfile.Character.RICO and fresh_dive:
				_change_mode(Mode.DIVE)
		Mode.DIVE:
			if forward < 0.1:
				_change_mode(Mode.UNDERWATER_IDLE)
			if not wet:
				_change_mode(Mode.SURFACE)
		Mode.UNDERWATER_IDLE:
			if forward > 0.1:
				_change_mode(Mode.DIVE)
			if not wet:
				_change_mode(Mode.SURFACE)


## Change mode.
func _change_mode(next: Mode) -> void:
	mode = next
	_stroke_units = 0
