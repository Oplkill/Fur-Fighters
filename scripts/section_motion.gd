class_name PortSectionMotion
extends AnimatableBody3D
## Editable rigid section driven by messages to its stable authored placement.

const GlassShards := preload("res://scripts/environment/glass_shards.gd")

## Available motion implementations for a section driven by an authored placement.
enum Motion { ROTATION, SLIDE, HINGE, FOLLOW, PATH, STEP_TURN, STEP_SLIDE, GLASS, SCRIPTED_PUSH, DAMAGEABLE, ROCKING, BUTTON, CONVEYOR, UV_SCROLL, ROLLING, REEL, CONTACT_SPRING }

## Notifies listeners of the motion sound event.
signal motion_sound(event: StringName)

## Movement and endpoint states of a sliding or hinged section.
enum SlideState { CLOSING = 0, CLOSED = 1, OPENING = 2, OPEN = 3 }

## Intact, reacting or destroyed states of a damageable section.
enum DamageState { INTACT = 0, HIT_REACTION = 1, BREAKING = 2, BROKEN = 3 }

## Stages of a pressed mechanism before, during and after script playback.
enum PushPhase { READY = 0, PRESSING = 1, PLAYING_SCRIPT = 2, RELEASING = 3, LOCKED = 4 }

## Stable ID of the placement that controls this node.
@export var placement_id: StringName
## Path to the editable section paired with this mechanism.
@export var geometry_section: NodePath
## Allow automatic step-up on authored stair treads carried by this section.
@export var allows_stair_step := false
## Local offset from the mechanism pivot to its geometry section.
@export var section_offset := Transform3D.IDENTITY
## Allow authored script commands to address this section.
@export var accepts_script_commands := true
## Motion used by the section mechanism.
@export var motion: Motion
## Enable the city mechanism behavior.
@export var city_mechanism := false
## Source behavior bits interpreted by the selected motion implementation.
@export var mechanism_flags := 0

@export_group("Rotation")
## Local axes used by a rotating section.
@export var rotation_axes := Vector3.ZERO
## Base rotation speed in degrees per second.
@export var degrees_per_second := 0.0
## Start updating the mechanism without waiting for a script message.
@export var starts_active := true
## Interpret the authored message argument as a speed override.
@export var argument_sets_speed := false
## Ease into the requested speed when the mechanism begins moving.
@export var ramps_up := false
## Ease out of the current speed when the mechanism is stopped.
@export var ramps_down := false

@export_group("Slide")
## Full travel between the closed and open positions, in level units.
@export var slide_distance := 0.0
## Time in seconds to complete the slide at its normal speed.
@export var slide_duration := 1.0
## Ease the slide along its travel instead of interpolating its position linearly.
@export var eased_slide := false
## Local interior for enclosed lifts that carry a jumping passenger with the cabin.
@export var passenger_space := AABB()

@export_group("Hinge")
## Full open angle of the hinge, measured in degrees.
@export var hinge_angle_degrees := 0.0
## Raw hinge behavior bits from the source data.
@export var hinge_flags := 0
## Source ticks before an open hinge starts closing.
@export var hinge_close_delay := 0

@export_group("Follow")
## Stable ID of the placement this section follows.
@export var follow_parent_id: StringName
## Raw bits that control the section’s parent-relative motion.
@export var follow_flags := 0
## Radius used to derive rotation from the distance traveled.
@export var rolling_radius := 0.0

@export_group("Path")
## The route point must be below this altitude before the off-map speed applies.
@export var hidden_path_altitude := -100.0
## Hidden path speed multiplier applied to the base value.
@export_range(1.0, 16.0, 0.1) var hidden_path_speed_multiplier := 1.0

@export_group("Source Mechanism")
## Original motion parameters retained in their source order and units.
@export var source_motion_parameters: PackedInt32Array
## Optional sound cue played when the glass breaks.
@export var glass_sound: AudioStreamWAV
## Surface texture used while the authored control is pressed.
@export var pressed_texture: Texture2D
## Route mechanism movement cues through the authored sound bindings.
@export var authored_motion_audio := false
## Apply button travel in world coordinates.
@export var world_space_button := false
## Enable the belt requires stationary section behavior.
@export var belt_requires_stationary_section := false

