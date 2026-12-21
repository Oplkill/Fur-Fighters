extends Node3D
## 56E4 tracked and front-steered variants share the source contact equations.

const Motion := preload("res://scripts/combat/shot_math.gd")
const Obstacles := preload("res://scripts/minigames/vlf_race_obstacles.gd")
const MASK := 2048
const MARKER_SURFACES := "res://scenes/vehicle_query_markers/%s.tscn"
const TRACKED_BODY := [Vector3(-7, 5.5, -7.5), Vector3(-7, 5.5, 7.5),
	Vector3(7, 5.5, -7.5), Vector3(7, 5.5, 7.5), Vector3(0, 5.5, -7.5),
	Vector3(0, 5.5, 7.5), Vector3(0, 8.65, -11), Vector3(0, 7.25, -19)]
const TANK_BODY := [Vector3(0, 2, -2.3), Vector3(0, 2, 2.3), Vector3(0, 5, 4),
	Vector3(0, 5, -2.5), Vector3(1.5, 5, 0), Vector3(-1.5, 5, 0)]
const TANK_WHEELS := [Vector3(-2.8, 1.5, 2.5), Vector3(2.8, 1.5, 2.5),
	Vector3(-2.8, 1.2, -2.7), Vector3(2.8, 1.2, -2.7), Vector3(-2.8, 0.5, 1.3),
	Vector3(2.8, 0.5, 1.3), Vector3(-2.8, 0.5, -1.3), Vector3(2.8, 0.5, -1.3)]
const CAR_BODY := [Vector3(-1.5, 4.25, -3.2), Vector3(1.5, 4.25, -3.2),
	Vector3(-1.5, 4.25, 3.2), Vector3(1.5, 4.25, 3.2), Vector3(-1.25, 8, -2), Vector3(1.25, 8, -2),
	Vector3(-1.25, 8.5, 1.29), Vector3(1.25, 8.5, 1.29), Vector3(0, 8, 4.25),
	Vector3(0, 5.73, 5.3), Vector3(0, 3.6, 5.78), Vector3(0, 1.1, 1.2), Vector3(0, 1.1, -1.2)]
const CAR_WHEELS := [Vector3(-2, 1, 1.2), Vector3(2, 1, 1.2), Vector3(-2, 1, -1.2), Vector3(2, 1, -1.2)]

## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)

## Vehicle ID used to resolve the authored recipient.
@export var vehicle_id := &"apos_0470"
## Camera ID used to resolve the authored recipient.
@export var camera_id := &"apos_0337"
## Wheel section IDs used by this scene, in authored order.
@export var wheel_section_ids: Array[StringName]

@onready var _queries: Node3D = $VehicleQueries
@onready var _obstacles := get_node_or_null("Obstacles") as Obstacles
@onready var _engine := get_node_or_null("Engine") as AudioStreamPlayer3D
@onready var _traction_sound := get_node_or_null("Traction") as AudioStreamPlayer3D

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _hull: PortSectionMotion
var _reference: PortPlacement
var _camera_at: PortPlacement
var _camera_parent: Node3D
var _release_at: PortPlacement
var _release_local: Transform3D
var _car := false
var _tank := false
var _shot_armed := false
var _upside_down := 0
var _primary_armed := false
var _clock := 0.0
var _load := 0.0
var _pitch_random := 1
var _slipping := false
var _space: PhysicsDirectSpaceState3D
var _query := PhysicsShapeQueryParameters3D.new()
var _sphere := SphereShape3D.new()
var _section_bodies: Array[CollisionObject3D] = []
var _section_owners: Array[PortSectionMotion] = []
var _body_anchors := PackedVector3Array()
var _body_radii := PackedFloat32Array()
var _overlap := PackedVector3Array()
var _wheels := PackedVector3Array()
var _wheel_sections: Dictionary[int, PortSectionMotion] = {}
var _distance := PackedFloat32Array()
var _spins := PackedFloat32Array()
var _wheel_angles := PackedFloat32Array()
var _steering := 0.0
var _throttle := 0.0
var _pose: Transform3D
var _previous: Transform3D
var _velocity := Vector3.ZERO
var _angular := Vector3.ZERO
var _forces := Vector3.ZERO
var _torque := Vector3.ZERO
var _side := 0.0
var _forward := 0.0
var _quiet := 0
var _driving := false
var _camera_running := false
var _eye := Vector3.ZERO


