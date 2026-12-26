class_name PortOrdinaryBear
extends CharacterBody3D
## Selected direct-path C258/E11D/7327 controller. The scene owns admission.

## Notifies listeners of the retired event.
## Animation roles in this skeleton’s source clip order.
enum BearClip {
	PATROL_STEP_C258 = 0,
	PATROL_NEAR_C258 = 2,
	PATROL_TAUNT_ONE = 5,
	PATROL_TAUNT_TWO = 16,
	PATROL_STEP = 24,
	PATROL_NEAR = 27,
	PATROL_UNSUPPORTED = 30,
	PATROL_IN_WATER = 32,
}

signal retired(source_id: StringName, parent_id: StringName)
## Notifies listeners of the killed event.
signal killed(actor_type: int)

const Packet := preload("res://scripts/combat/damage_packet.gd")
const Combat := preload("res://scripts/combat/combat_controller.gd")
const Math := preload("res://scripts/combat/shot_math.gd")
const Patrol := preload("res://scripts/combat/enemies/bear_patrol_state.gd")
const EnemyDrop := preload("res://scripts/combat/enemies/enemy_drop.gd")
const Cues := preload("res://scripts/combat/enemy_cues.gd")
const MeleeStatus := preload("res://scripts/combat/melee_status.gd")
const StairMotion := preload("res://scripts/stair_motion.gd")
const CLIP_END := 0x800000
const FROZEN_CATEGORY := 17
const POLAR_BEAR := 0xe11d
const ARMED_FLAG := 0x10
const POLAR_HAT_OFFSET := Vector3(0.0, -0.1, -0.35)
const DELIVERY_CURB_HEIGHT := 1.04

## Lifecycle states of the ordinary bear.
enum State { IDLE = 0, WANDER = 2, PATROL = 3, CHASE = 4, FLEE = 7, MELEE = 8, FIRE = 9, HIT = 10, CORPSE = 11, FROZEN = 12, STRAFE = 13, TAUNT = 14 }

## Stable placement ID used to bind authored messages and saved progress.
@export var source_id: StringName
## Stable ID of the authored parent or recipient, as defined by this actor family.
@export var parent_id: StringName
## Source actor type code used for dispatch.
@export var actor_type: int
## Profile lookup table used by this scene.
@export var profile: Dictionary
## Enable the authored patrol behavior.
@export var authored_patrol := false
## Scale ordinary bear melee against a playable character. Bosses keep their
## separately authored damage, and the level profiles retain their difficulty order.
@export_range(0.1, 1.0, 0.05) var player_melee_damage_scale := 0.65

var health: int
var state := State.IDLE
var timer := 120.0
var _ai: Dictionary
var _player: CollisionObject3D
var _combat: Combat
var _animation: AnimationPlayer
var _skeleton: Skeleton3D
var _model: Node3D
var _prop: Node3D
var _hat: Node3D
var _bone := -1
var _hat_bone := -1
var _clips: Array
var _rates: Array
var _clip := 0
var _sample := 0.0
var _shot_timer := 0.0
var _range_hysteresis := 0.0
var _active_target := false
var _ready_for_play := false
var _last_hurt_cue := -1
var _range_radius := 0.0
var _world_mask := Combat.MASK_WORLD
var camera_paused := false
var _patrol: Patrol
var _water_depth: Callable
var _marching := false
var _departure: Vector3
var _departure_vehicle: Array[PhysicsBody3D] = []
var _departure_steps: StairMotion
var _weapon_grip := Transform3D.IDENTITY
var _hat_socket := Transform3D.IDENTITY
var _bear_bounds_midpoint: Vector3
var _decision_random := RandomNumberGenerator.new()
var _ray := PhysicsRayQueryParameters3D.new()
var _regular_bear := false
var _sight_through_glass := false
var _frozen_effect: Node3D

static var _clip_cache: Dictionary[String, Array] = {}


## Initialize the ordinary bear after its scene children become available.
func _ready() -> void:
	add_to_group(&"prototype_enemy")
	set_physics_process(false)