var _baseline: Transform3D
var _rotation_phase := Vector3.ZERO
var _speed := 0.0
var _multiplier := 1.0
var _active: bool
var _slide_phase := 0.0
var _slide_state := SlideState.CLOSED
var _slide_enabled := true
var _hinge_timer := -1.0
var _follow_parent: Node3D
var _follow_local: Transform3D
var _following := false
var _previous_parent_pose: Transform3D
var _roll_angle := 0.0
var _spring_angle := 0.0
var _spring_speed := 0.0
var _spring_delta := 0.0
var _contact_actor: PortCampaignPlayer
var _retired := false
var _saved_layers: Dictionary[CollisionObject3D, int] = {}
var _collision_enabled := true
var _step_phase := 0.0
var _step_goal := 0.0
var _glass_health := 0
var _glass_shard_count := 0
var _glass_pane: MeshInstance3D
var _section_health := 0
var _damage_state := DamageState.INTACT
var _damage_tracks: Array[PortScriptTrack] = []
var _rocking_angle := 0.0
var _script_phase := PushPhase.READY
var _script_frame := 0
var _script_selector := 0
var _script_clock := 0.0
var _script_track: PortScriptTrack
var _press_material: StandardMaterial3D
var _released_texture: Texture2D
var _submit_script: Callable
var _send_message: Callable
var _button_clock := 0.0
var _button_timer := -1
var _button_pressed := false
var _button_toggle := false
var _belt_moving := false
var _scroll_speed := 0.0
var _uv_offset := Vector3.ZERO
var _uv_materials: Dictionary[StandardMaterial3D, Vector3] = {}
var _external_motion := false
var carries_lift_passengers := false
var contact_action: Callable
var previous_lift_pose := Transform3D.IDENTITY


## Split collision layers belong to the same moving section as their parent body.
static func collision_owner(collider: Object) -> PortSectionMotion:
	var node := collider as Node
	while node != null:
		if node is PortSectionMotion:
			return node
		node = node.get_parent()
	return null


## Bind a standalone one-hit pane without requiring a moving section or a script track.
func bind_static_glass(pane: MeshInstance3D) -> void:
	motion = Motion.GLASS
	city_mechanism = true
	sync_to_physics = false
	collision_mask = 0
	global_transform = pane.global_transform
	_saved_layers[self] = collision_layer
	_glass_pane = pane
	_glass_health = 1
	_glass_shard_count = 50
	pane.reparent(self)
	var shape := pane.mesh.create_trimesh_shape()
	shape.backface_collision = true
	var collider := CollisionShape3D.new()
	collider.shape = shape
	add_child(collider)


## Capture the authored baseline pose and bind the visual and collision section.
func bind(placement: PortPlacement, geometry: Node3D) -> void:
	_baseline = get_parent_node_3d().global_transform.affine_inverse() * placement.global_transform
	_active = starts_active
	_speed = 0.0 if ramps_up else deg_to_rad(degrees_per_second)
	_rotation_phase = Vector3.ZERO
	_multiplier = 1.0
	_slide_phase = 0.0
	_slide_state = SlideState.CLOSED
	_slide_enabled = true
	_hinge_timer = -1.0
	transform = _baseline
	carries_lift_passengers = passenger_space.has_volume() \
		or motion in [Motion.HINGE, Motion.ROTATION, Motion.FOLLOW, Motion.PATH,
			Motion.STEP_TURN, Motion.STEP_SLIDE, Motion.ROCKING, Motion.ROLLING, Motion.REEL] \
		or (motion == Motion.SLIDE and absf(global_basis.x.y) > 0.95)
	previous_lift_pose = global_transform
	var visual := geometry.get_node_or_null(geometry_section) as Node3D
	if visual != null:
		visual.reparent(self, false)
		visual.transform = section_offset
	_saved_layers[self] = collision_layer
	for child in get_children():
		var body := child as CollisionObject3D
		if body != null:
			_saved_layers[body] = body.collision_layer
	if motion == Motion.FOLLOW:
		_following = not bool(follow_flags & 1)
		_set_follow_visible(not bool(follow_flags & 6))
	elif motion in [Motion.STEP_TURN, Motion.STEP_SLIDE]:
		_step_phase = float(source_motion_parameters[3]) * _step_size()
		_step_goal = _step_phase
	elif motion == Motion.GLASS:
		_glass_health = source_motion_parameters[1]
		_glass_shard_count = source_motion_parameters[2] if source_motion_parameters.size() > 2 else 0
		_glass_pane = visual as MeshInstance3D
	elif motion == Motion.SCRIPTED_PUSH:
		_slide_enabled = not bool(mechanism_flags & 8)
		var mesh := visual as MeshInstance3D
		if pressed_texture != null and mesh != null and mesh.mesh != null and mesh.mesh.get_surface_count() == 1:
			var material := mesh.get_active_material(0) as StandardMaterial3D
			if material != null:
				# Each authored switch keeps its own light even when meshes share a material.
				_press_material = material.duplicate() as StandardMaterial3D
				_released_texture = material.albedo_texture
				mesh.set_surface_override_material(0, _press_material)
	elif motion == Motion.DAMAGEABLE:
		_section_health = source_motion_parameters[1]
		_damage_state = DamageState.INTACT
		_slide_enabled = not bool(mechanism_flags & 1)
	elif motion == Motion.ROCKING:
		_active = not bool(mechanism_flags & 1)
		_step_goal = atan(source_motion_parameters[1] / 128.0 * PI / 512.0)
		_step_phase = _step_goal if _active else 0.0
	elif motion == Motion.BUTTON:
		_slide_enabled = not bool(mechanism_flags & 32)
	elif motion == Motion.CONVEYOR:
		_active = not bool(mechanism_flags & 1)
	elif motion == Motion.UV_SCROLL:
		_scroll_speed = float(bool(mechanism_flags & 1))
		if visual != null:
			_bind_scrolling_materials(visual)


