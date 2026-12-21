extends "res://scripts/cinematics/cinematic_actor.gd"
## E6CA source phase, WPTS flight and skeletal 0048549B damage receivers.

## Reports the authored route chosen by the actor.
signal route_selected(selector: int)
## Requests sound from the owning scene.
signal sound_requested(cue: StringName, at: Vector3, final_defeat: bool)
## Requests breath from the owning scene.
signal breath_requested(mouth: Transform3D, double_mouth: bool)
## Requests fireball from the owning scene.
signal fireball_requested(mouth: Transform3D, target: Vector3)

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const Math := preload("res://scripts/combat/shot_math.gd")
const BASE_HEALTH := 14
const FLY := [0, 1, 2, 3]
const CLIMB := [4, 5, 6, 6]
const RETURN := [7, 8, 9, 10]
const RECEIVER := 16
const TERRAIN := 8

## Named operating modes of the Gwynth boss.
enum Mode {
	DORMANT, CIRCUIT, WINDUP, BREATH, DEPARTURE, CLIMBING, PURSUIT_ENTRY,
	PURSUIT, RETURNING, REJOIN, REACTION, DEFEATED, FIREBALL, WAITING,
}
## The clip names describe their use by this model. Values are the unchanged source indices.
enum Clip {
	CIRCUIT_FLIGHT = 0,
	TRAVEL_FLIGHT = 1,
	BREATH_WINDUP = 2,
	BREATH_END = 3,
	DEFEAT = 4,
	BREATH_ATTACK = 5,
	HIT_REACTION = 7,
	STAGE_HIT_REACTION = 8,
	REJOIN_CIRCUIT = 9,
	FIREBALL_ATTACK = 10,
}

const ANIMATIONS: Array[Clip] = [
	Clip.CIRCUIT_FLIGHT, Clip.CIRCUIT_FLIGHT, Clip.BREATH_WINDUP, Clip.BREATH_ATTACK,
	Clip.BREATH_END, Clip.TRAVEL_FLIGHT, Clip.TRAVEL_FLIGHT, Clip.TRAVEL_FLIGHT,
	Clip.TRAVEL_FLIGHT, Clip.REJOIN_CIRCUIT, Clip.HIT_REACTION, Clip.DEFEAT,
	Clip.FIREBALL_ATTACK, Clip.CIRCUIT_FLIGHT,
]
const DURATIONS := [-1, 60, 30, 180, 30, 30, 240, 600, 1800, -1, 30, 240, 60, -1]

var health := BASE_HEALTH
var stage := 0
var _player: PortCampaignPlayer
var _paths: Array[PackedVector3Array]
var _laps := 0
var _breath := 0
var _wanted_clip := Clip.CIRCUIT_FLIGHT
var _flying := Vector3.ZERO
var _steering := Vector3.ZERO
var _receivers_ready := false
var _random := Math.new()
var _particle_random := Math.new()

@onready var _body_receiver: Area3D = $BodyReceiver
@onready var _mouth_receiver: Area3D = $MouthReceiver


## Connect the Gwynth boss to the active player and the supplied paths. Return false when its
## required bindings cannot be resolved.
func configure(player: PortCampaignPlayer, paths: Array[PackedVector3Array]) -> bool:
	initialise()
	clips = Dialogue.read_object(model_data_path).get("clips", [])
	if model == null or skeleton == null or clips.size() <= 10 or paths.size() != 12 or skeleton.get_bone_count() < 7:
		return false
	for index in range(11):
		if clips[index]["samples"].is_empty():
			return false
	_player = player
	_paths = paths
	_random.seed = 1
	_particle_random.seed = 1
	sample_rate = 0.2
	_enter(Mode.DORMANT)
	return true


## Route an incoming message to the Gwynth boss.
func receive(message: int) -> void:
	if message == 38:
		route_selected.emit(stage + 6)
		return
	if message != 6:
		return
	if stage == 0:
		transform = source
		cursor = 0.0
		_laps = 0
		basis = Motion.facing(_paths[0][1] - _paths[0][0], Vector3.UP, basis)
		_enter(Mode.CIRCUIT)
	else:
		_enter(Mode.FIREBALL)