## Connect the ground vehicle to the authored world and the active player. Return false when its
## required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer) -> bool:
	_world = world
	_player = player
	_reference = world._placements.get(vehicle_id)
	_hull = world.placement_node(vehicle_id) as PortSectionMotion
	_camera_at = world._placements.get(camera_id)
	if _reference == null or _reference.actor_type != 0x56e4 or _reference.parameters[1] not in [1, 2, 4] \
			or _hull == null or _camera_at == null or _camera_at.actor_type != 0xa687:
		return false
	_car = _reference.parameters[1] == 4
	_tank = _reference.parameters[1] == 1
	if _tank and _engine != null and _engine.stream is AudioStreamWAV:
		var loop_stream := _engine.stream.duplicate() as AudioStreamWAV
		loop_stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
		loop_stream.loop_begin = 0
		loop_stream.loop_end = roundi(loop_stream.get_length() * loop_stream.mix_rate)
		_engine.stream = loop_stream
	_camera_parent = world.placement_node(_camera_at.parent_id)
	_release_at = world._placements.get(StringName("apos_%04d" % _reference.parameters[3]))
	if _camera_parent == null or _release_at == null:
		return false
	_release_local = _reference.global_transform.affine_inverse() * _release_at.global_transform
	if _obstacles != null and not _obstacles.bind(world):
		return false
	_body_anchors = PackedVector3Array(CAR_BODY if _car else (TANK_BODY if _tank else TRACKED_BODY))
	for i in _body_anchors.size():
		_body_radii.append(0.7 if _car and i >= 11 else 1.0)
	if _car:
		_wheels = PackedVector3Array(CAR_WHEELS)
	elif _tank:
		_wheels = PackedVector3Array(TANK_WHEELS)
	else:
		for i in 8:
			_wheels.append(Vector3(-6.0 if i < 4 else 6.0, 0.9, [6.0, 1.0, -1.0, -6.0][i % 4]))
	for i in _wheels.size():
		var wheel := _wheels[i]
		var radial := Vector3(wheel.x, 0.0, wheel.z).normalized()
		_body_anchors.append(wheel + Vector3.UP * 0.1 + radial * 0.25)
		_body_radii.append(0.8 if _car and i < 2 else 0.9)
	for id in wheel_section_ids:
		var actor: PortPlacement = world._placements.get(id)
		var wheel_section := world.placement_node(id) as PortSectionMotion
		if actor == null or actor.actor_type != 0xd270 or actor.parameters[1] not in range(_wheels.size()) or wheel_section == null:
			return false
		_wheel_sections[actor.parameters[1]] = wheel_section
	if _car and _wheel_sections.size() != _wheels.size():
		return false
	_overlap.resize(_body_anchors.size())
	_distance.resize(_wheels.size())
	_spins.resize(_wheels.size())
	_wheel_angles.resize(_wheels.size())
	_query.shape = _sphere
	_query.collision_mask = MASK
	_query.collide_with_areas = false
	var dynamic_rids: Array[RID] = []
	for node in _queries.get_children():
		var body := node as CollisionObject3D
		if body is AnimatableBody3D:
			dynamic_rids.append(body.get_rid())
		var id: StringName = body.get_meta(&"placement", &"")
		var section := world.placement_node(id) as PortSectionMotion
		if section != null:
			body.reparent(section, true)
			_section_bodies.append(body)
			_section_owners.append(section)
	var marker_path := MARKER_SURFACES % world._level_key
	if ResourceLoader.exists(marker_path, "PackedScene"):
		var marker_sources := load(marker_path) as PackedScene
		var restored := marker_sources.instantiate() as Node3D
		_queries.add_child(restored)
		for child in restored.get_children():
			var body := child as AnimatableBody3D
			var section := world.placement_node(body.get_meta(&"placement")) as PortSectionMotion
			if section == null:
				return false
			body.reparent(section, false)
			body.transform = section.section_offset
			_section_bodies.append(body)
			_section_owners.append(section)
			dynamic_rids.append(body.get_rid())
		restored.queue_free()
	_queries.set_meta(&"dynamic_query_rids", dynamic_rids)
	_reset_pose()
	world.bind_recipient(_receive)
	return true


