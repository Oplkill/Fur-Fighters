extends "res://scripts/vab/transport.gd"
## 5B8C selector1 source flight, damage and the one-use separated crew.

const HULL_PROBES := [
	Vector3(0.0, 0.02, 1.03), Vector3(0.71, 0.11, 0.0), Vector3(-0.71, 0.11, 0.0),
	Vector3(0.58, -0.23, -0.33), Vector3(-0.58, -0.23, -0.33),
	Vector3(0.56, 1.47, -0.37), Vector3(-0.56, 1.47, -0.37),
	Vector3(0.09, -0.44, 0.16), Vector3(-0.09, -0.44, 0.16),
]
## Hornet pilot lifecycle from seated through ejection.
enum Crew { SEATED, SEPARATING, RISING, GONE }

## Notifies listeners of the gun fired event.
signal gun_fired(point: Vector3)
## Notifies listeners of the pilot ejected event.
signal pilot_ejected(point: Vector3)

## Pilot clip data used by the hornet.
@export var pilot_clip_data: String
## Canopy sample audio resource played by this scene.
@export var canopy_sample: AudioStreamWAV
## Pilot sample audio resource played by this scene.
@export var pilot_sample: AudioStreamWAV
## Hit sample audio resource played by this scene.
@export var hit_sample: AudioStreamWAV
## Fall sample audio resource played by this scene.
@export var fall_sample: AudioStreamWAV

@onready var _pilot: Node3D = $Pilot
@onready var _canopy: Node3D = $Canopy
@onready var _damage_zone: Area3D = $DamageZone
@onready var _fall_voice: AudioStreamPlayer3D = $Falling

var airframe_health := 48
var targets_left := 0
var _cleared := false
var _age := 0
var _last_fire := 0
var _throttle := 1.0
var _player_layer := 0
var _mounted_collision := false
var _crew := Crew.SEATED
var _payload := true
var _payload_armed := false
var _crew_elapsed := 0
var _crew_y := 0.0
var _crew_draw_y := 0.0
var _canopy_speed := 0.0
var _canopy_travel := 0.0
var _canopy_roll := 0.0
var _pilot_lift := 0.1
var _pilot_time := 0.0
var _rng := 1
var _pilot_pose: AnimationPlayer
var _pilot_clip: Dictionary


## Return whether the hornet accepts selector.
func _accepts_selector(selector: int) -> bool:
	return selector == 1


## Connect the hornet to the source record, the supplied receiver, and the active player. Return
## false when its required bindings cannot be resolved.
func bind(source: PortPlacement, receiver: Node3D,
		player: PortCampaignPlayer, send: Callable, water: Callable, selector := 1) -> bool:
	if not super.bind(source, receiver, player, send, water, selector):
		return false
	_suspension = 0.74
	_maximum_thrust = 0.05
	targets_left = source.parameters[3]
	_damage_zone.collision_layer = 0
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(pilot_clip_data))
	_pilot_pose = _pilot.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if not data is Dictionary or data.get("clips", []).size() <= 4 or _pilot_pose == null:
		return false
	_pilot_clip = data.clips[4]
	if _audible:
		_fall_voice.stream = _loop(fall_sample)
	return true


## Route an incoming message to the hornet.
func receive(message: int, argument: int) -> void:
	if message == 6 and argument != 0:
		targets_left = maxi(0, targets_left - 1)
		if targets_left == 0:
			_cleared = true
	elif message == 7 and phase != Phase.INACTIVE:
		_set_mounted_collision(false)
		_fall_voice.stop()
		if _player.health > 0:
			super.receive(message, argument)
		else:
			phase = Phase.INACTIVE
			hide()
	elif message == 4:
		_fall_voice.stop()
		super.receive(message, argument)
	else:
		super.receive(message, argument)


## Begin the hornet.
func _begin() -> void:
	_age = 0
	_last_fire = 0
	_throttle = 1.0
	airframe_health = 48
	_payload_armed = false
	_crew = Crew.SEATED if _payload else Crew.GONE
	_crew_elapsed = 0
	_pilot_lift = 0.1
	_pilot_time = 0.0
	_fall_voice.stop()
	_set_mounted_collision(true)
	super._begin()
	gear = _gear_limit


## Advance the hornet by the supplied simulation ticks.
func advance(units: float, ticks: int, fraction: float) -> void:
	if phase == Phase.INACTIVE:
		return
	_input_units += units
	var lane := Vector2.ZERO
	if ticks > 0:
		var rate := (_mouse / maxf(_input_units, 0.0001)).clamp(Vector2(-32768, -32768), Vector2(32767, 32767))
		lane = Vector2(int(rate.x), int(rate.y))
		_mouse = Vector2.ZERO
		_input_units = 0.0
	for tick in ticks:
		previous = current
		if phase in [Phase.FLIGHT, Phase.DISABLED]:
			_pin_player()
			_flight(lane, Input.is_action_pressed(&"ui_down"),
				Input.is_action_pressed(&"ui_left"), Input.is_action_pressed(&"ui_right"))
			_age += 1
			if phase == Phase.FLIGHT:
				_play_engine()
		elif phase == Phase.COLLISION:
			_crash()
		if phase not in [Phase.EJECTED, Phase.INACTIVE]:
			_advance_crew()
	if phase != Phase.INACTIVE:
		_publish(fraction)


