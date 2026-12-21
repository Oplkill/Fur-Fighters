extends "res://scripts/cinematics/cinematic_actor.gd"
## 9047 arena progression, flight and damage handling.

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const SIGHT := 128
const PURSUIT := 256
const SUPPORT := 512
const BEAM := 11

## Sends the authored controller and route selector when a boss arena advances.
signal arena_advanced(controller: StringName, selector: int)
## Requests cue from the owning scene.
signal cue_requested(index: int, position: Vector3)

## Named operating modes of the Claude boss.
enum Mode { DORMANT = 0, CHASE = 1, FIRING = 2, CLOSE_RANGE = 3, HOVER_ENTRY = 5, HIT = 6, FLYING = 7, LANDING = 8, HOVERING = 9, DEFEATED = 10 }

## The clip names describe their use by this model. Values are the unchanged source indices.
enum Clip {
	GROUND_CHASE = 0,
	FLY_AND_HOVER = 2,
	FIRE = 5,
	LAND = 6,
	TAKE_OFF = 8,
	DEFEAT = 12,
	HIT_REACTION = 13,
	CLOSE_RANGE_REACTION = 14,
	ARENA_EXIT_REACTION = 15,
}

var health := 0
var reserves := 0
var stage := 0
var cycle := 0
var hover_armed := false
var controller: StringName
var _goal := Vector3.ZERO
var _player: PortCampaignPlayer
var _anchors: Dictionary[StringName, PortPlacement]
var _health: PackedInt32Array
var _reserves: PackedInt32Array
var _hover: PackedInt32Array
var _bounds: Array
var _dome_bone: int
var _next_clip := Clip.GROUND_CHASE

@onready var _receiver: Area3D = $Receiver
@onready var _dome: Node3D = $Dome


## Connect the Claude boss to the active player, the supplied anchors, and the supplied data. Return
## false when its required bindings cannot be resolved.
func configure(player: PortCampaignPlayer, anchors: Dictionary[StringName, PortPlacement],
		data: Dictionary) -> bool:
	initialise()
	clips = Dialogue.read_object(model_data_path).get("clips", [])
	_dome_bone = int(data["dome"]["bone"])
	if skeleton == null or animation == null or skeleton.get_bone_count() <= 14 or clips.size() < 16:
		return false
	_player = player
	_anchors = anchors
	_bounds = data["player_bounds"]
	_health = PackedInt32Array(data["health"])
	_reserves = PackedInt32Array(data["reserves"])
	_hover = PackedInt32Array(data["hover_ticks"])
	health = _health[0]
	reserves = _reserves[0]
	controller = parent_id
	timer = 20
	_set_mode(Mode.DORMANT, Clip.GROUND_CHASE, 20)
	return true


## Route an incoming message to the Claude boss.
func receive(message: int) -> void:
	if message == 6:
		cue_requested.emit(10, global_position)
		_goal = _anchors[controller].global_position
		_set_mode(Mode.FLYING, Clip.FLY_AND_HOVER, 20)
	elif message == 7:
		_set_mode(Mode.DORMANT, Clip.GROUND_CHASE, timer)


## Run one simulation update for the Claude boss.
func tick() -> void:
	if mode == Mode.DORMANT:
		return
	if _next_clip != clip or sample_rate == 0.0:
		switch_clip(int(_next_clip), 0.3, 10)
	advance_clip()
	if _dome.visible:
		_dome.global_transform = _joint(_dome_bone)
	match mode:
		Mode.FLYING: _rise_and_cross()
		Mode.LANDING: _land()
		Mode.CHASE, Mode.FIRING, Mode.CLOSE_RANGE: _fight()
		Mode.HOVER_ENTRY, Mode.HOVERING: _hover_arena()
		Mode.HIT:
			timer -= 1
			if timer <= 0:
				_continue_after_hit()
		Mode.DEFEATED:
			timer -= 1
			if timer <= 0 and _player.health > 0:
				arena_advanced.emit(controller, 20)
				_set_mode(Mode.DORMANT, Clip.GROUND_CHASE, 0)


