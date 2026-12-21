extends Node3D
## The six completed missions create separate transient children through their SCPT actors.

const Child := preload("res://scripts/training_child.gd")

## Baby scene scene instantiated by the owning node.
@export var baby_scene: PackedScene
## Producer gates lookup table used by this scene.
@export var producer_gates: Dictionary[StringName, StringName]

var _sources: Dictionary[StringName, PortPlacement] = {}
var _player: PortCampaignPlayer
var _seed := 1


## Connect the training child layer to the authored world, the active player, and the supplied
## completed. Return false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer, completed: PackedStringArray) -> bool:
	_player = player
	for actor in world._placements.values():
		if actor.actor_type == 0xc6ca and actor.flags in [0x1c2, 0x1c5] and actor.parameters[0] in range(6):
			_sources[actor.source_id] = actor
	for id in producer_gates:
		var gate: PortPlacement = world._placements.get(id)
		if gate == null or gate.actor_type != 0x8f38 or gate.flags != 0x42 or not world._controllers.has(gate.parent_id):
			return false
	world.bind_recipient(receive)
	for id in producer_gates:
		if String(producer_gates[id]) in completed:
			world._receive(world._placements[id].parent_id, 6, 0)
	return true


## Route an incoming message to the training child layer. Return whether this receiver handled it.
func receive(id: StringName, message: int, _argument: int) -> bool:
	var source := _sources.get(id) as PortPlacement
	if source == null:
		return false
	if message == 6:
		var child := baby_scene.instantiate() as Child
		add_child(child)
		child.bind(source, _player, _wait_sample)
	return true


## Advance the training child layer by the supplied simulation ticks.
func advance(ticks: int) -> void:
	for tick in ticks:
		for child: Child in get_children():
			child.advance()


## Return the wait sample from the current state.
func _wait_sample() -> int:
	_seed = (_seed * 0x41c64e6d + 0x3039) & 0xffff
	return _seed % 60
