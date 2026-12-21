extends Area3D
## VLF mirror panel input and the repeating type-4 plasma emitter.

const PANEL_IDS: Array[StringName] = [&"apos_0024", &"apos_0027", &"apos_0029"]
const RELAY := &"apos_0607"
const EMITTER := &"apos_0019"
const PLASMA := 10

## Panel state record owned by the VLF panels.
class PanelState:
	var dial: StringName
	var axis := 0.0

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _relay: PortPlacement
var _source: PortPlacement
var _panels: Dictionary[StringName, PanelState] = {}
var _owner: StringName
var _fire_armed := false
var _jump_armed := false
var _elapsed := 0
var _last_relay := 0
var _shot_countdown := -1
var _emitter_enabled := true


## Connect the VLF panels to the authored world and the active player. Return false when its required
## bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer) -> bool:
	_world = world
	_player = player
	_relay = world._placements.get(RELAY)
	_source = world._placements.get(EMITTER)
	if _relay == null or _relay.actor_type != 0x0379 or not world._controllers.has(_relay.parent_id) \
			or _source == null or _source.actor_type != 0x8789 or _source.flags != 5 \
			or _source.parameters[0] != 4 or _source.parameters[1] <= 0:
		return false
	for id in PANEL_IDS:
		var source: PortPlacement = world._placements.get(id)
		if source == null or source.actor_type != 0x295a or source.parent_id != RELAY or source.flags != 9 \
				or source.parameters[0] != 1 or source.parameters[2] != 6:
			return false
		var panel := PanelState.new()
		panel.dial = StringName("apos_%04d" % source.parameters[1])
		var dial: PortPlacement = world._placements.get(panel.dial)
		if dial == null or dial.actor_type != 0xe890 or not world._machinery.has(panel.dial):
			return false
		_panels[id] = panel
	global_transform = _source.global_transform
	world.bind_recipient(_receive)
	return true


## Advance the VLF panels by the supplied simulation ticks. Advance panel and release.
func advance(ticks: int) -> void:
	_elapsed += ticks
	if not _owner.is_empty():
		if _player.health > 0:
			_advance_panel(ticks)
		else:
			_release()
	if _shot_countdown < 0:
		return
	_shot_countdown = maxi(0, _shot_countdown - ticks)
	if _shot_countdown == 0 and _emitter_enabled and ticks > 0 and _player.combat != null:
		_player.combat.submit_enemy_weapon(self, global_position, global_basis.z, PLASMA, 2)
		_shot_countdown = _source.parameters[1]


## Advance the panel. Update fire armed, jump armed, and axis.
func _advance_panel(ticks: int) -> void:
	var fire := Input.is_action_pressed(&"port_fire")
	var jump := Input.is_action_pressed(&"jump")
	_fire_armed = _fire_armed or not fire
	_jump_armed = _jump_armed or not jump
	var owner := _owner
	var panel := _panels[owner]
	var requested := Input.get_axis(&"move_right", &"move_left") * 127.0
	for tick in ticks:
		panel.axis = lerpf(panel.axis, requested, 0.30000001192092896)
	_world._receive(panel.dial, 6, int(panel.axis))
	if fire and _fire_armed:
		_world._receive(RELAY, 7, 1)
	if owner == _owner and jump and _jump_armed:
		_world._receive(RELAY, 6, 1)


## Route an incoming message to the VLF panels. Return whether this receiver handled it.
func _receive(id: StringName, message: int, argument: int) -> bool:
	if _panels.has(id):
		if message == 6 and _owner != id:
			_owner = id
			_fire_armed = false
			_jump_armed = false
			_player.set_minigame_lock(RELAY, true)
		elif message == 7 and _owner == id:
			_release()
	elif id == RELAY:
		if message in [6, 7]:
			if _last_relay + _relay.parameters[0] < _elapsed:
				_world._receive(_relay.parent_id, message, argument)
			_last_relay = _elapsed
	elif id == EMITTER:
		if message in [17, 18]:
			_emitter_enabled = message == 17
		elif message == 6 and _emitter_enabled:
			_shot_countdown = _source.parameters[1]
		elif message == 7:
			_shot_countdown = -1
	else:
		return false
	return true


## Release the VLF panels.
func _release() -> void:
	_owner = &""
	_player.set_minigame_lock(RELAY, false)


## Release resources and restore state when the VLF panels leaves the scene tree.
func _exit_tree() -> void:
	if is_instance_valid(_player):
		_release()