## Return whether a shot approaching with the supplied properties can target the current receiver.
func is_shot_target(_direction: Vector3, category: int, _surface_flags: int) -> bool:
	const ATTACKABLE := [
		Mode.CIRCUIT, Mode.WINDUP, Mode.BREATH, Mode.PURSUIT_ENTRY,
		Mode.PURSUIT, Mode.RETURNING, Mode.REJOIN,
	]
	return is_instance_valid(_player) and category != 10 and mode in ATTACKABLE and _range() < 90.0


## Apply an incoming damage packet using the Gwynth boss’s own damage rules.
func receive_damage(packet: PortDamagePacket) -> void:
	if not is_shot_target(packet.direction, packet.category, packet.surface_flags):
		return
	var exposed := mode == Mode.BREATH
	var reacts := mode in [Mode.CIRCUIT, Mode.WINDUP, Mode.BREATH]
	var amount := 4 if packet.category == 5 else 1
	if exposed:
		amount *= 4
	var before := health
	health -= amount
	if health < 1:
		if not exposed:
			health = 1
		elif stage == 3:
			_enter(Mode.DEFEATED)
			_sound(&"defeat", true)
		else:
			_enter(Mode.REACTION)
			route_selected.emit(stage * 2)
	elif before / BASE_HEALTH != health / BASE_HEALTH:
		if reacts:
			_enter(Mode.REACTION)
		else:
			_sound(&"hit")


## Run one simulation update for the Gwynth boss.
func tick() -> void:
	if mode == Mode.DORMANT:
		return
	if clip != int(_wanted_clip):
		var rate := 0.4 if mode in [Mode.REACTION, Mode.DEFEATED] else (0.5 if mode == Mode.FIREBALL else 0.2)
		switch_clip(int(_wanted_clip), rate, 10.0)
	var marker := advance_clip()
	var path: int = FLY[stage]
	if (marker & 3) and (mode in [Mode.CIRCUIT, Mode.WINDUP, Mode.BREATH, Mode.DEPARTURE, Mode.WAITING]):
		_sound(&"ground")
	if (marker & 1) and mode in [Mode.CLIMBING, Mode.PURSUIT_ENTRY, Mode.PURSUIT, Mode.RETURNING, Mode.REJOIN]:
		_sound(&"wings")
	_update_receivers()
	match mode:
		Mode.CIRCUIT:
			if _follow(path, path, 0.75, true):
				_laps += 1
				if _laps >= 2 and (_laps >= 5 or _range() > 110.0):
					_enter(Mode.PURSUIT_ENTRY)
		Mode.WINDUP, Mode.BREATH:
			if _follow(path, path, 0.75, true):
				_laps += 1
			if mode == Mode.BREATH and timer > 90:
				breath_requested.emit(_mouth_receiver.global_transform, false)
		Mode.DEPARTURE:
			if _follow(path, CLIMB[stage], 1.5, false):
				_enter(Mode.CLIMBING)
		Mode.CLIMBING:
			if stage < 3 and _follow(CLIMB[stage], FLY[stage + 1], 1.5, false):
				route_selected.emit(stage * 2 + 1)
				stage += 1
				health = BASE_HEALTH * (stage + 1)
				_laps = 0
				cursor = 0.0
				_enter(Mode.WAITING)
		Mode.PURSUIT_ENTRY:
			if _follow(RETURN[stage], RETURN[stage], 1.4, false):
				_enter(Mode.PURSUIT)
		Mode.PURSUIT:
			_steer_toward(_player_root() + Vector3.UP * 20.0)
			if _breath == 0 and _range() < 64.0:
				_breath = 64
				_sound(&"breath")
			elif _breath > 0:
				_breath -= 1
				if _breath > 0:
					breath_requested.emit(_mouth_receiver.global_transform, true)
		Mode.RETURNING:
			var target := _paths[path][0] + Vector3.UP * 10.0
			_steer_toward(target)
			if Motion.approximate_distance(global_position - target) < 26.0:
				if Motion.approximate_distance(_player_root() - target) < 80.0:
					_enter(Mode.REJOIN)
				elif timer < 0:
					timer = 600
		Mode.REJOIN:
			var start := _paths[path][0]
			global_position = global_position.move_toward(start, 0.6)
			if Motion.approximate_distance(global_position - start) < 0.01:
				cursor = 0.0
				_laps = 0
				if health < 0:
					health = 5
				_enter(Mode.CIRCUIT)
		Mode.FIREBALL:
			if marker & 1:
				fireball_requested.emit(_mouth_receiver.global_transform, _paths[FLY[stage - 1]][0])
				_sound(&"launch")
		Mode.WAITING:
			_follow(path, path, 0.75, true)
	if mode in [Mode.CIRCUIT, Mode.WINDUP, Mode.BREATH, Mode.WAITING]:
		sample_rate = 1.24 * Motion.approximate_distance(_flying)
	if timer >= 0:
		var expired := timer == 0
		timer -= 1
		if expired:
			_expired()
	_update_receivers()