## Bind the follow. Update follow parent, follow local, and previous parent pose.
func bind_follow(parent: Node3D) -> void:
	_follow_parent = parent
	if parent != null:
		_follow_local = parent.global_transform.affine_inverse() * global_transform
		_previous_parent_pose = parent.global_transform


## Reapply a joint's pose after animation without ticking a button's script twice.
func refresh_attachment() -> void:
	if _retired or _external_motion or _follow_parent == null:
		return
	if motion == Motion.FOLLOW and _following:
		_apply_pose(Transform3D.IDENTITY)
	elif motion == Motion.SCRIPTED_PUSH:
		_apply_pose(Transform3D(Basis.IDENTITY, Vector3.BACK * _step_phase))


## Advance the rolling. Update roll angle and previous parent pose.
func _advance_rolling() -> void:
	if _follow_parent == null or rolling_radius <= 0.0:
		return
	var pose := _follow_parent.global_transform
	var axle := global_basis.x
	var rolling_axis := Vector3(axle.z, 0.0, -axle.x).normalized()
	var relative_rotation := _previous_parent_pose.basis.inverse() * pose.basis
	var offset := _follow_local.origin
	var travel := pose.origin - _previous_parent_pose.origin
	travel += pose.basis * (relative_rotation * offset - offset)
	_roll_angle = fposmod(_roll_angle + rolling_axis.dot(travel) / rolling_radius, TAU)
	global_transform = pose * _follow_local * Transform3D(Basis(Vector3.RIGHT, _roll_angle), Vector3.ZERO)
	_previous_parent_pose = pose


## Apply the reel angle.
func apply_reel_angle(angle: float) -> void:
	_apply_pose(Transform3D(Basis(Vector3.RIGHT, angle), Vector3.ZERO))


## Bind the contact actor.
func bind_contact_actor(player: PortCampaignPlayer) -> void:
	_contact_actor = player


## Advance the spring. Update spring delta, spring speed, and spring angle.
func _advance_spring(units: float) -> void:
	_spring_delta = units
	_spring_speed -= _spring_angle * source_motion_parameters[1] / 128.0 * units
	_spring_speed *= pow(source_motion_parameters[2] / 128.0, units)
	_spring_angle += units * _spring_speed
	global_basis *= Basis(Vector3.RIGHT, _spring_speed)


## Resolve the tracks used by a damageable or script-operated section.
func bind_scripts(tracks: Array[PortScriptTrack], submit: Callable) -> void:
	if motion == Motion.DAMAGEABLE:
		_damage_tracks.clear()
		for index in [source_motion_parameters[2], source_motion_parameters[3]]:
			_damage_tracks.append(tracks[index] if index in range(tracks.size()) else null)
		_submit_script = submit
		return
	if motion != Motion.SCRIPTED_PUSH:
		return
	var index := source_motion_parameters[1]
	if index >= 0 and index < tracks.size():
		_script_track = tracks[index]
		_submit_script = submit


## Remove this instance from active updates and release its presentation.
func retire() -> void:
	_retired = true
	_set_follow_visible(false)


## Update external motion and collision layer.
func hand_off_destruction() -> void:
	_external_motion = true
	_enable_collision(false)
	for node in get_children():
		if node is CollisionObject3D:
			node.collision_layer = 0


