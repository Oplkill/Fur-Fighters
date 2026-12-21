extends "res://scripts/cinematics/cinematic_actor.gd"
## CFCD uses the authored waypoint chain, water movement and timed jump.

## Fifi’s locomotion, perch and waiting poses.
enum Clip { RUN = 0, SWIM = 1, PERCH = 2, LEAP = 3, IDLE = 4, IDLE_VARIANT = 5 }

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const WATER_CENTER := Vector3(0.03277367, 0.64541173, 0.04190799)
const GRAVITY := -0.05
const JUMP_AGE := 60
## Lifecycle states of the Fifi.
enum State { IDLE, CHASE, LEAP, PERCH, HIDDEN = 5 }

## Stable ID of the placement that controls this node.
@export var placement_id := &"apos_0009"
## Source height offset relative to its local origin.
@export var source_height_offset: float
@onready var _body: CharacterBody3D = $Body

var state := State.IDLE
var _world: PortAuthoredWorld
var _placement: PortPlacement
var _depth: Callable
var _waypoint: StringName
var _delay := 20
var _goal := Vector3.ZERO
var _smoothed := Vector3.ZERO
var _jump_start := Vector3.ZERO
var _jump_speed := Vector3.ZERO
var _jump_age := 0
var _seed := 1


## Connect the Fifi to the authored world and the supplied depth. Return false when its required
## bindings cannot be resolved.
func bind(world: PortAuthoredWorld, depth: Callable) -> bool:
	_world = world
	_depth = depth
	_placement = world._placements.get(placement_id)
	if _placement == null or _placement.actor_type != 0xcfcd:
		return false
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(model_data_path))
	if not data is Dictionary or data.get("clips", []).size() < 6:
		return false
	clips = data.clips
	source_id = placement_id
	actor_type = _placement.actor_type
	global_transform = _placement.global_transform
	global_position.y += source_height_offset
	initialise()
	if animation == null or skeleton == null:
		return false
	_waypoint = _placement.parent_id
	var id := _waypoint
	var visited: Dictionary[StringName, bool] = {}
	while not id.is_empty() and not visited.has(id):
		var waypoint: PortPlacement = world._placements.get(id)
		if waypoint == null or waypoint.actor_type != 0xdf05:
			return false
		visited[id] = true
		id = waypoint.parent_id
	_goal = global_position
	switch_clip(int(Clip.IDLE), 0.4, 10.0)
	if not world.bind_live_placement(placement_id, self):
		return false
	return true


## Route an incoming message to the Fifi.
func receive(message: int, argument: int) -> void:
	if message == 17:
		state = State.IDLE
		show()
	elif message == 18:
		state = State.HIDDEN
		hide()
	if message != 6:
		return
	match argument:
		0:
			state = State.IDLE
			_delay = 20
		1:
			if state != State.LEAP and _take_waypoint():
				state = State.LEAP
				_delay = JUMP_AGE
				_jump_age = 0
				_jump_start = global_position
				_jump_speed = (_goal - _jump_start) / JUMP_AGE
				_jump_speed.y -= 0.5 * GRAVITY * JUMP_AGE
				switch_clip(int(Clip.LEAP), 0.4, 10.0)
		2:
			state = State.CHASE
			_delay = 20
			switch_clip(int(Clip.RUN), 0.4, 10.0)
			_take_waypoint()
		3:
			state = State.PERCH
			_delay = 20
			switch_clip(int(Clip.PERCH), 0.4, 10.0)


## Advance the Fifi by the supplied simulation ticks.
func advance(ticks: int) -> void:
	for tick in ticks:
		if state in [State.IDLE, State.CHASE, State.LEAP, State.PERCH]:
			if state != State.CHASE:
				sample_rate = 0.4
			advance_clip()
		if state == State.CHASE:
			_run()
		elif state == State.LEAP:
			_jump_age += 1
			global_position = _jump_start + _jump_speed * _jump_age
			global_position.y += 0.5 * GRAVITY * _jump_age * _jump_age
		if _delay == 0:
			_on_delay()
		if _delay >= 0:
			_delay -= 1
	_placement.global_transform = global_transform


## Respond to the delay event.
func _on_delay() -> void:
	match state:
		State.IDLE:
			_seed = (_seed * 214013 + 2531011) & 0xffffffff
			switch_clip(int(Clip.IDLE_VARIANT if (_seed >> 16) & 1 else Clip.IDLE), 0.4, 10.0)
			_delay = 60
		State.CHASE:
			if Motion.approximate_distance(global_position - _goal) < 4.0 and not _take_waypoint():
				state = State.IDLE
				switch_clip(int(Clip.RUN), 0.4, 10.0)
			_delay = 20
		State.LEAP:
			state = State.IDLE
			switch_clip(int(Clip.IDLE), 0.4, 10.0)
			_delay = 20


## Test the take waypoint condition for the supplied state.
func _take_waypoint() -> bool:
	if _waypoint.is_empty():
		return false
	_goal = _world.placement_node(_waypoint).global_position
	_waypoint = _world._placements[_waypoint].parent_id
	return true


## Advance the Fifi through the current update.
func _run() -> void:
	var origin := global_position
	var wet: bool = _depth.call(global_transform * WATER_CENTER) > 0.0
	_smoothed = _smoothed.lerp(_goal, 0.125)
	var intent := _smoothed - origin
	var desired := _limited(intent if wet else intent.slide(Vector3.UP), 0.3 if wet else 0.4)
	var change := desired - velocity
	var acceleration := _limited(change if wet else change.slide(Vector3.UP), 0.06)
	velocity.x = velocity.x * 0.95 + acceleration.x
	velocity.z = velocity.z * 0.95 + acceleration.z
	velocity.y = velocity.y * 0.95 + acceleration.y if wet else velocity.y + GRAVITY
	if intent.x * intent.x + intent.z * intent.z >= 0.0625:
		var yaw := atan2(global_basis.z.x, global_basis.z.z)
		var target := atan2(intent.x, intent.z)
		yaw += clampf(wrapf(target - yaw, -PI, PI), -0.35, 0.35)
		global_basis = Motion.facing(Vector3(sin(yaw), 0.0, cos(yaw)), Vector3.UP, global_basis)

	_body.global_transform = global_transform
	var remaining := velocity
	for sweep in 2:
		var hit := _body.move_and_collide(remaining)
		if hit == null:
			break
		remaining = hit.get_remainder().slide(hit.get_normal())
	global_position = _body.global_position
	velocity = global_position - origin
	var rate := 3.0 * Motion.approximate_distance(velocity)
	var walking_clip := int(Clip.SWIM if wet else Clip.RUN)
	if clip != walking_clip:
		switch_clip(walking_clip, rate, 10.0)
	sample_rate = rate


## Return the limited for the supplied arguments.
func _limited(vector: Vector3, limit: float) -> Vector3:
	var length := Motion.approximate_distance(vector)
	return vector * (minf(limit, length) / length) if length > 0.000001 else Vector3.ZERO
