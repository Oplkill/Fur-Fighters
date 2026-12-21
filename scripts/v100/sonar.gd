extends "res://scripts/vab/transport.gd"
## 5B8C selector3 uses the source control, probes, range result and dual propulsion channels.

const SONAR_HULL := [
	Vector3(0.94, -0.68, 2.8), Vector3(-0.94, -0.68, 2.8), Vector3(-0.43, 0.65, -4.04),
	Vector3(0.43, 0.65, -4.04), Vector3(-1.79, 0.66, -3.0), Vector3(1.79, 0.66, -3.0),
	Vector3(0.0, 3.43, -3.09), Vector3(0.0, 0.41, 3.57), Vector3(0.0, 1.82, 0.69),
	Vector3(2.75, 0.34, 1.84), Vector3(-2.75, 0.34, 1.84),
]

## Sonar sample audio resource played by this scene.
@export var sonar_sample: AudioStreamWAV

@onready var _left_prop: Node3D = $Gear/Left
@onready var _right_prop: Node3D = $Gear/Right
@onready var _ping_voice: AudioStreamPlayer = $SonarPing

var _age := 0
var _propeller := 0.0
var _pinged := false


## Return whether the sonar accepts selector.
func _accepts_selector(selector: int) -> bool:
	return selector == 3


## Connect the sonar to the source record, the supplied receiver, and the active player. Return false
## when its required bindings cannot be resolved.
func bind(source: PortPlacement, receiver: Node3D, player: PortCampaignPlayer,
		send: Callable, water: Callable, selector := 3) -> bool:
	if not super.bind(source, receiver, player, send, water, selector):
		return false
	_maximum_thrust = 0.25
	return true


## Begin the sonar.
func _begin() -> void:
	_age = 0
	_propeller = 0.0
	_pinged = false
	super._begin()


## Update airborne motion for the current step.
func _flight(lane: Vector2, brake: bool, _retract: bool, _extend: bool) -> void:
	_steer(lane)
	thrust = clampf(thrust + (-0.0017 if brake else 0.0017), 0.125, 0.25)
	var speed := current.basis.z.dot(velocity)
	pitch_yaw_roll.x += (speed * stick.y - pitch_yaw_roll.x) * 0.013
	pitch_yaw_roll.z += (-stick.x * 0.5 - pitch_yaw_roll.z) * 0.013
	pitch_yaw_roll.y -= pitch_yaw_roll.z * speed * 0.06
	current.basis = Motion.rotation(pitch_yaw_roll)
	current.origin.y = minf(current.origin.y, _source_initial.origin.y)
	velocity = current.basis.z * thrust
	current.origin += velocity
	for probe: Vector3 in SONAR_HULL:
		if not _trace(previous * probe, current * probe).is_empty():
			current = previous
			phase = Phase.COLLISION
			break
	_propeller += thrust / 0.25 * 0.6
	if Motion.approximate_distance(current.origin - _source_initial.origin) > _source.parameters[1] / 128.0:
		velocity = Vector3.ZERO
		if phase == Phase.FLIGHT:
			_park()
		else:
			_send.call(_source.parent_id, 6, 0)
	if _age > 60 and not _pinged and Input.is_action_pressed(&"port_fire"):
		_pinged = true
		if _audible and sonar_sample != null:
			_ping_voice.stream = sonar_sample
			_ping_voice.play()
	_age += 1
	if phase == Phase.FLIGHT:
		_play_engine()


## Publish the sonar.
func _publish(fraction: float) -> void:
	var pose := previous.interpolate_with(current, fraction)
	global_transform = pose
	_source.global_transform = pose
	_hull.visible = phase != Phase.EJECTED
	_wheels.visible = _hull.visible
	var spin := Basis(Vector3.BACK, -_propeller)
	_left_prop.transform = Transform3D(spin, Vector3(-0.43, 0.67, -3.92))
	_right_prop.transform = Transform3D(spin, Vector3(0.43, 0.67, -3.92))


## Perform the crash step for the sonar.
func _crash() -> void:
	_fail(false)


## Perform the hit depth charge step for the sonar.
func hit_depth_charge() -> void:
	if phase == Phase.FLIGHT:
		_fail(true)


## Report the error and stop the current operation.
func _fail(charge: bool) -> void:
	velocity = Vector3.ZERO
	_stop_loops()
	if not charge:
		_play_sample(impact_sample)
	else:
		var pose := _receiver.global_transform
		pose.origin.y += 1.0
		_player.place_authored_pose(pose)
	phase = Phase.EJECTED
	_player.set_local_transfer_hidden(false)
	var packet := PortDamagePacket.new()
	packet.source_actor = self
	packet.amount = 9999
	packet.category = 9
	packet.position = current.origin
	packet.direction = Vector3.UP
	_player.receive_damage(packet)
	_send.call(_source.parent_id, 7, 0)


## Play the engine.
func _play_engine() -> void:
	if not _audible:
		return
	var load := thrust / 0.25 - 0.5
	_engine_voice.pitch_scale = (128 + int(load * 192)) / 256.0
	_wheel_voice.pitch_scale = (256 + int(load * 128)) / 256.0
	if not _engine_voice.playing:
		_engine_voice.play()
	if not _wheel_voice.playing:
		_wheel_voice.play()


## Release resources and restore state when the sonar leaves the scene tree.
func _exit_tree() -> void:
	_ping_voice.stop()
	_ping_voice.stream = null
	super._exit_tree()
