extends Node3D
## The source court uses SCPT for entry, result, retries and the dime reward.

const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const LAUNCHER := &"apos_0383"
const YAW := &"apos_0385"
const PITCH := &"apos_0386"
const INPUT_OWNER := &"apos_0387"
const INPUT_SCRIPT := &"apos_0388"
const ATTEMPTS := &"apos_0441"
const SCORE := &"apos_0442"
const REPLY := &"apos_0445"
const COURT_CAMERAS := [&"apos_0389", &"apos_0453"]
const CAMERA_RELEASE := Transform3D(Basis(Vector3.UP, PI), Vector3.ZERO)

## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool)

@onready var ball: CharacterBody3D = $Ball

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _water_depth: Callable
var _actors: Dictionary[StringName, PortPlacement] = {}
var _pivot_sources: Dictionary[StringName, Transform3D] = {}
var _pivot_sections: Dictionary[StringName, Node3D] = {}
var _pivot_surfaces: Dictionary[StringName, Node3D] = {}
var _pivot_phase := Vector2.ZERO
var _aiming := Vector2i.ONE
var _aim_delta := Vector2.ZERO
var _mouse := Vector2.ZERO
var _clock := 0.0

var _enabled := false
var _input_owned := false
var _charge_armed := false
var _cancel_armed := false
var _charge := 0
var _ready_units := 0
var _flight_left := 0
var _velocity := Vector3.ZERO
var _spin := Vector3.ZERO
var _scored := false
var _stationary := false
var _counter: Dictionary[StringName, int] = {}
var _counter_enabled: Dictionary[StringName, bool] = {}
var _camera: StringName

var _speech := Dialogue.new()
var _speech_owner: StringName
var _speech_sender: StringName
var _hud: Label
var _power: ProgressBar


## Connect the basketball to the editable geometry, the active player, and the authored world. Return
## false when its required bindings cannot be resolved.
func bind(geometry: Node3D, player: PortCampaignPlayer, world: PortAuthoredWorld, water_depth: Callable) -> bool:
	_world = world
	_player = player
	_water_depth = water_depth
	for id: StringName in [LAUNCHER, &"apos_0384", YAW, PITCH, INPUT_OWNER, INPUT_SCRIPT, ATTEMPTS, SCORE, REPLY,
			&"apos_0438", &"apos_0439", &"apos_0440", &"apos_0443", &"apos_0444",
			&"apos_0454", &"apos_0455"] + COURT_CAMERAS:
		var source := world.placement_node(id) as PortPlacement
		if source == null:
			return false
		_actors[id] = source
	for id: StringName in [YAW, PITCH]:
		var actor := _actors[id]
		var path := "dynamic_%04d" % actor.parameters[0]
		var section := geometry.get_node_or_null(path) as Node3D
		if section == null:
			return false
		_pivot_sources[id] = actor.global_transform
		_pivot_sections[id] = section
		_pivot_surfaces[id] = get_node_or_null("YawBallSurface" if id == YAW else "PitchBallSurface") as Node3D
	_pivot_sources[&"visual_yaw"] = _actors[YAW].global_transform.affine_inverse() * _pivot_sections[YAW].global_transform
	_pivot_sources[&"visual_pitch"] = _actors[PITCH].global_transform.affine_inverse() * _pivot_sections[PITCH].global_transform
	for id: StringName in COURT_CAMERAS:
		_pivot_sources[id] = _actors[PITCH].global_transform.affine_inverse() * _actors[id].global_transform
	var subtitle := _make_overlay()
	var audio := AudioStreamPlayer.new()
	audio.bus = &"Effects"
	add_child(audio)
	if not _speech.configure(TranslationServer.get_locale(), subtitle, audio, "newyk_l2",
			"res://scenes/cinematics/homew_cs_media.json", PackedInt32Array([8, 9]), true, true):
		push_error(_speech.fault)
		return false
	_speech.extra_skip_action = &"jump"
	world.bind_recipient(receive)
	return true


## Route an incoming message to the basketball. Return whether this receiver handled it.
func receive(id: StringName, message: int, argument: int) -> bool:
	match id:
		LAUNCHER:
			if message == 17:
				_enabled = true
				_ready_units = 30
			elif message in [7, 18]:
				_enabled = false
				_flight_left = 0
				_charge = 0
				ball.hide()
		INPUT_OWNER:
			if message == 6 and not _input_owned:
				_input_owned = true
				_charge_armed = false
				_cancel_armed = false
			elif message == 7:
				_input_owned = false
				_mouse = Vector2.ZERO
		ATTEMPTS, SCORE:
			_update_counter(id, message, argument)
		YAW, PITCH:
			var axis := 0 if id == YAW else 1
			if message == 6:
				_aiming[axis] = 1
				_aim_delta[axis] = float(argument) / 128.0
			elif message == 7:
				_aiming[axis] = 0
		&"apos_0389", &"apos_0453":
			if message == 6:
				_camera = id
				_apply_camera()
				camera_changed.emit(true)
			elif message == 7 and id == _camera:
				_camera = &""
				_player.clear_authored_camera()
				camera_changed.emit(false)
		&"apos_0454", &"apos_0455":
			if message == 6:
				_player.place_after_dig(_actors[id].global_transform)
		&"apos_0438", &"apos_0439":
			if message == 6:
				_start_dialogue(id)
			elif message == 7 and id == _speech_owner:
				_finish_dialogue()
		_:
			return false
	return true