## Update airborne motion for the current step.
func _flight(lane: Vector2, brake: bool, retract: bool, extend: bool) -> void:
	var disabled := phase == Phase.DISABLED
	if not disabled and _age >= 121:
		_control(lane, brake, retract, extend)
	thrust = move_toward(thrust, _throttle * 0.05, 0.0004)
	gear = clampf(gear + gear_rate, 0.0, _gear_limit)
	var speed := current.basis.z.dot(velocity)
	pitch_yaw_roll.x += (speed * stick.y * 0.7 - pitch_yaw_roll.x) * 0.02
	pitch_yaw_roll.z += ((0.0 if grounded else -stick.x * 1.5) - pitch_yaw_roll.z) * 0.02
	pitch_yaw_roll.y -= ((-stick.x * 0.1 if grounded else 0.0) + pitch_yaw_roll.z) * speed * 0.1
	current.basis = Motion.rotation(pitch_yaw_roll)
	var up := current.basis.y
	var drag := current.basis.inverse() * -velocity
	drag.x *= 0.4
	drag.z *= 0.2
	velocity += current.basis * drag * (0.3 + 0.018 * gear / _gear_limit)
	velocity += current.basis.z * thrust + up * (speed * 0.06) + Vector3.DOWN * 0.04
	var was_grounded := grounded
	_gear_contacts(up)
	current.origin.y = minf(current.origin.y, _source.parameters[2] / 128.0)
	current.origin += velocity
	if not disabled:
		var offset := current.origin - _source_initial.origin
		offset.y = 0.0
		var range_limit := _source.parameters[1] / 256.0
		if Motion.approximate_distance(offset) > range_limit:
			offset = offset.normalized() * range_limit
			current.origin.x = _source_initial.origin.x + offset.x
			current.origin.z = _source_initial.origin.z + offset.z
	for probe: Vector3 in HULL_PROBES:
		if not _trace(previous * probe, current * probe).is_empty():
			current = previous
			phase = Phase.COLLISION
			break
	if disabled:
		var drift := _random() * 0.015 + 0.005
		stick.x += -drift if stick.x < 0.0 else drift
		velocity.y -= 0.012
		return
	if _age >= 121:
		_request_payload(Input.is_action_pressed(&"port_fire"))
	if grounded:
		if not was_grounded and _age >= 60 and up.dot(velocity) < -0.6:
			phase = Phase.COLLISION
		if Motion.approximate_distance(velocity) < 0.01:
			_park()


## Update last fire and throttle.
func _control(lane: Vector2, brake: bool, retract: bool, extend: bool) -> void:
	_steer(lane)
	if Input.is_action_pressed(&"port_leave_activity") and _age - _last_fire > 3:
		for side: float in [0.3, -0.3]:
			var muzzle := current * Vector3(side, 0.11, 1.2)
			_player.combat.submit_enemy_shot(_damage_zone, muzzle, current.basis.z, 10.0, 5, 0)
		gun_fired.emit(current.origin)
		_last_fire = _age
	if Input.is_action_pressed(&"ui_up"):
		_throttle = minf(1.0, _throttle + 0.01)
	if brake:
		_throttle = maxf(0.0, _throttle - 0.01)
	if extend:
		gear_rate = 0.01
	if retract:
		gear_rate = -0.01


## Perform the gear contacts step for the hornet.
func _gear_contacts(up: Vector3) -> void:
	grounded = false
	var nearest := _suspension
	for side: float in [0.44, -0.44]:
		var start := current * Vector3(side, 0.0, -0.28)
		var end := start - up * _suspension
		var hit := _trace(start, end)
		if not hit.is_empty():
			grounded = true
			nearest = minf(nearest, Motion.approximate_distance(start - Vector3(hit.position)))
			if (int(hit.flags) >> 4) & 15 != 4:
				phase = Phase.COLLISION
		elif not _water.call(start, end).is_empty():
			phase = Phase.COLLISION
	var next := _suspension - nearest if grounded else 0.0
	if grounded:
		velocity.y += (next - compression) * 0.2 + next * 0.18
	compression = next


## Request payload. Update payload armed, payload, and crew.
func _request_payload(pressed: bool) -> void:
	if not pressed:
		_payload_armed = true
	elif _payload_armed and _payload:
		_payload = false
		_payload_armed = false
		_crew = Crew.SEPARATING
		_crew_elapsed = 0
		_crew_y = current.origin.y
		_canopy_roll = 0.0
		_canopy_speed = 0.0
		_canopy_travel = 0.0
		_play_sample(canopy_sample)
		_send.call(_source.parent_id, 6, 3)


