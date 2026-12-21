extends RefCounted
## Wind that transports the player through the normal movement solver.

const FAMILY := 0x1221

var _actors: Array[PortPlacement] = []
var _enabled: Dictionary[StringName, bool] = {}


## Connect the source wind to the source placements.
func bind(placements: Dictionary[StringName, PortPlacement]) -> void:
	for actor in placements.values():
		if actor.actor_type != FAMILY or actor.parameters.size() < 4 or actor.flags & 3:
			continue
		_actors.push_front(actor)
		_enabled[actor.source_id] = not bool(actor.flags & 4)


## Route an incoming message to the source wind. Return whether this receiver handled it.
func receive(id: StringName, message: int) -> bool:
	if not _enabled.has(id):
		return false
	if message in [6, 7]:
		_enabled[id] = message == 6
	return true


## Return the at for the supplied arguments.
func at(point: Vector3) -> Vector3:
	var velocity := Vector3.ZERO
	for actor in _actors:
		if not _enabled[actor.source_id]:
			continue
		var parameters := actor.parameters
		var extent := Vector3(-parameters[0], parameters[1], parameters[2]) / 128.0
		var local := actor.to_local(point)
		if local == local.clamp(extent.min(Vector3.ZERO), extent.max(Vector3.ZERO)):
			velocity += actor.global_basis.z * (parameters[3] / 128.0)
	return velocity
