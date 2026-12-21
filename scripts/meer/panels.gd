extends Area3D
## Native 295A mouse lanes, 0379 relay cooldown and attached plasma muzzle poses.

const PANELS := [&"apos_0034", &"apos_0035", &"apos_0090", &"apos_0100"]
const EMITTERS := [&"apos_0046", &"apos_0045", &"apos_0038"]
const RELAY := &"apos_0569"

## Panel state record owned by the panels.
class PanelState:
	var source: PortPlacement
	var active := false
	var fire_armed := false
	var jump_armed := false

## Emitter record owned by the panels.
class Emitter:
	var source: PortPlacement
	var parent: Node3D
	var local: Transform3D
	var muzzle: Transform3D
	var enabled := true
	var remaining := -1

var _panels: Dictionary[StringName, PanelState] = {}
var _emitters: Dictionary[StringName, Emitter] = {}
var _relay: PortPlacement
var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _pointer := Vector2.ZERO
var _elapsed := 0
var _last_relay := 0


## Connect the panels to the authored world and the active player. Return false when its required
## bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer) -> bool:
	_world = world
	_player = player
	_relay = world._placements.get(RELAY)
	if _relay == null or _relay.actor_type != 0x0379:
		return false
	for id: StringName in PANELS:
		var panel := PanelState.new()
		panel.source = world._placements.get(id)
		if panel.source == null or panel.source.actor_type != 0x295a:
			return false
		_panels[id] = panel
	for id: StringName in EMITTERS:
		var emitter := Emitter.new()
		emitter.source = world._placements.get(id)
		if emitter.source == null or emitter.source.actor_type != 0x8789 or emitter.source.parameters[0] != 4:
			return false
		emitter.parent = world.placement_node(emitter.source.parent_id)
		if emitter.parent == null:
			return false
		emitter.muzzle = emitter.source.global_transform
		emitter.local = emitter.parent.global_transform.affine_inverse() * emitter.muzzle
		_emitters[id] = emitter
	return true


## Handle input events used by the panels. Consume handled input.
func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and _owns_input() and _player.accepts_live_pointer():
		_pointer += event.screen_relative
		get_viewport().set_input_as_handled()


## Test the owns input condition for the supplied state.
func _owns_input() -> bool:
	for panel: PanelState in _panels.values():
		if panel.active:
			return true
	return false


## Route an incoming message to the panels. Return whether this receiver handled it.
func receive(id: StringName, message: int, argument: int) -> bool:
	if _panels.has(id):
		var panel := _panels[id]
		if message == 6 and not panel.active:
			panel.active = true
			panel.fire_armed = false
			panel.jump_armed = false
			_player.set_minigame_lock(id, true)
		elif message == 7 and panel.active:
			panel.active = false
			_player.set_minigame_lock(id, false)
			if not _owns_input():
				_pointer = Vector2.ZERO
		return true
	if _emitters.has(id):
		var emitter := _emitters[id]
		if message == 6 and emitter.enabled and emitter.remaining <= 0:
			emitter.remaining = emitter.source.parameters[1]
		elif message in [17, 18]:
			emitter.enabled = message == 17
		return true
	if id == RELAY:
		if message in [6, 7]:
			var ready := _last_relay + _relay.parameters[0] < _elapsed
			_last_relay = _elapsed
			if ready:
				_world._receive(_relay.parent_id, message, argument)
		return true
	return false


## Advance the input. Update elapsed, pointer, and fire armed.
func advance_input(ticks: int) -> void:
	_elapsed += ticks
	if ticks == 0 or _player.health <= 0:
		return
	var input := _pointer
	_pointer = Vector2.ZERO
	var fire := Input.is_action_pressed(&"port_leave_activity")
	var jump := Input.is_action_pressed(&"jump")
	for panel: PanelState in _panels.values():
		if not panel.active:
			continue
		var p := panel.source.parameters
		if p[0] == 2:
			_world._receive(StringName("apos_%04d" % p[1]), 6, int(-input.y * 0.5))
		if p[2] == 3:
			_world._receive(StringName("apos_%04d" % p[3]), 6, int(input.x * 0.5))
		panel.fire_armed = panel.fire_armed or not fire
		panel.jump_armed = panel.jump_armed or not jump
		if fire and panel.fire_armed and panel.source.flags & 2:
			_world._receive(panel.source.parent_id, 6, 1)
		if jump and panel.jump_armed and panel.source.flags & 4:
			_world._receive(panel.source.parent_id, 7, 1)


## Advance the emitters. Update remaining and muzzle.
func advance_emitters(ticks: int) -> void:
	for emitter: Emitter in _emitters.values():
		if emitter.remaining >= 0:
			emitter.remaining = maxi(0, emitter.remaining - ticks)
			if emitter.remaining == 0 and emitter.enabled:
				_fire(emitter.muzzle)
				emitter.remaining = -1
		emitter.muzzle = emitter.parent.global_transform * emitter.local


## Update source and hostile.
func _fire(muzzle: Transform3D) -> void:
	var combat := _player.combat
	if combat == null:
		return
	var weapon: Dictionary = combat._definitions[10].duplicate()
	weapon["category"] = 2
	var shot := combat._submit(weapon, muzzle.origin, muzzle.basis.z.normalized() * float(weapon["speed"]))
	shot.source = self
	shot.hostile = true
	combat._advanced._prepare_presentation(shot)


## Release resources and restore state when the panels leaves the scene tree.
func _exit_tree() -> void:
	if is_instance_valid(_player):
		for id: StringName in _panels:
			_player.set_minigame_lock(id, false)
