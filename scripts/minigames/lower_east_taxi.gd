extends Node3D
## Live taxi cameras and the arrival relay published by Lower East SCPT23/24.

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const CAB := &"apos_0017"
const ARRIVAL_RELAY := &"apos_0599"
const CAMERA_IDS := [&"apos_0452", &"apos_0600"]
const EFFECT := &"apos_0611"

## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _cab: Node3D
var _actors: Dictionary[StringName, PortPlacement] = {}
var _sources: Dictionary[StringName, Transform3D] = {}
var _samples: Array = []
var _loops: Array[AudioStreamPlayer3D] = []
var _camera: PortPlacement
var _duration := 1.0
var _elapsed := 0.0


## Connect the lower east taxi to the authored world and the active player. Return false when its
## required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer) -> bool:
	_world = world
	_player = player
	_cab = world.placement_node(CAB)
	var original := world._placements[CAB]
	if not is_instance_valid(_cab) or original == null:
		return false
	for id: StringName in CAMERA_IDS + [ARRIVAL_RELAY, EFFECT]:
		var actor := world.placement_node(id) as PortPlacement
		if actor == null or actor.parent_id != CAB:
			return false
		_actors[id] = actor
		_sources[id] = original.global_transform.affine_inverse() * actor.global_transform
	var metadata := Dialogue.read_object("res://generated/audio/manifest.json")
	_samples = metadata.get("banks", {}).get("newyk_l2", {}).get("samples", [])
	world.bind_recipient(receive)
	return true


## Route an incoming message to the lower east taxi. Return whether this receiver handled it.
func receive(id: StringName, message: int, argument: int) -> bool:
	var actor: PortPlacement = _actors.get(id)
	if actor == null:
		return false
	if id in CAMERA_IDS:
		if message == 6:
			if _camera != actor:
				_camera = actor
				_duration = maxf(1.0, actor.parameters[0])
				_elapsed = 0.0
				camera_changed.emit(true, not bool(actor.flags & 16), not bool(actor.flags & 32))
			_apply_camera()
		elif message == 7:
			_clear_camera()
		if message in [6, 7] and not actor.flags & 8:
			_world._receive(CAB, message, argument)
		return true
	if id == ARRIVAL_RELAY:
		if message == 6:
			var pose := _cab.global_transform * _sources[id]
			_player.begin_authored_guidance(pose, actor.parameters[0] / 128.0, float(actor.parameters[1]), bool(actor.flags & 4))
		return true
	if message == 6:
		_play_sample(argument)
	elif message in [4, 7]:
		_clear_loops()
	return true


## Advance the lower east taxi for the supplied frame interval. Clear camera and apply camera.
func advance(delta: float) -> void:
	if _camera != null:
		_elapsed += delta * 30.0
		if not _camera.flags & 64 and _elapsed >= _duration:
			_clear_camera()
		else:
			_apply_camera()
	var point := (_cab.global_transform * _sources[EFFECT]).origin
	for speaker in _loops:
		speaker.global_position = point


## Update the active camera from the current authored pose.
func _apply_camera() -> void:
	var camera := _camera
	var pose := _cab.global_transform * _sources[camera.source_id] if camera.flags & 2 else camera.global_transform
	pose.origin -= pose.basis.x * camera.parameters[1] / 128.0 * minf(_elapsed / _duration, 1.0)
	var target := _cab.global_position - pose.origin if camera.flags & 1 else pose.basis.z
	pose.basis = Motion.facing(target, Vector3.DOWN, pose.basis) * Basis(Vector3.RIGHT, PI)
	_player.set_authored_camera(pose)


## Clear the camera.
func _clear_camera() -> void:
	if _camera == null:
		return
	_camera = null
	_player.clear_authored_camera()
	camera_changed.emit(false, false, false)


## Play the sample. Update loop mode, loop end, and bus.
func _play_sample(index: int) -> void:
	if DisplayServer.get_name() == "headless" or index < 0 or index >= _samples.size():
		return
	var sample: Dictionary = _samples[index]
	var wave := load("res://generated/audio/" + String(sample.path)) as AudioStreamWAV
	if wave == null:
		return
	var loop := bool(int(sample.source_record[0]) & 8)
	if loop:
		_clear_loops()
		wave = wave.duplicate() as AudioStreamWAV
		wave.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wave.loop_end = roundi(wave.get_length() * wave.mix_rate)
	var voice := AudioStreamPlayer3D.new()
	voice.bus = &"Effects"
	voice.stream = wave
	voice.unit_size = 32.0
	add_child(voice)
	voice.global_position = (_cab.global_transform * _sources[EFFECT]).origin
	if loop:
		_loops.append(voice)
	else:
		voice.finished.connect(voice.queue_free, CONNECT_ONE_SHOT)
	voice.play()


## Clear the loops. Release owned nodes.
func _clear_loops() -> void:
	for voice in _loops:
		voice.stop()
		voice.stream = null
		voice.queue_free()
	_loops.clear()


## Release resources and restore state when the lower east taxi leaves the scene tree.
func _exit_tree() -> void:
	_clear_loops()