## Connect the active player to the ordinary bear and register its player-dependent behavior.
func bind_player(player: CollisionObject3D, combat: Combat, world_mask: int,
		resolve := Callable(), depth := Callable()) -> bool:
	_player = player
	_combat = combat
	_world_mask = world_mask
	_regular_bear = actor_type in [0xc258, POLAR_BEAR, 0x7327]
	_decision_random.seed = abs(hash(source_id))
	_ray.exclude = [get_rid()]
	_ray.hit_back_faces = true
	_ai = profile["ai"]
	health = int(profile["health"])
	_model = get_node_or_null("Model") as Node3D
	if _model == null:
		return false
	_animation = _model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	var skeletons := _model.find_children("*", "Skeleton3D", true, false)
	if _animation == null or skeletons.is_empty():
		return false
	_skeleton = skeletons.front() as Skeleton3D
	_bone = _skeleton.find_bone("joint_%02d" % int(profile["weapon_bone"]))
	_prop = get_node_or_null("Weapon") as Node3D
	_hat = get_node_or_null("Hat") as Node3D
	_hat_bone = _skeleton.find_bone("joint_%02d" % int(profile.get("hat_bone", 3)))
	var scale_factor := float(profile["scale"])
	if _prop != null:
		var axes := Math.procedural_basis(Math.vector(profile["weapon_angles"]))
		_weapon_grip = Transform3D(axes.scaled(Vector3.ONE * scale_factor), Math.vector(profile["grip"]) * scale_factor)
	if _hat != null:
		var offset := POLAR_HAT_OFFSET * scale_factor if actor_type == POLAR_BEAR else Vector3.ZERO
		_hat_socket = Transform3D(Basis.from_scale(Vector3.ONE * scale_factor), offset)
	var bounds: Array = profile["bounds"]
	_bear_bounds_midpoint = Vector3(bounds[0] + bounds[1], bounds[2] + bounds[3], bounds[4] + bounds[5]) * 0.5
	var extreme := Vector3(maxf(absf(bounds[0]), absf(bounds[1])),
		maxf(absf(bounds[2]), absf(bounds[3])), maxf(absf(bounds[4]), absf(bounds[5])))
	_range_radius = extreme.length()
	var clips_path := String(profile["resources"]["clips"])
	if not _clip_cache.has(clips_path):
		var clips: Array = _read(clips_path).get("clips", [])
		if clips.is_empty():
			return false
		_clip_cache[clips_path] = clips
	_clips = _clip_cache[clips_path]
	_rates = profile.get("clip_rates", [])
	if _clips.is_empty() or _rates.is_empty():
		return false
	var selected_group := "SourceGroup%02d" % int(profile["variant"])
	for group: Node3D in _model.find_children("SourceGroup*", "Node3D", true, false):
		# Godot reparents each skinned part beside its original group wrapper.
		var source_group := String(group.name).get_slice("_", 0)
		group.visible = source_group == selected_group
	_water_depth = depth
	if authored_patrol:
		_patrol = Patrol.new()
		if not _patrol.bind(source_id, parent_id, resolve):
			return false
		_set_state(State.PATROL, int(BearClip.PATROL_NEAR_C258 if actor_type == 0xc258 else BearClip.PATROL_NEAR), float(120 + _patrol.random.randi_range(0, 29)))
	else:
		_set_state(State.IDLE, int(_ai["idle"]), 120.0)
	_advance_pose(0.0)
	_update_prop()
	_ready_for_play = true
	set_physics_process(true)
	return true