## Handle input events used by the basketball.
func _input(event: InputEvent) -> void:
	if _input_owned and event is InputEventMouseMotion:
		_mouse += event.relative


## Advance the basketball for the supplied frame interval.
func advance(delta: float) -> void:
	_clock += delta * 30.0
	var ticks := floori(_clock + 0.0000001)
	_clock -= ticks
	if ticks == 0:
		return
	var charge_down := Input.is_action_pressed(&"jump")
	var cancel_down := Input.is_action_pressed(&"port_leave_activity")
	for tick in ticks:
		if _speech.active:
			_speech.step()
		elif not _speech_sender.is_empty():
			_finish_dialogue()
		_control(charge_down, cancel_down, ticks)
		_apply_pivots()
		if _enabled:
			_step_ball(charge_down)
	_mouse = Vector2.ZERO
	_apply_camera()
	_update_hud()


## Update charge armed and cancel armed.
func _control(charge_down: bool, cancel_down: bool, ticks: int) -> void:
	if not _input_owned:
		return
	_charge_armed = _charge_armed or not charge_down
	_cancel_armed = _cancel_armed or not cancel_down
	receive(YAW, 6, int(_mouse.x * 0.5 / ticks))
	receive(PITCH, 6, int(-_mouse.y * 0.5 / ticks))
	if _charge_armed and charge_down:
		_world._receive(INPUT_SCRIPT, 7, 1)
	if _cancel_armed and cancel_down:
		_world._receive(INPUT_SCRIPT, 6, 1)


## Apply the pivots.
func _apply_pivots() -> void:
	for id: StringName in [YAW, PITCH]:
		var index := 0 if id == YAW else 1
		var params := _actors[id].parameters
		var step := _aim_delta[index] if _aiming[index] else -_pivot_phase[index] * 0.5
		_pivot_phase[index] = clampf(_pivot_phase[index] + step * deg_to_rad(params[3] / 128.0),
			deg_to_rad(params[1] / 128.0), deg_to_rad(params[2] / 128.0))
		var base := _pivot_sources[id]
		if id == PITCH:
			base = _actors[YAW].global_transform * _pivot_sources[YAW].affine_inverse() * base
		var live := base * Transform3D(Basis(Vector3.UP, -_pivot_phase[index]), Vector3.ZERO)
		_actors[id].global_transform = live
		var visual_id := &"visual_yaw" if id == YAW else &"visual_pitch"
		_pivot_sections[id].global_transform = live * _pivot_sources[visual_id]
		var surface := _pivot_surfaces[id]
		if is_instance_valid(surface):
			surface.global_transform = live * _pivot_sources[id].affine_inverse()


## Update the active camera from the current authored pose.
func _apply_camera() -> void:
	if _camera.is_empty():
		return
	var pose := _actors[_camera].global_transform
	if _camera == &"apos_0389":
		pose = _actors[PITCH].global_transform * _pivot_sources[_camera]
	_player.set_authored_camera(pose * CAMERA_RELEASE)


## Step ball. Update flight left, ready units, and global transform.
func _step_ball(charge_down: bool) -> void:
	var muzzle := _actors[PITCH].global_transform
	if _flight_left > 0:
		var before := ball.global_position
		_flight_left -= 1
		if _flight_left == 0:
			_world._receive(REPLY, 6 if _scored else 7, 0)
			_ready_units = 30
		else:
			_integrate_ball()
			_cross_hoop(before, ball.global_position)
		return
	if _ready_units > 0:
		ball.global_transform = muzzle.translated_local(Vector3.RIGHT * (_ready_units / 30.0))
		ball.show()
		_ready_units -= 1
		return
	ball.global_transform = muzzle
	if charge_down and _charge_armed:
		_charge = mini(128, _charge + 2)
	elif _charge > 0:
		var p := _actors[LAUNCHER].parameters
		var speed := p[2] / 128.0
		_velocity = muzzle.basis.z * (speed * 0.75 + speed * _charge / 512.0)
		_spin = Vector3.ZERO
		_flight_left = p[1]
		_charge = 0
		_scored = false
		_stationary = false


