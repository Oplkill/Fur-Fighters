extends Node3D
## D9F2 preserves the authored spawn, collision and repeating fall state.

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")

## Charge record owned by the depth charges.
class Charge:
	var actor: PortPlacement
	var mesh: Node3D
	var voice: AudioStreamPlayer3D
	var pose: Transform3D
	var spin: Basis
	var sink := 0.0
	var enabled := false
	var falling := false
	var age := 0
	var delay := 0

## Placement IDs used by the depth charges.
@export var placement_ids: PackedStringArray
## Model scene instantiated by the owning node.
@export var model: PackedScene
## Fall sample audio resource played by this scene.
@export var fall_sample: AudioStreamWAV
## Blast sample audio resource played by this scene.
@export var blast_sample: AudioStreamWAV

var _charges: Dictionary[StringName, Charge] = {}
var _player: PortCampaignPlayer
var _water: Callable
var _hit: Callable
var _random := 1
var _pitch_random := 1
var _audible := false


## Connect the depth charges to the authored world, the active player, and the supplied water. Return
## false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer, water: Callable, hit: Callable) -> bool:
	if model == null or fall_sample == null or blast_sample == null or not water.is_valid() or not hit.is_valid():
		return false
	_player = player
	_water = water
	_hit = hit
	_audible = DisplayServer.get_name() != "headless"
	var loop := fall_sample.duplicate() as AudioStreamWAV
	loop.loop_mode = AudioStreamWAV.LOOP_FORWARD
	loop.loop_end = roundi(loop.get_length() * loop.mix_rate)
	for raw_id in placement_ids:
		var actor: PortPlacement = world._placements.get(StringName(raw_id))
		if actor == null or actor.actor_type != 0xd9f2 or actor.parent_id != &"apos_0194":
			return false
		var charge := Charge.new()
		charge.actor = actor
		charge.pose = actor.global_transform
		charge.spin = Motion.rotation(Vector3(_spin(), _spin(), _spin()))
		charge.sink = (_draw() / 16384.0 - 1.0) * 0.01 - 0.07500000298023224
		charge.mesh = model.instantiate() as Node3D
		charge.mesh.name = "DepthCharge_" + raw_id
		add_child(charge.mesh)
		charge.mesh.hide()
		if _audible:
			charge.voice = _voice(48.0)
			charge.voice.stream = loop
			charge.voice.volume_db = linear_to_db(191.0 / 255.0)
		_charges[actor.source_id] = charge
	return not _charges.is_empty()


## Route an incoming message to the depth charges. Return whether this receiver handled it.
func receive(id: StringName, message: int) -> bool:
	var charge: Charge = _charges.get(id)
	if charge == null:
		return false
	if message == 6:
		charge.enabled = true
		charge.falling = false
		_arm(charge)
	elif message in [4, 7]:
		_disable(charge)
	return true


## Advance the depth charges by the supplied simulation ticks.
func advance(ticks: int) -> void:
	for tick in ticks:
		for charge: Charge in _charges.values():
			_step(charge)


## Update origin, delay, and age.
func _arm(charge: Charge) -> void:
	if _distance(charge.pose.origin) < 4.0:
		_disable(charge)
		return
	var base := charge.actor.global_position
	var surface := base + Vector3.UP * 100.0
	var crossing: Dictionary = _water.call(base, surface)
	charge.pose.origin = crossing.get("position", surface)
	if not charge.falling:
		var height := Motion.approximate_distance(base - charge.pose.origin)
		charge.delay = _draw() % maxi(1, int(height / absf(charge.sink)))
	charge.age = 0


## Advance the depth charges through one update.
func _step(charge: Charge) -> void:
	if not charge.enabled:
		return
	charge.age += 1
	var distance := _distance(charge.pose.origin)
	if not charge.falling and charge.age > charge.delay and distance > 4.0:
		charge.falling = true
		_play_fall(charge)
	if not charge.falling:
		return
	var drift := sin(charge.age * 0.00005)
	charge.pose.origin += Vector3(drift, charge.sink, drift)
	charge.pose.basis = charge.pose.basis * charge.spin
	charge.mesh.global_transform = charge.pose.scaled_local(Vector3.ONE * 10.0)
	charge.mesh.show()
	if charge.voice != null:
		charge.voice.global_position = charge.pose.origin
	if distance < 1.0:
		_blast(charge.pose.origin)
		_disable(charge)
		_hit.call()
	if charge.pose.origin.y < charge.actor.global_position.y:
		_blast(charge.pose.origin)
		if charge.enabled:
			_arm(charge)
			if charge.enabled:
				_play_fall(charge)


## Measure separation using the distance function used by this controller.
func _distance(point: Vector3) -> float:
	return Motion.approximate_distance(point - _player.global_position)


## Draw the depth charges from its current presentation state.
func _draw() -> int:
	_random = (214013 * _random + 2531011) & 0xffffffff
	return (_random >> 16) & 32767


## Return the result of [code](_draw() % 15 - _draw() % 15) * 0.001[/code].
func _spin() -> float:
	return (_draw() % 15 - _draw() % 15) * 0.001


## Return the voice for the supplied arguments.
func _voice(distance: float) -> AudioStreamPlayer3D:
	var voice := AudioStreamPlayer3D.new()
	voice.bus = &"Effects"
	voice.unit_size = distance
	add_child(voice)
	return voice


## Play the fall. Update pitch random, pitch scale, and global position.
func _play_fall(charge: Charge) -> void:
	if not _audible:
		return
	_pitch_random = (214013 * _pitch_random + 2531011) & 0xffffffff
	var pitch := 240 + ((_pitch_random >> 16) & 31)
	charge.voice.pitch_scale = pitch / 256.0
	charge.voice.global_position = charge.pose.origin
	if not charge.voice.playing:
		charge.voice.play()


## Update stream and global position.
func _blast(point: Vector3) -> void:
	if not _audible:
		return
	var voice := _voice(32.0)
	voice.stream = blast_sample
	voice.global_position = point
	voice.finished.connect(voice.queue_free)
	voice.play()


## Update visibility.
func _disable(charge: Charge) -> void:
	charge.enabled = false
	charge.mesh.hide()
	if charge.voice != null:
		charge.voice.stop()


## Release resources and restore state when the depth charges leaves the scene tree.
func _exit_tree() -> void:
	for child in get_children():
		if child is AudioStreamPlayer3D:
			child.stop()
			child.stream = null