## Run the ordinary bear update on the physics clock. Release owned nodes.
func _physics_process(delta: float) -> void:
	if not is_instance_valid(_player):
		return
	if state != State.CORPSE and MeleeStatus.blocks_control(self):
		_update_prop()
		return
	var units := delta * 30.0
	if state != State.CORPSE and state != State.FROZEN and (camera_paused or (_player.has_method(&"is_rescuing") \
			and bool(_player.call(&"is_rescuing")))):
		return
	var at := _player.global_position - global_position
	var distance_to_player := _distance(at)
	if state != State.CORPSE and distance_to_player - _range_radius >= 100.0:
		_range_hysteresis = maxf(0.0, _range_hysteresis - units)
		if _range_hysteresis == 0.0:
			collision_layer = 0
			visible = false
			return
	else:
		_range_hysteresis = minf(_range_hysteresis + units, 16.0)
		if state != State.CORPSE:
			collision_layer = Combat.MASK_RECEIVERS
			visible = true

	if state == State.FROZEN:
		timer -= units
		if timer <= 0.0:
			_clear_frozen_visual()
			_active_target = false
			_set_state(State.CHASE, _clip, 5.0)
		return
	if not _departure_vehicle.is_empty():
		if state == State.PATROL:
			_advance_vehicle_departure(units, delta)
			return
		_clear_vehicle_departure()
	if state == State.PATROL:
		_advance_patrol(units, delta, at)
		return
	var events := _advance_pose(units)
	if state == State.CORPSE:
		_update_hat()
		if timer <= 0.0:
			retired.emit(source_id, parent_id)
			queue_free()
		timer -= units
		return

	var alive := int(_player.get("health")) > 0 and not _player_is_disguised()
	_shot_timer = maxf(0.0, _shot_timer - units)
	var shot_period := float(profile["shot_period"])
	var shot_ready := timer < 30.0 and _shot_timer <= 0.0 if shot_period > 0.0 else bool(events & 1)
	var fire_due := state == State.FIRE and _active_target and shot_ready
	var melee_due := state == State.MELEE and _active_target and bool(events & 1)
	var decide_now := timer <= units or (bool(events & CLIP_END) and not _regular_bear)
	var checking_visibility := _active_target and state == State.CHASE
	checking_visibility = checking_visibility or fire_due or melee_due
	if decide_now:
		if state in [State.IDLE, State.WANDER]:
			checking_visibility = distance_to_player < float(_ai["detect_range"])
		elif state == State.MELEE:
			checking_visibility = checking_visibility or distance_to_player <= float(_ai["melee_range"]) + 0.5
	var visibility := alive and checking_visibility and _clear_line()
	if _active_target and state in [State.CHASE, State.MELEE, State.FIRE]:
		var horizontal := Vector3(at.x, 0.0, at.z)
		if not horizontal.is_zero_approx():
			look_at(global_position + horizontal, Vector3.UP, true)
	if melee_due:
		if visibility and not _sight_through_glass and distance_to_player < float(_ai["melee_range"]):
			_melee(at)
		else:
			_cue(Cues.MELEE_MISS, _voice_center())
	if fire_due and visibility and _can_use_weapon():
		_shoot()
		_shot_timer = shot_period
	timer -= units
	if decide_now:
		_marching = false
		_decide(distance_to_player, alive, visibility)
	_move(delta, at, visibility)
	_update_prop()


## Evaluate the current context and choose the next behavior or state transition.
func _decide(distance: float, alive: bool, visible_target: bool) -> void:
	_cue_if_idle()
	match state:
		State.IDLE, State.WANDER:
			if distance >= 100:
				timer = 30.0
			elif not alive:
				timer = 20.0
			elif distance >= float(_ai["detect_range"]):
				timer = 10.0
			elif not visible_target:
				timer = 5.0
			else:
				_active_target = true
				_set_state(State.CHASE, int(_ai["walk"]), 20.0)
		State.CHASE:
			if not _active_target or not visible_target:
				_active_target = false
				_set_state(State.IDLE, int(_ai["idle"]), 10.0)
			elif not _sight_through_glass and distance < float(_ai["melee_range"]):
				_set_state(State.MELEE, int(_ai["melee"]), 40.0)
			elif _regular_bear and distance > 4.0 and _can_start_ranged_attack():
				_set_state(State.FIRE, int(_ai["fire"]), 40.0)
			else:
				timer = 10.0
		State.MELEE:
			if not _active_target or not alive or (distance <= float(_ai["melee_range"]) + 0.5 and not visible_target):
				_active_target = false
				_set_state(State.IDLE, int(_ai["idle"]), 20.0)
			elif distance <= float(_ai["melee_range"]) + 0.5:
				timer = 5.0
			else:
				if not _water_depth.is_valid() or float(_water_depth.call(_voice_center())) <= 0.0:
					_cue(Cues.TAUNT, global_position)
				_set_state(State.TAUNT, int(_ai["taunt"]), 20.0)
		State.HIT, State.TAUNT:
			if _can_use_weapon():
				_shot_timer = 0.0
				_set_state(State.FIRE, int(_ai["fire"]), 10.0)
			else:
				_set_state(State.CHASE, int(BearClip.PATROL_STEP_C258 if state == State.HIT else int(_ai["walk"])), 10.0)
		State.FIRE:
			if not _active_target or not alive:
				_active_target = false
				_set_state(State.IDLE, int(_ai["idle"]), 20.0)
			else:
				_set_state(State.CHASE, int(_ai["walk"]), 1.0)