## Bind the messages.
func bind_messages(send_message: Callable) -> void:
	_send_message = send_message


## Return the arena state from the current state.
func arena_state() -> Array:
	return [transform, visible, _collision_enabled, _uv_offset]


## Apply the arena state.
func apply_arena_state(state: Array) -> void:
	transform = state[0]
	visible = bool(state[1])
	if bool(state[2]) != _collision_enabled:
		_enable_collision(bool(state[2]))
	if motion == Motion.UV_SCROLL and state[3] is Vector3 and state[3].is_finite():
		_uv_offset = state[3]
		_update_uv()


## Return the conveyor velocity from the current state.
func conveyor_velocity() -> Vector3:
	if motion != Motion.CONVEYOR or _retired or not _active or _belt_moving:
		return Vector3.ZERO
	return global_basis.z.normalized() * (source_motion_parameters[1] * 30.0 / 128.0)


## Apply the message for the selected mechanism. Message meanings depend on the motion
## implementation.
func receive(message: int, argument: int) -> void:
	if _retired:
		return
	if motion == Motion.FOLLOW:
		if city_mechanism and follow_flags & 2:
			return
		match message:
			6:
				if city_mechanism and _follow_parent != null:
					bind_follow(_follow_parent)
				_following = true
			7: _following = false
			17: _set_follow_visible(true)
			18: _set_follow_visible(false)
		return
	if motion == Motion.ROTATION:
		if message == 6:
			_multiplier = float(argument) if argument_sets_speed else 1.0
			_active = true
		elif message == 7:
			_active = false
		return
	if motion == Motion.GLASS:
		if message == 6:
			_break_glass()
		elif message == 44:
			_damage_glass(argument)
		return
	if motion == Motion.DAMAGEABLE:
		match message:
			6:
				if _damage_state in [DamageState.INTACT, DamageState.HIT_REACTION]:
					_set_damage_state(DamageState.BREAKING)
			17: _slide_enabled = true
			18: _slide_enabled = false
		return
	if motion == Motion.ROCKING:
		if message in [6, 7]:
			_active = message == 6
		return
	if motion == Motion.CONVEYOR:
		if message in [6, 7]:
			_active = message == 6
		return
	if motion == Motion.BUTTON:
		_receive_button(message)
		return
	if motion == Motion.UV_SCROLL:
		if message == 6:
			_scroll_speed = 1.0 if mechanism_flags & 2 else float(argument)
		elif message == 7:
			_scroll_speed = 0.0
		return
	if motion in [Motion.STEP_TURN, Motion.STEP_SLIDE, Motion.SCRIPTED_PUSH]:
		match message:
			6:
				if not _slide_enabled:
					return
				if motion in [Motion.STEP_TURN, Motion.STEP_SLIDE]:
					_step_goal = argument * _step_size()
				elif _script_phase == PushPhase.READY:
					_script_phase = PushPhase.PRESSING
					_script_selector = argument
					if _press_material != null:
						_press_material.albedo_texture = pressed_texture
			17: _slide_enabled = true
			18: _slide_enabled = false
		return
	match message:
		6: _slide_state = SlideState.OPENING
		7: _slide_state = SlideState.CLOSING
		3:
			if motion == Motion.HINGE or city_mechanism:
				_slide_state = SlideState.CLOSING
		13: _enable_collision(false)
		14: _enable_collision(true)
		17: _slide_enabled = true
		18: _slide_enabled = false
	if message in [3, 6, 7] and motion_sound.has_connections():
		motion_sound.emit(&"start")


## Advance the section mechanism for the supplied frame interval. Advance rotation and advance hinge.
func advance(delta: float) -> void:
	if carries_lift_passengers:
		previous_lift_pose = global_transform
	if _retired or _external_motion:
		return
	if motion == Motion.ROTATION:
		_advance_rotation(delta)
	elif motion == Motion.HINGE:
		_advance_hinge(delta)
	elif motion == Motion.FOLLOW:
		refresh_attachment()
	elif motion == Motion.SLIDE:
		_advance_slide(delta)
	elif motion in [Motion.STEP_TURN, Motion.STEP_SLIDE]:
		_advance_step_motion(delta)
	elif motion == Motion.SCRIPTED_PUSH:
		_advance_scripted_push(delta)
	elif motion == Motion.GLASS and _follow_parent != null:
		_apply_pose(Transform3D.IDENTITY)
	elif motion == Motion.DAMAGEABLE:
		_advance_damageable(delta)
	elif motion == Motion.ROCKING:
		_advance_rocking(delta)
	elif motion == Motion.BUTTON:
		_advance_button(delta)
	elif motion == Motion.CONVEYOR:
		var previous := global_transform
		_apply_pose(Transform3D.IDENTITY)
		_belt_moving = belt_requires_stationary_section and not previous.is_equal_approx(global_transform)
	elif motion == Motion.UV_SCROLL:
		_apply_pose(Transform3D.IDENTITY)
		var speed := Vector3(source_motion_parameters[1], source_motion_parameters[2], 0.0) / 256.0
		advance_texture_offset(speed * (_scroll_speed * delta * 30.0))
	elif motion == Motion.ROLLING:
		_advance_rolling()
	elif motion == Motion.CONTACT_SPRING:
		_advance_spring(delta * 30.0)