## Advance the ground vehicle for the supplied frame interval.
func advance(delta: float, world_paused: bool) -> int:
	_clock += delta * 30.0
	var ticks := int(_clock)
	_clock -= ticks
	advance_before(ticks, _clock, world_paused)
	return ticks


## Run the ground vehicle update scheduled before the authored world step. The tick count is supplied
## by the caller.
func advance_before(ticks: int, fraction: float, world_paused: bool) -> void:
	if ticks > 0:
		_world.section_queries.advance()
		_refresh_query_bodies()
	if ticks > 0 and (_driving or _quiet < 10):
		_space = get_world_3d().direct_space_state
		for tick in ticks:
			_previous = _pose
			_read_controls(world_paused)
			if _driving or _quiet < 10:
				_advance_hull()
				_advance_suspension()
			if _tank and _driving:
				_advance_overturned()
	_hull.global_transform = _previous.interpolate_with(_pose, fraction)
	if _car:
		_publish_wheels()
	elif _obstacles != null:
		_obstacles.advance(ticks)
	if (_car or _tank) and ticks > 0:
		_apply_engine_audio()
	if _driving:
		_player.ride_authored_pose(_hull.global_transform, &"idle", 1.0)


## Refresh query bodies.
func _refresh_query_bodies() -> void:
	for i in _section_bodies.size():
		var owner := _section_owners[i]
		var allowed := _world.section_queries.allows(owner.placement_id, true)
		_section_bodies[i].collision_layer = MASK if allowed and owner.visible and not owner._retired \
			and not owner._external_motion else 0


## Read the controls.
func _read_controls(world_paused: bool) -> void:
	if _driving:
		var control := _car or _tank or not world_paused
		var side := Input.get_axis(&"move_left", &"move_right") if control else 0.0
		var forward := Input.get_axis(&"move_back", &"move_forward") if control else 0.0
		_side = lerpf(_side, side * 127.0, 0.3)
		_forward = lerpf(_forward, forward * 127.0, 0.3)
		_quiet = 0
		if _car or _tank:
			var pressed := Input.is_action_pressed(&"port_fire")
			if not pressed:
				_primary_armed = true
			elif _primary_armed and _reference.flags & 2 and not _reference.parent_id.is_empty():
				_primary_armed = false
				_world._receive(_reference.parent_id, 7, 0)
		if _tank:
			var fire := Input.is_action_pressed(&"port_leave_activity")
			if not fire:
				_shot_armed = true
			elif _shot_armed:
				_shot_armed = false
				_world._receive(_reference.parent_id, 6, 0)
	else:
		_side = 0.0
		_forward = 0.0
		_quiet = 0 if _velocity.length() >= 0.1 or _angular.length() >= 0.01 else mini(_quiet + 1, 10)


## Advance the overturned.
func _advance_overturned() -> void:
	var stopped := _velocity.length() < 0.1 and _angular.length() < 0.01
	_upside_down = _upside_down + 1 if _pose.basis.y.y < 0.0 and stopped else 0
	if _upside_down == 60:
		_world._receive(_reference.parent_id, 6, 2)