## Perform the move step for the ordinary bear.
func _move(delta: float, at: Vector3, visible_target: bool) -> void:
	var drive := Vector3.ZERO
	if _marching:
		var heading := (_departure - global_position).slide(Vector3.UP)
		if not heading.is_zero_approx():
			look_at(global_position + heading, Vector3.UP, true)
		drive = heading.normalized() * float(_ai["speed"]) * 30.0
	elif state == State.CHASE and _active_target and visible_target:
		if _distance(at) >= float(_ai["melee_range"]):
			drive = Vector3(at.x, 0.0, at.z).normalized() * float(_ai["speed"]) * 30.0
	_move_with_velocity(delta, drive)


## Enter the departure phase and initialize its timing.
func begin_departure(goal: Vector3) -> void:
	_departure = goal
	_marching = true
	_set_state(State.CHASE, int(_ai["walk"]), 60.0)


## A delivery bear clears the cargo space on its authored forward route,
## with collision exceptions limited to the van and its own attachments.
func begin_vehicle_departure(goal: Vector3, vehicle: Array[PhysicsBody3D]) -> void:
	_departure = goal
	_departure_vehicle = vehicle.duplicate()
	_departure_steps = StairMotion.new()
	for body: PhysicsBody3D in _departure_vehicle:
		if is_instance_valid(body):
			add_collision_exception_with(body)
	_set_state(State.PATROL, int(_ai["walk"]), 60.0)


## Advance the vehicle departure.
func _advance_vehicle_departure(units: float, delta: float) -> void:
	var heading := (_departure - global_position).slide(Vector3.UP)
	if heading.length_squared() <= 1.0 or timer <= 0.0:
		_clear_vehicle_departure()
		timer = 20.0
		return
	look_at(global_position + heading, Vector3.UP, true)
	var drive := heading.normalized() * float(_ai["speed"]) * 30.0
	if is_on_floor():
		_departure_steps.raise_over_step(self, drive * delta, DELIVERY_CURB_HEIGHT)
	_move_with_velocity(delta, drive)
	_patrol.next_at(global_position)
	_advance_pose(units)
	_update_prop()
	timer -= units


## Clear the vehicle departure.
func _clear_vehicle_departure() -> void:
	for body: PhysicsBody3D in _departure_vehicle:
		if is_instance_valid(body):
			remove_collision_exception_with(body)
	_departure_vehicle.clear()
	_departure_steps = null


## Move with velocity. Update X, Z, and Y.
func _move_with_velocity(delta: float, drive: Vector3) -> void:
	velocity.x = drive.x
	velocity.z = drive.z
	velocity.y = 0.0 if is_on_floor() else velocity.y - float(ProjectSettings.get_setting("physics/3d/default_gravity")) * delta
	move_and_slide()


## Advance the patrol. Update clock, shot timer, and age.
func _advance_patrol(units: float, delta: float, toward_player: Vector3) -> void:
	_patrol.clock += units
	var ticks := int(_patrol.clock)
	_patrol.clock -= ticks
	_shot_timer = maxf(0.0, _shot_timer - units)
	var bounds: Array = profile["bounds"]
	var center := to_global(Vector3((bounds[0] + bounds[1]) * 0.5,
		(bounds[2] + bounds[3]) * 0.5, (bounds[4] + bounds[5]) * 0.5))
	var wet := _water_depth.is_valid() and float(_water_depth.call(center)) > 0.0
	for tick in ticks:
		_patrol.age += 1
		var distance := _distance(global_position - _patrol.waypoint.global_position) - 3.0
		var near := distance <= 8.0
		var speed := float(_ai["speed"])
		speed *= 0.125 * distance if near else 1.0
		var gait := BearClip.PATROL_NEAR if near else BearClip.PATROL_STEP
		if actor_type == 0xc258:
			gait = BearClip.PATROL_NEAR_C258 if near else BearClip.PATROL_STEP_C258
		if wet:
			speed *= 0.5
			gait = BearClip.PATROL_IN_WATER
		elif actor_type == 0x7327 and has_meta(&"source_generator"):
			var support := PhysicsRayQueryParameters3D.create(global_position, global_position + Vector3.DOWN,
				Combat.MASK_WORLD | 1 | 2, [get_rid()])
			support.hit_back_faces = true
			if get_world_3d().direct_space_state.intersect_ray(support).is_empty():
				gait = BearClip.PATROL_UNSUPPORTED
		var clip := int(gait)
		if clip != _clip:
			_set_state(State.PATROL, clip, timer)
		rotate_y(-_patrol.steer(global_transform, speed))
		timer -= 1.0
		if timer <= 0.0:
			if _player_is_disguised():
				_active_target = false
				timer = 20.0
				continue
			var next := _patrol.next_at(center)
			var visible_player := int(_player.get("health")) > 0 and _distance(toward_player) < 40.0
			if visible_player and global_basis.z.dot(toward_player) > 0.0 and _clear_line():
				_active_target = true
				_cue(Cues.TAUNT, global_position)
				_set_state(State.TAUNT, int(BearClip.PATROL_TAUNT_ONE if _patrol.age % 2 else BearClip.PATROL_TAUNT_TWO), 20.0)
			elif next != State.PATROL:
				_set_state(next as State, int(_ai["idle"]) if next == State.IDLE else clip, 30.0)
			else:
				timer = float(_patrol.random.randi_range(20, 29))
			if state != State.PATROL:
				break
	_advance_pose(units, 4.0 * _distance(_patrol.velocity))
	_move_with_velocity(delta, _patrol.velocity * 30.0)
	_update_prop()