## Update velocity, spin, and basis.
func _integrate_ball() -> void:
	if _stationary:
		return
	var gravity := -0.06
	if _water_depth.is_valid() and float(_water_depth.call(ball.global_position)) >= -0.3:
		gravity = 0.0
		_velocity = Vector3(_velocity.x * 0.94, 0.1, _velocity.z * 0.94)
		_spin *= 0.94
	if not _spin.is_zero_approx():
		ball.basis = Basis.from_euler(_spin) * ball.basis
	var support := ball.move_and_collide(Vector3.DOWN * 0.031, true, 0.0001)
	if support != null and _velocity.y < 0.05:
		var normal := support.get_normal()
		_velocity.y = -support.get_travel().length() + 0.001
		var tangent := _velocity.slide(normal)
		_spin = tangent.cross(normal)
		var along := Vector3(0.0, gravity, 0.0).slide(normal)
		_velocity = tangent * 0.9 + normal * _velocity.dot(normal) + along
		if _velocity.length() < 0.01 and along.length() < 0.01:
			_stationary = true
			return
	else:
		_velocity.y += gravity
	for pass_index in 5:
		var collision := ball.move_and_collide(_velocity, true, 0.0001)
		if collision == null:
			ball.global_position += _velocity
			break
		var normal := collision.get_normal()
		_spin = _velocity.slide(normal).cross(normal)
		_velocity = _velocity.bounce(normal)
		if collision.get_travel().length_squared() > 0.0:
			var rate := _velocity.dot(normal)
			_velocity = _velocity * 0.9 + normal * rate * (0.6 - 0.9)
			rate = _velocity.dot(normal)
			if rate > 0.0 and rate < 0.1:
				_velocity -= normal * rate * 0.5


## Perform the cross hoop step for the basketball.
func _cross_hoop(before: Vector3, after: Vector3) -> void:
	var goal := _actors[LAUNCHER].global_position
	if _scored or before.y <= goal.y or after.y >= goal.y:
		return
	var point := before.lerp(after, (before.y - goal.y) / (before.y - after.y))
	if point.distance_to(goal) < _actors[LAUNCHER].parameters[3] / 128.0:
		_scored = true


## Update the counter.
func _update_counter(id: StringName, message: int, argument: int) -> void:
	var actor := _actors[id]
	if message == 17:
		_counter[id] = actor.parameters[0]
		_counter_enabled[id] = true
	elif message == 18:
		_counter_enabled[id] = false
	elif message == 6 and _counter_enabled.get(id, false):
		_counter[id] = maxi(0, int(_counter[id]) - argument)
		if int(_counter[id]) == 0:
			_counter_enabled[id] = false
			_world._receive(actor.parent_id, 6, 0)


## Return whether the active challenge can accept a debug completion request.
func can_debug_win() -> bool:
	return _input_owned and _enabled and _counter_enabled.get(SCORE, false) \
		and _counter_enabled.get(ATTEMPTS, false) and _counter.get(SCORE, 0) > 0 \
		and _counter.get(ATTEMPTS, 0) > 0


## Request challenge completion through the debug action when the challenge can accept it.
func debug_win() -> void:
	if can_debug_win():
		_counter[SCORE] = 1
		_update_counter(SCORE, 6, 1)


## Start the dialogue. Update speech owner and speech sender.
func _start_dialogue(id: StringName) -> void:
	if _speech.active:
		_finish_dialogue()
	var actor := _actors[id]
	_speech_owner = id
	_speech_sender = &"apos_0440" if id == &"apos_0438" else &"apos_0443"
	_world._receive(_speech_sender, 37, 0)
	_speech.start(actor.parameters[0], actor.parameters[2], _player.character_index)


## Finish dialogue. Update speech sender and speech owner.
func _finish_dialogue() -> void:
	_speech.cancel()
	if not _speech_sender.is_empty():
		_world._receive(_speech_sender, 38, 0)
	_speech_sender = &""
	_speech_owner = &""


## Make overlay. Update layer, offset top, and offset bottom.
func _make_overlay() -> Label:
	var canvas := CanvasLayer.new()
	canvas.layer = 3
	add_child(canvas)
	var subtitle := Label.new()
	subtitle.add_theme_font_size_override("font_size", 22)
	subtitle.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	subtitle.offset_top = -110
	subtitle.offset_bottom = -30
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	subtitle.hide()
	canvas.add_child(subtitle)
	_hud = Label.new()
	_hud.position = Vector2(24.0, 94.0)
	_hud.hide()
	canvas.add_child(_hud)
	_power = ProgressBar.new()
	_power.position = Vector2(24.0, 123.0)
	_power.size = Vector2(240.0, 22.0)
	_power.max_value = 128.0
	_power.show_percentage = false
	_power.hide()
	canvas.add_child(_power)
	return subtitle


## Update the HUD. Update visible, text, and value.
func _update_hud() -> void:
	_hud.visible = _enabled
	_power.visible = _enabled
	if _enabled:
		var total := _actors[SCORE].parameters[0]
		_hud.text = tr(&"PORT_HOOPS_SCORE").format({"count": total - int(_counter.get(SCORE, total)),
			"total": total, "attempts": int(_counter.get(ATTEMPTS, _actors[ATTEMPTS].parameters[0]))}) \
			+ "  ·  " + tr(&"PORT_HOOPS_CONTROLS")
		_power.value = _charge


## Release resources and restore state when the basketball leaves the scene tree.
func _exit_tree() -> void:
	if _hud != null:
		_speech.cancel()
