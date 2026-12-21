extends CharacterBody3D
## Fox movement, shot events and lethal parent notification for AB76 and F5BA.

## Animation roles in this skeleton’s source clip order.
const ClipName := preload("res://scripts/animation_clip.gd")

enum Clip {
	UNSET = -1,
	STEP_NEAR_TARGET = 0,
	WALK = 1,
	DEFEAT_FROM_FRONT = 2,
	DEFEAT_FROM_BEHIND = 3,
	FIRE_FORWARD_ORBIT = 4,
	FIRE_REVERSE_ORBIT = 5,
	HIT_FROM_FRONT = 7,
	HIT_FROM_BEHIND = 9,
	IDLE = 11,
}

const MeleeStatus := preload("res://scripts/combat/melee_status.gd")
const Pose := preload("res://scripts/cinematics/cinematic_motion.gd")
const EnemyDrop := preload("res://scripts/combat/enemies/enemy_drop.gd")
## Lifecycle states of the fox.
enum State { IDLE, SCRIPTED_WALK, APPROACH, ORBIT, RECOIL, TAUNT, DEAD, RETIRED }

## Max health used by the fox.
@export var max_health := 600
## Constructed height offset relative to its local origin.
@export var constructed_height_offset := -0.4463282823562622
## Shot events lookup table used by this scene.
@export var shot_events: Dictionary[int, PackedInt32Array]
## Pistol scene instantiated by the owning node.
@export var pistol: PackedScene
## Pistol audio audio resource played by this scene.
@export var pistol_audio: AudioStreamWAV
## Mask model scene instantiated by the owning node.
@export var mask_model: PackedScene
## Mask scale applied to the authored value.
@export var mask_scale := 1.5
## Mask bone used by the fox.
@export var mask_bone := 3
## Native config flags used by the fox.
@export var native_config_flags := 0
## Native actor flags used by the fox.
@export var native_actor_flags := 0

@onready var _model: Node3D = $Model
@onready var _hitbox: Area3D = $ShotTarget

var health: int
var state := State.IDLE
var guarded := true
var _source: PortPlacement
var _waypoint: Node3D
var _player: PortCampaignPlayer
var _send: Callable
var _skeleton: Skeleton3D
var _animation: AnimationPlayer
var _weapons: Array[Node3D] = []
var _mask: Node3D
var _goal := Vector3.ZERO
var _smooth := Vector3.ZERO
var _step_velocity := Vector3.ZERO
var _samples := 0.0
var _state_time := 0
var _clip := int(Clip.UNSET)
var _age := 0
var _seed := 1
var _spread_seed := 1
var _reverse := false


## Connect the fox to the source record, the supplied waypoint, and the active player. Return false
## when its required bindings cannot be resolved.
func bind(source: PortPlacement, waypoint: Node3D,
		player: PortCampaignPlayer, send: Callable) -> bool:
	if source == null or waypoint == null or source.actor_type != 0xab76 or source.flags != 1:
		return false
	_waypoint = waypoint
	return _bind_profile(source, player, send)


## Bind the masked. Return whether the request succeeded. Return [code]false[/code] when there is no
## mask.
func bind_masked(source: PortPlacement, player: PortCampaignPlayer, send: Callable) -> bool:
	if source == null or source.actor_type != 0xf5ba or source.flags != 2 or mask_model == null:
		return false
	guarded = false
	if not _bind_profile(source, player, send) or mask_bone not in range(_skeleton.get_bone_count()):
		return false
	_mask = mask_model.instantiate() as Node3D
	if _mask == null:
		return false
	add_child(_mask)
	_update_mask()
	return true