## Bind the texture motion.
func bind_texture_motion() -> void:
	var visual := get_node_or_null(NodePath(String(geometry_section).get_file())) as Node3D
	if visual != null and _uv_materials.is_empty():
		_bind_scrolling_materials(visual)


## Advance the texture offset.
func advance_texture_offset(offset: Vector3) -> void:
	if not offset.is_zero_approx():
		_uv_offset = (_uv_offset + offset).posmod(1.0)
		_update_uv()


## Bind the scrolling materials.
func _bind_scrolling_materials(visual: Node3D) -> void:
	var parts := visual.find_children("*", "MeshInstance3D", true, false)
	if visual is MeshInstance3D:
		parts.push_front(visual)
	for node in parts:
		var mesh := node as MeshInstance3D
		for i in mesh.get_surface_override_material_count():
			var original := mesh.get_active_material(i) as StandardMaterial3D
			if original == null:
				continue
			var material := original if original.resource_local_to_scene else original.duplicate() as StandardMaterial3D
			material.resource_local_to_scene = true
			_uv_materials[material] = original.uv1_offset
			mesh.set_surface_override_material(i, material)


## Update the UV.
func _update_uv() -> void:
	for material in _uv_materials:
		material.uv1_offset = _uv_materials[material] + _uv_offset


## Receive button. Update button pressed, button timer, and button toggle.
func _receive_button(message: int) -> void:
	match message:
		3, 7:
			_button_pressed = false
			_button_timer = -1
		17: _slide_enabled = true
		18: _slide_enabled = false
		5, 6, 10, 12, 44:
			if _button_pressed or not _slide_enabled:
				return
			if (message == 5 and not (mechanism_flags & 8)) \
					or (message in [10, 12] and not (mechanism_flags & 4)):
				return
			_button_pressed = true
			_button_timer = -1 if mechanism_flags & 1 else source_motion_parameters[2]
			var inverted := _button_toggle != bool(mechanism_flags & 2)
			if mechanism_flags & 16:
				_button_toggle = not _button_toggle
			if _send_message.is_valid():
				_send_message.call(7 if inverted else 6, source_motion_parameters[3])


## Advance the button. Update button clock, step phase, and button timer.
func _advance_button(delta: float) -> void:
	var units := delta * 30.0
	_button_clock += units
	var ticks := int(_button_clock)
	_button_clock -= ticks
	var goal := source_motion_parameters[1] / 128.0 if _button_pressed else 0.0
	var weight := 1.0 - pow(0.9, ticks) if world_space_button else 0.1 * units
	_step_phase = lerpf(_step_phase, goal, weight)
	_apply_pose(Transform3D(Basis.IDENTITY, Vector3.BACK * _step_phase))
	if _button_timer >= 0:
		_button_timer -= ticks
		if _button_timer < 0:
			_receive_button(3)


## Advance the rotation. Update speed and rotation phase.
func _advance_rotation(delta: float) -> void:
	var rate := deg_to_rad(degrees_per_second)
	var ramp := absf(rate) * delta * 0.5
	if _active:
		var goal := _multiplier * rate
		_speed = move_toward(_speed, goal, ramp) if ramps_up else goal
	else:
		_speed = move_toward(_speed, 0.0, ramp) if ramps_down else 0.0
	if is_zero_approx(_speed) and _follow_parent == null:
		return
	_rotation_phase += rotation_axes * (_speed * delta)
	_rotation_phase = Vector3(fmod(_rotation_phase.x, TAU), fmod(_rotation_phase.y, TAU),
		fmod(_rotation_phase.z, TAU))
	var rotation := Transform3D(Basis.from_euler(-_rotation_phase, EULER_ORDER_YXZ), Vector3.ZERO)
	if _follow_parent != null:
		global_transform = _follow_parent.global_transform * _follow_local * rotation
	else:
		transform = _baseline * rotation


