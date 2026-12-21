extends "res://scripts/combat/enemies/source_fauna.gd"
## Stationary 698A controller. The base and moving limb receive projectiles separately.

## Animation roles in this skeleton’s source clip order.
enum Clip {
	GUARD = 0,
	IDLE_TAUNT = 1,
	LONG_SWING = 2,
	DEFEAT = 3,
	HIT_REACTION = 4,
	CLOSE_SWING = 5,
}

const Part := preload("res://scripts/combat/enemies/gronda_part.gd")

var _base: Part
var _limb: Part
var _legs: PackedInt32Array
var _target: Node3D
var _last_point: Vector3
var _has_last_point := false
var _goal: Vector3
var _smoothed: Vector3
var _skin: Array[StandardMaterial3D] = []
var _fading := false


## Build owned parts. Update name, radial receiver, and sync to physics.
func build_owned_parts(save_to_scene: bool, scene_root: Node) -> void:
	for kind in ["base", "limb"]:
		var part := Part.new()
		part.name = kind.capitalize()
		part.radial_receiver = kind == "limb"
		part.sync_to_physics = false
		part.collision_layer = 0
		part.collision_mask = 0
		add_child(part)
		var bounds: Array = profile[kind + "_bounds"]
		var low := Vector3(bounds[0], bounds[2], bounds[4])
		var high := Vector3(bounds[1], bounds[3], bounds[5])
		var shape := BoxShape3D.new()
		shape.size = high - low
		var box := CollisionShape3D.new()
		box.name = "SourceBounds"
		box.shape = shape
		box.position = (low + high) * 0.5
		part.add_child(box)
		if save_to_scene:
			part.owner = scene_root
			box.owner = scene_root
	collision_layer = 0
	collision_mask = 0
	($SourceBounds as CollisionShape3D).disabled = true


## Connect the active player to the gronda and register its player-dependent behavior.
func bind_player(player: CollisionObject3D, combat: Combat, world_mask: int,
		resolve := Callable(), depth := Callable()) -> bool:
	if not super.bind_player(player, combat, world_mask, resolve, depth):
		return false
	_base = get_node_or_null("Base") as Part
	_limb = get_node_or_null("Limb") as Part
	if _base == null or _limb == null or _bone < 0:
		return false
	for part in [_base, _limb]:
		part.actor = self
		part.top_level = true
	_base.global_transform = global_transform
	_base.collision_layer = 1 | Combat.MASK_RECEIVERS
	_limb.collision_layer = Combat.MASK_RECEIVERS
	for id: int in profile["world_aligned_bones"]:
		_legs.append(_skeleton.find_bone("joint_%02d" % id))
	if -1 in _legs:
		return false
	_set_state(State.IDLE, int(Clip.IDLE_TAUNT), 120.0 + _random.randi_range(0, 29))
	_advance_pose(0.0)
	_limb.global_transform = _anchor(_bone)
	_goal = global_position
	_smoothed = _goal
	return true


## Run the gronda update on the physics clock.
func _physics_process(delta: float) -> void:
	if not is_instance_valid(_target_player):
		return
	if state != State.CORPSE and MeleeStatus.blocks_control(self):
		return
	if state not in [State.CORPSE, State.FROZEN] and (camera_paused or _target_player.is_rescuing()):
		return
	if state != State.CORPSE and _distance(_target_player.global_position - global_position) - _range_radius >= 100.0:
		return
	_fixed_clock += delta * 30.0
	var ticks := int(_fixed_clock)
	_fixed_clock -= ticks
	for tick in ticks:
		_step()
		if is_queued_for_deletion():
			return


## Advance the gronda through one update.
func _step() -> void:
	_limb.global_transform = _anchor(_bone)
	_check_contacts()
	if state == State.FROZEN:
		if timer <= 0.0:
			_set_state(State.CHASE, _clip, 5.0)
		timer -= 1.0
		return
	var events := _advance_pose(1.0)
	if state == State.MELEE and events & 1:
		_cue(Cues.MELEE_HIT, global_position)
	if state == State.CORPSE:
		if timer <= 0.0:
			retired.emit(source_id, parent_id)
			queue_free()
			return
		if timer < 30.0:
			_fade()
	else:
		_track()
		if timer <= 0.0:
			_choose_action()
	_bend_bones(_legs, Transform3D(global_basis.inverse(), Vector3.ZERO))
	timer -= 1.0