## Perform the enter step for the Gwynth boss.
func _enter(next: int) -> void:
	mode = next
	timer = DURATIONS[next]
	_wanted_clip = ANIMATIONS[next]
	visible = next != Mode.DORMANT
	_apply_receiver_masks()
	match next:
		Mode.CIRCUIT: timer += _random.draw() % 120
		Mode.BREATH: _sound(&"breath")
		Mode.CLIMBING: _sound(&"climb")
		Mode.PURSUIT_ENTRY: _breath = 0
		Mode.REACTION:
			if health < 1:
				_wanted_clip = Clip.STAGE_HIT_REACTION
				_sound(&"defeat")
			else:
				_sound(&"hit")


## Perform the expired step for the Gwynth boss.
func _expired() -> void:
	match mode:
		Mode.CIRCUIT: _enter(Mode.CIRCUIT if _range() >= 70.0 else Mode.WINDUP)
		Mode.WINDUP: _enter(Mode.BREATH)
		Mode.BREATH, Mode.FIREBALL: _enter(Mode.CIRCUIT)
		Mode.DEPARTURE, Mode.CLIMBING: timer = 20
		Mode.PURSUIT: _enter(Mode.RETURNING)
		Mode.RETURNING: _enter(Mode.PURSUIT)
		Mode.REACTION: _enter(Mode.DEPARTURE if _wanted_clip == Clip.STAGE_HIT_REACTION else Mode.CIRCUIT)
		Mode.DEFEATED:
			if _player.health > 0:
				route_selected.emit(stage * 2)
				_enter(Mode.DORMANT)


## Apply the receiver masks.
func _apply_receiver_masks() -> void:
	var active := _receivers_ready and mode != Mode.DORMANT and mode != Mode.DEFEATED
	_body_receiver.collision_layer = RECEIVER if active and mode != Mode.BREATH else 0
	_mouth_receiver.collision_layer = RECEIVER if active and mode == Mode.BREATH else 0


## Update the receivers. Update global transform and receivers ready.
func _update_receivers() -> void:
	if skeleton == null:
		return
	_body_receiver.global_transform = _bone_pose(4)
	_mouth_receiver.global_transform = _bone_pose(6)
	if not _receivers_ready:
		_receivers_ready = true
		_apply_receiver_masks()


## Return the bone pose for the supplied arguments.
func _bone_pose(index: int) -> Transform3D:
	var bone := skeleton.get_bone_global_pose(index)
	return global_transform * Transform3D(bone.basis.orthonormalized(), bone.origin * model.scale.x)


## Return the range from the current state.
func _range() -> float:
	return Motion.approximate_distance(global_position - _player_root())