## Report whether the player is disguised condition is satisfied.
func _player_is_disguised() -> bool:
	return _player is PortCampaignPlayer and _player.disguise_rejects(actor_type)


## Clear the line.
func _clear_line() -> bool:
	var height: Array = profile["bounds"]
	var sensor := to_global(Vector3(_bear_bounds_midpoint.x, height[3], _bear_bounds_midpoint.z))
	_sight_through_glass = false
	return _ray_clear(sensor, _player_eyes(), _world_mask, true)


## 00430FD0 builds the acquisition point from the bottom of the target bounds.
func _player_eyes() -> Vector3:
	var player := _player as PortCampaignPlayer
	if player == null or player.authored_damage_bounds.size() < 6:
		return _player.global_position + Vector3.UP * 3.0
	var b := player.authored_damage_bounds
	var base := Vector3((b[0] + b[1]) * 0.5, b[2], (b[4] + b[5]) * 0.5)
	return player.rescue_pose() * base + Vector3.UP * 1.5


## Return whether the ordinary bear can use weapon.
func _can_use_weapon() -> bool:
	if _prop == null or (_regular_bear and not int(profile["native_actor_flags"]) & ARMED_FLAG):
		return false
	return not _water_depth.is_valid() or float(_water_depth.call(_voice_center())) <= 0.0


## 0043127F chooses ranged fire on the direct chase route when the shared
## armed, visibility, height and actor-clearance checks permit the roll.
func _can_start_ranged_attack() -> bool:
	if not _can_use_weapon():
		return false
	var target := _player.global_position + Vector3.UP * 2.0
	var player := _player as PortCampaignPlayer
	if player != null and player.authored_damage_bounds.size() >= 6:
		var b := player.authored_damage_bounds
		var midpoint := Vector3(b[0] + b[1], b[2] + b[3], b[4] + b[5]) * 0.5
		target = player.rescue_pose() * midpoint
	var toward := target - global_position
	if absf(toward.y) >= 2.0 or global_basis.z.dot(toward.slide(Vector3.UP)) <= 0.0:
		return false
	return _decision_random.randi_range(0, 3) == 1 and _ray_clear(global_position, target, Combat.MASK_RECEIVERS)


## Test the ray clear condition for the supplied state.
func _ray_clear(from: Vector3, to: Vector3, mask: int, sight := false) -> bool:
	_ray.from = from
	_ray.to = to
	_ray.collision_mask = mask
	var space := get_world_3d().direct_space_state
	var hit := space.intersect_ray(_ray)
	if not sight or hit.is_empty():
		return hit.is_empty()
	var section := hit["collider"] as PortSectionMotion
	if section == null or section.motion != PortSectionMotion.Motion.GLASS:
		return false
	# B814 panes lack the source 0x8000 sight flag (00402653), but remain
	# on the shot and movement layers and can still obstruct melee.
	_sight_through_glass = true
	var exclusions: Array[RID] = [get_rid()]
	while section != null and section.motion == PortSectionMotion.Motion.GLASS:
		exclusions.append(hit["rid"])
		_ray.exclude = exclusions
		hit = space.intersect_ray(_ray)
		section = hit.get("collider") as PortSectionMotion
	_ray.exclude = [get_rid()]
	return hit.is_empty()


