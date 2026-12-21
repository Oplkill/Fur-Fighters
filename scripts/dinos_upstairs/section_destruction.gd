extends RefCounted
## The retained 73B0 ballistic/retire consumers for Dino_L2.

const Motion := preload("res://scripts/combat/shot_math.gd")
const BREAK_SOUND := "res://generated/audio/samples/furfighters/sample_0120.wav"

## Fragment record owned by the section destruction.
class Fragment:
	var body: PortSectionMotion
	var ticks_remaining: int
	var velocity: Vector3
	var angular: Vector3

var _world: PortAuthoredWorld
var _links: Dictionary[StringName, PortPlacement] = {}
var _retired: Dictionary[StringName, bool] = {}
var _fragments: Array[Fragment] = []
var _rng := 1


## Connect the section destruction to the authored world.
func bind(world: PortAuthoredWorld) -> void:
	_world = world
	for actor: PortPlacement in world._placements.values():
		if actor.actor_type == 0x73b0 and actor.flags in [1, 2] and world._machinery.has(actor.parent_id):
			_links[actor.source_id] = actor


## Route an incoming message to the section destruction. Return whether this receiver handled it.
func receive(id: StringName, message: int) -> bool:
	if not _links.has(id):
		return false
	if message != 6 or _retired.has(id):
		return true
	_retired[id] = true
	var source := _links[id]
	var section: PortSectionMotion = _world._machinery[source.parent_id]
	if section._retired:
		return true
	if source.flags & 2:
		section.retire()
	else:
		var fragment := Fragment.new()
		fragment.body = section
		fragment.ticks_remaining = 30 + _draw() % 10
		fragment.velocity = Vector3(_signed_range() * 0.3, (_draw() & 127) / 128.0 * 0.3 + 0.05, _signed_range() * 0.3)
		fragment.angular = Vector3(_signed_range(), _signed_range(), _signed_range()) * 0.15
		section.hand_off_destruction()
		_fragments.append(fragment)
	return true


## Advance the section destruction by the supplied simulation ticks. Play break.
func advance(ticks: int) -> void:
	for fragment in _fragments:
		if fragment.ticks_remaining == 0:
			continue
		var steps := mini(ticks, fragment.ticks_remaining)
		for tick in steps:
			fragment.velocity.y -= 0.013
			var pose := fragment.body.global_transform
			pose.basis *= Motion.procedural_basis(fragment.angular)
			pose.origin += fragment.velocity
			fragment.body.global_transform = pose
		fragment.ticks_remaining -= steps
		if fragment.ticks_remaining == 0:
			_play_break(fragment.body)
			fragment.body.retire()


## Play the break. Update bus and stream.
func _play_break(section: PortSectionMotion) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var voice := AudioStreamPlayer3D.new()
	voice.bus = &"Effects"
	voice.stream = load(BREAK_SOUND) as AudioStreamWAV
	section.add_child(voice)
	voice.finished.connect(voice.queue_free, CONNECT_ONE_SHOT)
	voice.play()


## Return the result of [code]((_draw() & 255) - 128) / 128.0[/code].
func _signed_range() -> float:
	return ((_draw() & 255) - 128) / 128.0


## Draw the section destruction from its current presentation state.
func _draw() -> int:
	_rng = (214013 * _rng + 2531011) & 0xffffffff
	return (_rng >> 16) & 32767
