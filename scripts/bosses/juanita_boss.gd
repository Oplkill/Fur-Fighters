extends "res://scripts/cinematics/cinematic_actor.gd"
## C749 six-hit aquatic phase, WPTS transformation and exposed 300 HP phase.

## Reports the authored route chosen by the actor.
signal route_selected(selector: int)
## Requests sound from the owning scene.
signal sound_requested(index: int, position: Vector3, long_range: bool)
## Requests fish from the owning scene.
signal fish_requested(origin: Vector3, velocity: Vector3, initial_sample: float, surface: bool)
## Supplies the health value and visibility requested by the boss HUD.
signal health_presentation(health: int, visible: bool)

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const Math := preload("res://scripts/combat/shot_math.gd")
const BONES := [6, 1, 39, 40, 41, 42]
const TERRAIN := 8
const SPRAY_SIGHT := 128
const CHASE_WALLS := 256

## Lifecycle states of the Juanita boss.
enum State { HIDDEN, CHASE, CHASE_SPRAY, AQUATIC, LOOP_SPRAY, RISE, EXPOSED, TOP_SPRAY, HIT, DYING }

## The clip names describe their use by this model. Values are the unchanged source indices.
enum Clip {
	EXPOSED_IDLE = 0,
	AQUATIC_SWIM = 1,
	EXPOSED_HIT = 2,
	TOP_SPRAY = 3,
	AQUATIC_HIT = 4,
	RISE = 5,
	DEFEAT = 6,
}

var health := 6
var _wanted_clip := Clip.AQUATIC_SWIM
var _age := 0
var _laps := 0
var _hit_lock := 0
var _chase_return := 0
var _fish_count := 0
var _drift := Vector3.BACK
var _steer := Vector3.ZERO
var _contacts: Array[Transform3D] = []
var _mouth: Transform3D
var _player: PortCampaignPlayer
var _paths: Array[PackedVector3Array]
var _player_bounds: Array
var _random := Math.new()
var _pose_ready := false

@onready var _receiver: Area3D = $Receiver


## Connect the Juanita boss to the active player, the supplied paths, and the supplied bounds. Return
## false when its required bindings cannot be resolved.
func configure(player: PortCampaignPlayer, paths: Array[PackedVector3Array], bounds: Array) -> bool:
	initialise()
	clips = Dialogue.read_object(model_data_path).get("clips", [])
	if model == null or skeleton == null or clips.size() != 7 or paths.size() != 6 or skeleton.get_bone_count() <= 42:
		return false
	_player = player
	_paths = paths
	_player_bounds = bounds
	_random.seed = 1
	timer = 10
	_contacts.resize(BONES.size())
	switch_clip(int(Clip.AQUATIC_SWIM), 0.2, 10.0)
	_set_exposed(false)
	hide()
	return true


## Route an incoming message to the Juanita boss.
func receive(message: int) -> void:
	if message != 6:
		return
	global_transform = Transform3D(Basis.IDENTITY, get_parent_node_3d().to_global(source.origin))
	mode = State.CHASE
	_wanted_clip = Clip.AQUATIC_SWIM
	_age = 0
	_laps = 0
	_chase_return = 0
	cursor = 0.0
	_drift = Vector3.BACK
	show()
	_notify(0)


## Return whether the Juanita boss accepts aquatic hit.
func _accepts_aquatic_hit(category: int) -> bool:
	return mode == State.AQUATIC and _hit_lock == 0 and category == 5 and health > 0


## Return whether a shot approaching with the supplied properties can target the current receiver.
func is_shot_target(_direction: Vector3, category: int, _surface_flags: int) -> bool:
	return mode == State.EXPOSED or _accepts_aquatic_hit(category)


## Apply an incoming damage packet using the Juanita boss’s own damage rules.
func receive_damage(packet: PortDamagePacket) -> void:
	if _accepts_aquatic_hit(packet.category):
		_cue(8)
		health -= 1
		_fish_count += 1
		mode = State.HIT
		_wanted_clip = Clip.AQUATIC_HIT
		timer = 120
	elif mode == State.EXPOSED:
		health -= packet.amount
		if health < 1:
			_cue(11)
			mode = State.DYING
			_wanted_clip = Clip.DEFEAT
			timer = 120
			_set_exposed(false)
		else:
			if _wanted_clip != Clip.EXPOSED_HIT:
				_cue(3)
			_wanted_clip = Clip.EXPOSED_HIT
			timer = 20
			_set_exposed(true)


## Run one simulation update for the Juanita boss.
func tick(controller_pose: Transform3D) -> void:
	if mode == State.HIDDEN:
		global_position = controller_pose.origin
		return
	_age += 1
	_update_pose()
	match mode:
		State.CHASE:
			_update_chase()
		State.CHASE_SPRAY:
			_chase(_target())
			if _age & 1:
				_spray()
		State.AQUATIC, State.LOOP_SPRAY, State.RISE, State.EXPOSED, State.TOP_SPRAY:
			if mode == State.AQUATIC and _hit_lock > 0:
				_hit_lock -= 1
			_follow()
			if (mode == State.LOOP_SPRAY and (_age & 1)) or (mode == State.TOP_SPRAY and timer < 10 and (timer & 1)):
				_spray()
			if mode in [State.AQUATIC, State.LOOP_SPRAY, State.EXPOSED, State.TOP_SPRAY]:
				_spawn_fish()
	_check_contacts()
	if timer >= 0:
		var expired := timer == 0
		timer -= 1
		if expired:
			_expire()


