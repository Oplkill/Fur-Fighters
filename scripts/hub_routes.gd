extends RefCounted
## C00A/4BD5 hub admission and its authored camera/guide chains.

## Notifies listeners of the memory written event.
signal memory_written(pid: int)
## Notifies listeners of the requirement failed event.
signal requirement_failed(required: int, babies: bool)
## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)

const LevelMemory := preload("res://scripts/machinery/level_memory.gd")
const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const DATA := "res://generated/%s/gates.json"
const GATE := 0xc00a
const MEMORY := 0x4bd5
const MOVER := 0x9871
const CAMERA := 0x6de3
const GUIDE := 0x9dc7
const RETIRE_SECTION := 0xa026
const RETIREMENT_SOUND := "res://generated/audio/samples/furfighters/sample_0120.wav"

## Hub requirement outcome and cooldown state.
enum GatePhase { READY = 0, ACCEPTED = 1, REJECTED = 2, COOLDOWN = 3 }

## Playback progress and cooldown for one campaign requirement gate.
class GateState:
	var phase := GatePhase.READY
	var frame := 0
	var age := 0.0

## One hub event keyed by a persistent ID, with an independent replay cursor.
class MemoryState:
	var pid := -1
	var phase := LevelMemory.State.ARMED
	var frame := 0

## Live position and orientation state for an authored hub mover.
class MoverState:
	var active := false
	var frame := 0
	var selector := 0
	var move_target: PortPlacement
	var turn_target: PortPlacement
	var move_rate := 0.0
	var turn_rate := 0.0
	var face_player := false
	var copy_orientation := false

var _actors: Dictionary[StringName, PortPlacement]
var _tracks: Dictionary[int, PortScriptTrack] = {}
var _requirements: Dictionary = {}
var _completion_checks: Dictionary = {}
var _gate_states: Dictionary[StringName, GateState] = {}
var _memory_states: Dictionary[StringName, MemoryState] = {}
var _movers: Dictionary[StringName, MoverState] = {}
var _mover_order: Array[PortPlacement] = []
var match_camera_stop_owner := false
var _mover_frame_controls := false
var _camera_poses: Dictionary[StringName, Transform3D] = {}
var _guides: Dictionary[StringName, bool] = {}
var _retirement_armed: Dictionary[StringName, bool] = {}
var _sections: Dictionary[StringName, PortSectionMotion] = {}
var _live_poses: Callable
var _wind_enabled: Dictionary[StringName, bool] = {}
var _wind_centers: Dictionary[int, Vector3] = {}
var _camera: PortPlacement
var _duration := 1.0
var _remaining := 0.0
var _camera_timer := -1
var _player: PortCampaignPlayer
var _tokens := 0
var _babies := 0
var debug_ignore_requirements := false
var _units := 0.0
var _ticks := 0


