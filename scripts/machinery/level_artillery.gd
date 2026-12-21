extends Node3D
## Source gun assemblies in Lower East, The Bad Place and Secret Island.

const Emitter := preload("res://scripts/machinery/native_bullet_emitter.gd")
const Aim := preload("res://scripts/machinery/source_section.gd")
const Presentation := preload("res://scripts/hub_routes.gd")
const SHELL := preload("res://generated/models/shell/shell.glb")
const EMITTERS := {
	&"newyk_l2": [406],
	&"angkr_l3": [230, 233, 258, 259, 260, 261, 262, 285, 286, 287, 288, 293, 299, 300, 625, 626, 627],
	&"final_l3": [453, 456, 534, 536],
}
const LOWER_EAST_HULL := &"apos_0406"
const LOWER_EAST_MOVER := &"apos_0625"

var _emitters: Dictionary[StringName, Emitter] = {}
var _live_hull_muzzle: Marker3D
var _combat: PortCombatController
var _clock := 0.0
var _mover: Presentation
var _mover_clock := 0.0
var _send: Callable


## Connect the level artillery to the map key, the authored world, and the active player. Return
## false when its required bindings cannot be resolved.
func bind(key: StringName, world: PortAuthoredWorld, player: PortCampaignPlayer,
		tracks: Array[PortScriptTrack]) -> bool:
	_combat = player.combat
	if _combat == null:
		return false
	if key in [&"newyk_l2", &"angkr_l3"]:
		for section in world._machinery.values():
			if section is Aim and not section.setup(player, world.placement_node, world._receive):
				return false
	for index: int in EMITTERS[key]:
		var id := StringName("apos_%04d" % index)
		var actor: PortPlacement = world._placements.get(id)
		if actor == null:
			return false
		var parent := world.placement_node(actor.parent_id)
		if parent == null:
			return false
		var owner := parent as CollisionObject3D
		if owner == null:
			# Static APOS parents still own emitters. This identity has no query shape.
			owner = StaticBody3D.new()
			owner.collision_layer = 0
			owner.collision_mask = 0
			add_child(owner)
		var emitter := Emitter.new()
		emitter.shell_model = SHELL
		if not emitter.configure(actor, parent, owner):
			return false
		_emitters[id] = emitter
	if key == &"newyk_l2":
		_mover = Presentation.new()
		_send = world._receive
		var mover_track: Array[PortScriptTrack] = []
		for track in tracks:
			if track.source_id == &"scpt_0068":
				mover_track.append(track)
		if _mover.configure_presentation(world._placements, mover_track, player, true, true, [LOWER_EAST_MOVER]) != OK:
			return false
		# APOS627–629 sweep the moving APOS625 pose to arm SCPT69–71.
		# The mover mutates the placement itself, so it is also its live query owner.
		if not world.bind_live_placement(LOWER_EAST_MOVER, world.placement_node(LOWER_EAST_MOVER)):
			return false
		_live_hull_muzzle = Marker3D.new()
		_live_hull_muzzle.name = "LiveMuzzle406"
		add_child(_live_hull_muzzle)
		_live_hull_muzzle.global_transform = _emitters[LOWER_EAST_HULL].previous
		if not world.bind_live_placement(LOWER_EAST_HULL, _live_hull_muzzle):
			return false
	world.bind_recipient(_receive)
	return true


## Advance the mover.
func advance_mover(delta: float) -> void:
	if _mover == null:
		return
	var units := delta * 30.0
	_mover_clock += units
	var ticks := int(_mover_clock)
	_mover_clock -= ticks
	_mover.advance_movers(units, ticks, _send)


## Advance the level artillery for the supplied frame interval.
func advance(delta: float) -> void:
	var units := delta * 30.0
	_clock += units
	var ticks := int(_clock)
	_clock -= ticks
	for emitter in _emitters.values():
		emitter.advance(_combat, units, ticks)
	if _live_hull_muzzle != null:
		_live_hull_muzzle.global_transform = _emitters[LOWER_EAST_HULL].previous


## Route an incoming message to the level artillery. Return whether this receiver handled it.
func _receive(id: StringName, message: int, argument: int) -> bool:
	if id == LOWER_EAST_MOVER and _mover != null:
		return _mover.receive(id, message, argument)
	if not _emitters.has(id):
		return false
	_emitters[id].receive(message)
	return true
