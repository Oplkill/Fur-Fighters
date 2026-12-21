extends Node3D
## Authored 5B8C aircraft and shuttle with their 30 Hz contact integration.

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const QUERY_MASK := 1 | 2 | 8 | 64
const GEAR_LIMIT := 0.25
const SUSPENSION_TRAVEL := 0.35
const MAX_THRUST := 0.1
const HULL := [
	Vector3(0, -0.04, 0.49), Vector3(0.61, -0.14, -0.24), Vector3(-0.61, -0.14, -0.24),
	Vector3(0, -0.04, 0.24), Vector3(0, 0.5, 0.72), Vector3(0, 0.9, 0.41),
	Vector3(0.5, 0.36, -0.12), Vector3(-0.5, 0.36, -0.12), Vector3(0, 1.9, -0.6),
]
const SHUTTLE_HULL := [
	Vector3(0, 0.01, 1.13), Vector3(-0.73, -0.29, -0.126), Vector3(0.73, -0.29, -0.126),
	Vector3(0, 2, -0.917), Vector3(0, 0.52, 0.717),
]
## Ordered phases used by the transport.
enum Phase { INACTIVE, FLIGHT, COLLISION, PARKED, EJECTED, DISABLED }

@export_group("Source flight samples")
## Thrust sample audio resource played by this scene.
@export var thrust_sample: AudioStreamWAV
## Wheels sample audio resource played by this scene.
@export var wheels_sample: AudioStreamWAV
## Touchdown sample audio resource played by this scene.
@export var touchdown_sample: AudioStreamWAV
## Impact sample audio resource played by this scene.
@export var impact_sample: AudioStreamWAV
## Stop sample audio resource played by this scene.
@export var stop_sample: AudioStreamWAV

@onready var _hull: Node3D = $Hull
@onready var _wheels: Node3D = $Gear
@onready var _eject: Node3D = $Eject
@onready var _engine_voice: AudioStreamPlayer3D = $Engine
@onready var _wheel_voice: AudioStreamPlayer3D = $Rolling
@onready var _event_voice: AudioStreamPlayer3D = $Event

var phase := Phase.INACTIVE
var grounded := false
var current := Transform3D.IDENTITY
var previous := Transform3D.IDENTITY
var velocity := Vector3.ZERO
var pitch_yaw_roll := Vector3.ZERO
var stick := Vector2.ZERO
var _controller_steering := false
var gear := 0.0
var gear_rate := 0.0
var compression := 0.0
var thrust := 0.0
var _mouse := Vector2.ZERO
var _input_units := 0.0
var _source_initial: Transform3D
var _shuttle := false
var _gear_limit := GEAR_LIMIT
var _suspension := SUSPENSION_TRAVEL
var _maximum_thrust := MAX_THRUST
var _model_pitch := 0.0
var _source: PortPlacement
var _receiver: Node3D
var _player: PortCampaignPlayer
var _send: Callable
var _water: Callable
var _audible := false


## Connect the transport to the source record, the supplied receiver, and the active player. Return
## false when its required bindings cannot be resolved.
func bind(source: PortPlacement, receiver: Node3D,
		player: PortCampaignPlayer, send: Callable, water: Callable, selector := 0) -> bool:
	if not _accepts_selector(selector) or source == null or receiver == null or source.actor_type != 0x5b8c or source.parameters[0] != selector:
		return false
	_shuttle = selector == 2
	_gear_limit = 0.1314 if _shuttle else GEAR_LIMIT
	_suspension = 0.41 if _shuttle else SUSPENSION_TRAVEL
	_maximum_thrust = 0.025 if _shuttle else MAX_THRUST
	_source = source
	_receiver = receiver
	_player = player
	_send = send
	_water = water
	_source_initial = _source.global_transform
	current = _source_initial
	previous = current
	_audible = DisplayServer.get_name() != "headless"
	if _audible:
		_engine_voice.stream = _loop(thrust_sample)
		_wheel_voice.stream = _loop(wheels_sample)
	hide()
	return true


## Return whether the transport accepts selector.
func _accepts_selector(selector: int) -> bool:
	return selector in [0, 2]


## Handle input events used by the transport. Consume handled input.
func _input(event: InputEvent) -> void:
	if phase == Phase.FLIGHT and event is InputEventMouseMotion and _player.accepts_live_pointer():
		_mouse += event.screen_relative
		get_viewport().set_input_as_handled()


## Route an incoming message to the transport.
func receive(message: int, argument: int) -> void:
	if message == 4:
		_stop_loops()
	elif message == 6 and argument == 0:
		_begin()
	elif message == 7 and phase != Phase.INACTIVE:
		phase = Phase.INACTIVE
		_stop_loops()
		var pose := _receiver.global_transform
		if _shuttle:
			var heading := current.basis.z
			heading.y = 0.0
			if current.basis.y.y < 0.0:
				heading = -heading
			pose.basis = Motion.facing(heading, Vector3.UP, pose.basis)
		pose.origin.y += 1.0
		_player.place_authored_pose(pose)
		_player.set_local_transfer_hidden(false)
		hide()