## Advance the hull. Update angular, pose, and velocity.
func _advance_hull() -> void:
	for retry in 10:
		_angular = _angular.clamp(Vector3.ONE * -0.1, Vector3.ONE * 0.1)
		var spin := Motion.procedural_basis(_angular)
		var candidate := Transform3D((_pose.basis * spin).orthonormalized(), _pose.origin + _velocity)
		var cutoff := 1.0
		var local_point := Vector3.ZERO
		var contact: Dictionary = {}
		for anchor in _body_anchors:
			var start := _pose * anchor
			var end := candidate * anchor
			var hit := _ray(start, end, MASK)
			if hit.is_empty():
				continue
			var portion := start.distance_to(hit.position) / maxf(start.distance_to(end), 0.0001)
			if portion < cutoff:
				cutoff = portion
				contact = hit
				local_point = anchor
		if contact.is_empty():
			_pose = candidate
			return
		_notify(contact, 10)
		var normal: Vector3 = contact.normal
		if _velocity.y > 0.0 and normal.y > 0.0 and normal.y < 0.7071:
			normal = Vector3(normal.x, 0.0, normal.z).normalized()
		var inverse := _pose.basis.transposed()
		var displacement := _pose.basis * (spin * local_point - local_point) * 0.5
		var impact := _velocity + displacement
		var along := normal * impact.dot(normal)
		var tangent := impact - along
		var resolved := tangent - along * 0.5 + (-tangent * 0.2).limit_length(0.05)
		var changed := resolved - displacement - _velocity
		_velocity += changed
		_angular = _angular * 0.5 + (inverse * changed).cross(local_point) * (0.3 * _inertia())
	_velocity = Vector3.ZERO
	_angular = Vector3.ZERO


## Advance the suspension. Update forces, torque, and slipping.
func _advance_suspension() -> void:
	var inverse := _pose.affine_inverse()
	_forces = inverse.basis * (Vector3.DOWN * 0.05)
	_torque = Vector3.ZERO
	_slipping = false
	if _car:
		_throttle = move_toward(_throttle, maxf(-0.05, _forward * (0.1 / 128.0)), 0.01)
		_steering = -_side * (0.5 / 128.0) * deg_to_rad(50.0) / (absf(_velocity.dot(_pose.basis.z)) + 1.0)
	for index in _body_anchors.size():
		var anchor := _body_anchors[index]
		var radius := _body_radii[index]
		var center := _pose * anchor
		var contact := _rest(center, radius)
		if contact.is_empty():
			_overlap[index] = Vector3.ZERO
			continue
		_notify(contact, 10)
		var point: Vector3 = contact.point
		var normal: Vector3 = inverse.basis * contact.normal
		var depth := minf(radius, center.distance_to(point))
		var compression := normal * (radius - depth)
		var at := anchor - normal * depth
		var factor := 0.2 if _car else 0.01
		var angular_scale := 1.0 if _car else 0.3
		_apply_force((compression * 2.0 - _overlap[index]) * factor, at, angular_scale)
		_overlap[index] = compression
		var slip := inverse.basis * (_pose * at - _previous * at)
		_apply_force((-slip.slide(normal) * 0.05).limit_length(100.0), at, angular_scale)
	for index in _wheels.size():
		_step_wheel(index, inverse)
	_velocity += _pose.basis * _forces
	_angular += _torque


## Step wheel.
func _step_wheel(index: int, inverse: Transform3D) -> void:
	var wheel := _wheels[index]
	var pivot := _pose * wheel
	var up := _pose.basis.y
	var steered := _car and index < 2
	var turn := Basis(Vector3.UP, -2.0 * _steering) if steered else Basis.IDENTITY
	var radius := 0.7 if steered else 0.8
	var travel := 1.0 if _car else 0.8
	var hit := _sweep(pivot, -up, radius)
	var previous_distance := _distance[index]
	_distance[index] = clampf(hit.get("distance", 1.0), 0.0, travel)
	var supported: bool = not hit.is_empty() and hit.distance <= travel
	if not steered:
		var lane := _forward + (_side if index < 4 else -_side)
		var drive_rate := 0.35 * 1.5 * 0.25 / 128.0
		if _tank:
			lane = 2.0 * _forward + (0.75 if index % 2 == 0 else -0.75) * _side
			drive_rate = 0.35 * 0.25 / 128.0
		_spins[index] = (-_throttle if _car else -lane * drive_rate) if _driving else 0.0
	elif not supported:
		_spins[index] *= 0.95
	if not supported:
		_wheel_angles[index] += _spins[index]
		return
	_notify(hit, 12)
	var normal: Vector3 = inverse.basis * hit.normal
	var at: Vector3 = inverse * hit.point
	var axis := normal.slide(turn.x).normalized()
	var damping := 0.23 if _tank else (0.25 if _car else 0.1)
	var spring_rate := 0.03 if _tank else (0.04 if _car else 0.02)
	var spring := ((previous_distance - _distance[index]) * damping
		+ (travel - _distance[index]) * spring_rate) * axis.y
	_apply_force(normal * spring, at)
	var displacement := inverse.basis * (pivot - _previous * wheel)
	if steered:
		_spins[index] = -displacement.dot(turn.z) / (TAU * radius)
	var slip := -(displacement + turn.z * (TAU * radius * _spins[index])).slide(normal)
	var resistance := _traction(hit) * (0.035 if _car else 0.02)
	var demand := slip * (0.5 / _wheels.size())
	_slipping = _slipping or demand.length_squared() > resistance * resistance
	_apply_force(demand.limit_length(resistance), at)
	_wheel_angles[index] += _spins[index]


