extends Node3D
## 295A executes each authored control lane independently.

## Lane record owned by the mounted inputs.
class Lane:
	var source: PortPlacement
	var enabled := false
	var attack_released := false
	var jump_released := false

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _lanes: Dictionary[StringName, Lane] = {}
var _pointer := Vector2.ZERO


## Connect the mounted inputs to the authored world and the active player. Return false when its
## required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer) -> bool:
	_world = world
	_player = player
	for source: PortPlacement in world._placements.values():
		if source.actor_type != 0x295a:
			continue
		if source.parameters[0] not in [2, 3, 6] or source.parameters[2] not in [2, 3, 6]:
			return false
		var lane := Lane.new()
		lane.source = source
		_lanes[source.source_id] = lane
	return not _lanes.is_empty()


## Route an incoming message to the mounted inputs. Return whether this receiver handled it.
func receive(id: StringName, message: int) -> bool:
	if not _lanes.has(id):
		return false
	var lane := _lanes[id]
	if message == 6 and not lane.enabled:
		lane.enabled = true
		lane.attack_released = false
		lane.jump_released = false
		if not lane.source.flags & 32:
			_player.set_minigame_lock(id, true)
	elif message == 7 and lane.enabled:
		lane.enabled = false
		_player.set_minigame_lock(id, false)
		if not _owns_pointer():
			_pointer = Vector2.ZERO
	return true


## Advance the mounted inputs by the supplied simulation ticks.
func advance(ticks: int) -> void:
	if ticks <= 0 or _player.health <= 0:
		return
	var pointer := _pointer
	_pointer = Vector2.ZERO
	var attack := Input.is_action_pressed(&"port_leave_activity")
	var jump := Input.is_action_pressed(&"jump")
	for lane: Lane in _lanes.values():
		if not lane.enabled:
			continue
		var source := lane.source
		var p := source.parameters
		_axis(p[0], p[1], pointer)
		_axis(p[2], p[3], pointer)
		lane.attack_released = lane.attack_released or not attack
		lane.jump_released = lane.jump_released or not jump
		if attack and lane.attack_released:
			_buttons(source, 2, 8)
		if jump and lane.jump_released:
			_buttons(source, 1, 4)


## Perform the axis step for the mounted inputs.
func _axis(kind: int, index: int, pointer: Vector2) -> void:
	if kind != 6:
		var value := int((pointer.x if kind == 3 else -pointer.y) * 0.5)
		_world._receive(StringName("apos_%04d" % index), 6, value)


## Perform the buttons step for the mounted inputs.
func _buttons(source: PortPlacement, on: int, off: int) -> void:
	if source.flags & on:
		_world._receive(source.parent_id, 6, 1)
	if source.flags & off:
		_world._receive(source.parent_id, 7, 1)


## Test the owns pointer condition for the supplied state.
func _owns_pointer() -> bool:
	for lane: Lane in _lanes.values():
		if lane.enabled:
			return true
	return false


## Handle input events used by the mounted inputs. Consume handled input.
func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and _owns_pointer() and _player.accepts_live_pointer():
		_pointer += event.screen_relative
		get_viewport().set_input_as_handled()


## Release resources and restore state when the mounted inputs leaves the scene tree.
func _exit_tree() -> void:
	if is_instance_valid(_player):
		for id in _lanes:
			_player.set_minigame_lock(id, false)