## Return whether a shot approaching with the supplied properties can target the current receiver.
func is_shot_target(_direction: Vector3, category: int, _surface_flags: int) -> bool:
	return category == 2 and (_exposed_to_beam() or _at_armed_hover())


## Report whether the exposed to beam condition is satisfied.
func _exposed_to_beam() -> bool:
	return mode in [Mode.CHASE, Mode.FIRING, Mode.CLOSE_RANGE] and _next_clip != Clip.ARENA_EXIT_REACTION


## Report whether the at armed hover condition is satisfied.
func _at_armed_hover() -> bool:
	return mode == Mode.HOVERING and hover_armed and Motion.approximate_distance(
		_player_root() - _anchors[controller].global_position) < 40.0


## Apply an incoming damage packet using the Claude boss’s own damage rules.
func receive_damage(packet: PortDamagePacket) -> void:
	if packet.category != 2:
		return
	if _exposed_to_beam():
		health -= packet.amount
		if health < 1:
			cue_requested.emit(5, global_position)
			health = _health[stage]
			reserves -= 1
			velocity.y = 2.0
			hover_armed = false
			_set_mode(Mode.HOVER_ENTRY, Clip.FLY_AND_HOVER, 20)
		elif reserves >= 1:
			cue_requested.emit(7, global_position)
			_set_mode(Mode.HIT, Clip.HIT_REACTION, 10)
		elif _anchors[controller].parent_id.is_empty():
			cue_requested.emit(8, global_position)
			_set_mode(Mode.DEFEATED, Clip.DEFEAT, 120)
		else:
			cue_requested.emit(9, global_position)
			_set_mode(Mode.HIT, Clip.ARENA_EXIT_REACTION, 50)
	elif _at_armed_hover():
		_goal = _anchors[controller].global_position
		hover_armed = false
		_set_mode(Mode.FLYING, Clip.FLY_AND_HOVER, 30)


## Update Y, X, and Z.
func _rise_and_cross() -> void:
	var displacement := _goal - global_position
	displacement.y = 0.0
	var distance := displacement.length()
	var direction := displacement.normalized()
	if global_position.y >= _goal.y + 10.0:
		velocity += direction * 0.2
		_damp_flight()
		if distance < 1.0:
			_set_mode(Mode.LANDING, Clip.LAND, timer)
	else:
		velocity.y = minf(2.0, velocity.y + 0.05)
		velocity.x *= 0.4
		velocity.z *= 0.4
	_face(direction)
	# 00421DE8 commits the velocity even if arena geometry lies on this trajectory.
	global_position += velocity


## Apply the landing update and advance the actor when its support is reached.
func _land() -> void:
	# 004233F2 predicts contact. The root still uses the damped velocity.
	var hit := _trace(global_position, global_position + velocity * 2.0, SUPPORT)
	if hit.is_empty():
		velocity.y -= 0.5
	else:
		cycle = 0
		_set_mode(Mode.CHASE, Clip.GROUND_CHASE, 20)
	_damp_flight()
	global_position += velocity