## Compute and apply the pose for the current simulation state.
func _update_pose() -> void:
	if clip != int(_wanted_clip):
		var rate := 0.5 if mode == State.HIT else (0.25 if mode == State.DYING else 0.2)
		switch_clip(int(_wanted_clip), rate, 10.0)
	var mask := advance_clip()
	if mode == State.DYING and mask & 1:
		_cue(18, true)
	for i in BONES.size():
		_contacts[i] = _bone(BONES[i])
	_mouth = _bone(7)
	_pose_ready = true
	_receiver.collision_layer = 16


## Return the bone for the supplied arguments.
func _bone(index: int) -> Transform3D:
	var pose := skeleton.get_bone_global_pose(index)
	return global_transform * Transform3D(pose.basis.orthonormalized(), pose.origin * 1.4)


## Update the chase. Update chase return and laps.
func _update_chase() -> void:
	if _age > 450 and _chase_return == 0:
		_chase_return = 1
	var origin := _paths[0][0]
	if _chase_return < 2:
		_chase(origin if _chase_return == 1 else _target())
		if _chase_return == 1 and _distance(origin, global_position) < 6.0:
			_chase_return = 2
	else:
		var distance := origin.distance_to(global_position)
		global_position = global_position.move_toward(origin, 0.5)
		if distance < 0.01:
			_notify(1)
			mode = State.AQUATIC
			_laps = 0
			cursor = 0.0


## Update steer and drift.
func _chase(target: Vector3) -> void:
	var at := global_position
	var want := target - at
	var probe := minf(24.0, want.length())
	want = want.normalized()
	var heading := _drift.normalized()
	if probe > 0.0 and not heading.is_zero_approx():
		var wall := _trace(at, at + heading * probe, CHASE_WALLS)
		if not wall.is_empty():
			var bias := clampf((probe - _distance(at, wall.position)) / probe, 0.0, 1.0)
			want = want.lerp(wall.normal, bias)
	_steer = _steer.lerp(want.normalized(), 0.1)
	var desired := (heading + _steer * 0.1).normalized() * 0.25
	_drift = _drift.move_toward(desired, 0.006).normalized() * 0.25
	var span := _drift
	var to := at
	for retry in 6:
		var wall := _trace(at, at + span, CHASE_WALLS)
		if wall.is_empty():
			to = at + span
			break
		to = wall.position
		if _distance(to, at) <= 0.001:
			to = at
			break
		var normal: Vector3 = wall.normal
		span += normal * (0.001 - span.dot(normal))
	_face(_drift, 2.0)
	global_position = to


## Update this instance from its target or live parent transform.
func _follow() -> void:
	var index := 3 if mode == State.RISE else (2 if mode in [State.EXPOSED, State.TOP_SPRAY] else 0)
	var points := _paths[index]
	var next := Motion.advance(points, cursor, 1.0 if mode == State.RISE else 0.5)
	var from := Motion.sample(points, cursor)
	var at := Motion.sample(points, next)
	var look := Motion.sample(points, Motion.advance(points, cursor, 4.0))
	var wrapped := next < cursor
	var successor := index
	if mode == State.RISE and (wrapped or next > float(points.size() - 1)):
		mode = State.EXPOSED
		_wanted_clip = Clip.EXPOSED_IDLE
		_laps = 0
		successor = 2
		_set_exposed(true)
		_notify(3)
	elif mode == State.AQUATIC and wrapped:
		if health == 0:
			mode = State.RISE
			_wanted_clip = Clip.RISE
			health = 300
			_laps = 0
			successor = 3
			_notify(2)
		elif _laps > 2:
			mode = State.CHASE
			_age = 0
			_chase_return = 0
			_laps = 0
			_notify(0)
		_laps += 1
	if successor != index:
		var destination := _paths[successor]
		var distance := _distance(at, points[-1] if index == 3 else points[0])
		next = Motion.advance(destination, 0.0, distance)
		at = Motion.sample(destination, next)
		look = Motion.sample(destination, Motion.advance(destination, next, 4.0))
	_drift = at - global_position
	_face(look - from, 0.2)
	global_position = at
	cursor = next


## Orient the actor toward the supplied direction.
func _face(direction: Vector3, amount: float) -> void:
	if not direction.is_zero_approx():
		global_basis = Motion.facing(global_basis.z.move_toward(direction.normalized(), amount), Vector3.UP, global_basis)


## Return whether the Juanita boss can spray.
func _can_spray() -> bool:
	var from := _contacts[0].origin
	var direction := (_target() - from).normalized()
	return direction.dot(_contacts[0].basis.z) > 0.70710677 and _trace(from, _target(), SPRAY_SIGHT).is_empty()