## Return the result of [code]_player.global_position + Vector3.UP * 0.5[/code].
func _player_root() -> Vector3:
	return _player.global_position + Vector3.UP * 0.5


## Play or forward an effect sound through the scene’s audio path.
func _sound(cue: StringName, final_defeat := false) -> void:
	sound_requested.emit(cue, global_position, final_defeat)


## Update this instance from its target or live parent transform.
func _follow(index: int, successor: int, speed: float, loop: bool) -> bool:
	var points := _paths[index]
	var before := Motion.sample(points, cursor)
	var next := Motion.advance(points, cursor, speed)
	var end := points[-1]
	var finished := next < cursor or (not loop and next > float(points.size() - 1))
	var lead := Motion.advance(points, cursor, 4.0)
	var at := Motion.sample(points, next)
	var look := Motion.sample(points, lead)
	if finished and index != successor:
		var following := _paths[successor]
		next = Motion.advance(following, 0.0, Motion.approximate_distance(at - (points[0] if loop else end)))
		at = Motion.sample(following, next)
	elif finished and not loop:
		next = float(points.size() - 1)
		at = end
	if not loop and (lead < cursor or lead > float(points.size() - 1)):
		if index == successor:
			look = before + global_basis.z
		else:
			var following := _paths[successor]
			look = Motion.sample(following, Motion.advance(following, 0.0, Motion.approximate_distance(look - end)))
	var direction := (look - before).normalized()
	if not direction.is_zero_approx():
		global_basis = Motion.facing(global_basis.z.move_toward(direction, 0.2), Vector3.UP, global_basis)
	_flying = at - global_position
	global_position = at
	cursor = next
	return finished


## Update steering and flying.
func _steer_toward(target: Vector3) -> void:
	var at := global_position
	var goal := target - at
	var distance := goal.length()
	goal = goal.normalized()
	var yaw := angle_difference(atan2(global_basis.z.x, global_basis.z.z), atan2(goal.x, goal.z))
	var desired := Vector3(global_basis.x.x * yaw / PI, goal.y * 0.25, global_basis.x.z * yaw / PI)
	var forward := _flying.normalized()
	var probe := minf(48.0, distance)
	if probe > 0.0 and not forward.is_zero_approx():
		var nearby := _terrain(at, at + forward * probe)
		if not nearby.is_empty():
			var influence := clampf((probe - Motion.approximate_distance(at - Vector3(nearby.position))) / probe, 0.0, 1.0)
			desired = desired.lerp(nearby.normal, influence)
	_steering = _steering.lerp(desired.normalized(), 0.13)
	var drive := (forward + _steering * 0.13).normalized()
	var speed := 1.0 + 0.5 * minf(1.0, Motion.approximate_distance(target - at) / 150.0)
	var next := _flying.move_toward(drive * speed, 0.035).normalized()
	var max_pitch := 0.70710677
	if absf(next.y) > max_pitch:
		var horizontal := Vector3(next.x, 0, next.z).normalized() * max_pitch
		next = Vector3(horizontal.x, signf(next.y) * max_pitch, horizontal.z)
	_flying = next * speed
	var span := _flying
	var end := at
	for _probe in range(6):
		var obstruction := _terrain(at, at + span)
		if obstruction.is_empty():
			end = at + span
			break
		end = obstruction.position
		if Motion.approximate_distance(end - at) <= 0.001:
			end = at
			break
		var normal: Vector3 = obstruction.normal
		span += normal * (0.001 - span.dot(normal))
	global_basis = Motion.facing(next, Vector3.UP, global_basis)
	global_position = end
	_flying += Vector3(_jitter(), _jitter(), _jitter())


## Return the terrain for the supplied arguments.
func _terrain(from: Vector3, to: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(from, to, TERRAIN)
	query.hit_back_faces = true
	return get_world_3d().direct_space_state.intersect_ray(query)


## Sample a random offset for the current effect.
func _jitter() -> float:
	return (_particle_random.draw() / 32768.0 - 1.0) * 0.001