## Begin the transport.
func _begin() -> void:
	phase = Phase.FLIGHT
	current = _source_initial
	previous = current
	pitch_yaw_roll = _source_euler(current.basis)
	velocity = Vector3.ZERO
	stick = Vector2.ZERO
	_controller_steering = false
	_mouse = Vector2.ZERO
	_input_units = 0.0
	gear = 0.0
	gear_rate = 0.0
	compression = 0.0
	thrust = _maximum_thrust
	_model_pitch = 0.75 if _shuttle else 0.0
	grounded = false
	_player.set_local_transfer_hidden(true)
	_pin_player()
	_publish(0.0)
	show()


## Advance the transport by the supplied simulation ticks.
func advance(units: float, ticks: int, fraction: float) -> void:
	if phase == Phase.INACTIVE:
		return
	_input_units += units
	var lane := Vector2.ZERO
	if ticks > 0:
		if _input_units > 0.0:
			var rate := (_mouse / _input_units).clamp(Vector2(-32768, -32768), Vector2(32767, 32767))
			lane = Vector2(int(rate.x), int(rate.y))
		_mouse = Vector2.ZERO
		_input_units = 0.0
	for tick in ticks:
		previous = current
		match phase:
			Phase.FLIGHT:
				_pin_player()
				_flight(lane, Input.is_action_pressed(&"ui_down"),
					Input.is_action_pressed(&"ui_left"), Input.is_action_pressed(&"ui_right"))
			Phase.COLLISION:
				_crash()
			Phase.EJECTED:
				if not _shuttle:
					current.origin += velocity
	if phase != Phase.INACTIVE:
		_publish(fraction)


## Update the heading or velocity toward the active movement target.
func _steer(lane: Vector2) -> void:
	var held := Input.get_vector(&"look_left", &"look_right", &"look_up", &"look_down")
	if not held.is_zero_approx():
		_controller_steering = true
		stick = held
	elif _controller_steering:
		_controller_steering = false
		stick = Vector2.ZERO
	stick = (stick + lane * (0.3 / 128.0)).clampf(-1.0, 1.0)


## Update airborne motion for the current step.
func _flight(lane: Vector2, brake: bool, retract: bool, extend: bool) -> void:
	_steer(lane)
	thrust = clampf(thrust + (-0.0001 if brake else 0.0001), 0.0, _maximum_thrust)
	var speed := current.basis.z.dot(velocity)
	var was_grounded := grounded
	if extend:
		gear_rate = 0.01
	if retract:
		gear_rate = -0.01
	gear = clampf(gear + gear_rate, 0.0, _gear_limit)

	var roll := 0.0 if grounded else -0.5 * stick.x
	pitch_yaw_roll.x += (speed * stick.y * 0.5 - pitch_yaw_roll.x) * 0.013
	pitch_yaw_roll.z += (roll - pitch_yaw_roll.z) * 0.013
	pitch_yaw_roll.y -= ((-0.1 * stick.x if grounded else 0.0) + pitch_yaw_roll.z) * speed * 0.06
	current.basis = Motion.rotation(pitch_yaw_roll)
	var up := current.basis.y
	var drag := current.basis.inverse() * -velocity
	drag.x *= 0.4
	drag.z *= 0.2
	velocity += (current.basis * drag) * (0.25 + 0.018 * gear / _gear_limit)
	velocity += current.basis.z * thrust + up * (speed * 0.085)
	velocity.y -= 0.04

	grounded = false
	var nearest := INF
	var tilt := Transform3D(Motion.rotation(Vector3(_model_pitch, 0.0, 0.0)), Vector3.ZERO)
	var probe_pose := current * tilt if _shuttle else current
	for side in [1.0, -1.0]:
		var contact := Vector3(0.47 * float(side), -0.17, -0.31) if _shuttle else Vector3(0.33 * float(side), -0.19 - gear, -0.31)
		var start := probe_pose * contact
		var end := start - probe_pose.basis.y * _suspension
		var hit := _trace(start, end)
		if not hit.is_empty():
			nearest = minf(nearest, start.distance_to(hit["position"]))
			grounded = true
			if ((int(hit.flags) >> 4) & 15) != 4:
				phase = Phase.COLLISION
		elif not _water.call(start, end).is_empty():
			phase = Phase.COLLISION
	if grounded:
		var next_compression := _suspension - nearest
		velocity.y += (next_compression - compression) * (0.11 if _shuttle else 0.055) + next_compression * (0.3 if _shuttle else 0.31)
		compression = next_compression
	else:
		compression = 0.0

	current.origin.y = minf(current.origin.y, _source_initial.origin.y)
	current.origin += velocity
	var from_pose := previous * tilt if _shuttle else previous
	var to_pose := current * tilt if _shuttle else current
	for probe: Vector3 in (SHUTTLE_HULL if _shuttle else HULL):
		if not _trace(from_pose * probe, to_pose * probe).is_empty():
			current = previous
			phase = Phase.COLLISION
			break
	if grounded:
		var vertical := current.basis.y.dot(velocity)
		if (not was_grounded and vertical < (-0.03 if _shuttle else -0.04)) or gear < _gear_limit:
			phase = Phase.COLLISION
		var stopped := Motion.approximate_distance(velocity) if _shuttle else velocity.length()
		if stopped < 0.01 and (not _shuttle or _model_pitch < 0.01):
			_park()
	if _shuttle:
		_model_pitch = _model_pitch * 0.98 if grounded else minf(0.55, _model_pitch * 1.02)
		if grounded and not was_grounded and phase in [Phase.FLIGHT, Phase.PARKED]:
			_play_sample(touchdown_sample)
	if phase == Phase.FLIGHT:
		_play_thrust(was_grounded)