## Advance target tracking, attack timing and combat state.
func _fight() -> void:
	var direction := _player_root() - global_position
	direction.y = 0.0
	var distance := direction.length()
	direction = direction.normalized()
	_face(direction)
	if mode == Mode.CHASE and distance > 0.0:
		var destination := global_position + direction * minf(0.4, distance * 0.05)
		var wall := _trace(global_position, destination, PURSUIT)
		global_position = destination if wall.is_empty() else Vector3(wall["position"]) + Vector3(wall["normal"]) * 0.001
	var floor_hit := _trace(global_position + Vector3.UP, global_position - Vector3.UP * 2.0, SUPPORT)
	if not floor_hit.is_empty():
		global_position = floor_hit["position"]
	if mode == Mode.FIRING and _player.combat != null:
		var origin := _joint(14) * Vector3.UP
		var bounds: Array = _bounds[_player.character_index]
		var center := Vector3(bounds[0] + bounds[1], bounds[2] + bounds[3], bounds[4] + bounds[5]) * 0.5
		var target := _player.rescue_pose() * center
		_player.combat.submit_enemy_weapon(_receiver, origin, target - origin, BEAM, 2)
	timer -= 1
	if timer > 0:
		return
	match mode:
		Mode.CHASE:
			if distance < 5.0:
				_set_mode(Mode.CLOSE_RANGE, Clip.CLOSE_RANGE_REACTION, 20)
			elif distance < 40.0 and cycle % 3 == 0 and _trace(global_position, _player_root(), SIGHT).is_empty():
				cycle = 0
				_set_mode(Mode.FIRING, Clip.FIRE, 20)
			else:
				timer = 20
				cycle += 1
		Mode.FIRING:
			cycle += 1
			if cycle <= 10:
				_set_mode(Mode.CLOSE_RANGE, Clip.CLOSE_RANGE_REACTION, 2)
			else:
				_set_mode(Mode.CHASE, Clip.GROUND_CHASE, 20)
		Mode.CLOSE_RANGE:
			_set_mode(Mode.CHASE, Clip.GROUND_CHASE, 20)


## Steer toward the arena anchor while updating the hover timer.
func _hover_arena() -> void:
	var target := _anchors[controller].global_position + Vector3.UP * 10.0
	velocity = (velocity + global_position.direction_to(target) * 0.15) * 0.9
	_face(Vector3(velocity.x, 0.0, velocity.z))
	global_position += velocity
	timer -= 1
	if timer > 0:
		return
	if mode == Mode.HOVER_ENTRY:
		_set_mode(Mode.HOVERING, Clip.FLY_AND_HOVER, 20)
	else:
		hover_armed = true
		timer = _hover[stage]


## Advance to the next phase when the current damage reaction completes.
func _continue_after_hit() -> void:
	if reserves > 0:
		_set_mode(Mode.FIRING, Clip.FIRE, 20)
		return
	var next := _anchors[controller].parent_id
	if next.is_empty():
		_set_mode(Mode.DEFEATED, Clip.DEFEAT, 120)
		return
	arena_advanced.emit(controller, 20)
	controller = next
	stage += 1
	health = _health[stage]
	reserves = _reserves[stage]
	_goal = _anchors[controller].global_position
	velocity.y = 1.0
	_set_mode(Mode.FLYING, Clip.TAKE_OFF, 30)


## Return the result of [code]_player.global_position + Vector3.UP * 0.5[/code].
func _player_root() -> Vector3:
	return _player.global_position + Vector3.UP * 0.5


## Resolve the requested model joint transform.
func _joint(index: int) -> Transform3D:
	return skeleton.global_transform * skeleton.get_bone_global_pose(index)


## Orient the actor toward the supplied direction.
func _face(direction: Vector3) -> void:
	global_basis = Motion.facing(direction, Vector3.UP, global_basis)


## Perform the damp flight step for the Claude boss.
func _damp_flight() -> void:
	velocity *= Vector3(0.8, 0.4, 0.8)


## Enter the requested mode and initialize its timing and presentation state.
func _set_mode(state: Mode, animation_index: Clip, duration: int) -> void:
	mode = state
	timer = duration
	_next_clip = animation_index
	visible = mode != Mode.DORMANT
	_receiver.set_deferred(&"collision_layer", 16 if visible else 0)


## Trace the supplied segment against the relevant physics layers. An empty result means the trace
## found no contact.
func _trace(from: Vector3, to: Vector3, layer: int) -> Dictionary:
	if from.is_equal_approx(to):
		return {}
	var query := PhysicsRayQueryParameters3D.create(from, to, layer)
	query.hit_back_faces = true
	return get_world_3d().direct_space_state.intersect_ray(query)