## Bind the profile. Return whether the request succeeded. Return [code]false[/code] when there is no
## pistol.
func _bind_profile(source: PortPlacement, player: PortCampaignPlayer, send: Callable) -> bool:
	if pistol == null:
		return false
	var animators := _model.find_children("*", "AnimationPlayer", true, false)
	var bones := _model.find_children("*", "Skeleton3D", true, false)
	if animators.is_empty() or bones.is_empty():
		return false
	_source = source
	_player = player
	_send = send
	_animation = animators[0] as AnimationPlayer
	_skeleton = bones[0] as Skeleton3D
	if _skeleton.get_bone_count() <= 23:
		return false
	_animation.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	for _hand in 2:
		var gun := pistol.instantiate() as Node3D
		add_child(gun)
		_weapons.append(gun)
	global_transform = source.global_transform
	global_position.y += constructed_height_offset
	_goal = global_transform * Vector3(0, 0, 2)
	_smooth = _goal
	health = max_health
	_set_state(State.IDLE, int(Clip.IDLE), 60 + _random() % 30)
	return true


## Route an incoming message to the fox.
func receive(message: int) -> void:
	if state in [State.DEAD, State.RETIRED]:
		return
	match message:
		17:
			_goal = _waypoint.global_position
			_set_state(State.SCRIPTED_WALK, int(Clip.WALK), 20 + _random() % 10)
		6:
			guarded = false
			_goal = _waypoint.global_position
			_set_state(State.IDLE, int(Clip.IDLE), 20)
		18:
			_retire()


## Advance the fox by the supplied simulation ticks.
func advance(ticks: int, camera_paused: bool) -> void:
	if state == State.RETIRED:
		return
	if state != State.DEAD and MeleeStatus.blocks_control(self):
		return
	for tick in ticks:
		_age += 1
		if camera_paused and state not in [State.SCRIPTED_WALK, State.DEAD]:
			_animate(0.4, false)
			continue
		_advance_tick()
		for hand in _weapons.size():
			_weapons[hand].global_transform = _gun_pose(hand)
		if _mask != null:
			_update_mask()


## Update the mask. Update basis and global transform.
func _update_mask() -> void:
	var pose := _skeleton.global_transform * _skeleton.get_bone_global_pose(mask_bone)
	pose.basis = pose.basis.scaled(Vector3.ONE * mask_scale)
	_mask.global_transform = pose


## Advance the tick.
func _advance_tick() -> void:
	var target := _player.rescue_pose().origin
	var distance := Pose.approximate_distance(target - global_position)
	var walking := state in [State.SCRIPTED_WALK, State.APPROACH, State.ORBIT]
	var rate := 0.4
	var speed := 0.0
	var damping := 0.65
	if walking:
		damping = 0.95
		speed = 0.4
		var movement := Pose.approximate_distance(Vector3(_step_velocity.x, _step_velocity.y, _step_velocity.z))
		rate = (3.0 if state == State.SCRIPTED_WALK else 2.0) * movement
		if state == State.SCRIPTED_WALK:
			var to_goal := Pose.approximate_distance(_waypoint.global_position - global_position) - 3.0
			speed = 0.3 * to_goal / 8.0 if to_goal <= 8.0 else 0.3
			_play(int(Clip.STEP_NEAR_TARGET if to_goal <= 8.0 else Clip.WALK))
	var direction := (target - (global_position + Vector3.UP * 2.0)).normalized()
	var facing := global_basis.z.dot(direction)
	var fire := (state == State.APPROACH and Pose.approximate_distance(_goal - global_position) <= 40.0) 		or (state == State.ORBIT and (absf(facing) < 0.2 or facing > 0.8))
	_animate(rate, fire)
	if state == State.DEAD:
		_state_time -= 1
		if _state_time <= 0:
			_retire()
		return
	_steer(speed, damping, walking)
	_move_body()
	_state_time -= 1
	if _state_time <= 0:
		_decide(target, facing, distance)