## Move the section toward its open or closed endpoint and settle the state on arrival.
func _advance_slide(delta: float) -> void:
	if city_mechanism:
		_advance_slide_or_hinge(delta)
		return
	var previous := _slide_phase
	if _slide_enabled:
		var target := 0.0 if _slide_state in [SlideState.CLOSING, SlideState.CLOSED] else 1.0
		_slide_phase = move_toward(_slide_phase, target, delta / slide_duration) if slide_duration > 0.0 else target
		if _slide_phase == target:
			_slide_state = SlideState.CLOSED if target == 0.0 else SlideState.OPEN
	# A stationary or locked slide still travels with its moving support.
	if previous != _slide_phase or _follow_parent != null:
		var phase := _eased_phase(_slide_phase) if eased_slide else _slide_phase
		_apply_pose(Transform3D(Basis.IDENTITY, Vector3.RIGHT * (phase * slide_distance)))


## Advance the hinge. Update slide phase, slide state, and hinge timer.
func _advance_hinge(delta: float) -> void:
	if city_mechanism:
		_advance_slide_or_hinge(delta)
		return
	if _slide_enabled:
		var target := 0.0 if _slide_state in [SlideState.CLOSING, SlideState.CLOSED] else 1.0
		_slide_phase = move_toward(_slide_phase, target, delta / slide_duration) if slide_duration > 0.0 else target
		if _slide_phase == target and _slide_state in [SlideState.CLOSING, SlideState.OPENING]:
			_slide_state = SlideState.CLOSED if _slide_state == SlideState.CLOSING else SlideState.OPEN
			if _slide_state == SlideState.OPEN and not (hinge_flags & 1):
				_hinge_timer = float(hinge_close_delay)
	var phase := _eased_phase(_slide_phase) if hinge_flags & 8 else _slide_phase
	_apply_pose(Transform3D(Basis(Vector3.UP, -deg_to_rad(phase * hinge_angle_degrees)), Vector3.ZERO))
	if _hinge_timer >= 0.0:
		_hinge_timer -= delta * 30.0
		if _hinge_timer < 0.0:
			receive(3, 1)


## Return the result of [code](cos(phase * PI + PI) + 1.0) * 0.5[/code].
func _eased_phase(phase: float) -> float:
	return (cos(phase * PI + PI) + 1.0) * 0.5


## Advance the configured slide or hinge and process its automatic return delay.
func _advance_slide_or_hinge(delta: float) -> void:
	var arrived := false
	if _slide_enabled:
		var target := 0.0 if _slide_state in [SlideState.CLOSING, SlideState.CLOSED] else 1.0
		_slide_phase = move_toward(_slide_phase, target, delta / slide_duration) if slide_duration > 0.0 else target
		if _slide_phase == target and _slide_state in [SlideState.CLOSING, SlideState.OPENING]:
			_slide_state = SlideState.CLOSED if _slide_state == SlideState.CLOSING else SlideState.OPEN
			arrived = true
			if _slide_state == SlideState.OPEN and not mechanism_flags & 1:
				_hinge_timer = float(source_motion_parameters[3])
	var phase := _eased_phase(_slide_phase) if mechanism_flags & 8 else _slide_phase
	if motion == Motion.HINGE:
		_apply_pose(Transform3D(Basis(Vector3.UP, -deg_to_rad(phase * hinge_angle_degrees)), Vector3.ZERO))
	else:
		_apply_pose(Transform3D(Basis.IDENTITY, Vector3.RIGHT * (phase * slide_distance)))
	if arrived and motion_sound.has_connections():
		motion_sound.emit(&"arrival")
	if _hinge_timer >= 0.0:
		_hinge_timer -= delta * 30.0
		if _hinge_timer < 0.0:
			receive(3, 1)


## Step size.
func _step_size() -> float:
	var step := float(source_motion_parameters[2]) / 128.0
	return deg_to_rad(step) if motion == Motion.STEP_TURN else step