func _clear_frozen_visual() -> void:
	if is_instance_valid(_frozen_effect):
		_frozen_effect.release()
		_frozen_effect = null


## Apply an incoming damage packet using the ordinary bear’s own damage rules.
func receive_damage(packet: Packet) -> void:
	if not _ready_for_play or state == State.CORPSE or health <= 0:
		return
	if packet.category == FROZEN_CATEGORY:
		if int(profile["native_config_flags"]) & 2:
			return
		state = State.FROZEN
		timer = packet.amount
		if not is_instance_valid(_frozen_effect):
			var b: Array = profile["bounds"]
			var bounds := AABB(Vector3(b[0], b[2], b[4]), Vector3(b[1] - b[0], b[3] - b[2], b[5] - b[4]))
			_frozen_effect = preload("res://scripts/combat/frozen_effect.gd").attach(self, _model, bounds)
		return
	var from_player := packet.source_actor == _player
	var behind := global_basis.z.dot(packet.direction) > 0.0
	if state == State.FROZEN:
		_clear_frozen_visual()
		if is_instance_valid(_combat):
			_combat.play_enemy_shatter(global_position)
		health = 0
		_die(from_player, behind, packet.category)
		timer = 0.0
		return
	health -= _damage_amount(packet)
	if health <= 0:
		_cue(Cues.DEATH, global_position)
		_die(from_player, behind, packet.category)
		if packet.is_explosive() and preload("res://scripts/game_settings.gd").gibbing:
			preload("res://scripts/combat/gib_effect.gd").present(get_parent(), _model,
				global_position, packet.direction, clampf(float(packet.amount) / 80.0, 1.0, 2.0))
			_model.hide()
			if _hat != null:
				_hat.hide()
	elif from_player:
		var tick := Engine.get_physics_frames()
		if tick != _last_hurt_cue:
			_last_hurt_cue = tick
			_cue(Cues.HURT, global_position)
		_active_target = true
		_set_state(State.HIT, int(profile["hit_back"] if behind else profile["hit_front"]), 4.0)


## Return the damage amount for the supplied arguments.
func _damage_amount(packet: Packet) -> int:
	return packet.amount


## Enter the death state and perform the actor’s retirement bookkeeping.
func _die(from_player: bool, behind: bool, category: int) -> void:
	_marching = false
	_clear_vehicle_departure()
	_spawn_drop()
	if _regular_bear and _prop != null:
		_prop.hide()
	set_deferred("collision_layer", 0)
	collision_mask = 0
	var delay := 90.0 if from_player and category != 0 else 120.0
	_set_state(State.CORPSE, int(profile["death_back"] if from_player and behind else profile["death_front"]), delay)
	if from_player and _player is PortCampaignPlayer:
		_player.time_attack_credit.emit()
	killed.emit(actor_type)


## Spawn a drop. Update visibility.
func _spawn_drop() -> void:
	var player := _player as PortCampaignPlayer
	if not is_instance_valid(player) or player.combat == null or _bone < 0:
		return
	if not EnemyDrop.allowed(actor_type, int(profile.get("native_config_flags", 0)), _drop_actor_flags()):
		return
	var drop := EnemyDrop.new()
	drop.name = "RocketAmmo" if actor_type == 0xfc52 else "DroppedWeapon"
	get_parent().get_parent().add_child(drop, true)
	drop.launch(player, _anchor(_bone), _drop_velocity(), actor_type)
	if _prop != null:
		_prop.hide()


## Return the drop actor flags from the current state.
func _drop_actor_flags() -> int:
	return int(profile.get("native_actor_flags", 0))


## Return the result of [code]velocity / 30.0[/code].
func _drop_velocity() -> Vector3:
	return velocity / 30.0


## Perform the melee step for the ordinary bear.
func _melee(toward: Vector3) -> void:
	var damage_scale := player_melee_damage_scale if _regular_bear and _player is PortCampaignPlayer else 1.0
	_deliver_melee(toward, damage_scale)


