extends Node3D
## One-shot 73B0 handoff for authored transporter contact obstacles.

const Motion := preload("res://scripts/combat/shot_math.gd")
const STRIPS := "res://generated/space_l2/race_crash_strips.json"
const GRAVITY := -0.0020000000949949026

## Requests crash cue from the owning scene.
signal crash_cue_requested(owner: StringName, position: Vector3)

## Sound audio resource played by this scene.
@export var sound: AudioStreamWAV

## Named motion mode values used by the VLF race obstacles.
enum MotionMode { ROTATING = 4, SCATTERING = 8 }

## One authored VLF obstacle and its transient motion after activation.
class Obstacle:
	var section: PortSectionMotion
	var mode: MotionMode
	var strip_groups: Array
	var remaining := -1
	var velocity := Vector3.ZERO
	var angular := Vector3.ZERO

var _sources: Dictionary[StringName, Obstacle] = {}
var _active: Array[Obstacle] = []
var _physics_random := 1
var _audio_random := 1


## Connect the VLF race obstacles to the authored world. Return false when its required bindings
## cannot be resolved.
func bind(world: PortAuthoredWorld) -> bool:
	var strips: Variant = JSON.parse_string(FileAccess.get_file_as_string(STRIPS))
	if not strips is Dictionary:
		return false
	for actor in world._placements.values():
		if actor.actor_type != 0x73b0 or actor.flags not in [MotionMode.ROTATING, MotionMode.SCATTERING]:
			continue
		var section := world.placement_node(actor.parent_id) as PortSectionMotion
		var groups: Array = strips.get(String(actor.parent_id), [])
		if section == null or groups.is_empty():
			return false
		var obstacle := Obstacle.new()
		obstacle.section = section
		obstacle.mode = actor.flags as MotionMode
		obstacle.strip_groups = groups
		_sources[actor.source_id] = obstacle
	if _sources.size() != strips.size():
		return false
	world.bind_recipient(_receive)
	return true


## Advance the VLF race obstacles by the supplied simulation ticks.
func advance(ticks: int) -> void:
	for i in range(_active.size() - 1, -1, -1):
		var obstacle := _active[i]
		for tick in ticks:
			if (_draw(true) & 7) == 0:
				_crash_sound(obstacle)
			if obstacle.mode == MotionMode.SCATTERING:
				obstacle.velocity.x = _scatter(0.2)
				obstacle.velocity.z = _scatter(0.2)
			obstacle.velocity.y += GRAVITY
			var pose := obstacle.section.global_transform
			if obstacle.mode == MotionMode.ROTATING:
				pose.basis = pose.basis * Motion.procedural_basis(obstacle.angular)
			pose.origin += obstacle.velocity
			obstacle.section.global_transform = pose
			obstacle.remaining -= 1
			if obstacle.remaining == 0:
				for burst in 4:
					_crash_sound(obstacle)
				obstacle.section.retire()
				_active.remove_at(i)
				break


## Route an incoming message to the VLF race obstacles. Return whether this receiver handled it.
func _receive(id: StringName, message: int, _argument: int) -> bool:
	var obstacle := _sources.get(id) as Obstacle
	if obstacle == null:
		return false
	if message == 7:
		if obstacle.remaining == -1:
			obstacle.remaining = 0
			obstacle.section.hand_off_destruction()
			obstacle.section.retire()
		return true
	if message == 6 and obstacle.remaining == -1:
		obstacle.remaining = 100 + _draw() % 60
		obstacle.velocity = Vector3(_scatter(0.01), 0.05 + (_draw() & 127) * (0.01 / 128.0), _scatter(0.01))
		if obstacle.mode == MotionMode.ROTATING:
			obstacle.angular = Vector3(_scatter(0.01), _scatter(0.01), _scatter(0.01))
		obstacle.section.hand_off_destruction()
		_active.append(obstacle)
	return true


## Draw the VLF race obstacles from its current presentation state.
func _draw(audio := false) -> int:
	if audio:
		_audio_random = (214013 * _audio_random + 2531011) & 0xffffffff
		return (_audio_random >> 16) & 32767
	_physics_random = (214013 * _physics_random + 2531011) & 0xffffffff
	return (_physics_random >> 16) & 32767


## Return a randomized offset within the effect’s configured range.
func _scatter(scale: float) -> float:
	return ((_draw() & 255) - 128) * (scale / 128.0)


## Update bus, stream, and unit size.
func _crash_sound(obstacle: Obstacle) -> void:
	var strip: Array = obstacle.strip_groups[_draw(true) % obstacle.strip_groups.size()]
	var first := _draw(true) % (strip.size() - 2)
	var weight := Vector3(1 + (_draw(true) & 255), 1 + (_draw(true) & 255), 1 + (_draw(true) & 255))
	weight /= weight.x + weight.y + weight.z
	var at := Vector3.ZERO
	for i in 3:
		var point: Array = strip[first + i]
		at += Vector3(point[0], point[1], point[2]) * weight[i]
	at = obstacle.section.to_global(at)
	crash_cue_requested.emit(obstacle.section.placement_id, at)
	if sound == null or DisplayServer.get_name() == "headless":
		return
	var voice := AudioStreamPlayer3D.new()
	voice.bus = &"Effects"
	voice.stream = sound
	voice.unit_size = 20.0
	add_child(voice)
	voice.global_position = at
	voice.finished.connect(voice.queue_free)
	voice.play()