## Restore an authored mechanism that has already settled at its current goal.
func settle_at_goal() -> void:
	if motion in [Motion.STEP_TURN, Motion.STEP_SLIDE]:
		_step_phase = _step_goal
		_advance_step_motion(0.0)
	elif motion in [Motion.SLIDE, Motion.HINGE]:
		_slide_phase = 0.0 if _slide_state in [SlideState.CLOSING, SlideState.CLOSED] else 1.0
		if motion == Motion.HINGE:
			_advance_hinge(0.0)
		elif city_mechanism:
			_advance_slide_or_hinge(0.0)
		else:
			_apply_pose(Transform3D(Basis.IDENTITY, Vector3.RIGHT * (_slide_phase * slide_distance)))


## Advance the step motion.
func _advance_step_motion(delta: float) -> void:
	if _slide_enabled:
		var rate := float(source_motion_parameters[1]) / 128.0
		var difference := _step_goal - _step_phase
		if motion == Motion.STEP_TURN:
			var word := int((difference + PI) * 65536.0 / TAU) & 65535
			difference = word * (TAU / 65536.0) - PI
			rate = deg_to_rad(rate)
		var maximum := rate * delta * 30.0
		_step_phase += clampf(difference, -maximum, maximum)
	if motion == Motion.STEP_TURN:
		_apply_pose(Transform3D(Basis(Vector3.UP, -_step_phase), Vector3.ZERO))
	else:
		_apply_pose(Transform3D(Basis.IDENTITY, Vector3.BACK * _step_phase))


## Advance a press, dispatch the selected script and return or lock the mechanism.
func _advance_scripted_push(delta: float) -> void:
	_script_clock += delta * 30.0
	var ticks := int(_script_clock)
	_script_clock -= ticks
	if _script_phase in [PushPhase.PRESSING, PushPhase.RELEASING]:
		var target := float(source_motion_parameters[2]) / 128.0 if _script_phase == PushPhase.PRESSING else 0.0
		_step_phase = move_toward(_step_phase, target, 0.1 * delta * 30.0)
		if _step_phase == target:
			_script_phase = PushPhase.PLAYING_SCRIPT if _script_phase == PushPhase.PRESSING else PushPhase.READY
			_script_frame = 0
	elif _script_phase == PushPhase.PLAYING_SCRIPT:
		for tick in ticks:
			if _script_track == null or _script_frame > _script_track.last_frame:
				_script_phase = PushPhase.LOCKED if mechanism_flags & 1 else PushPhase.RELEASING
				if _press_material != null:
					_press_material.albedo_texture = _released_texture
				break
			for command in _script_track.commands:
				if command.frame == _script_frame and (command.selector == -1 or command.selector == _script_selector):
					_submit_script.call(command)
			_script_frame += 1
	_apply_pose(Transform3D(Basis.IDENTITY, Vector3.BACK * _step_phase))


## Run the current damage reaction track and switch to the appropriate terminal state.
func _advance_damageable(delta: float) -> void:
	_apply_pose(Transform3D.IDENTITY)
	_script_clock += delta * 30.0
	var ticks := int(_script_clock)
	_script_clock -= ticks
	for tick in ticks:
		if _damage_state not in [DamageState.HIT_REACTION, DamageState.BREAKING]:
			return
		var track := _damage_tracks[_damage_state - DamageState.HIT_REACTION]
		if track == null or _script_frame > track.last_frame:
			_damage_state = DamageState.INTACT if _damage_state == DamageState.HIT_REACTION else DamageState.BROKEN
			return
		for command in track.commands:
			if command.frame == _script_frame and command.selector in [-1, 0]:
				_submit_script.call(command)
		_script_frame += 1


## Set the damage state. Update damage state and script frame.
func _set_damage_state(state: DamageState) -> void:
	_damage_state = state
	_script_frame = 0
	if state == DamageState.BREAKING:
		_set_follow_visible(false)


## Advance the rocking. Update rocking angle and step phase.
func _advance_rocking(delta: float) -> void:
	var units := delta * 30.0
	var period := float(source_motion_parameters[2])
	if period <= 0.0:
		return
	_rocking_angle = fposmod(_rocking_angle + TAU * units / period, TAU)
	_step_phase += pow(0.1, units) * ((_step_goal if _active else 0.0) - _step_phase)
	var up := Vector3(sin(_rocking_angle) * _step_phase, 1.0, cos(_rocking_angle) * _step_phase).normalized()
	var right := up.cross(Vector3.BACK).normalized()
	_apply_pose(Transform3D(Basis(right, up, right.cross(up)), Vector3.ZERO))