## Perform the spray step for the Juanita boss.
func _spray() -> void:
	if not _pose_ready or _player.health <= 0:
		return
	var forward := _mouth.basis.z
	var origin := _mouth.origin - forward * 8.0
	var delta := _target() - origin
	var along := forward.dot(delta)
	var side := (delta - forward * along).length()
	var bounds: Array = _player_bounds[_player.character_index]
	var radius := 0.5 * maxf(bounds[1] - bounds[0], bounds[5] - bounds[4])
	if along >= 0.0 and along <= 32.0 and maxf(0.0, side - radius) <= 12.0 * along / 32.0:
		if _trace(origin, player_center(), TERRAIN).is_empty():
			_hurt_player(1, 2, _target(), forward)


## Check contacts.
func _check_contacts() -> void:
	if _player.health <= 0 or _distance(global_position, _target()) >= 35.0:
		return
	var bounds: Array = _player_bounds[_player.character_index]
	var radius := 0.5 * maxf(bounds[1] - bounds[0], bounds[5] - bounds[4])
	for pose in _contacts:
		var p := pose.affine_inverse() * player_center()
		if absf(p.x) <= 3.0 + radius and p.y >= -radius and p.y <= 4.0 + radius and absf(p.z) <= 3.0 + radius:
			_hurt_player(1, 9, _target(), Vector3.UP)


## Spawn a fish.
func _spawn_fish() -> void:
	var period := _age % 250
	var slot := period / 15
	if period % 15 != 0 or slot >= _fish_count or (slot > 0 and not _player.is_swimming()):
		return
	_cue(6)
	var angle := _unit() * TAU
	var motion := Vector3(0.75 * sin(angle), 1.0 + _unit(), 0.75 * cos(angle))
	fish_requested.emit(global_position + Vector3.UP, motion, _unit(), mode == State.EXPOSED)


## Update wanted clip, laps, and hit lock.
func _expire() -> void:
	match mode:
		State.CHASE:
			timer = 30
			if _age < 450 and _can_spray():
				_start_spray(State.CHASE_SPRAY, 10)
		State.CHASE_SPRAY:
			mode = State.CHASE
			timer = 30
		State.AQUATIC:
			timer = 30
			if _can_spray():
				_start_spray(State.LOOP_SPRAY, 10)
		State.LOOP_SPRAY:
			mode = State.AQUATIC
			timer = 30
		State.RISE:
			timer = 30
		State.EXPOSED:
			if _can_spray():
				_start_spray(State.TOP_SPRAY, 30)
				_wanted_clip = Clip.TOP_SPRAY
			else:
				_wanted_clip = Clip.EXPOSED_IDLE
				timer = 20
		State.TOP_SPRAY:
			mode = State.EXPOSED
			_wanted_clip = Clip.EXPOSED_IDLE
			timer = 30
		State.HIT:
			mode = State.AQUATIC
			_wanted_clip = Clip.AQUATIC_SWIM
			timer = 30
			_laps = 3
			_hit_lock = 60
		State.DYING:
			if _player.health > 0:
				_notify(4)
				mode = State.HIDDEN
				_receiver.collision_layer = 0
				hide()


## Start the spray.
func _start_spray(state: int, duration: int) -> void:
	_cue(7)
	mode = state
	timer = duration


## Return the player center from the current state.
func player_center() -> Vector3:
	var bounds: Array = _player_bounds[_player.character_index]
	var center := Vector3(bounds[0] + bounds[1], bounds[2] + bounds[3], bounds[4] + bounds[5]) * 0.5
	return _player.rescue_pose() * center


## Update amount, category, and source actor.
func _hurt_player(amount: int, category: int, point: Vector3, direction: Vector3) -> void:
	var packet := PortDamagePacket.new()
	packet.amount = amount
	packet.category = category
	packet.source_actor = self
	packet.enemy_attack = true
	packet.receiver = _player
	packet.position = point
	packet.direction = direction
	packet.deliver()


## Return the result of [code]_player.global_position + Vector3.UP * 0.5[/code].
func _target() -> Vector3:
	return _player.global_position + Vector3.UP * 0.5


## Measure separation using the distance function used by this controller.
func _distance(a: Vector3, b: Vector3) -> float:
	return Motion.approximate_distance(a - b)


## Trace the supplied segment against the relevant physics layers. An empty result means the trace
## found no contact.
func _trace(from: Vector3, to: Vector3, layers: int) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(from, to, layers)
	query.hit_back_faces = true
	return get_world_3d().direct_space_state.intersect_ray(query)


## Perform the notify step for the Juanita boss.
func _notify(selector: int) -> void:
	route_selected.emit(selector)


## Route the requested source sound cue through the local presentation owner.
func _cue(index: int, long_range := false) -> void:
	sound_requested.emit(index, global_position, long_range)


## Set the exposed.
func _set_exposed(value: bool) -> void:
	health_presentation.emit(health, value)


## Return the result of [code]_random.draw() / 65536.0[/code].
func _unit() -> float:
	return _random.draw() / 65536.0