## Update the heading or velocity toward the active movement target.
func _steer(speed: float, damping: float, turn: bool) -> void:
	_smooth = _smooth.lerp(_goal, 0.125)
	var offset := _smooth - global_position
	var horizontal := Vector3(offset.x, 0.0, offset.z)
	var desired := _limited(horizontal, maxf(0.0, speed))
	var correction := _limited(desired - Vector3(_step_velocity.x, 0.0, _step_velocity.z), 0.06)
	_step_velocity.x = _step_velocity.x * damping + correction.x
	_step_velocity.z = _step_velocity.z * damping + correction.z
	if turn and horizontal.length_squared() >= 0.0625:
		var angle := atan2(horizontal.z, horizontal.x) - atan2(global_basis.z.z, global_basis.z.x)
		global_basis *= Basis(Vector3.UP, -clampf(wrapf(angle, -PI, PI), -0.35, 0.35))


## Return the limited for the supplied arguments.
func _limited(direction: Vector3, maximum: float) -> Vector3:
	var length := Pose.approximate_distance(direction)
	return direction * (minf(maximum, length) / length) if length > 0.000001 else Vector3.ZERO


## Move body. Update Y and step velocity.
func _move_body() -> void:
	_step_velocity.y -= 35.0 / 900.0
	var left := _step_velocity
	for contact in 3:
		var collision := move_and_collide(left)
		if collision == null:
			break
		var normal := collision.get_normal()
		_step_velocity = _step_velocity.slide(normal)
		left = collision.get_remainder().slide(normal)
		if left.length_squared() < 0.00000001:
			break


## Evaluate the current context and choose the next behavior or state transition.
func _decide(target: Vector3, facing: float, distance: float) -> void:
	match state:
		State.IDLE:
			if not guarded and _player.health > 0 and distance < 80.0 and (distance < 20.0 or facing > 0.0) and _visible(target):
				_goal = target
				_smooth = target
				_set_state(State.APPROACH, int(Clip.STEP_NEAR_TARGET), 5)
			else:
				_state_time = (30 if distance >= 100.0 else 10) + _random() % 10
		State.SCRIPTED_WALK:
			if Pose.approximate_distance(_waypoint.global_position - global_position - Vector3.UP * 2.0) < 8.0:
				_set_state(State.IDLE, int(Clip.STEP_NEAR_TARGET), 20)
			else:
				_goal = _waypoint.global_position
				_state_time = 20 + _random() % 10
		State.APPROACH:
			if _player.health <= 0 or not _visible(target):
				_set_state(State.IDLE, int(Clip.STEP_NEAR_TARGET), 10)
			elif distance < 15:
				_reverse = bool(_random() & 1)
				_set_state(State.ORBIT, int(Clip.FIRE_REVERSE_ORBIT if _reverse else Clip.FIRE_FORWARD_ORBIT), 10)
			else:
				_goal = target
				_set_state(State.APPROACH, int(Clip.WALK if _random() & 1 else Clip.STEP_NEAR_TARGET), 5)
		State.ORBIT:
			if distance > 20.0 or _player.health <= 0:
				_set_state(State.APPROACH, int(Clip.STEP_NEAR_TARGET), 5)
			else:
				var angle := _age * (-0.05 if _reverse else 0.05)
				_goal = target + Vector3(sin(angle) * 15.0, 0.0, cos(angle) * 15.0)
				_set_state(State.ORBIT, int(Clip.WALK if absf(facing) >= 0.4 else (Clip.FIRE_FORWARD_ORBIT if _reverse else Clip.FIRE_REVERSE_ORBIT)), 5)
		State.RECOIL, State.TAUNT:
			_goal = global_transform * Vector3.BACK
			_smooth = _goal
			_set_state(State.ORBIT, int(Clip.FIRE_FORWARD_ORBIT), 10)


## Report whether the visible condition is satisfied.
func _visible(target: Vector3) -> bool:
	var query := PhysicsRayQueryParameters3D.create(global_position + Vector3.UP * 2.0, target, 2 | 8 | 64, [get_rid(), _player.get_rid()])
	return get_world_3d().direct_space_state.intersect_ray(query).is_empty()


## Enter the requested state with its animation and duration.
func _set_state(next: State, clip: int, duration: int) -> void:
	state = next
	_state_time = duration
	_play(clip)