## Apply the motion relative to the baseline transform of the editable section.
func _apply_pose(extra: Transform3D) -> void:
	if _follow_parent != null:
		var desired := _follow_parent.global_transform * _follow_local * extra
		if global_transform != desired:
			global_transform = desired
	else:
		var desired := _baseline * extra
		if transform != desired:
			transform = desired


## Handle contact with the player using the section mechanism’s own contact rules.
func receive_contact(_point: Vector3, normal: Vector3, _impulse: Vector3) -> void:
	if not _retired and contact_action.is_valid():
		contact_action.call()
	if not city_mechanism or _retired:
		return
	if motion == Motion.BUTTON:
		_receive_button(12 if normal.y > 0.6 else 10)
		return
	if motion == Motion.CONTACT_SPRING and normal.y > 0.6 and is_instance_valid(_contact_actor):
		var offset := to_local(_contact_actor.rescue_pose().origin).z
		_spring_speed -= offset * source_motion_parameters[3] / 1024.0 * _spring_delta
		return
	if mechanism_flags & 2:
		if motion in [Motion.HINGE, Motion.SLIDE] and _slide_state in [SlideState.CLOSING, SlideState.CLOSED]:
			receive(6, 0)
		elif motion == Motion.SCRIPTED_PUSH:
			receive(6, 0)


## Return whether a shot approaching with the supplied properties can target the current receiver.
func is_shot_target(_direction: Vector3, category: int, _surface_flags: int) -> bool:
	if _retired:
		return false
	if motion == Motion.DAMAGEABLE:
		return _slide_enabled and _damage_state in [DamageState.INTACT, DamageState.HIT_REACTION] and (not (mechanism_flags & 2) or category == 20)
	if not city_mechanism:
		return false
	match motion:
		Motion.BUTTON:
			return _slide_enabled and not _button_pressed and bool(mechanism_flags & 8)
		Motion.HINGE, Motion.SLIDE:
			return bool(mechanism_flags & 4) and (_slide_state == SlideState.CLOSED or (_slide_state == SlideState.OPEN and not mechanism_flags & 1))
		Motion.SCRIPTED_PUSH:
			return bool(mechanism_flags & 4) and _slide_enabled and _script_phase == PushPhase.READY
	return false


## Apply an incoming damage packet using the section mechanism’s own damage rules.
func receive_damage(packet: PortDamagePacket) -> void:
	if _retired:
		return
	if city_mechanism and motion == Motion.GLASS:
		_damage_glass(packet.amount, packet.position, packet.direction)
		return
	if not is_shot_target(packet.direction, packet.category, packet.surface_flags):
		return
	match motion:
		Motion.DAMAGEABLE:
			_section_health -= 20 if packet.category == 17 else packet.amount
			_set_damage_state(DamageState.BREAKING if _section_health < 1 else DamageState.HIT_REACTION)
		Motion.BUTTON: _receive_button(5)
		Motion.HINGE, Motion.SLIDE: receive(6 if _slide_state == SlideState.CLOSED else 7, 0)
		Motion.SCRIPTED_PUSH: receive(6, 0)


## Perform the damage glass step for the section mechanism.
func _damage_glass(amount: int, impact := Vector3.INF, direction := Vector3.ZERO) -> void:
	if amount > 0 and _glass_health > 0:
		_glass_health -= amount
		if _glass_health < 1:
			_break_glass(impact, direction)


## Break glass. Update name, bus, and stream.
func _break_glass(impact := Vector3.INF, direction := Vector3.ZERO) -> void:
	if _retired:
		return
	if is_instance_valid(_glass_pane) and _glass_shard_count > 0:
		var shards := GlassShards.new()
		shards.name = "GlassShards"
		get_parent().add_child(shards)
		shards.launch(_glass_pane, _glass_shard_count,
			impact if impact.is_finite() else global_position,
			direction if not direction.is_zero_approx() else global_basis.z)
	retire()
	if glass_sound == null or DisplayServer.get_name() == "headless":
		return
	var speaker := AudioStreamPlayer3D.new()
	speaker.bus = &"Effects"
	speaker.stream = glass_sound
	add_child(speaker)
	speaker.finished.connect(speaker.queue_free, CONNECT_ONE_SHOT)
	speaker.play()


## Set the follow visible.
func _set_follow_visible(enabled: bool) -> void:
	visible = enabled
	_enable_collision(enabled)


## Enable collision. Update collision enabled and collision layer.
func _enable_collision(enabled: bool) -> void:
	_collision_enabled = enabled
	for body in _saved_layers:
		body.collision_layer = _saved_layers[body] if enabled else 0