## Connect the hub routes to the map key, the supplied actors, and the authored script tracks. Return
## false when its required bindings cannot be resolved.
func configure(key: StringName, actors: Dictionary[StringName, PortPlacement], tracks: Array[PortScriptTrack],
		player: PortCampaignPlayer, persistent: PackedInt32Array) -> bool:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA % key))
	if not data is Dictionary or data.get("format", "") != "prototype.hub_gates.v1" or data.get("level") != String(key):
		return false
	_actors = actors
	_player = player
	for profile_key: String in data.get("wind_centers", {}):
		_wind_centers[profile_key.to_int()] = Motion.vector(data["wind_centers"][profile_key])
	if not _wind_centers.is_empty():
		for actor in _actors.values():
			if actor.actor_type == 0x1221:
				_wind_enabled[actor.source_id] = not bool(actor.flags & 4)
	for track in tracks:
		_tracks[track.source_id.get_slice("_", 1).to_int()] = track
	_requirements = data["gates"]
	_completion_checks = data.get("completion_checks", {})
	for id: String in _requirements:
		var actor := _actors.get(StringName(id)) as PortPlacement
		if actor == null or actor.actor_type != GATE or not _tracks.has(actor.parameters[2]) or not _tracks.has(actor.parameters[3]):
			return false
		_gate_states[actor.source_id] = GateState.new()
		_register_presentation(_tracks[actor.parameters[2]])
		_register_presentation(_tracks[actor.parameters[3]])
	for id: String in data["memories"]:
		var actor := _actors.get(StringName(id)) as PortPlacement
		if actor == null or actor.actor_type != MEMORY or not _tracks.has(actor.parameters[0]):
			return false
		var memory := MemoryState.new()
		memory.pid = int(data["memories"][id])
		memory.phase = LevelMemory.State.REPLAYING if memory.pid in persistent else LevelMemory.State.ARMED
		_memory_states[actor.source_id] = memory
	for id: String in data["movers"]:
		var mover := _actors.get(StringName(id)) as PortPlacement
		if mover == null or mover.actor_type != MOVER or not _tracks.has(mover.parameters[0]):
			return false
		_movers[mover.source_id] = MoverState.new()
		_mover_order.append(mover)
		_register_presentation(_tracks[mover.parameters[0]])
	for id: String in data.get("launch_controllers", []):
		var controller := _actors.get(StringName(id)) as PortPlacement
		if controller == null or controller.actor_type != 0xbc3f or not _tracks.has(controller.parameters[0]):
			return false
		_register_presentation(_tracks[controller.parameters[0]])
	for track in data.get("presentation_tracks", []):
		if not _tracks.has(int(track)):
			return false
		_register_presentation(_tracks[int(track)])
	return true


## Bind the sections.
func bind_sections(sections: Dictionary[StringName, PortSectionMotion]) -> void:
	_sections = sections


## Bind the live poses.
func bind_live_poses(resolve: Callable) -> void:
	_live_poses = resolve


## Configure the presentation. Update actors, mover frame controls, and player.
func configure_presentation(actors: Dictionary[StringName, PortPlacement],
		tracks: Array[PortScriptTrack], player: PortCampaignPlayer, allow_movers := true,
		mover_frame_controls := false, mover_ids: Array[StringName] = []) -> Error:
	_actors = actors
	_mover_frame_controls = mover_frame_controls
	_player = player
	for track in tracks:
		_tracks[track.source_id.get_slice("_", 1).to_int()] = track
		_register_presentation(track)
	if not allow_movers:
		return OK
	for actor in _actors.values():
		if actor.actor_type == MOVER and (mover_ids.is_empty() or actor.source_id in mover_ids):
			if not _tracks.has(actor.parameters[0]):
				return ERR_INVALID_DATA
			_movers[actor.source_id] = MoverState.new()
			_mover_order.push_front(actor)
	return OK


## Initialize completion.
func initialize_completion(completed: PackedStringArray, receive: Callable) -> void:
	for id in _completion_checks:
		var trigger := _actors.get(StringName(id)) as PortPlacement
		var passed := String(_completion_checks[id]) in completed
		if trigger != null and trigger.actor_type == 0x8f38 and trigger.flags == 2 and passed:
			receive.call(trigger.parent_id, 6, 0)


## Return the wind at for the supplied arguments.
func wind_at(root_pose: Transform3D, character: int) -> Vector3:
	var force := Vector3.ZERO
	if not _wind_centers.has(character):
		return force
	var center := root_pose * _wind_centers[character]
	for id in _wind_enabled:
		if not _wind_enabled[id]:
			continue
		var actor := _actors[id]
		var local := actor.to_local(center)
		var p := actor.parameters
		var inside := (
			local.x >= -p[0] / 128.0 and local.x <= 0.0
			and local.y >= 0.0 and local.y <= p[1] / 128.0
			and local.z >= 0.0 and local.z <= p[2] / 128.0
		)
		if inside:
			force += actor.global_basis.z * (p[3] / 128.0)
	return force