## Publish wheels.
func _publish_wheels() -> void:
	var hull_pose := _hull.global_transform
	for index in _wheel_sections:
		var steer := 2.0 * _steering if index < 2 else 0.0
		var rotation := Motion.procedural_basis(Vector3(-_wheel_angles[index], PI + steer, 0.0))
		var position := hull_pose * _wheels[index] - hull_pose.basis.y * _distance[index]
		_wheel_sections[index].global_transform = Transform3D(hull_pose.basis * rotation, position)


## Return the result of [code]1.0 / TAU if _tank else (0.05 if _car else 0.01)[/code].
func _inertia() -> float:
	return 1.0 / TAU if _tank else (0.05 if _car else 0.01)


## Return the traction for the supplied arguments.
func _traction(hit: Dictionary) -> float:
	if hit.normal.y < cos(80.0):
		return 0.0
	var center: Vector3 = hit.point
	var normal: Vector3 = hit.normal
	var supported := _ray(center + normal * 0.03, center - normal * 0.03, MASK)
	if not supported.is_empty():
		var collider: CollisionObject3D = supported.collider
		var flags: PackedInt32Array = collider.get_meta(&"prototype_face_flags", PackedInt32Array())
		var face: int = supported.face_index
		if face in range(flags.size()):
			return {3: 0.1, 4: 2.0}.get((flags[face] >> 4) & 15, 1.0)
	return 1.0


## Apply the force. Update forces and torque.
func _apply_force(impulse: Vector3, at: Vector3, angular_scale := 1.0) -> void:
	_forces += impulse
	_torque += impulse.cross(at) * (_inertia() * angular_scale)


## Return the sweep for the supplied arguments.
func _sweep(origin: Vector3, direction: Vector3, radius: float) -> Dictionary:
	_sphere.radius = radius
	_query.transform = Transform3D(Basis.IDENTITY, origin)
	_query.motion = direction
	var fractions := _space.cast_motion(_query)
	if fractions.size() != 2 or fractions[1] >= 1.0:
		return {}
	var sample := origin + direction * minf(fractions[1] + 0.005, 1.0)
	var hit := _rest(sample, radius + 0.001)
	if not hit.is_empty():
		hit["distance"] = fractions[0] * direction.length()
	return hit


## Return the rest for the supplied arguments.
func _rest(point: Vector3, radius: float) -> Dictionary:
	_sphere.radius = radius
	_query.transform = Transform3D(Basis.IDENTITY, point)
	_query.motion = Vector3.ZERO
	return _space.get_rest_info(_query)


## Return [code]{}[/code] when [code]start.is_equal_approx(end)[/code].
func _ray(start: Vector3, end: Vector3, mask: int) -> Dictionary:
	if start.is_equal_approx(end):
		return {}
	var ray := PhysicsRayQueryParameters3D.create(start, end, mask)
	ray.hit_back_faces = true
	return _space.intersect_ray(ray)


## Perform the notify step for the ground vehicle.
func _notify(hit: Dictionary, message: int) -> void:
	var receiver := hit.get("collider") as CollisionObject3D
	if receiver == null and hit.has("collider_id"):
		receiver = instance_from_id(hit.collider_id) as CollisionObject3D
	if receiver != null and receiver.has_meta(&"placement"):
		_world._receive(receiver.get_meta(&"placement"), message, 0)