## Advance the crew. Update canopy roll, canopy speed, and canopy travel.
func _advance_crew() -> void:
	if _crew == Crew.SEPARATING:
		_canopy_roll += _random() * 0.05 + 0.005
		_canopy_speed += 0.02
		_canopy_travel = _crew_elapsed * _canopy_speed
		_crew_draw_y = _crew_y
		_crew_y += 0.2
		if _crew_elapsed > 90:
			_crew = Crew.RISING
			_crew_elapsed = 0
			_crew_y = current.origin.y
			_play_sample(pilot_sample)
			pilot_ejected.emit(current.origin)
		else:
			_crew_elapsed += 1
	if _crew == Crew.RISING:
		_crew_draw_y = _crew_y
		_crew_y += _pilot_lift
		_pilot_lift += 0.01
		_pilot_time += 0.4
		if _crew_elapsed > 120:
			_crew = Crew.GONE
		_crew_elapsed += 1


## Publish the hornet.
func _publish(fraction: float) -> void:
	var pose := previous.interpolate_with(current, fraction)
	global_transform = pose
	_source.global_transform = pose
	var visible_hull := phase != Phase.EJECTED
	_hull.visible = visible_hull
	_hull.transform = Transform3D(Basis(Vector3.UP, PI), Vector3(0.0, -0.2, 0.0))
	_wheels.visible = visible_hull
	_wheels.transform = Transform3D(Basis(Vector3.UP, PI / 2.0), Vector3(0.0, compression - 0.14, 0.0))
	_pilot.visible = visible_hull and _crew != Crew.GONE
	_canopy.visible = visible_hull and _crew in [Crew.SEATED, Crew.SEPARATING]
	_canopy.transform = _hull.transform
	if _crew == Crew.SEPARATING:
		_canopy.rotate_object_local(Vector3.BACK, -_canopy_roll)
		_canopy.global_position += pose.basis.x * _canopy_travel
		_canopy.global_position.y = _crew_draw_y + pose.basis.x.y * _canopy_travel
	var pilot_at := pose * Vector3(0.0, 0.0 if _crew == Crew.RISING else 0.1, 0.3)
	if _crew == Crew.RISING:
		pilot_at.y = _crew_draw_y
	_pilot.global_transform = Transform3D(pose.basis.scaled(Vector3.ONE * 0.13), pilot_at)
	if _pilot.visible:
		var name_in_library := StringName(_pilot_clip.animation_names[0])
		if _pilot_pose.assigned_animation != name_in_library:
			_pilot_pose.play(name_in_library)
		var selection := minf(_pilot_time, _pilot_clip.samples.size() - 1.0)
		_pilot_pose.seek(selection / float(_pilot_clip.samples_per_second), true)
		_pilot_pose.pause()


## Apply an incoming damage packet using the hornet’s own damage rules.
func receive_damage(packet: PortDamagePacket) -> void:
	if phase not in [Phase.FLIGHT, Phase.DISABLED] or packet.source_actor == _damage_zone:
		return
	airframe_health -= packet.amount
	if airframe_health < 1 and phase != Phase.DISABLED:
		phase = Phase.DISABLED
		thrust = 0.0
		_throttle = 0.0
		_stop_loops()
		if _audible and fall_sample != null:
			_fall_voice.play()
	_play_sample(hit_sample)


## Perform the park step for the hornet.
func _park() -> void:
	phase = Phase.PARKED
	_stop_loops()
	_send.call(_source.parent_id, 6, 1 if _cleared else 0)
	_cleared = false


## Update source actor, amount, and category.
func _crash() -> void:
	phase = Phase.EJECTED
	_stop_loops()
	_fall_voice.stop()
	_play_sample(impact_sample)
	_set_mounted_collision(false)
	var packet := PortDamagePacket.new()
	packet.source_actor = self
	packet.amount = 9999
	packet.category = 0x16
	packet.position = current.origin
	packet.direction = Vector3.UP
	_player.receive_damage(packet)
	_send.call(_source.parent_id, 6 if _cleared else 7, 2 if _cleared else 0)
	_cleared = false


## Set the mounted collision. Update mounted collision, player layer, and collision layer.
func _set_mounted_collision(enabled: bool) -> void:
	if _mounted_collision == enabled:
		return
	_mounted_collision = enabled
	if enabled:
		_player_layer = _player.collision_layer
		_player.collision_layer = 0
	else:
		_player.collision_layer = _player_layer
		_player.set_local_transfer_hidden(false)
	_damage_zone.collision_layer = 16 if enabled else 0


## Play the sample.
func _play_sample(sample: AudioStreamWAV) -> void:
	_event_voice.volume_db = linear_to_db(155.0 / 255.0) if sample == pilot_sample else 0.0
	super._play_sample(sample)


## Play the engine.
func _play_engine() -> void:
	if _audible and thrust_sample != null:
		_engine_voice.pitch_scale = (192 + int(128 * thrust / _maximum_thrust)) / 256.0
		if not _engine_voice.playing:
			_engine_voice.play()


## Advance the controller’s random sequence and return the resulting sample.
func _random() -> float:
	_rng = (_rng * 0x41c64e6d + 0x3039) & 65535
	return _rng / 65536.0


## Release resources and restore state when the hornet leaves the scene tree.
func _exit_tree() -> void:
	if is_instance_valid(_player):
		_set_mounted_collision(false)
	_fall_voice.stop()
	_fall_voice.stream = null
	super._exit_tree()