## Trace the supplied segment against the relevant physics layers. An empty result means the trace
## found no contact.
func _trace(from: Vector3, to: Vector3) -> Dictionary:
	if from.is_equal_approx(to):
		return {}
	var query := PhysicsRayQueryParameters3D.create(from, to, QUERY_MASK, [_player.get_rid()])
	query.hit_back_faces = true
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return hit
	var body := hit["collider"] as CollisionObject3D
	var index := int(hit["face_index"])
	var flags: PackedInt32Array = body.get_meta(&"prototype_face_flags", PackedInt32Array())
	hit["flags"] = flags[index] if index in range(flags.size()) else 0x100
	return hit


## Perform the pin player step for the transport.
func _pin_player() -> void:
	_player.pin_local_transfer(current.origin)
	_player.velocity = Vector3.ZERO


## Perform the park step for the transport.
func _park() -> void:
	phase = Phase.PARKED
	_stop_loops()
	_play_sample(stop_sample)
	_send.call(_source.parent_id, 6, 0)


## Return whether the active challenge can accept a debug completion request.
func can_debug_win() -> bool:
	return phase == Phase.FLIGHT


## Request challenge completion through the debug action when the challenge can accept it.
func debug_win() -> void:
	if can_debug_win():
		velocity = Vector3.ZERO
		_park()


## Perform the crash step for the transport.
func _crash() -> void:
	phase = Phase.EJECTED
	_stop_loops()
	_play_sample(impact_sample)
	_send.call(_source.parent_id, 7, 0)
	if _shuttle:
		return
	current.basis = Basis.IDENTITY
	previous = current
	velocity = Vector3.UP


## Publish the transport.
func _publish(fraction: float) -> void:
	var interpolated := previous.interpolate_with(current, fraction)
	global_transform = interpolated
	_source.global_transform = interpolated
	_hull.visible = phase != Phase.EJECTED
	_wheels.visible = _hull.visible and gear > 0.0
	_wheels.position.y = compression - gear
	_wheels.scale = Vector3.ONE * (gear / _gear_limit)
	_eject.visible = phase == Phase.EJECTED and not _shuttle
	if _shuttle:
		var tilt := Motion.rotation(Vector3(_model_pitch, 0.0, 0.0))
		_hull.basis = tilt.scaled(Vector3.ONE * 0.3)
		_wheels.basis = tilt.scaled(Vector3.ONE * (0.3 * gear / _gear_limit))


## Return the source euler for the supplied arguments.
func _source_euler(basis: Basis) -> Vector3:
	var x := asin(clampf(basis.z.y, -1.0, 1.0))
	if basis.z.y * basis.z.y >= 0.9999998807907104:
		return Vector3(x, 0.0, atan2(basis.x.z, -basis.y.z) + (PI if basis.z.y < 0.0 else 0.0))
	return Vector3(x, atan2(-basis.z.x, basis.z.z), atan2(-basis.x.y, basis.y.y))


## Return [code]null[/code] when there is no sample.
func _loop(sample: AudioStreamWAV) -> AudioStreamWAV:
	if sample == null:
		return null
	var stream := sample.duplicate() as AudioStreamWAV
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_end = roundi(stream.get_length() * stream.mix_rate)
	return stream


## Play the thrust.
func _play_thrust(was_grounded: bool) -> void:
	if not _audible:
		return
	var ratio := thrust / _maximum_thrust
	_engine_voice.pitch_scale = (224.0 + int(96.0 * ratio)) / 256.0 if _shuttle else (192.0 + int(128.0 * ratio)) / 256.0
	if not _engine_voice.playing:
		_engine_voice.play()
	if _shuttle:
		return
	if grounded:
		_wheel_voice.pitch_scale = (223.0 + int(96.0 * ratio)) / 256.0
		if not _wheel_voice.playing:
			_wheel_voice.play()
		if not was_grounded:
			_play_sample(touchdown_sample)
	elif _wheel_voice.playing:
		_wheel_voice.stop()


## Play the sample. Update top level, global position, and stream.
func _play_sample(sample: AudioStreamWAV) -> void:
	if _audible and sample != null:
		_event_voice.top_level = true
		_event_voice.global_position = current.origin
		_event_voice.stream = sample
		_event_voice.play()


## Stop the loops.
func _stop_loops() -> void:
	if _audible:
		_engine_voice.stop()
		_wheel_voice.stop()


## Release resources and restore state when the transport leaves the scene tree.
func _exit_tree() -> void:
	_stop_loops()
	if _audible:
		for voice in [_engine_voice, _wheel_voice, _event_voice]:
			voice.stop()
			voice.stream = null