## Start the requested animation clip using this actor’s playback rate.
func _play(clip: int) -> void:
	if _clip == clip:
		return
	_clip = clip
	_samples = 0.0
	_animation.play(ClipName.numbered(clip), 10.0 / 30.0)
	_animation.advance(0.0)


## Advance the active model animation and return its authored events.
func _animate(rate: float, can_fire: bool) -> void:
	_animation.advance(rate / 30.0)
	var events: PackedInt32Array = shot_events.get(_clip, PackedInt32Array())
	if not events.is_empty() and can_fire:
		for sample in range(floori(_samples), floori(_samples + rate)):
			var flags := events[posmod(sample, events.size())]
			for hand in 2:
				if flags & (1 << hand):
					_fire(hand)
	_samples += rate


## Resolve the gun attachment pose from the active model.
func _gun_pose(hand: int) -> Transform3D:
	var bone := _skeleton.get_bone_global_pose(15 if hand == 0 else 23)
	var grip := Transform3D(Pose.rotation(Vector3(1.6, PI, 0)), Vector3(0.0, 0.5, 0.1))
	return _skeleton.global_transform * bone * grip


## Perform the fire step for the fox.
func _fire(hand: int) -> void:
	if _player.combat == null:
		return
	var muzzle := _gun_pose(hand)
	var aim := (_player.rescue_pose().origin - muzzle.origin).normalized() if state == State.ORBIT else muzzle.basis.z
	for axis in 3:
		_spread_seed = (_spread_seed * 0x41c64e6d + 0x3039) & 0xffff
		aim[axis] += (1.0 - 2.0 * _spread_seed / 65536.0) * 0.01
	_player.combat.submit_enemy_shot(self, muzzle.origin, aim, 10.0, 2, 0)
	if pistol_audio != null and DisplayServer.get_name() != "headless":
		$ShotSound.play()


## Apply an incoming damage packet using the fox’s own damage rules.
func receive_damage(packet: PortDamagePacket) -> void:
	if state in [State.DEAD, State.RETIRED] or packet.amount <= 0 or packet.category == 17:
		return
	if state == State.IDLE and _mask == null:
		_set_state(State.TAUNT, int(Clip.STEP_NEAR_TARGET), 20)
		return
	health = maxi(0, health - packet.amount)
	var from_front := packet.direction.dot(global_basis.z) < 0.0
	if health == 0:
		_spawn_drop()
		_hitbox.collision_layer = 0
		if packet.source_actor == _player:
			_player.time_attack_credit.emit()
		var clip := int(Clip.DEFEAT_FROM_FRONT if from_front else Clip.DEFEAT_FROM_BEHIND)
		var animation := _animation.get_animation(ClipName.numbered(clip))
		_set_state(State.DEAD, clip, ceili(animation.length * 30.0 / 0.4))
		_send.call(_source.parent_id, 6, 0)
	else:
		_set_state(State.RECOIL, int(Clip.HIT_FROM_FRONT if from_front else Clip.HIT_FROM_BEHIND), 20)


## Spawn a drop. Update visibility.
func _spawn_drop() -> void:
	if not is_instance_valid(_player) or _player.combat == null \
			or not EnemyDrop.allowed(_source.actor_type, native_config_flags, native_actor_flags):
		return
	var bone := _skeleton.global_transform * _skeleton.get_bone_global_pose(15)
	var drop := EnemyDrop.new()
	drop.name = "DroppedWeapon"
	get_parent().add_child(drop, true)
	drop.launch(_player, Transform3D(bone.basis.orthonormalized(), bone.origin), _step_velocity, _source.actor_type)
	_weapons[0].hide()


## Remove this instance from active updates and release its presentation.
func _retire() -> void:
	state = State.RETIRED
	_hitbox.collision_layer = 0
	hide()


## Advance the controller’s random sequence and return the resulting sample.
func _random() -> int:
	_seed = (_seed * 0x41c64e6d + 0x3039) & 0xffff
	return _seed