## Register the presentation.
func _register_presentation(track: PortScriptTrack) -> void:
	for command in track.commands:
		var target := _actors.get(command.target_id) as PortPlacement
		if target == null:
			continue
		if target.actor_type == CAMERA:
			var parent := _actors.get(target.parent_id) as PortPlacement
			var pose := target.global_transform
			if parent != null and target.flags & 2:
				pose = parent.global_transform.affine_inverse() * pose
			_camera_poses[target.source_id] = pose
		elif target.actor_type == GUIDE:
			_guides[target.source_id] = true
		elif target.actor_type == RETIRE_SECTION:
			_retirement_armed[target.source_id] = true


## Report whether the drives controller condition is satisfied.
func drives_controller(id: StringName) -> bool:
	return _gate_states.has(id) or _memory_states.has(id)


## Set the counts. Update tokens and babies.
func set_counts(tokens: int, babies: int) -> void:
	_tokens = tokens
	_babies = babies


## Advance the movers. Update units, ticks, and active.
func advance_movers(units: float, ticks: int, receive: Callable) -> void:
	_units = units
	_ticks = ticks
	# Equal-priority source actors run in reverse placement order.
	for actor in _mover_order:
		var mover := _movers[actor.source_id]
		_move_actor(actor, mover)
		var track := _tracks[actor.parameters[0]]
		for tick in ticks:
			if not mover.active or mover.frame > track.last_frame:
				mover.active = false
				break
			var frame := mover.frame
			mover.frame += 1
			for command in track.commands:
				if _matches(command, frame, mover.selector):
					_mover_command(actor, mover, command, receive)


## Advance the controller. Update age, phase, and frame.
func advance_controller(actor: PortPlacement, receive: Callable) -> void:
	var id := actor.source_id
	if _gate_states.has(id):
		var gate := _gate_states[id]
		if gate.phase == GatePhase.COOLDOWN:
			gate.age += _units
			if gate.age > 300.0:
				gate.phase = GatePhase.READY
		elif gate.phase != GatePhase.READY:
			var track := _tracks[actor.parameters[2 if gate.phase == GatePhase.ACCEPTED else 3]]
			for tick in _ticks:
				if not _dispatch(track, gate.frame, 1, receive):
					gate.phase = GatePhase.COOLDOWN
					gate.age = 0.0
					break
				gate.frame += 1
	elif _memory_states.has(id):
		var memory := _memory_states[id]
		if memory.phase == LevelMemory.State.REPLAYING:
			var track := _tracks[actor.parameters[0]]
			for tick in _ticks:
				if not _dispatch(track, memory.frame, 10, receive):
					memory.phase = LevelMemory.State.COMPLETE
					break
				memory.frame += 1


## Advance the camera.
func advance_camera() -> void:
	if _camera == null:
		return
	_apply_camera(_units)
	if _camera_timer >= 0:
		_camera_timer -= _ticks
		if _camera_timer <= 0:
			_restore_camera()


## Return the camera position for the supplied arguments.
func camera_position(id: StringName) -> Vector3:
	if _camera != null and _camera.source_id == id:
		return _player.view.global_position
	var actor := _actors[id]
	if actor.flags & 2 and _actors.has(actor.parent_id):
		return _live_pose(actor.parent_id) * _camera_poses[id].origin
	return actor.global_position


## End camera.
func end_camera() -> void:
	_restore_camera()


