extends RefCounted
## Two-axis bridge crane driven by the authored 295A control and 40A1 motors.

const Section := preload("res://scripts/machinery/source_section.gd")

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _control: PortPlacement
var _motors: Array[StringName] = []
var _axes := Vector2.ZERO
var _active := false
var _action_armed := false
var _cancel_armed := false


## Connect the god machine crane to the recipient ID, the authored world, and the active player.
## Return false when its required bindings cannot be resolved.
func bind(id: StringName, world: PortAuthoredWorld, player: PortCampaignPlayer) -> bool:
	_world = world
	_player = player
	_control = world._placements.get(id)
	if _control == null or _control.actor_type != 0x295a or _control.flags != 0x106 \
			or _control.parameters[0] != 1 or _control.parameters[2] != 0 \
			or not world._controllers.has(_control.parent_id):
		return false
	for channel in [1, 3]:
		var motor := StringName("apos_%04d" % _control.parameters[channel])
		if not world._machinery.get(motor) is Section \
				or world._placements[motor].actor_type != Section.ANALOG_SLIDE:
			return false
		_motors.append(motor)
	return true


## Route an incoming message to the god machine crane. Return whether this receiver handled it.
func receive(id: StringName, message: int) -> bool:
	if id != _control.source_id:
		return false
	if message in [6, 7] and _active != (message == 6):
		_active = message == 6
		_player.set_minigame_lock(id, _active)
		_action_armed = false
		_cancel_armed = false
	return true


## Advance the god machine crane by the supplied simulation ticks.
func advance(ticks: int) -> void:
	if not _active:
		return
	if _player.health <= 0:
		release()
		return
	var lateral := Input.get_axis(&"move_left", &"move_right") + Input.get_axis(&"ui_left", &"ui_right")
	var forward := Input.get_axis(&"move_back", &"move_forward") + Input.get_axis(&"ui_down", &"ui_up")
	var desired := Vector2(clampf(lateral, -1.0, 1.0), clampf(forward, -1.0, 1.0)) * 127.0
	_axes = _axes.lerp(desired, 1.0 - pow(0.7, ticks))
	_world._receive(_motors[0], 6, int(_axes.x))
	_world._receive(_motors[1], 6, int(_axes.y))
	var action := Input.is_action_pressed(&"port_fire")
	var cancel := Input.is_action_pressed(&"jump")
	if cancel and _cancel_armed:
		_world._receive(_control.parent_id, 7, 1)
	elif action and _action_armed:
		_world._receive(_control.parent_id, 6, 1)
	_action_armed = not action
	_cancel_armed = not cancel


## Release the god machine crane.
func release() -> void:
	if is_instance_valid(_player):
		receive(_control.source_id, 7)