## Deliver melee. Update source actor, receiver, and amount.
func _deliver_melee(toward: Vector3, damage_scale: float) -> void:
	_cue(Cues.MELEE_HIT, _voice_center())
	var hit := Packet.new()
	hit.source_actor = self
	hit.receiver = _player
	hit.amount = roundi(float(_ai["melee_damage"]) * damage_scale)
	hit.category = 6
	hit.enemy_attack = true
	hit.position = _player.global_position
	hit.direction = toward.normalized()
	hit.deliver()


## Perform the shoot step for the ordinary bear.
func _shoot() -> void:
	if not is_instance_valid(_combat) or _bone < 0:
		return
	var bone := _anchor(_bone)
	var at := bone * (Math.vector(profile["barrel"]) * float(profile["scale"]))
	var toward := _player.global_position + Vector3.UP * 2.0 - at
	var id := 1 if actor_type == 0x7327 else (2 if actor_type == 0xe11d else 4)
	_combat.submit_enemy_shot(self, at, toward, 10.0, int(_ai["shot_damage"]), id)
	_combat.play_enemy_fire(global_position)


## Route the requested source sound cue through the local presentation owner.
func _cue(cue: int, at: Vector3) -> void:
	if is_instance_valid(_combat):
		_combat.play_enemy_cue(actor_type, cue, at)


## Perform the cue if idle step for the ordinary bear.
func _cue_if_idle() -> void:
	if state == State.IDLE and is_instance_valid(_combat):
		_combat.play_enemy_idle(actor_type, global_position)


## Return the voice center from the current state.
func _voice_center() -> Vector3:
	return to_global(_bear_bounds_midpoint)


## Return the anchor for the supplied arguments.
func _anchor(bone_index: int) -> Transform3D:
	var world := _skeleton.global_transform * _skeleton.get_bone_global_pose(bone_index)
	return Transform3D(world.basis.orthonormalized(), world.origin)


## Update the prop.
func _update_prop() -> void:
	_update_hat()
	if _prop != null and _bone >= 0:
		_prop.global_transform = _anchor(_bone) * _weapon_grip


## Update the hat.
func _update_hat() -> void:
	# The accessory is a top-level model. It must follow the head even after
	# the living body controller stops moving.
	if _hat != null and _hat_bone >= 0:
		_hat.global_transform = _anchor(_hat_bone) * _hat_socket


## Enter the requested state with its animation and duration.
func _set_state(next: State, animation: int, delay: float) -> void:
	var preserve_sample := state == next and _clip == animation
	if _ready_for_play and _active_target and not _marching \
			and state in [State.IDLE, State.WANDER, State.PATROL] and next == State.CHASE:
		_cue(Cues.ALERT, global_position)
	state = next
	timer = delay
	if preserve_sample or animation < 0 or animation >= _clips.size():
		return
	_clip = animation
	_sample = 0.0


## Advance the pose.
func _advance_pose(units: float, override_rate := -1.0) -> int:
	var definition: Dictionary = _clips[_clip]
	var samples: Array = definition["samples"]
	if samples.is_empty():
		return 0
	var before := floori(_sample)
	var rate := override_rate if override_rate >= 0.0 else (float(_rates[_clip]) if _clip < _rates.size() else 0.0)
	_sample += units * rate
	var after := floori(_sample)
	var count := samples.size()
	var loops := bool(definition["loop"])
	var events := 0
	if loops:
		before %= count
		after %= count
	else:
		before = mini(before, count - 1)
		if after >= count:
			after = count - 1
			events = CLIP_END
	while before != after:
		events |= int(samples[before][1])
		before += 1
		if before == count:
			before = 0
			events |= CLIP_END
	var clip_name := StringName(definition["animation_names"][0])
	if _animation.assigned_animation != clip_name:
		_animation.play(clip_name)
	elif state == State.CORPSE and _regular_bear and not loops and before == count - 1 and after == before:
		# The static final frame already owns the visible skeleton pose.
		return events
	var location := fposmod(_sample, float(count)) if loops else minf(_sample, count - 1.0)
	_animation.seek(location / float(definition["samples_per_second"]), true)
	_animation.pause()
	return events


## Measure separation using the distance function used by this controller.
static func _distance(delta: Vector3) -> float:
	return Patrol.distance(delta)


## Read the path from the requested path. Return an empty record when the data is unavailable.
static func _read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return data if data is Dictionary else {}