## Route an incoming message to the hub routes. Return whether this receiver handled it.
func receive(id: StringName, message: int, argument: int) -> bool:
	var actor := _actors.get(id) as PortPlacement
	if _gate_states.has(id):
		_receive_gate(actor, _gate_states[id], message)
	elif _memory_states.has(id):
		_receive_memory(_memory_states[id], message)
	elif _movers.has(id):
		var mover := _movers[id]
		match message:
			6:
				mover.active = true
				mover.frame = 0
				mover.selector = argument
			7:
				mover.active = false
				if _mover_frame_controls:
					mover.frame = 0
			30, 34:
				if _mover_frame_controls:
					mover.frame = argument
			35: mover.selector = argument
	elif _camera_poses.has(id):
		_receive_camera(actor, message)
	elif _guides.has(id):
		if message == 6:
			if actor.flags & 1:
				_player.place_authored_pose(actor.global_transform)
			else:
				_player.begin_authored_guidance(actor.global_transform, actor.parameters[0] / 128.0,
					-1.0 if actor.flags & 2 else float(maxi(0, actor.parameters[1] - 1)), bool(actor.flags & 4))
		elif message == 7 and actor.flags & 2:
			_player.end_authored_guidance()
	elif _retirement_armed.has(id):
		var barrier := _sections.get(actor.parent_id) as PortSectionMotion
		if barrier != null and _retirement_armed[id] and message in [6, 7]:
			_retirement_armed[id] = false
			barrier.retire()
			if message == 6:
				_play_retirement(barrier)
	elif _wind_enabled.has(id):
		# Source queries read enable independently of scheduling messages 17/18.
		if message in [6, 7]:
			_wind_enabled[id] = message == 6
	else:
		return false
	return true


## Receive gate. Update phase and frame.
func _receive_gate(actor: PortPlacement, gate: GateState, message: int) -> void:
	if message != 6 or gate.phase == GatePhase.COOLDOWN or not (actor.flags & 3):
		return
	var babies := bool(actor.flags & 2)
	var requirement: Dictionary = _requirements[String(actor.source_id)]
	var threshold := int(requirement["babies" if babies else "tokens"])
	var enough := debug_ignore_requirements or (_babies if babies else _tokens) >= threshold
	gate.phase = GatePhase.ACCEPTED if enough else GatePhase.REJECTED
	gate.frame = 0
	if not enough:
		requirement_failed.emit(threshold, babies)


## Receive memory.
func _receive_memory(memory: MemoryState, message: int) -> void:
	match message:
		6:
			if memory.phase == LevelMemory.State.ARMED:
				memory_written.emit(memory.pid)
		17: memory.phase = LevelMemory.State.ARMED
		18: memory.phase = LevelMemory.State.DISABLED


## Test the dispatch condition for the supplied state.
func _dispatch(track: PortScriptTrack, frame: int, selector: int, receive: Callable) -> bool:
	if frame > track.last_frame:
		return false
	for command in track.commands:
		if _matches(command, frame, selector):
			receive.call(command.target_id, command.message, command.argument)
	return true


## Test the matches condition for the supplied state.
func _matches(command: PortScriptCommand, frame: int, selector: int) -> bool:
	return (
		not command.target_id.is_empty() and command.frame == frame
		and (command.selector == -1 or command.selector == selector)
	)


## Authored 9871 message 29, selector 0: track the live player point.
func face_player(id: StringName) -> void:
	var mover := _movers.get(id) as MoverState
	if mover == null:
		return
	var actor := _actors[id]
	mover.turn_target = actor
	mover.face_player = true
	mover.copy_orientation = false
	mover.turn_rate = deg_to_rad(actor.parameters[2] / 128.0)


## Update move target, move rate, and turn target.
func _mover_command(actor: PortPlacement, mover: MoverState, command: PortScriptCommand, receive: Callable) -> void:
	var target := _actors.get(command.target_id) as PortPlacement
	var argument := command.argument
	if command.message == 27 and target != null:
		mover.move_target = target
		var distance := Motion.approximate_distance(actor.global_position - target.global_position)
		mover.move_rate = _rate(argument, actor.parameters[1] / 128.0, distance, 0.05)
	elif (command.message in [28, 29] or (_mover_frame_controls and command.message == 33)) and target != null:
		mover.turn_target = target
		mover.face_player = command.message == 29
		mover.copy_orientation = command.message == 33
		var angle := absf(Motion.turn_delta(actor.global_basis, _look_basis(actor, mover)).w)
		mover.turn_rate = _rate(argument, deg_to_rad(actor.parameters[2] / 128.0), angle, 0.01)
	elif _mover_frame_controls and command.message == 31:
		mover.move_target = null
	elif _mover_frame_controls and command.message == 32:
		mover.turn_target = null
	elif _mover_frame_controls and command.message in [30, 34, 35] and command.target_id == actor.source_id:
		self.receive(actor.source_id, command.message, argument)
	else:
		receive.call(command.target_id, command.message, argument)