## Apply an incoming damage packet using the gronda’s own damage rules.
func receive_damage(packet: Packet) -> void:
	if not _ready_for_play or state == State.CORPSE or health <= 0:
		return
	if packet.category == FROZEN_CATEGORY:
		state = State.FROZEN
		timer = packet.amount
		return
	if state == State.FROZEN:
		_set_state(State.CHASE, _clip, 5.0)
		return
	if state == State.MELEE and packet.category == int(profile["damage_category"]):
		health -= packet.amount
	_target = packet.source_actor
	_has_last_point = _target == null
	_last_point = packet.position
	_set_state(State.HIT, int(Clip.HIT_REACTION), 4.0)
	if health <= 0:
		_cue(Cues.DEATH, global_position)
		_base.set_deferred(&"collision_layer", 0)
		_set_state(State.CORPSE, int(Clip.DEFEAT), 120.0)
		if _target == _target_player:
			_target_player.time_attack_credit.emit()
		killed.emit(actor_type)


## Resolve the requested authored track.
func _track() -> void:
	if state == State.CHASE and _has_target():
		_smoothed = _target_root()
		_face(_smoothed)
		var distance := _distance(_smoothed - global_position)
		if distance < 25.0:
			_set_state(State.MELEE, int(_swing(distance)), 30.0)
	elif state == State.MELEE:
		_smoothed = _smoothed.lerp(_goal, 0.05)
		_face(_smoothed)
	elif state in [State.TAUNT, State.FLEE]:
		_smoothed = _smoothed.lerp(_goal, 0.9 if state == State.TAUNT else 0.125)
		var toward := _smoothed - global_position
		var angle := atan2(toward.x, toward.z)
		rotation.y += clampf(angle_difference(rotation.y, angle), -0.35, 0.35)


## Choose the next behavior from the current state and available targets.
func _choose_action() -> void:
	match state:
		State.IDLE:
			_goal = _target_player.global_position
			if _distance(_goal - global_position) < 35.0 and _target_player.health > 0:
				_target = _target_player
				_has_last_point = false
				_cue(Cues.ALERT, global_position)
				_set_state(State.CHASE, int(Clip.GUARD), 30.0)
			else:
				_set_state(State.IDLE, int(Clip.GUARD), 30.0)
		State.CHASE:
			if not _has_target():
				_idle(10.0)
			else:
				_goal = _target_root()
				if _distance(_goal - global_position) > 45.0:
					_set_state(State.IDLE, int(Clip.IDLE_TAUNT), 10.0)
				else:
					timer = 10.0
		State.MELEE:
			if _target is PortOrdinaryBear and _target.actor_type == actor_type:
				_target = _target_player
				_set_state(State.CHASE, _clip, 30.0)
			elif not _has_target() or _target == _limb or _target == _base:
				_idle(20.0)
			elif is_instance_valid(_target) and _target.get("health") != null and int(_target.get("health")) <= 0:
				_idle(20.0)
			else:
				var center := _target_center_point()
				var distance := _distance(center - global_position)
				if distance > 25.5:
					_goal = _target_root()
					_set_state(State.TAUNT, int(Clip.IDLE_TAUNT), 20.0)
				elif _clear(to_global(Vector3.UP * 16.0), center, SIGHT_LAYER):
					_goal = center
					_set_state(State.MELEE, int(_swing(distance)), 5.0)
				else:
					_idle(20.0)
		State.TAUNT:
			_set_state(State.CHASE if _has_target() else State.IDLE, _clip, 20.0)
		State.HIT:
			_set_state(State.CHASE, int(Clip.GUARD), 10.0)
			if health < 5 and _random.randi_range(0, 1):
				_target = null
				_has_last_point = false
				_goal = global_position + 2.0 * (global_position - _target_player.global_position)
				_set_state(State.FLEE, int(Clip.GUARD), 30.0)
		State.FLEE:
			if not _clear(to_global(Vector3.UP * 16.0), _target_player.global_position, SIGHT_LAYER):
				_idle(5.0)
			elif _distance(_target_player.global_position - global_position) > 50.0:
				_set_state(State.CHASE, int(Clip.GUARD), 5.0)
			else:
				timer = 30.0