## Advance the camera. Update space, Y, and eye.
func advance_camera(ticks: int) -> void:
	if not _camera_running:
		return
	_space = get_world_3d().direct_space_state
	var source_pose := _camera_parent.global_transform
	var p := _camera_at.parameters
	var center := source_pose.origin
	var aim := center + Vector3.UP * (p[3] / 128.0)
	for tick in ticks:
		var offset := _eye - center
		offset.y = 0.0
		var distance := clampf(offset.length() + 0.1, p[0] / 128.0, p[1] / 128.0)
		var rear := -source_pose.basis.z
		rear.y = 0.0
		var goal := center + rear.normalized() * distance + Vector3.UP * (p[2] / 128.0)
		var obstacle := _ray(aim, goal, 2)
		if not obstacle.is_empty():
			goal = obstacle.position + obstacle.normal * 0.1
		_eye = _eye.lerp(goal, 0.3)
	_player.set_authored_camera(Transform3D(Basis.IDENTITY, _eye).looking_at(aim))


## Transfer camera ownership to the supplied presentation camera.
func replace_camera() -> void:
	_camera_running = false


## Reset the pose. Update pose, previous, and global transform.
func _reset_pose() -> void:
	_pose = _reference.global_transform
	_previous = _pose
	_hull.global_transform = _pose
	_velocity = Vector3.ZERO
	_angular = Vector3.ZERO
	_quiet = 0
	_throttle = 0.0
	_steering = 0.0
	_upside_down = 0
	_distance.fill(0.0)
	_overlap.fill(Vector3.ZERO)
	_spins.fill(0.0)
	_wheel_angles.fill(0.0)


## Route an incoming message to the ground vehicle.
func _receive(id: StringName, message: int, argument: int) -> bool:
	if id == vehicle_id:
		if message == 6 and argument == 1:
			_reset_pose()
		elif message == 6 and not _driving:
			_driving = true
			_quiet = 0
			_primary_armed = false
			_shot_armed = false
			_load = 0.0
			if is_instance_valid(_engine) and DisplayServer.get_name() != "headless":
				_engine.play()
		elif message == 7 and _driving:
			_driving = false
			_player.end_authored_ride()
			var pose := _hull.global_transform * _release_local if _car else _release_at.global_transform
			pose.origin += Vector3.UP
			_player.place_authored_pose(pose)
			_stop_audio()
		return true
	if id == camera_id:
		if message == 6 and not _camera_running:
			_eye = _camera_at.global_position
			_camera_running = true
			camera_changed.emit(true, false, false)
		elif message == 7 and _camera_running:
			_camera_running = false
			_player.clear_authored_camera()
			camera_changed.emit(false, false, false)
		return true
	return id == _release_at.source_id


## Apply the engine audio. Update load, pitch random, and pitch scale.
func _apply_engine_audio() -> void:
	if not _driving or _engine == null:
		return
	var load := (absf(_forward) + 0.75 * absf(_side)) * 0.35 / 128.0 if _tank else absf(_throttle)
	_load = lerpf(_load, load, 0.1)
	_pitch_random = (214013 * _pitch_random + 2531011) & 0xffffffff
	var pitch := 255.0 + 512.0 * _load if _tank else 192.0 + 1024.0 * _load
	_engine.pitch_scale = int(pitch + ((_pitch_random >> 16) & 31)) / 256.0
	_engine.volume_db = 0.0 if _tank or load > 0.01 else -80.0
	_engine.global_position = _hull.global_position
	if _traction_sound != null:
		_traction_sound.global_position = _hull.global_position
		if _slipping and not _traction_sound.playing and DisplayServer.get_name() != "headless":
			_traction_sound.play()
		elif not _slipping and _traction_sound.playing:
			_traction_sound.stop()


## Stop the audio.
func _stop_audio() -> void:
	for voice in [_engine, _traction_sound]:
		if is_instance_valid(voice):
			voice.stop()


## Release resources and restore state when the ground vehicle leaves the scene tree.
func _exit_tree() -> void:
	if _driving and is_instance_valid(_player):
		_player.end_authored_ride()
	_stop_audio()