## Return the rate for the supplied arguments.
func _rate(frames: int, baseline: float, span: float, minimum: float) -> float:
	if frames == 0:
		return baseline
	if frames == 1:
		return 99999.0
	return maxf(minimum, span / frames)


## Move actor. Update global position and global basis.
func _move_actor(actor: PortPlacement, mover: MoverState) -> void:
	if mover.move_target != null:
		actor.global_position = actor.global_position.move_toward(mover.move_target.global_position, mover.move_rate * _units)
	if mover.turn_target != null:
		actor.global_basis = Motion.turn(actor.global_basis, _look_basis(actor, mover), mover.turn_rate * _units)


## Return the look basis for the supplied arguments.
func _look_basis(actor: PortPlacement, mover: MoverState) -> Basis:
	if mover.copy_orientation:
		return mover.turn_target.global_basis
	var point := _player.global_position + Vector3.UP * 0.5 if mover.face_player else mover.turn_target.global_position
	return Motion.facing(point - actor.global_position, actor.global_basis.y, actor.global_basis)


## Receive camera. Update camera, duration, and remaining.
func _receive_camera(actor: PortPlacement, message: int) -> void:
	if message == 7:
		if not match_camera_stop_owner or actor == _camera:
			_restore_camera()
	elif message == 6:
		if _camera != actor:
			_camera = actor
			_duration = maxf(1.0, actor.parameters[0])
			_remaining = _duration
			_camera_timer = -1 if actor.flags & 64 else int(_duration)
			camera_changed.emit(true, not bool(actor.flags & 16), not bool(actor.flags & 32))
		_apply_camera(0.0)


## Update the active camera from the current authored pose.
func _apply_camera(units: float) -> void:
	var fraction := 1.0 - _remaining / _duration
	_remaining = maxf(0.0, _remaining - units)
	var parent := _actors.get(_camera.parent_id) as PortPlacement
	var pose := _camera.global_transform
	var parent_pose := Transform3D.IDENTITY
	if parent != null:
		parent_pose = _live_pose(_camera.parent_id)
	if parent != null and _camera.flags & 2:
		pose = parent_pose * _camera_poses[_camera.source_id]
	pose.origin -= pose.basis.x * _camera.parameters[1] / 128.0 * fraction
	var target := parent_pose.origin - pose.origin if parent != null and _camera.flags & 1 else pose.basis.z
	pose.basis = Motion.facing(target, Vector3.DOWN, pose.basis) * Basis(Vector3.RIGHT, PI)
	_player.set_authored_camera(pose)


## Return the live pose for the supplied arguments.
func _live_pose(id: StringName) -> Transform3D:
	var node := _live_poses.call(id) as Node3D if _live_poses.is_valid() else _sections.get(id) as Node3D
	if node == null:
		node = _actors[id]
	return node.global_transform


## Restore camera.
func _restore_camera() -> void:
	if _camera != null:
		_camera = null
		_player.clear_authored_camera()
		camera_changed.emit(false, false, false)


## Play the retirement. Update bus and stream.
func _play_retirement(barrier: Node3D) -> void:
	if DisplayServer.get_name() == "headless" or not ResourceLoader.exists(RETIREMENT_SOUND, "AudioStreamWAV"):
		return
	var audio := AudioStreamPlayer3D.new()
	audio.bus = &"Effects"
	audio.stream = load(RETIREMENT_SOUND) as AudioStreamWAV
	barrier.add_child(audio)
	audio.finished.connect(audio.queue_free)
	audio.play()