## Check contacts.
func _check_contacts() -> void:
	var center := _limb.to_global(Vector3.UP)
	if state != State.CORPSE and _overlap(center, _base.to_global(Vector3.UP * 2.0), 4.0, 2.0):
		_contact(_base, _base.to_global(Vector3.UP * 2.0), center)
	var player_pose := _target_player.rescue_pose()
	var player_bounds := _target_player.authored_damage_bounds
	if player_bounds.size() >= 6:
		_contact_body(_target_player, player_pose, player_bounds, center)
	for object in get_tree().get_nodes_in_group(&"prototype_enemy"):
		var enemy := object as PortOrdinaryBear
		if enemy == null or enemy == self or enemy.health <= 0 or enemy.collision_layer == 0:
			continue
		_contact_body(enemy, enemy.global_transform, enemy.profile["bounds"], center)


## Perform the contact body step for the gronda.
func _contact_body(receiver: Node3D, pose: Transform3D, bounds: Array, center: Vector3) -> void:
	var radius := maxf(bounds[1] - bounds[0], bounds[5] - bounds[4]) * 0.5
	var height := float(bounds[3] - bounds[2]) * 0.5
	var target_center := pose * _bounds_center(bounds)
	if _overlap(center, target_center, radius, height):
		_contact(receiver, target_center, center)


## Update source actor, receiver, and amount.
func _contact(receiver: Node3D, at: Vector3, source: Vector3) -> void:
	var packet := Packet.new()
	packet.source_actor = _limb if receiver == _base else self
	packet.receiver = receiver
	packet.amount = int(_ai["melee_damage"])
	packet.category = 6
	packet.position = at
	packet.direction = (at - source).normalized()
	packet.deliver()


## Report whether the overlap condition is satisfied.
static func _overlap(limb_center: Vector3, other_center: Vector3, radius: float, half_height: float) -> bool:
	var distance := limb_center - other_center
	return absf(distance.y) < 3.5 + half_height and Vector2(distance.x, distance.z).length() < 2.5 + radius


## Orient the actor toward the supplied direction.
func _face(point: Vector3) -> void:
	var toward := point - global_position
	if toward.x * toward.x + toward.z * toward.z > 0.001:
		rotation.y = atan2(toward.x, toward.z)


## Return whether the gronda has a target.
func _has_target() -> bool:
	return is_instance_valid(_target) or _has_last_point


## Return the target root from the current state.
func _target_root() -> Vector3:
	return _target.global_position if is_instance_valid(_target) else _last_point


## Return the target center point from the current state.
func _target_center_point() -> Vector3:
	if _target == _target_player:
		return _target_center()
	var enemy := _target as PortOrdinaryBear
	return enemy.to_global(_bounds_center(enemy.profile["bounds"])) if enemy != null else _target_root()


## Update target and has last point.
func _idle(delay: float) -> void:
	_target = null
	_has_last_point = false
	_set_state(State.IDLE, int(Clip.GUARD), delay)


## Return the swing for the supplied arguments.
static func _swing(distance: float) -> Clip:
	return Clip.LONG_SWING if distance >= 12.5 else Clip.CLOSE_SWING


## Update fading, transparency, and depth draw mode.
func _fade() -> void:
	if not _fading:
		_fading = true
		for descendant in _model.find_children("*", "MeshInstance3D", true, false):
			var mesh := descendant as MeshInstance3D
			for index in mesh.mesh.get_surface_count():
				var source := mesh.get_active_material(index) as StandardMaterial3D
				if source != null:
					var material := source.duplicate() as StandardMaterial3D
					material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
					material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_ALWAYS
					mesh.set_surface_override_material(index, material)
					_skin.append(material)
	for material in _skin:
		var color := material.albedo_color
		color.a = clampf(timer / 30.0, 0.0, 1.0)
		material.albedo_color = color
