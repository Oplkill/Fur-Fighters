class_name PortCampaignExit
extends Marker3D
## Contact and countdown from campaign::Exit. Actor ownership remains in the level.

## Lifecycle states of the campaign exit.
enum State { INACTIVE = 0, READY = 1, COUNTING = 2, COMPLETE = 3 }

## Stable placement ID used to bind authored messages and saved progress.
@export var source_id: StringName
## Destination used by the campaign exit.
@export var destination: StringName
## Enable the initially active behavior.
@export var initially_active: bool
## Enable the contact enabled behavior.
@export var contact_enabled: bool
## Authored flags interpreted by this actor family.
@export var flags: int
## Cumulative tokens required used by the campaign exit.
@export var cumulative_tokens_required: int
## Countdown units used by the campaign exit.
@export var countdown_units := 86.0
## Bounds min used by the campaign exit.
@export var bounds_min: Vector3
## Bounds max used by the campaign exit.
@export var bounds_max: Vector3
## Return reference used by the campaign exit.
@export var return_reference: Vector3
## Has return reference.
@export var has_return_reference: bool

var _state := State.INACTIVE
var _remaining := 0.0


## Reset the campaign exit.
func reset() -> void:
	_state = State.READY if initially_active else State.INACTIVE
	_remaining = 0.0


## Report whether the counting condition is satisfied.
func counting() -> bool:
	return _state == State.COUNTING


## Route an incoming message to the campaign exit.
func receive(message: int) -> void:
	match message:
		17: _state = State.READY
		18: _state = State.INACTIVE
		6:
			if _state == State.READY and not (flags & 2):
				_state = State.COUNTING
				_remaining = countdown_units


## Start the contact. Return whether the request succeeded. Return [code]false[/code] when
## [code]_state != State.READY or not contact_enabled or flags & 2[/code].
func start_contact(player_root: Vector3, cumulative_tokens: int, token_event: bool, ignore_requirements := false) -> bool:
	if _state != State.READY or not contact_enabled or flags & 2:
		return false
	if not ignore_requirements and ((flags & 1 and not token_event) \
			or (flags & 4 and cumulative_tokens < cumulative_tokens_required)):
		return false
	var local := to_local(player_root)
	var half := (bounds_max - bounds_min) * 0.5
	var radius_squared := half.x * half.x + half.y * half.y + 9.0
	if local.length_squared() > radius_squared:
		return false
	if local.x < bounds_min.x or local.x > bounds_max.x or local.y < bounds_min.y \
			or local.y > bounds_max.y or local.z < bounds_min.z or local.z > bounds_max.z:
		return false
	receive(6)
	return true


## Advance the campaign exit through one update.
func step(delta: float) -> bool:
	if _state != State.COUNTING:
		return false
	_remaining -= delta * 30.0
	if _remaining > 0.0:
		return false
	_state = State.COMPLETE
	return true


## Return the guide target from the current state.
func guide_target() -> Vector3:
	return to_global(Vector3(0, 0, 50))


## Return the port return pose for the supplied arguments.
func port_return_pose(entry: Transform3D) -> Transform3D:
	if not has_return_reference:
		return entry
	var forward := return_reference - to_global(Vector3(0, 0, 1.5))
	forward.y = 0.0
	if forward.is_zero_approx():
		return entry
	return Transform3D(Basis.looking_at(forward), return_reference)
