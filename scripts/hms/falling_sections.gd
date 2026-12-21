extends RefCounted
## 73B0 flag4 transitions a real live Harrier section into its falling callback.

const Motion := preload("res://scripts/combat/shot_math.gd")

## Wreck record owned by the falling sections.
class Wreck:
	var section: PortSectionMotion
	var ticks_remaining: int
	var velocity: Vector3
	var angular: Vector3

var _world: PortAuthoredWorld
var _links: Dictionary[StringName, PortPlacement] = {}
var _used: Dictionary[StringName, bool] = {}
var _wrecks: Array[Wreck] = []
var _rng := 1


## Connect the falling sections to the authored world.
func bind(world: PortAuthoredWorld) -> void:
	_world = world
	for actor: PortPlacement in world._placements.values():
		if actor.actor_type == 0x73b0 and world._machinery.has(actor.parent_id):
			_links[actor.source_id] = actor


## Route an incoming message to the falling sections. Return whether this receiver handled it.
func receive(id: StringName, message: int) -> bool:
	if not _links.has(id):
		return false
	var source := _links[id]
	if message not in [6, 7] or _used.has(id):
		return true
	if message == 6 and source.flags not in [2, 4]:
		return false
	_used[id] = true
	var owner: PortSectionMotion = _world._machinery[source.parent_id]
	if message == 7 or source.flags == 2:
		owner.retire()
		return true
	var wreck := Wreck.new()
	wreck.section = owner
	wreck.ticks_remaining = 100 + _draw() % 60
	wreck.velocity = Vector3(_scatter(), 0.05 + (_draw() & 127) * (0.01 / 128.0), _scatter())
	wreck.angular = Vector3(_scatter(), _scatter(), _scatter())
	owner.hand_off_destruction()
	_wrecks.append(wreck)
	return true


## Advance the falling sections by the supplied simulation ticks.
func advance(ticks: int) -> void:
	for index in range(_wrecks.size() - 1, -1, -1):
		var wreck := _wrecks[index]
		var steps := mini(ticks, wreck.ticks_remaining)
		for tick in steps:
			wreck.velocity.y -= 0.0020000000949949026
			var pose := wreck.section.global_transform
			pose.basis *= Motion.procedural_basis(wreck.angular)
			pose.origin += wreck.velocity
			wreck.section.global_transform = pose
		wreck.ticks_remaining -= steps
		if wreck.ticks_remaining == 0:
			wreck.section.retire()
			_wrecks.remove_at(index)


## Return a randomized offset within the effect’s configured range.
func _scatter() -> float:
	return ((_draw() & 255) - 128) * (0.01 / 128.0)


## Draw the falling sections from its current presentation state.
func _draw() -> int:
	_rng = (214013 * _rng + 2531011) & 0xffffffff
	return (_rng >> 16) & 32767
