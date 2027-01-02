class_name PortCampaignPlayer
extends CharacterBody3D
## Dry-control entry point. The authored motion owners attach before this step.

## Reports the result that should be credited to the active time trial.
signal time_attack_credit
## Actual health loss; sent even when this peer's optional blood presentation is disabled.
signal blood_hit(at: Vector3, direction: Vector3, amount: int)
signal gib_requested(at: Vector3, direction: Vector3, strength: float)

const TIME_UNITS_PER_SECOND := 30.0
const HURT_VOICE_COOLDOWN := 25.0
const HURT_POSE_UNITS := 9.0
const NO_SUPPORT := -1
const ICE_MATERIAL := 3
const SLOW_SURFACE := 4
const HOT_SURFACE := 5
const FIRE_DAMAGE_PER_SECOND := 7
const FIRE_INITIAL_UNITS := int(TIME_UNITS_PER_SECOND) - FIRE_DAMAGE_PER_SECOND
const FIRE_IGNITION_SECONDS := 2.0
const DRY_ACCELERATION := 0.072 * TIME_UNITS_PER_SECOND
const FOLLOW_PITCH_LIMIT := 0.75
const FIRST_PERSON_PITCH_LIMIT := 1.45
const FALL_DAMAGE_CATEGORY := 8
const FALL_DAMAGE_PER_IMPACT_UNIT := 100.0
const SPAWN_PROTECTION_UNITS := 30.0
const YAW_PER_PIXEL := 0.5 * 0.5 * (192.0 / 200.0) / 128.0
const PITCH_PER_PIXEL := 0.5 * 0.06 * 3.0 * (192.0 / 200.0) / 128.0
const ARENA_JUMP := 1
const ARENA_WALK := 2
const ARENA_FIRE := 4
const ARENA_FIRST_PERSON := 8
const ARENA_SHOULDER_LEFT := 16
const ARENA_SHOULDER_RIGHT := 32
const NEXT_WEAPON_SLOT := 8
const CYCLE_WEAPON_UP := 9
const CYCLE_WEAPON_DOWN := 10
const ClimbMotion := preload("res://scripts/climb_motion.gd")
const StairMotion := preload("res://scripts/stair_motion.gd")
const Settings := preload("res://scripts/game_settings.gd")
const WATER_SPLASH := "res://generated/audio/samples/furfighters/sample_0087.wav"
const UNDERWATER_LOOP := "res://generated/audio/samples/furfighters/sample_0124.wav"
const PlayerPowerups := preload("res://scripts/player_powerups.gd")
const GameplayPointer := preload("res://scripts/gameplay_pointer.gd")
const MeleeStatus := preload("res://scripts/combat/melee_status.gd")

## Player and passage animation states, using the source phase values.
enum DigPhase { IDLE = 0, ENTERING = 13, EMERGING = 14 }

## Dry movement phase and the applicable gravity or glide rule.
enum AirMode { GROUND, JUMP, FALL, GLIDE }

## Reports the updated health to listeners.
signal health_changed(value: int)
## Notifies listeners of the recovery available event.
signal recovery_available
## Notifies listeners of the defeated event.
signal defeated(attacker: Node3D)
## Asks the session to apply or forward the selected weapon command.
signal weapon_choice_requested(command: int)
## Notifies listeners of the ground jump accepted event.
signal ground_jump_accepted(grunt: bool)

## View used by the campaign player.
@export var view: PortFollowCamera
## Presentation used by the campaign player.
@export var presentation: Node3D
## Maximum speed used by the campaign player.
@export var maximum_speed := 0.528 * TIME_UNITS_PER_SECOND
## Eye height used by the campaign player.
@export var eye_height := 1.175
## Jump speed used by the campaign player.
@export var jump_speed := 0.35 * TIME_UNITS_PER_SECOND
## Gravity used by the campaign player.
@export var gravity := 0.04 * TIME_UNITS_PER_SECOND * TIME_UNITS_PER_SECOND
## Maximum automatic stair rise in level units. Set to zero to disable automatic steps.
@export_range(0.0, 1.5, 0.01) var stair_height := 1.04
## Friction fraction of ordinary ground. A smaller value makes ice more slippery.
@export_range(0.01, 1.0, 0.01) var ice_grip := 0.1

@onready var _movement_shape: CollisionShape3D = $MovementSphere
@onready var powerups: PlayerPowerups = $Powerups

var health := 100:
	set(value):
		if value == health:
			return
		health = value
		health_changed.emit(health)
var first_person := false:
	set(value):
		first_person = value
		if is_instance_valid(view) and not _authored_camera:
			view.fov = _first_person_fov if first_person else _follow_fov
var character_index := PortCharacterProfile.Character.ROOFUS
var character_variant := PortCharacterProfile.ModelVariant.STANDARD
var arena_team := 0
var arena_rebalance := false
const MatchRules := preload("res://scripts/arena/match_rules.gd")
## Host simulation flags. Campaign players keep the neutral defaults.
var arena_rules := 0
var arena_predator := false
var arena_infected := false
var _blast_push := Vector3.ZERO
var _defeat_focus := Vector3.ZERO
var character_skins: Dictionary = {}
var space_character_voice := false
var local_audio_listener := true
## Use the campaign entry grace period instead of the arena's one-second spawn protection.
var campaign_spawn_protection := true
var character_health := PackedInt32Array([100, 100, 100, 100, 100, 100])
var authored_damage_bounds: Array
var _age_units := 0.0
var _jump_audio_units := 0.0
var _hurt_audio_units := 0.0
var _hurt_pose_units := 0.0
var _terrain_damage_clock := 0.0
var _terrain_damage_material := 0
## Enable the Village hearth rules without changing other maps' terrain damage.
var fire_floor_enabled := false
var _fire_exposure := 0.0
## Count in thirtieths of a hit point. Start one tick away from the first hit.
var _fire_damage_units := FIRE_INITIAL_UNITS
var _frozen_units := 0.0
var _arena_slow_seconds := 0.0
## Host-only zombie movement request; positions/velocity/pose use normal snapshots.
var arena_zombie_climb := Vector3.ZERO
var _frozen_effect: Node3D
var _was_gibbed := false
var _gib_seed := 0
var _gib_pose: Dictionary = {}
## Reliable respawns separate lives from delayed unreliable pose packets.
var arena_life := 0
var _bullet_damage_remainder := 0.0
var _damage_random := RandomNumberGenerator.new()
var _yaw := 0.0
var _pitch := 0.0
var _drive := Vector2.ZERO
var _dry_velocity := Vector3.ZERO
var _support_material := NO_SUPPORT
var _air_mode := AirMode.GROUND
var _air_units := 0.0
var _glide_gravity := 0.0
var _wall_push := Vector3.ZERO
var _lift_cabin: PortSectionMotion
var _lift_pose := Transform3D.IDENTITY
var _lift_supports: Array[PortSectionMotion] = []
var _climb := ClimbMotion.new()
var _stairs := StairMotion.new()
var _guide := false
var _guide_target: Vector3
var _authored_guidance := false
var _authored_talking := false
var debug_invulnerable := false
const Animations := preload("res://scripts/player_animations.gd")

const WATER_CLIPS := {
	PortSwimState.Mode.SURFACE: Animations.WaterSlot.SURFACE,
	PortSwimState.Mode.TREAD: Animations.WaterSlot.TREAD,
	PortSwimState.Mode.DIVE: Animations.WaterSlot.DIVE,
	PortSwimState.Mode.UNDERWATER_IDLE: Animations.WaterSlot.UNDERWATER_IDLE,
}
const DebugOptions := preload("res://scripts/debug_options.gd")

var debug_flight := DebugOptions.FlightMode.OFF
var _debug_collision := Vector2i.ZERO
var _debug_noclip_active := false
var _authored_target: Vector3
var _authored_speed := 0.0
var _authored_yaw := 0.0
var _authored_guide_units := -1.0
var _authored_camera := false
var _minigame_locks: Dictionary[StringName, bool] = {}
var _carrier_clip: StringName
var _carrier_rate := 0.0
var _authored_wind := Vector3.ZERO
var _zone_gravity_scale := 1.0
var _flight_start: Vector3
var _flight_velocity: Vector3
var _flight_gravity := 0.0
var _flight_duration := 0.0
var _flight_age := 0.0
var _flight_collides := false
var _follow_fov := 60.0
var _first_person_fov := 60.0
var _mouse_sensitivity := 1.0
var _controller_sensitivity := 1.0
var _show_view_model := false
var _view_model_distance := 100.0
var _changer_timer := 0.0
var _changer_target: Vector3
var _model: Node3D
var _profile: PortCharacterProfile
var _rescuing := false
var _dig_state := DigPhase.IDLE
var _dig_request: Callable
var _local_transfer_hidden := false
var _plane_crossing: Callable
var _quest_units := 0.0
var _quest_clip: StringName
var _quest_rate := 1.0
var _animation: AnimationPlayer
var _current_clip: StringName
var _height_locked_climb := false
var _water_query: Callable
var _ice_water_query: Callable
var _ice_water_shell: MeshInstance3D
var _water_ripple: Callable
var _current_query: Callable
var _dry_currents := false
var _dry_current_axes := Vector3.ONE
var _current_push := Vector3.ZERO
var _swim := PortSwimState.new()
var _water_splash: AudioStreamPlayer
var _underwater_voice: AudioStreamPlayer
var _underwater_tint: ColorRect
var _underwater_filters: Array[Dictionary] = []
var _remote_controls := false
var _replay_controls := false
var forward_weapon_input := false
var arena_input_blocked := false
var _remote_motion := Vector2.ZERO
var _remote_buttons := 0
var _previous_buttons := 0
var _walking := false
var combat: PortCombatController


## Initialize the campaign player after its scene children become available.
func _ready() -> void:
	preload("res://scripts/materials/material_lifetime.gd").prepare(get_tree().root)
	var state := Settings.read()
	apply_view_settings(state.fov, state.sensitivity, state.controller_sensitivity,
		state.first_person_fov, state.view_model, state.view_model_distance)
	if local_audio_listener:
		_initialize_underwater()


## Create the local submerged tint, surface splash and looping water audio.
func _initialize_underwater() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	_underwater_tint = ColorRect.new()
	_underwater_tint.set_anchors_preset(Control.PRESET_FULL_RECT)
	_underwater_tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_underwater_tint.color = Color(0.0, 0.06, 0.24, 0.34)
	_underwater_tint.hide()
	layer.add_child(_underwater_tint)
	_water_splash = AudioStreamPlayer.new()
	_water_splash.stream = load(WATER_SPLASH)
	_water_splash.bus = &"Effects"
	_water_splash.max_polyphony = 2
	add_child(_water_splash)
	_underwater_voice = AudioStreamPlayer.new()
	var stream := load(UNDERWATER_LOOP) as AudioStreamWAV
	if stream != null:
		_underwater_voice.stream = stream.duplicate() as AudioStreamWAV
		_underwater_voice.stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
		_underwater_voice.stream.loop_end = int(_underwater_voice.stream.get_length() * _underwater_voice.stream.mix_rate)
	_underwater_voice.bus = &"Effects"
	_underwater_voice.volume_db = -10.0
	add_child(_underwater_voice)
	for bus in [&"Effects", &"Gunfire"]:
		var index := AudioServer.get_bus_index(bus)
		if index < 0:
			continue
		var filter := AudioEffectLowPassFilter.new()
		filter.cutoff_hz = 900.0
		AudioServer.add_bus_effect(index, filter)
		var slot := AudioServer.get_bus_effect_count(index) - 1
		AudioServer.set_bus_effect_enabled(index, slot, false)
		_underwater_filters.append({"bus": index, "effect": filter})


## Removing a previous player shifts the effect slots shared by all listeners.
func _underwater_slot(row: Dictionary) -> int:
	for slot in AudioServer.get_bus_effect_count(row.bus):
		if AudioServer.get_bus_effect(row.bus, slot) == row.effect:
			return slot
	return -1


## Update submerged audio and screen tint without affecting remote replicas.
func _update_underwater() -> void:
	if not local_audio_listener:
		return
	var camera_depth := float(_water_query.call(view.global_position)) if _water_query.is_valid() else -1.0
	var active := camera_depth > 0.0
	if _underwater_tint.visible != active:
		_underwater_tint.visible = active
		# PC 0041A85D / 0041A8CE play the same cue on both camera crossings.
		if _water_query.is_valid() and _water_splash.stream != null:
			_water_splash.play()
		for row in _underwater_filters:
			var slot := _underwater_slot(row)
			if slot >= 0:
				AudioServer.set_bus_effect_enabled(row.bus, slot, active)
	if active and not _underwater_voice.playing and _underwater_voice.stream != null:
		_underwater_voice.play()
	elif not active and _underwater_voice.playing:
		_underwater_voice.stop()


## Apply independent follow/first-person FOV and the optional camera weapon model.
func apply_view_settings(fov: float, sensitivity: float, controller_sensitivity := 100.0,
		first_fov := 60.0, show_view_model := false, view_distance := 100.0) -> void:
	_mouse_sensitivity = sensitivity / 100.0
	_controller_sensitivity = controller_sensitivity / 100.0
	_follow_fov = fov
	_first_person_fov = first_fov
	_show_view_model = show_view_model
	_view_model_distance = view_distance
	if not _authored_camera:
		view.fov = first_fov if first_person else fov
	if combat != null:
		combat.view_model_enabled = show_view_model
		combat.view_model_distance = 0.85 * view_distance / 100.0


## Update ice water shell, current clip, and bullet damage remainder.
func enter(start: Transform3D) -> void:
	_defeat_focus = start.origin + Vector3.UP * 0.7
	if _was_gibbed:
		presentation.visible = not first_person
	_was_gibbed = false
	_gib_pose.clear()
	_gib_seed = 0
	if is_instance_valid(_ice_water_shell):
		_ice_water_shell.queue_free()
		_ice_water_shell = null
		_current_clip = &""
	MeleeStatus.clear(self)
	_bullet_damage_remainder = 0.0
	_hurt_audio_units = 0.0
	_hurt_pose_units = 0.0
	global_position = start.origin - Vector3.UP * 0.5
	_lift_cabin = null
	motion_mode = MOTION_MODE_GROUNDED
	var heading := -start.basis.z
	_yaw = atan2(-heading.x, -heading.z)
	_pitch = 0.0
	velocity = Vector3.ZERO
	_drive = Vector2.ZERO
	_reset_traction()
	_reset_air_motion()
	_climb.reset()
	_climb.lockout = false
	_age_units = 0.0
	_terrain_damage_clock = 0.0
	_terrain_damage_material = 0
	_fire_exposure = 0.0
	_fire_damage_units = FIRE_INITIAL_UNITS
	_zone_gravity_scale = 1.0
	_blast_push = Vector3.ZERO
	# Arena respawns reuse the map's water and fan callbacks.
	_swim = PortSwimState.new()
	_current_push = Vector3.ZERO
	_quest_units = 0.0
	_frozen_units = 0.0
	_arena_slow_seconds = 0.0
	arena_zombie_climb = Vector3.ZERO
	_sync_frozen_visual()
	_previous_buttons = 0
	view.reset_follow()
	_update_view(0.0)


## Update guide and guide target.
func guide_to(target: Vector3) -> void:
	_guide = true
	_guide_target = target


## Cancel exit guidance.
func cancel_exit_guidance() -> void:
	_guide = false


## Perform the use remote controls step for the campaign player.
func use_remote_controls() -> void:
	_remote_controls = true
	set_process_unhandled_input(false)


## Perform the use replay controls step for the campaign player.
func use_replay_controls() -> void:
	use_remote_controls()
	_replay_controls = true


## Apply the replay input.
func apply_replay_input(buttons: int, mouse: Vector2) -> void:
	var motion := Vector2(int(bool(buttons & 0x80)) - int(bool(buttons & 0x40)),
		int(bool(buttons & 0x10)) - int(bool(buttons & 0x20)))
	var actions := (ARENA_FIRE if buttons & 4 else 0) | (ARENA_JUMP if buttons & 2 else 0)
	set_arena_input(motion, _yaw - mouse.x * YAW_PER_PIXEL, _pitch - mouse.y * PITCH_PER_PIXEL, actions)


## Report whether the dialogue accept held condition is satisfied.
func dialogue_accept_held() -> bool:
	return bool(_remote_buttons & ARENA_FIRE) if _replay_controls else Input.is_action_pressed(&"ui_accept")


## Return whether the campaign player accepts live pointer.
func accepts_live_pointer() -> bool:
	return not arena_input_blocked and not _replay_controls and GameplayPointer.accepts_input(get_window())


## Set the arena input. Update remote motion, remote buttons, and yaw.
func set_arena_input(motion: Vector2, yaw: float, pitch: float, buttons: int) -> void:
	_remote_motion = motion.limit_length()
	_remote_buttons = buttons & 15
	_yaw = wrapf(yaw, -PI, PI)
	first_person = bool(buttons & ARENA_FIRST_PERSON)
	var limit := PI * 0.5 if arena_rules & MatchRules.Modifier.ROCKET else FIRST_PERSON_PITCH_LIMIT
	_pitch = clampf(pitch, -limit, limit)
	view.shoulder = int(bool(buttons & ARENA_SHOULDER_RIGHT)) - int(bool(buttons & ARENA_SHOULDER_LEFT))


## Read the arena input.
func read_arena_input(delta := 0.0) -> Array:
	if delta > 0.0:
		advance_controller_look(delta)
	var motion := Vector2.ZERO if arena_input_blocked else Input.get_vector(
		&"move_left", &"move_right", &"move_back", &"move_forward")
	return [motion, _yaw, _pitch, _local_buttons()]


## Return the aim angles without allocating an inventory snapshot for bot steering.
func arena_look() -> Vector2:
	return Vector2(_yaw, _pitch)


## Aim at the center of the actual collision sphere, including smaller characters.
func arena_aim_point() -> Vector3:
	return _movement_shape.global_position


## Read the arena pose.
func read_arena_pose() -> Array:
	return [global_position, velocity, _yaw, _pitch, health, _current_clip,
		combat.inventory_state() if combat != null else {}, _frozen_units, _was_gibbed,
		combat.instagib_reload if combat != null else 0.0, arena_life,
		combat.melee_pose() if combat != null else [], _arena_slow_seconds]


## Apply the arena pose. Update yaw, pitch, and Y.
func apply_arena_pose(pose: Array, local: bool, blend: float, delta: float) -> void:
	if pose.size() > 10 and int(pose[10]) != arena_life:
		return
	var target: Vector3 = pose[0]
	global_position = target if global_position.distance_squared_to(target) > 100.0 else global_position.lerp(target, blend)
	velocity = pose[1]
	var previous_health := health
	# A reliable gib event may precede an older, still-alive unreliable snapshot.
	health = 0 if _was_gibbed else int(pose[4])
	if local and health <= 0:
		_age_units = 0.0 if previous_health > 0 else _age_units + delta * TIME_UNITS_PER_SECOND
		first_person = false
	if previous_health > 0 and health <= 0:
		preload("res://scripts/combat/fluff_effect.gd").death(get_parent(), global_position + Vector3.UP)
		_defeat_focus = global_position + Vector3.UP * 1.2
	if health <= 0:
		_was_gibbed = _was_gibbed or (bool(pose[8]) if pose.size() > 8 else false)
		presentation.visible = not first_person and not (_was_gibbed and Settings.gibbing)
	elif previous_health <= 0:
		_was_gibbed = false
		presentation.visible = not first_person
		view.reset_follow()
	var was_frozen := _frozen_units > 0.0
	_frozen_units = maxf(0.0, float(pose[7])) if pose.size() > 7 and health > 0 else 0.0
	_arena_slow_seconds = maxf(0.0, float(pose[12])) if pose.size() > 12 and health > 0 else 0.0
	_sync_frozen_visual()
	if combat != null:
		combat.apply_melee_pose(pose[11] if pose.size() > 11 else [], health > 0 and _frozen_units <= 0.0)
	if not local or health <= 0:
		_yaw = float(pose[2])
		_pitch = float(pose[3])
	presentation.rotation.y = _yaw + PI
	var clip := StringName(pose[5])
	var submerged := _profile != null and _profile.water_animations.size() >= 4 \
		and character_index == PortCharacterProfile.Character.RICO and clip in [
			_profile.water_animations[int(Animations.WaterSlot.DIVE)],
			_profile.water_animations[int(Animations.WaterSlot.UNDERWATER_IDLE)],
		]
	presentation.position.y = 1.5 if submerged else 0.0
	presentation.rotation.x = -_pitch if submerged else 0.0
	var melee_animation := combat != null and combat.owns_melee_animation()
	if _animation != null and not melee_animation and clip != _current_clip and _animation.has_animation(clip):
		_current_clip = clip
		_animation.play(clip, 0.08, Animations.movement_rate(character_index, clip, _profile.run_animation_rate))
	if _animation != null:
		if _frozen_units > 0.0:
			_animation.pause()
		elif was_frozen and not melee_animation:
			_animation.play()
	if local:
		_update_view(delta * TIME_UNITS_PER_SECOND)
		_update_underwater()
	if combat != null and pose.size() > 6:
		if pose.size() > 9:
			combat.instagib_reload = float(pose[9])
		var inventory: Dictionary = pose[6]
		if inventory != combat.inventory_state():
			combat.restore_inventory(inventory)
		var aim := health > 0 and allows_weapon_pose()
		var origin := view.global_position if local else global_position + Vector3.UP * eye_height
		var direction := -view.global_basis.z if local else Vector3.FORWARD.rotated(
			Vector3.RIGHT, _pitch).rotated(Vector3.UP, _yaw)
		combat.step(delta, false, origin, direction, false, first_person, aim, false, true)


## Specialized full-body clips keep ownership; only ordinary movement receives the ready arm.
func allows_weapon_pose() -> bool:
	return health > 0 and _frozen_units <= 0.0 and not _authored_camera \
		and not _authored_guidance and not _authored_talking and not _rescuing \
		and _dig_state == DigPhase.IDLE and _quest_units <= 0.0 and _carrier_clip.is_empty() \
		and not _swim.active() and not _climb.attached \
		and _current_clip in Animations.MOTION_NAMES


## Return the local buttons from the current state.
func _local_buttons() -> int:
	var camera_bits := ARENA_FIRST_PERSON if first_person else 0
	if view.shoulder != 0:
		camera_bits |= ARENA_SHOULDER_LEFT if view.shoulder < 0 else ARENA_SHOULDER_RIGHT
	if arena_input_blocked:
		return camera_bits
	var jump := ARENA_JUMP if Input.is_action_pressed(&"jump") else 0
	var walk := ARENA_WALK if Input.is_action_pressed(&"port_walk") else 0
	var can_fire := not GameplayPointer.capture_disabled or accepts_live_pointer()
	var fire := ARENA_FIRE if can_fire and Input.is_action_pressed(&"port_fire") else 0
	return jump | walk | fire | camera_bits


## Begin authored guidance. Update authored talking, authored guidance, and authored target.
func begin_authored_guidance(target: Transform3D, speed: float, duration: float, use_pose_yaw: bool) -> void:
	_authored_talking = false
	_authored_guidance = true
	_authored_target = target.origin
	_authored_speed = speed
	_authored_guide_units = duration
	var heading := target.basis.z if use_pose_yaw else target.origin - global_position
	_authored_yaw = _yaw if Vector2(heading.x, heading.z).is_zero_approx() else atan2(-heading.x, -heading.z)


## End authored guidance.
func end_authored_guidance() -> void:
	_authored_guidance = false


## Set the authored talking.
func set_authored_talking(active: bool) -> void:
	_authored_talking = active
	end_authored_guidance()


## Set or clear the movement lock owned by the named minigame.
func set_minigame_lock(owner: StringName, active: bool) -> void:
	if active:
		_minigame_locks[owner] = true
	else:
		_minigame_locks.erase(owner)


## Update swim, drive, and carrier clip.
func ride_authored_pose(pose: Transform3D, clip: StringName, rate: float) -> void:
	if _carrier_clip.is_empty():
		_swim = PortSwimState.new()
		_climb.reset()
		end_authored_guidance()
		_drive = Vector2.ZERO
	_carrier_clip = clip
	_carrier_rate = rate
	global_position = pose.origin - Vector3.UP * 0.5
	velocity = Vector3.ZERO
	var heading := pose.basis.z
	if not Vector2(heading.x, heading.z).is_zero_approx():
		_yaw = atan2(-heading.x, -heading.z)
	presentation.global_basis = pose.basis.orthonormalized()
	_update_animation()


## End authored ride. Update carrier clip and rotation.
func end_authored_ride() -> void:
	if _carrier_clip.is_empty():
		return
	_carrier_clip = &""
	presentation.rotation = Vector3(0.0, _yaw + PI, 0.0)
	_reset_air_motion()


## Place authored pose. Update lift cabin, yaw, and terrain damage material.
func place_authored_pose(native_pose: Transform3D) -> void:
	global_position = native_pose.origin - Vector3.UP * 0.5
	_lift_cabin = null
	var forward := native_pose.basis.z
	if not Vector2(forward.x, forward.z).is_zero_approx():
		_yaw = atan2(-forward.x, -forward.z)
	velocity = Vector3.ZERO
	_reset_traction()
	_terrain_damage_material = 0
	_fire_exposure = 0.0
	_authored_guidance = false
	_authored_talking = false
	_flight_duration = 0.0
	presentation.rotation.y = _yaw + PI


## Begin authored flight. Update flight start, flight duration, and flight age.
func begin_authored_flight(recipient: Transform3D, duration: int, gravity_parameter: int,
		animation_clip := -1, collide := false) -> void:
	if duration <= 0:
		return
	_flight_start = global_position
	_flight_duration = duration
	_flight_age = 0.0
	_flight_collides = collide
	_flight_gravity = -0.05 * (gravity_parameter / 128.0) / 5.0
	var end := recipient.origin + Vector3.UP * 0.5
	_flight_velocity = (end - _flight_start) / _flight_duration
	_flight_velocity.y -= 0.5 * _flight_gravity * _flight_duration
	if animation_clip >= 0 and _animation != null:
		var clip := Animations.track_name(int(character_index), animation_clip)
		if _animation.has_animation(clip):
			_current_clip = clip
			_animation.play(clip, 0.08, 0.5)


## Advance the authored flight. Update flight age, Y, and flight duration.
func _advance_authored_flight(units: float) -> void:
	var last_age := _flight_age
	_flight_age = minf(_flight_age + units, _flight_duration)
	if _flight_collides:
		var delta := _flight_age - last_age
		var movement := (_flight_velocity + Vector3.UP * (0.5 * _flight_gravity * (_flight_age + last_age))) * delta
		var hit := move_and_collide(movement)
		if hit != null:
			move_and_collide(hit.get_remainder().slide(hit.get_normal()))
	else:
		global_position = (_flight_start + _flight_velocity * _flight_age
			+ Vector3.UP * (0.5 * _flight_gravity * _flight_age * _flight_age))
	velocity = Vector3.ZERO
	if _flight_age >= _flight_duration:
		if _flight_collides:
			velocity.y = (_flight_velocity.y + _flight_gravity * _flight_age) * TIME_UNITS_PER_SECOND
		_flight_duration = 0.0


## Set the authored camera from the supplied pose. Update follow fov, fov, and authored camera.
func set_authored_camera(pose: Transform3D) -> void:
	if not _authored_camera:
		_follow_fov = view.fov
		view.fov = rad_to_deg(2.0 * atan(240.0 / 640.0))
	_authored_camera = true
	view.global_transform = pose


## Clear the authored camera. Update authored camera and fov.
func clear_authored_camera() -> void:
	if _authored_camera:
		_authored_camera = false
		view.fov = _follow_fov
		view.reset_follow()


## Set the authored wind.
func set_authored_wind(source_velocity: Vector3) -> void:
	_authored_wind = source_velocity


## Set the gravity multiplier contributed by the active movement zone.
func set_zone_gravity_scale(value: float) -> void:
	_zone_gravity_scale = value


## Bind the water. Update water query, ice water query, and swim.
func bind_water(depth_query: Callable, current_query: Callable, allow_dry_currents := false,
		dry_axes := Vector3.ONE, ripple := Callable(), ice_depth_query := Callable()) -> void:
	_water_query = depth_query
	_ice_water_query = ice_depth_query
	if not _water_query.is_valid():
		_swim = PortSwimState.new()
	_current_query = current_query
	_dry_currents = allow_dry_currents
	_dry_current_axes = dry_axes
	_water_ripple = ripple


## Return whether the campaign player is swimming.
func is_swimming() -> bool:
	return _swim.active()


## Bind the lift supports.
func bind_lift_supports(sections: Array) -> void:
	_lift_supports.clear()
	for section: PortSectionMotion in sections:
		if section.carries_lift_passengers:
			_lift_supports.append(section)


## Return the current model.
func motion_rig() -> Node3D:
	return _model


## Return whether the player can enter a character sphere in the current movement state.
func available_for_changer() -> bool:
	return health > 0 and not _guide and not _authored_guidance and not _authored_camera \
		and not _authored_talking and _minigame_locks.is_empty() and not _rescuing and _dig_state == DigPhase.IDLE \
		and _changer_timer <= 0.0 and _frozen_units <= 0.0 and _carrier_clip.is_empty() \
		and not _climb.attached and _quest_units <= 0.0 and _flight_duration <= 0.0


## Test the debug can move condition for the supplied state.
func debug_can_move() -> bool:
	return health > 0 and not _guide and not _authored_guidance and not _authored_camera \
		and not _authored_talking and _minigame_locks.is_empty() and not _rescuing and _dig_state == DigPhase.IDLE \
		and _changer_timer <= 0.0 and _frozen_units <= 0.0 and _carrier_clip.is_empty() \
		and _quest_units <= 0.0 and _flight_duration <= 0.0 and not _local_transfer_hidden and not arena_input_blocked


## Report whether the debug dialogue running condition is satisfied.
func debug_dialogue_running() -> bool:
	return _authored_talking or (_authored_guidance and _minigame_locks.is_empty())


## Bind the dig.
func bind_dig(request: Callable) -> void:
	_dig_request = request


## Begin quest action. Update quest clip, quest rate, and quest units.
func begin_quest_action(pose: Transform3D, clip: StringName, rate: float, units: int) -> void:
	_quest_clip = clip
	_quest_rate = rate
	_quest_units = float(units)
	var heading := pose.basis.z
	_yaw = atan2(-heading.x, -heading.z)
	global_position = pose.origin - Vector3.UP * 0.5
	presentation.rotation.y = _yaw + PI
	velocity = Vector3.ZERO
	_swim = PortSwimState.new()
	_update_animation()


## Return whether the campaign player is digging.
func is_digging() -> bool:
	return _dig_state != DigPhase.IDLE


## Set the dig state. Update dig state and current clip.
func set_dig_state(value: DigPhase) -> void:
	_dig_state = value
	velocity = Vector3.ZERO
	_current_clip = &""
	_update_animation()


## Place after dig. Update yaw, pitch, and Y.
func place_after_dig(pose: Transform3D) -> void:
	global_position = pose.origin - Vector3.UP * 0.5
	_yaw = atan2(-pose.basis.z.x, -pose.basis.z.z)
	_pitch = 0.0
	presentation.rotation.y = _yaw + PI
	view.reset_follow()


## Set the local transfer hidden. Update local transfer hidden and visible.
func set_local_transfer_hidden(hidden: bool) -> void:
	if _local_transfer_hidden != hidden:
		_local_transfer_hidden = hidden
		presentation.visible = not hidden and not first_person


## Bind the plane transfers.
func bind_plane_transfers(crossing: Callable) -> void:
	_plane_crossing = crossing


## Apply the plane transfer. Update yaw, lift cabin, and velocity.
func _apply_plane_transfer(previous_root: Vector3) -> void:
	var root := global_position + Vector3.UP * 0.5
	var transfer: Transform3D = _plane_crossing.call(previous_root, root)
	if transfer == Transform3D.IDENTITY:
		return
	var target := transfer * root
	var rotation := transfer.basis.orthonormalized()
	var heading := rotation * Vector3.FORWARD.rotated(Vector3.UP, _yaw)
	_yaw = atan2(-heading.x, -heading.z)
	global_position = target - Vector3.UP * 0.5
	_lift_cabin = null
	velocity = rotation * velocity
	_swim.velocity = rotation * _swim.velocity
	_wall_push = rotation * _wall_push
	_current_push = rotation * _current_push
	_dry_velocity = rotation * _dry_velocity
	_dry_velocity.y = 0.0
	_support_material = NO_SUPPORT
	_climb.rebase(transfer)
	presentation.rotation.y = _yaw + PI
	if not _authored_camera:
		view.rebase_follow(root, target, rotation)
	reset_physics_interpolation()


## Perform the pin local transfer step for the campaign player.
func pin_local_transfer(root: Vector3) -> void:
	global_position = root - Vector3.UP * 0.5
	_lift_cabin = null


## Complete local transfer. Update yaw, velocity, and wall push.
func complete_local_transfer(pose: Transform3D) -> void:
	var before := rescue_pose().origin
	var heading := pose.basis.z
	var previous_yaw := _yaw
	_yaw = atan2(-heading.x, -heading.z)
	pin_local_transfer(pose.origin)
	velocity = Vector3.ZERO
	_reset_traction()
	_swim.velocity = Vector3.ZERO
	_wall_push = Vector3.ZERO
	presentation.rotation.y = _yaw + PI
	if not _authored_camera:
		view.rebase_follow(before, pose.origin, Basis(Vector3.UP, _yaw - previous_yaw))


## Update changer target and changer timer.
func guide_character_to(target: Vector3) -> void:
	_changer_target = target
	_changer_timer = 35.0


## Finish character guidance.
func finish_character_guidance() -> void:
	_changer_timer = 0.0


## Return the current transform used when recording a campaign checkpoint.
func checkpoint_pose() -> Transform3D:
	var heading := Vector3.FORWARD.rotated(Vector3.UP, _yaw)
	return Transform3D(Basis.looking_at(heading), global_position + Vector3.UP * 0.5)


## Return whether the player can start a rescue without interrupting an incompatible action.
func available_for_rescue() -> bool:
	return available_for_changer() and is_on_floor() and not _swim.active()


## Return whether the campaign player is rescuing.
func is_rescuing() -> bool:
	return _rescuing


## Start the player’s authored rescue action and preserve the child-facing direction.
func begin_rescue(direction: Vector3) -> void:
	_rescuing = true
	_yaw = atan2(-direction.x, -direction.z)
	velocity = Vector3.ZERO
	first_person = false
	presentation.show()
	presentation.rotation.y = _yaw + PI
	view.reset_follow()
	_current_clip = &""
	_update_animation()


## Finish rescue. Update rescuing and current clip.
func finish_rescue() -> void:
	_rescuing = false
	_current_clip = &""


## Return the rescue pose from the current state.
func rescue_pose() -> Transform3D:
	return Transform3D(Basis(Vector3.UP, _yaw + PI), global_position + Vector3.UP * 0.5)


## Return whether the campaign player can recover.
func can_recover() -> bool:
	return health <= 0 and _age_units > 60.0


## Apply damage to the player after checking protection, hit type and the active character abilities.
func receive_damage(packet: PortDamagePacket) -> void:
	if health <= 0:
		return
	var attacker := packet.source_actor as PortCampaignPlayer
	if packet.amount > 0 and attacker != self and is_teammate(attacker):
		return
	if attacker == self and arena_rules & MatchRules.Modifier.ROCKET and packet.amount > 0:
		return
	if packet.amount < 0:
		health = mini(200, health - packet.amount)
		return
	if debug_invulnerable:
		return
	var protection_units := 64.0 if campaign_spawn_protection else SPAWN_PROTECTION_UNITS
	# Direct lava contact in campaign must hurt even on a brief crossing
	# during the initial combat grace period. Preserve arena spawn protection.
	var on_hazard := campaign_spawn_protection and packet.kind == PortDamagePacket.Kind.TERRAIN
	if not on_hazard and _age_units <= protection_units and packet.amount <= 99 and _frozen_units <= 0.0:
		return
	var amount_before_shield := packet.amount
	var lethal := attacker != null and attacker != self and packet.amount > 0 \
		and MatchRules.mode(arena_rules) == MatchRules.Mode.INSTAGIB
	if arena_rebalance and attacker != null and attacker.arena_rebalance:
		amount_before_shield = preload("res://scripts/arena/weapon_balance.gd").damage(packet, attacker)
	var abilities := _profile.combat_abilities if _profile != null else null
	if abilities != null and not lethal:
		var source := packet.source_actor
		var enemy_attack := packet.enemy_attack or (is_instance_valid(source) and source != self \
			and (source.is_in_group(&"prototype_enemy") or source is PortCampaignPlayer))
		if enemy_attack and not packet.is_explosive() and not packet.follow_up \
				and abilities.enemy_evasion_chance > 0.0 and _damage_random.randf() < abilities.enemy_evasion_chance:
			return
		if packet.kind == PortDamagePacket.Kind.BULLET and abilities.bullet_damage_multiplier != 1.0:
			# Health uses integer units. Carry fractional damage so two-point
			# bullets still lose exactly 25 percent over successive hits.
			var scaled := amount_before_shield * abilities.bullet_damage_multiplier + _bullet_damage_remainder
			amount_before_shield = floori(scaled + 0.00001)
			_bullet_damage_remainder = maxf(0.0, scaled - amount_before_shield)
			if amount_before_shield == 0:
				return
	var damage := health if lethal else powerups.absorb(amount_before_shield)
	if damage < 0:
		return
	if packet.category == 0x11 and not lethal:
		if arena_rebalance and attacker != null and attacker.arena_rebalance and packet.weapon_id == 13 and health >= 20:
			if _arena_slow_seconds <= 0.0:
				_dry_velocity *= 0.85
				velocity.x *= 0.85
				velocity.z *= 0.85
			_arena_slow_seconds = 2.0
			return
		_arena_slow_seconds = 0.0
		_frozen_units = float(damage)
		if _animation != null and _frozen_units > 0.0:
			_animation.pause()
		_sync_frozen_visual()
		return
	var amount := maxi(health, damage) if _frozen_units > 0.0 else damage
	_frozen_units = 0.0
	_sync_frozen_visual()
	health = maxi(0, health - amount)
	if amount > 0 and packet.category not in [0x11, 0x16]:
		var at := packet.position
		if at.is_zero_approx() or at.distance_squared_to(global_position) > 100.0:
			at = global_position + Vector3.UP
		preload("res://scripts/combat/blood_effect.gd").present(get_parent(), at, packet.direction, amount)
		blood_hit.emit(at, packet.direction, amount)
	if amount > 0 and health > 0 and packet.category != 0x16:
		_hurt_pose_units = HURT_POSE_UNITS
		_update_animation()
	if amount > 0 and packet.category != 0x16 and combat != null:
		if _hurt_audio_units <= 0.0:
			combat.play_damage_voice(character_index, false, space_character_voice)
			_hurt_audio_units = HURT_VOICE_COOLDOWN
		if health == 0:
			combat.play_damage_voice(character_index, true, space_character_voice)
	if health == 0:
		preload("res://scripts/combat/fluff_effect.gd").death(get_parent(), global_position + Vector3.UP)
		_defeat_focus = global_position + Vector3.UP * 1.2
		_age_units = 0.0
		first_person = false
		presentation.show()
		view.reset_follow()
		_update_animation()
		if packet.is_explosive() and not is_instance_valid(_ice_water_shell):
			var at := global_position + Vector3.UP
			var strength := clampf(float(amount) / 80.0, 1.0, 2.0)
			present_gibs(at, packet.direction, strength)
			gib_requested.emit(at, packet.direction, strength)
		defeated.emit(packet.source_actor)


func present_gibs(at: Vector3, direction: Vector3, strength: float, seed_value := 0,
		pose: Dictionary = {}) -> void:
	const Gib := preload("res://scripts/combat/gib_effect.gd")
	_defeat_focus = at
	_was_gibbed = true
	_gib_seed = seed_value if seed_value != 0 else RandomNumberGenerator.new().randi_range(1, 0x7fffffff)
	_gib_pose = pose if not pose.is_empty() else Gib.capture_pose(_model, at, combat._mounted if combat != null else null)
	if Settings.gibbing:
		Gib.present(get_parent(), _model, at, direction, strength, _gib_seed, _gib_pose,
			combat._mounted if combat != null else null)
		presentation.hide()


func gibbed_body_hidden() -> bool:
	return _was_gibbed and Settings.gibbing


func is_teammate(other: PortCampaignPlayer) -> bool:
	return is_instance_valid(other) and arena_team != 0 and other.arena_team == arena_team


func set_arena_team(team: int) -> void:
	arena_team = clampi(team, 0, 2)
	if is_instance_valid(_model):
		preload("res://scripts/arena/team_colors.gd").apply(_model, arena_team,
			combat._mounted if is_instance_valid(combat) else null)


func defeat_focus() -> Vector3:
	return _defeat_focus if gibbed_body_hidden() else global_position + Vector3.UP * 1.2


## Report whether the disguise rejects condition is satisfied.
func disguise_rejects(enemy_type: int) -> bool:
	return powerups.rejects_enemy(enemy_type)


## Rebind the new model and combat attachments, then restore the target character’s health and
## movement profile.
func apply_character(profile: PortCharacterProfile) -> bool:
	var skin := &""
	if profile != null and profile.variant == PortCharacterProfile.ModelVariant.STANDARD:
		skin = StringName(character_skins.get(profile.character_index, &""))
		profile = PortAddons.profile_for(profile.character_index, skin)
	if profile == null or profile.model == null:
		return false
	var model := profile.model.instantiate() as Node3D
	if model == null:
		return false
	PortNativeMaterials.apply(model)
	PortAddons.apply_skin(model, profile.character_index, skin)
	presentation.add_child(model)
	var result: Error
	if combat == null:
		var controller := PortCombatController.new()
		controller.name = "Combat"
		add_child(controller)
		result = controller.configure(self, model, profile.character_index, PortCombatController.MASK_WORLD,
				PortCombatController.MASK_RECEIVERS)
		if result == OK:
			combat = controller
			combat.melee_finished.connect(func() -> void: _current_clip = &"")
		else:
			controller.queue_free()
	else:
		result = combat.rebind_player_model(model, profile.character_index)
	if result != OK:
		model.queue_free()
		push_error("Cannot load the authored character rig: " + error_string(result))
		return false
	if is_instance_valid(_model):
		_clear_frozen_visual()
		character_health[character_index] = health
		health = character_health[profile.character_index]
		preload("res://scripts/materials/material_lifetime.gd").retire(_model)
	_model = model
	_profile = profile
	_sync_frozen_visual()
	_hurt_pose_units = 0.0
	_bullet_damage_remainder = 0.0
	combat.set_character_abilities(profile.combat_abilities)
	combat.view_model_enabled = _show_view_model
	combat.view_model_distance = 0.85 * _view_model_distance / 100.0
	authored_damage_bounds = Array(profile.damage_bounds)
	_swim = PortSwimState.new()
	_reset_air_motion()
	_climb.reset()
	_climb.lockout = false
	if fire_floor_enabled and character_index != profile.character_index:
		_fire_exposure = 0.0
		_fire_damage_units = FIRE_INITIAL_UNITS
		_terrain_damage_material = 0
		MeleeStatus.extinguish_floor_fire(self)
	character_index = profile.character_index
	character_variant = profile.variant
	maximum_speed = profile.maximum_speed
	var sphere := SphereShape3D.new()
	sphere.radius = profile.radius
	_movement_shape.shape = sphere
	_movement_shape.position.y = profile.radius
	var players := model.find_children("*", "AnimationPlayer", true, false)
	_animation = players[0] as AnimationPlayer if not players.is_empty() else null
	_current_clip = &""
	_update_animation()
	combat.hero_voice_enabled = true
	if String(skin).begins_with("cast:"):
		var entry := PortAddons.skin_entry(character_index, skin)
		if entry.get("kind") == "cast":
			var costume := preload("res://scripts/arena/cast_body.gd").new()
			costume.bind(self, _model, combat._mounted, entry)
			combat.hero_voice_enabled = false
	# Apply the tint to the visible costume after it has replaced the hero meshes.
	set_arena_team(arena_team)
	powerups.bind_model(presentation, _model, character_index, profile.radius)
	return true


## Handle input that was left unconsumed by GUI controls.
func _unhandled_input(event: InputEvent) -> void:
	if arena_input_blocked:
		return
	if health <= 0 or _frozen_units > 0.0 or _rescuing or _dig_state != DigPhase.IDLE or _authored_camera or _authored_guidance \
			or _authored_talking or not _minigame_locks.is_empty() or not _carrier_clip.is_empty() \
			or _local_transfer_hidden or _quest_units > 0.0:
		return
	var weapon_command := _weapon_command(event)
	if weapon_command >= 0:
		if forward_weapon_input:
			weapon_choice_requested.emit(weapon_command)
		else:
			apply_weapon_command(weapon_command)
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed(&"port_toggle_view"):
		first_person = not first_person
		presentation.visible = not first_person
		view.reset_follow()
	if event is InputEventMouseMotion and not _guide and _changer_timer <= 0.0 \
			and accepts_live_pointer():
		_yaw -= event.relative.x * YAW_PER_PIXEL * _mouse_sensitivity
		_pitch -= event.relative.y * PITCH_PER_PIXEL * _mouse_sensitivity


## Rocket jumping uses the full vertical arc on both the client and host.
func _pitch_limit() -> float:
	if arena_rules & MatchRules.Modifier.ROCKET:
		return PI * 0.5
	return FIRST_PERSON_PITCH_LIMIT if first_person else FOLLOW_PITCH_LIMIT


## Advance the controller look. Update yaw and pitch.
func advance_controller_look(delta: float) -> void:
	if arena_input_blocked or _remote_controls or health <= 0 or _frozen_units > 0.0 or _rescuing or _dig_state != DigPhase.IDLE or _guide \
			or _authored_camera or _authored_guidance or _authored_talking or not _minigame_locks.is_empty() \
			or not _carrier_clip.is_empty() or _local_transfer_hidden or _quest_units > 0.0 or _changer_timer > 0.0:
		return
	var stick := Input.get_vector(&"look_left", &"look_right", &"look_up", &"look_down")
	const YAW_RADIANS_PER_SECOND := 2.8
	const PITCH_RADIANS_PER_SECOND := 2.0
	_yaw -= stick.x * YAW_RADIANS_PER_SECOND * _controller_sensitivity * delta
	var limit := _pitch_limit()
	_pitch = clampf(_pitch - stick.y * PITCH_RADIANS_PER_SECOND * _controller_sensitivity * delta, -limit, limit)


## Return the weapon command for the supplied arguments.
func _weapon_command(event: InputEvent) -> int:
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode in range(KEY_0, KEY_7 + 1):
		return int(event.physical_keycode) - KEY_0
	if event.is_action_pressed(&"port_next_weapon"):
		return NEXT_WEAPON_SLOT
	if event.is_action_pressed(&"port_cycle_weapon_up"):
		return CYCLE_WEAPON_UP
	if event.is_action_pressed(&"port_cycle_weapon_down"):
		return CYCLE_WEAPON_DOWN
	return -1


## Apply the weapon command. Return whether the request succeeded.
func apply_weapon_command(command: int) -> bool:
	if combat == null or health <= 0 or _authored_camera or _authored_guidance or _authored_talking or not _minigame_locks.is_empty() \
			or _rescuing or _dig_state != DigPhase.IDLE or _quest_units > 0.0 or _flight_duration > 0.0 or _guide \
			or not _carrier_clip.is_empty():
		return false
	if command >= 0 and command < NEXT_WEAPON_SLOT:
		return combat.select_slot(command)
	if command == NEXT_WEAPON_SLOT:
		return combat.next_slot()
	if command in [CYCLE_WEAPON_UP, CYCLE_WEAPON_DOWN]:
		return combat.cycle_in_slot(command == CYCLE_WEAPON_UP)
	return false


## Run the campaign player update on the physics clock. Check world collisions.
func _physics_process(delta: float) -> void:
	# Restore exposure only after confirming floor contact this step. Flight,
	# climbing and other movement modes that return early break the streak.
	var previous_exposure := _fire_exposure
	_fire_exposure = 0.0
	advance_controller_look(delta)
	var units := delta * TIME_UNITS_PER_SECOND
	_hurt_audio_units = maxf(0.0, _hurt_audio_units - units)
	_hurt_pose_units = maxf(0.0, _hurt_pose_units - units)
	var buttons := _remote_buttons if _remote_controls else _local_buttons()
	var fire := bool(buttons & ARENA_FIRE)
	var weapon_input := _remote_controls or accepts_live_pointer()
	var debug_flying := debug_flight != DebugOptions.FlightMode.OFF and debug_can_move()
	_update_debug_collision(debug_flying and debug_flight == DebugOptions.FlightMode.NOCLIP)
	powerups.world_paused = _authored_camera or _rescuing
	var helpers_can_fire := health > 0 and weapon_input
	var helpers_can_search := _frozen_units <= 0.0 and not _swim.active() and _changer_timer <= 0.0
	powerups.advance(units, combat, fire and helpers_can_fire, _pitch, helpers_can_search)
	var jump_down := bool(buttons & ARENA_JUMP)
	var jump_pressed := jump_down and not (_previous_buttons & ARENA_JUMP) if _remote_controls \
		else not arena_input_blocked and Input.is_action_just_pressed(&"jump")
	_previous_buttons = buttons
	_walking = bool(buttons & ARENA_WALK)
	var was_recoverable := can_recover()
	var previous_regeneration := floori(_age_units / 300.0)
	_age_units += units
	_arena_slow_seconds = maxf(0.0, _arena_slow_seconds - delta)
	_jump_audio_units += units
	if health <= 0:
		_lift_cabin = null
		# Hurt volumes are not floors. A dead airborne body must keep falling through them.
		# The special sealed ice-water death intentionally floats at the surface.
		if not is_instance_valid(_ice_water_shell):
			velocity.y -= gravity * _zone_gravity_scale * delta
			velocity.x = move_toward(velocity.x, 0.0, gravity * delta)
			velocity.z = move_toward(velocity.z, 0.0, gravity * delta)
			move_and_slide()
		if combat != null:
			# Released shots must continue simulating after their owner dies.
			# Otherwise a frozen rocket remains beside the orbit camera until respawn.
			combat.step(delta, false, view.global_position, -view.global_basis.z, false)
			combat.hide_reticle()
			_update_animation()
		_update_view(units)
		if not was_recoverable and can_recover():
			recovery_available.emit()
		return
	if floori(_age_units / 300.0) > previous_regeneration:
		for index in range(character_health.size()):
			if index != character_index and character_health[index] < 100:
				character_health[index] += 1
	if MeleeStatus.blocks_control(self):
		_reset_traction()
		_update_view(units)
		if combat != null:
			combat.step(delta, false, view.global_position, -view.global_basis.z, false)
		return
	if debug_flying:
		_lift_cabin = null
		_reset_traction()
		_step_debug_flight(delta, units, fire, weapon_input)
		return
	if _rescuing or _dig_state != DigPhase.IDLE or _flight_duration > 0.0 or _quest_units > 0.0 or not _carrier_clip.is_empty():
		_lift_cabin = null
		_reset_traction()
		_quest_units = maxf(0.0, _quest_units - units)
		if _flight_duration > 0.0:
			_advance_authored_flight(units)
		_update_view(units)
		if combat != null:
			combat.step(delta, fire, view.global_position, -view.global_basis.z, false)
		return
	if _frozen_units > 0.0:
		_frozen_units = maxf(0.0, _frozen_units - units)
		if _frozen_units <= 0.0 and _animation != null:
			_current_clip = &""
		_sync_frozen_visual()
	var requested := _remote_motion
	if arena_infected and _frozen_units <= 0.0 and not arena_zombie_climb.is_zero_approx():
		var climb_scale := 0.85 if _arena_slow_seconds > 0.0 else 1.0
		velocity = (Vector3.UP * 8.0 + arena_zombie_climb * 4.0) * climb_scale
		move_and_slide()
		presentation.rotation.y = _yaw + PI
		var clip := _profile.climb_animation if not _profile.climb_animation.is_empty() else &"forward"
		if _animation != null and _current_clip != clip and _animation.has_animation(clip):
			_current_clip = clip
			_animation.play(clip, 0.1)
		if combat != null:
			combat.step(delta, false, view.global_position, -view.global_basis.z, false)
		_update_view(units)
		return
	if not _remote_controls:
		requested = Vector2.ZERO if arena_input_blocked else Input.get_vector(
			&"move_left", &"move_right", &"move_back", &"move_forward")
	var authored_control := _authored_camera or _authored_guidance or _authored_talking or not _minigame_locks.is_empty()
	if _frozen_units > 0.0 or authored_control:
		requested = Vector2.ZERO
		_drive = Vector2.ZERO
	_drive = _drive.lerp(requested * (127.0 / 128.0), 1.0 - pow(0.7, units))
	var horizontal_forward := Vector3.FORWARD.rotated(Vector3.UP, _yaw)
	var horizontal_right := Vector3.RIGHT.rotated(Vector3.UP, _yaw)
	var speed := maximum_speed * (0.5 if _walking else 1.0)
	speed *= 0.85 if _arena_slow_seconds > 0.0 else 1.0
	var movement := (horizontal_forward * _drive.y + horizontal_right * _drive.x) * speed
	var changing := _changer_timer > 0.0
	if _authored_guidance and not _guide and _frozen_units <= 0.0:
		var toward := _authored_target - global_position
		toward.y = 0.0
		movement = toward.normalized() * minf(_authored_speed * TIME_UNITS_PER_SECOND, toward.length() / delta)
		var yaw_step := clampf(angle_difference(_yaw, _authored_yaw), -0.06 * units, 0.06 * units)
		_yaw += yaw_step
	elif (_guide or changing) and _frozen_units <= 0.0:
		var toward := (_guide_target if _guide else _changer_target) - global_position
		toward.y = 0.0
		var guided_speed := minf((0.15 if _guide else 0.3) * TIME_UNITS_PER_SECOND, toward.length() / delta)
		movement = toward.normalized() * guided_speed
		if _guide and not toward.is_zero_approx():
			_yaw = atan2(-toward.x, -toward.z)
	var dry_depth := -1000000.0
	var probe := global_position + Vector3.UP * (_profile.water_probe_height if _profile != null else 1.0)
	var depth := float(_water_query.call(probe)) if _water_query.is_valid() else dry_depth
	var swimming := not _guide and not changing and not _authored_guidance and (depth >= 0.0 or _swim.active() or _swim.wet)
	var manual_motion := not _guide and not changing and not authored_control and _frozen_units <= 0.0 and not _local_transfer_hidden
	if manual_motion and not swimming:
		if arena_rules & MatchRules.Modifier.QUAKE:
			jump_pressed = jump_pressed or (jump_down and is_on_floor())
			_dry_velocity = MatchRules.accelerate(_dry_velocity, movement,
				is_on_floor() and not jump_pressed, delta, speed)
			movement = _dry_velocity
		else:
			movement = _advance_traction(movement, units)
	else:
		_reset_traction()
	velocity.x = movement.x
	velocity.z = movement.z
	var plane_enabled := _plane_crossing.is_valid() and not _local_transfer_hidden
	var previous_root := global_position + Vector3.UP * 0.5
	if not jump_down:
		_climb.lockout = false
	if manual_motion and _profile != null and _swim.active() and not _swim.submerged() \
			and not jump_pressed and _drive.y > 0.5 and _climb.try_bank(self, _profile, horizontal_forward, depth):
		_swim = PortSwimState.new()
		swimming = false
	var detached := _climb.attached and _climb.ledge_units == 0.0 and jump_pressed and manual_motion
	if detached:
		_climb.reset()
		_climb.lockout = true
		_air_mode = AirMode.FALL
		_air_units = 0.0
		velocity.y = 0.15 * TIME_UNITS_PER_SECOND
		_wall_push = _climb.normal * (0.1 * TIME_UNITS_PER_SECOND)
		swimming = false
	elif manual_motion and _profile != null and not _swim.active():
		var root_depth := float(_water_query.call(rescue_pose().origin)) if _water_query.is_valid() else dry_depth
		if _climb.step(self, _profile, horizontal_forward, _drive, units, root_depth):
			_lift_cabin = null
			_reset_traction()
			_reset_air_motion()
			if plane_enabled:
				_apply_plane_transfer(previous_root)
			presentation.rotation.y = atan2(_climb.normal.x, _climb.normal.z) + PI
			_update_animation()
			_update_view(units)
			if combat != null:
				combat.step(delta, fire, view.global_position, -view.global_basis.z, false, first_person)
			return
	else:
		_climb.reset()
	var sweep_correction := 0.0
	if swimming:
		var actor_root := global_position + Vector3.UP * 0.5
		var root_depth := float(_water_query.call(actor_root))
		var current := Vector3(_current_query.call(actor_root, _profile.water_bounds_height)) \
			if _current_query.is_valid() and _profile != null else Vector3.ZERO
		var dive := not authored_control and _frozen_units <= 0.0 and jump_pressed
		var stroke_multiplier := _profile.swim_speed_multiplier if _profile != null else 1.0
		velocity = _swim.step(units, velocity / TIME_UNITS_PER_SECOND, requested, _pitch, _yaw,
			depth, root_depth, character_index, dive, current, stroke_multiplier) * TIME_UNITS_PER_SECOND
		_reset_air_motion()
	elif is_on_floor() and not detached:
		_reset_air_motion()
		if manual_motion and jump_pressed:
			if _dig_request.is_valid() and bool(_dig_request.call()):
				return
			velocity.y = _jump_velocity()
			_air_mode = AirMode.JUMP
			_air_units = 30.0
			var grunt := floori(_jump_audio_units + 0.000001) % 3 == 0
			if combat != null:
				combat.play_movement_jump(character_index, grunt, space_character_voice)
			ground_jump_accepted.emit(grunt)
	else:
		sweep_correction = _advance_air(units, jump_down and manual_motion, jump_pressed and manual_motion)
		velocity += _wall_push
		_wall_push *= pow(0.65, units)
	if _dry_currents:
		_advance_dry_current(units, swimming)
	var wind := _authored_wind * TIME_UNITS_PER_SECOND
	velocity += wind
	velocity.y += sweep_correction
	if not _blast_push.is_zero_approx():
		velocity += _blast_push
		_blast_push.y = 0.0
		_blast_push = _blast_push.move_toward(Vector3.ZERO, delta * 28.0)
	var requested_velocity := velocity
	var was_airborne := not is_on_floor()
	# A swimmer should slide along submerged slopes without snapping to them.
	motion_mode = MOTION_MODE_FLOATING if swimming else MOTION_MODE_GROUNDED
	if manual_motion and not swimming and not was_airborne and not detached \
			and not jump_pressed and velocity.y <= 0.0 and not is_instance_valid(_lift_cabin):
		_stairs.raise_over_step(self, velocity.slide(up_direction) * delta, stair_height)
	_move_with_lift(delta, swimming)
	if _check_lethal_ice_water():
		_update_view(units)
		return
	var belt := Vector3.ZERO
	_terrain_damage_clock += units
	var hazard_tick := _terrain_damage_clock >= 1.0
	if hazard_tick:
		_terrain_damage_clock = fmod(_terrain_damage_clock, 1.0)
		if _water_ripple.is_valid() and not _local_transfer_hidden and not get_position_delta().is_zero_approx():
			_water_ripple.call(rescue_pose(), authored_damage_bounds)
	if swimming:
		_swim.velocity = get_real_velocity() / TIME_UNITS_PER_SECOND
		_swim.wet = float(_water_query.call(probe + get_position_delta())) > 0.0
	elif is_on_ceiling() and requested_velocity.y > 0.0:
		# End held-jump lift and sweep correction as soon as the sphere hits a roof.
		_air_mode = AirMode.FALL
		_air_units = 0.0
		velocity.y = minf(velocity.y, 0.0)
	elif not is_on_floor() and not is_on_ceiling():
		velocity.y -= wind.y + sweep_correction
	elif was_airborne and is_on_floor():
		_apply_landing_damage(requested_velocity.y)
	for index in range(get_slide_collision_count()):
		var contact := get_slide_collision(index)
		var collider := contact.get_collider() as Node3D
		var normal := contact.get_normal()
		if _terrain_damage_material < 7 and is_instance_valid(collider) and collider.has_meta(&"prototype_face_flags"):
			var point := contact.get_position()
			var span := maxf(0.04, contact.get_depth() + safe_margin)
			_terrain_damage_material = maxi(_terrain_damage_material, _terrain_material_at(point, normal, span, collider))
		while is_instance_valid(collider) and not collider.has_method(&"receive_contact"):
			collider = collider.get_parent_node_3d()
		if manual_motion and not swimming and normal.dot(up_direction) < cos(floor_max_angle):
			var pushing := is_instance_valid(collider) and collider.has_method(&"accepts_player_push") \
				and bool(collider.call(&"accepts_player_push"))
			if not pushing:
				_block_traction(normal)
		if is_instance_valid(collider):
			var inward_speed := minf(0.0, requested_velocity.dot(normal))
			collider.call(&"receive_contact", contact.get_position(), normal,
				normal * inward_speed / TIME_UNITS_PER_SECOND)
			if not swimming and is_on_floor() and normal.dot(up_direction) >= cos(floor_max_angle) \
					and collider is PortSectionMotion:
				if belt.is_zero_approx():
					belt = collider.conveyor_velocity()
				if collider.carries_lift_passengers:
					_lift_cabin = collider
	if not belt.is_zero_approx():
		move_and_collide(belt * delta)
	_support_material = NO_SUPPORT
	if is_on_floor() and not swimming:
		var support := ClimbMotion.trace(self, global_position + up_direction * 0.3, global_position - up_direction * 0.29)
		_support_material = (int(support.get("flags", 0)) >> 4) & 15
		var section := PortSectionMotion.collision_owner(support.get("collider"))
		if section != null and section.carries_lift_passengers:
			_lift_cabin = section
		elif not support.is_empty():
			_lift_cabin = null
	if _lift_cabin != null:
		_lift_pose = _lift_cabin.global_transform
	var fire_immune := fire_floor_enabled and character_index == PortCharacterProfile.Character.TWEEK
	if fire_floor_enabled and _support_material == HOT_SURFACE and not fire_immune \
			and not debug_invulnerable and health > 0:
		_fire_exposure = previous_exposure + delta
		if _fire_exposure + 0.000001 >= FIRE_IGNITION_SECONDS:
			MeleeStatus.sustain_floor_fire(self)
	if hazard_tick:
		var damage_material := _terrain_damage_material
		if _support_material in [HOT_SURFACE, 7]:
			damage_material = maxi(damage_material, _support_material)
		if swimming and damage_material < 7:
			damage_material = maxi(damage_material, _terrain_material_at(global_position, up_direction, 0.29))
		_terrain_damage_material = 0
		var hearth := fire_floor_enabled and damage_material == HOT_SURFACE
		var damage := 9999 if damage_material == 7 else 1
		if hearth:
			damage = 0
			if not fire_immune:
				_fire_damage_units += FIRE_DAMAGE_PER_SECOND
				damage = floori(_fire_damage_units / TIME_UNITS_PER_SECOND)
				_fire_damage_units %= int(TIME_UNITS_PER_SECOND)
		if damage_material != 0 and damage > 0:
			var terrain_hit := PortDamagePacket.new()
			terrain_hit.kind = PortDamagePacket.Kind.TERRAIN
			terrain_hit.amount = damage
			terrain_hit.category = 10 if hearth else 9
			terrain_hit.position = global_position + Vector3.UP * 0.5
			terrain_hit.direction = up_direction
			receive_damage(terrain_hit)
	if plane_enabled and health > 0:
		_apply_plane_transfer(previous_root)
	if _frozen_units <= 0.0:
		_update_animation()
	if global_position.y + 0.5 < -100.0:
		var packet := PortDamagePacket.new()
		packet.amount = 300
		packet.category = 0x15
		receive_damage(packet)
	presentation.rotation.y = _yaw + PI
	# The rig faces +Z while the view and stroke travel along -Z.
	presentation.rotation.x = -_pitch if _swim.submerged() else 0.0
	presentation.position.y = 1.5 if _swim.submerged() else 0.0
	_update_view(units)
	if combat != null:
		var in_water := swimming or _swim.active()
		var can_attack := health > 0 and _frozen_units <= 0.0 and not _guide and not changing and not authored_control
		var swimming_melee := in_water and _profile != null and _profile.combat_abilities != null \
			and _profile.combat_abilities.swimming_melee
		var aiming := can_attack and not in_water
		combat.step(delta, fire, view.global_position,
			-view.global_basis.z, (aiming or (can_attack and swimming_melee)) and weapon_input,
			first_person, aiming, swimming_melee)
	_update_underwater()
	_changer_timer = maxf(0.0, _changer_timer - units)
	if _authored_guidance and _authored_guide_units >= 0.0:
		_authored_guide_units = maxf(0.0, _authored_guide_units - units)
		if _authored_guide_units == 0.0:
			end_authored_guidance()


## Disable and remove this player's temporary underwater audio filters.
func _exit_tree() -> void:
	preload("res://scripts/materials/material_lifetime.gd").hold_on_exit(self)
	for row in _underwater_filters:
		var slot := _underwater_slot(row)
		if slot >= 0:
			AudioServer.remove_bus_effect(row.bus, slot)
	_underwater_filters.clear()


## Move with lift.
func _move_with_lift(delta: float, swimming: bool) -> void:
	var grounded := is_on_floor()
	var follow_rise := get_platform_velocity().y * delta if grounded else 0.0
	if swimming or not is_instance_valid(_lift_cabin):
		_lift_cabin = null
	elif _lift_cabin.passenger_space.has_volume():
		if not _lift_cabin.passenger_space.has_point(_lift_pose.affine_inverse() * _movement_shape.global_position):
			_lift_cabin = null
	elif not grounded:
		_lift_cabin = null
	if _lift_cabin == null:
		if not swimming and not grounded:
			follow_rise = _catch_rising_floor()
		move_and_slide()
	else:
		# Jolt solves against the last integrated cabin pose. Solve horizontal
		# and jump movement there, then carry the result to the authored pose.
		var physics_pose := _lift_physics_pose(_lift_cabin)
		var carried := physics_pose * (_lift_pose.affine_inverse() * global_position)
		follow_rise = _carry_outside_lift_collision(_lift_cabin, carried - global_position)
		var floor_layers := platform_floor_layers
		var wall_layers := platform_wall_layers
		var leave_mode := platform_on_leave
		# Godot's built-in platform transfer would apply the same motion again.
		platform_floor_layers = 0
		platform_wall_layers = 0
		platform_on_leave = PLATFORM_ON_LEAVE_DO_NOTHING
		move_and_slide()
		platform_floor_layers = floor_layers
		platform_wall_layers = wall_layers
		platform_on_leave = leave_mode
		carried = _lift_cabin.global_transform * (physics_pose.affine_inverse() * global_position)
		follow_rise += _carry_outside_lift_collision(_lift_cabin, carried - global_position)
	if not _authored_camera and not is_zero_approx(follow_rise):
		view.rebase_follow(Vector3.ZERO, Vector3.UP * follow_rise, Basis.IDENTITY)


## Return the carry outside lift collision for the supplied arguments.
func _carry_outside_lift_collision(lift: PortSectionMotion, displacement: Vector3) -> float:
	if displacement.is_zero_approx():
		return 0.0
	var before := global_position.y
	var ignored: Array[PhysicsBody3D] = []
	var bodies := lift.find_children("*", "PhysicsBody3D", true, false)
	bodies.push_front(lift)
	for body: PhysicsBody3D in bodies:
		if body != self and body not in get_collision_exceptions():
			add_collision_exception_with(body)
			ignored.append(body)
	move_and_collide(displacement)
	for body in ignored:
		remove_collision_exception_with(body)
	return global_position.y - before


## Return the lift physics pose for the supplied arguments.
func _lift_physics_pose(lift: PortSectionMotion) -> Transform3D:
	return PhysicsServer3D.body_get_state(lift.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM)


## Return the catch rising floor from the current state.
func _catch_rising_floor() -> float:
	var tallest_rise := 0.0
	for section in _lift_supports:
		if is_instance_valid(section) and section.collision_layer & collision_mask:
			tallest_rise = maxf(tallest_rise, section.global_position.y - section.previous_lift_pose.origin.y)
	if is_zero_approx(tallest_rise):
		return 0.0
	var foot := global_position
	var clearance := safe_margin * 2.0
	var probe := Vector3.UP * (tallest_rise + clearance)
	var hit := ClimbMotion.trace(self, foot + probe, foot - probe)
	var lift := PortSectionMotion.collision_owner(hit.get("collider"))
	if lift == null or not lift.carries_lift_passengers or Vector3(hit.normal).y < cos(floor_max_angle):
		return 0.0
	var local_contact := _lift_physics_pose(lift).affine_inverse() * Vector3(hit.position)
	var previous_floor := lift.previous_lift_pose * local_contact
	var current_floor := lift.global_transform * local_contact
	if previous_floor.y > foot.y + clearance or previous_floor.y >= current_floor.y or current_floor.y < foot.y:
		return 0.0
	var rise := _carry_outside_lift_collision(lift, Vector3.UP * (current_floor.y - foot.y + clearance))
	if lift.passenger_space.has_volume() and lift.passenger_space.has_point(lift.to_local(_movement_shape.global_position)):
		_lift_cabin = lift
	return rise


## Reset the traction. Update dry velocity and support material.
func _reset_traction() -> void:
	_dry_velocity = Vector3.ZERO
	_support_material = NO_SUPPORT


func _clear_frozen_visual() -> void:
	if is_instance_valid(_frozen_effect):
		_frozen_effect.release()
		_frozen_effect = null


func _sync_frozen_visual() -> void:
	if _frozen_units <= 0.0 or health <= 0:
		_clear_frozen_visual()
	elif not is_instance_valid(_frozen_effect) and is_instance_valid(_model):
		_frozen_effect = preload("res://scripts/combat/frozen_effect.gd").attach(
			presentation, _model, _frozen_pose_bounds())


func _frozen_pose_bounds() -> AABB:
	# Imported skinned-mesh culling AABBs cover every animation and can be enormous.
	# Fit this status effect around the current joint positions instead.
	var skeleton := combat._skeleton
	var frame := presentation.global_transform.affine_inverse() * skeleton.global_transform
	var bounds := AABB(frame * skeleton.get_bone_global_pose(0).origin, Vector3.ZERO)
	for bone in skeleton.get_bone_count():
		bounds = bounds.expand(frame * skeleton.get_bone_global_pose(bone).origin)
	return bounds.grow(0.28)


## Place the sealed body at the surface before the standard defeat signal.
func _check_lethal_ice_water() -> bool:
	if not _ice_water_query.is_valid() or debug_invulnerable:
		return false
	var depth := float(_ice_water_query.call(global_position))
	if depth < 0.0:
		return false
	var bounds := _frozen_body_bounds()
	var block := BoxMesh.new()
	block.size = bounds.size
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color(0.53, 0.87, 0.98, 0.56)
	material.roughness = 0.24
	material.rim_enabled = true
	material.rim = 0.85
	material.rim_tint = 0.6
	_ice_water_shell = MeshInstance3D.new()
	_ice_water_shell.name = "FloatingIceShell"
	_ice_water_shell.mesh = block
	_ice_water_shell.material_override = material
	_ice_water_shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	presentation.add_child(_ice_water_shell)
	_ice_water_shell.position = bounds.get_center()
	presentation.position.y = 0.0
	presentation.rotation.x = 0.0
	global_position.y += depth - bounds.position.y - bounds.size.y * 0.38
	velocity = Vector3.ZERO
	_reset_traction()
	if _animation != null:
		_animation.pause()
	var packet := PortDamagePacket.new()
	packet.amount = 9999
	packet.category = 9
	packet.position = global_position + Vector3.UP * 0.5
	packet.direction = Vector3.UP
	receive_damage(packet)
	return true


## Return the frozen body bounds from the current state.
func _frozen_body_bounds() -> AABB:
	# Include held equipment and character meshes, whose silhouettes extend
	# beyond the physics sphere. Use the animated rig's imported culling bounds.
	var bounds := AABB(Vector3(-0.65, 0.0, -0.65), Vector3(1.3, 1.7, 1.3))
	if is_instance_valid(_model):
		var from_world := presentation.global_transform.affine_inverse()
		for node: MeshInstance3D in _model.find_children("*", "MeshInstance3D", true, false):
			if node.visible and node.mesh != null:
				bounds = bounds.merge(from_world * node.global_transform * node.get_aabb())
	return bounds.grow(0.16)


## The source caps the change in velocity per time unit using the last support face.
func _advance_traction(desired: Vector3, units: float) -> Vector3:
	var grip := 1.0
	if _support_material == ICE_MATERIAL:
		grip = ice_grip
	elif _support_material == NO_SUPPORT:
		grip = 0.4
	elif _support_material == SLOW_SURFACE:
		desired *= 0.85
	_dry_velocity = _dry_velocity.move_toward(desired, DRY_ACCELERATION * grip * units)
	return _dry_velocity


## Block traction.
func _block_traction(normal: Vector3) -> void:
	var axis := Vector3(normal.x, 0.0, normal.z).normalized()
	_dry_velocity -= axis * minf(_dry_velocity.dot(axis), 0.0)


## Advance the dry current.
func _advance_dry_current(units: float, swimming: bool) -> void:
	if swimming:
		_current_push = Vector3.ZERO
		return
	if _profile == null or not _current_query.is_valid():
		return
	var acceleration: Vector3 = _current_query.call(rescue_pose().origin, _profile.water_bounds_height)
	var impulse := acceleration * _dry_current_axes * (units * TIME_UNITS_PER_SECOND)
	_current_push += Vector3(impulse.x, 0.0, impulse.z)
	velocity += _current_push + Vector3.UP * impulse.y
	_current_push *= pow(0.65, units)


## Return the terrain material at for the supplied arguments.
func _terrain_material_at(point: Vector3, normal: Vector3, span: float, expected: Node3D = null) -> int:
	var hit := ClimbMotion.trace(self, point + normal * span, point - normal * span)
	if expected != null and hit.get("collider") != expected:
		return 0
	var material := (int(hit.get("flags", 0)) >> 4) & 15
	return material if material in [HOT_SURFACE, 7] else 0


## Reset the air motion. Update air mode, air units, and wall push.
func _reset_air_motion() -> void:
	_air_mode = AirMode.GROUND
	_air_units = 0.0
	_wall_push = Vector3.ZERO


## Add one radial impulse per detonation, even when self damage is disabled.
func arena_blast(origin: Vector3, strength: float, self_jump: bool) -> void:
	var away := (arena_aim_point() - origin).normalized()
	if self_jump:
		away.y = maxf(away.y, 0.8)
	_blast_push = (_blast_push + away.normalized() * strength).limit_length(42.0)


## Apply the landing damage. Update amount, category, and position.
func _apply_landing_damage(before_y: float) -> void:
	if arena_rules & MatchRules.Modifier.ROCKET:
		return
	if _profile == null or before_y >= 0.0:
		return
	var threshold := sqrt(2.0 * gravity * _profile.fall_damage_start_height)
	# Source category 8 is based on the downward speed lost on contact.
	var impact := (velocity.y - before_y - threshold) / TIME_UNITS_PER_SECOND
	var damage := floori(impact * FALL_DAMAGE_PER_IMPACT_UNIT * _profile.fall_damage_multiplier)
	if damage <= 0:
		return
	var packet := PortDamagePacket.new()
	packet.amount = damage
	packet.category = FALL_DAMAGE_CATEGORY
	packet.position = global_position
	packet.direction = Vector3.UP
	receive_damage(packet)


## Return the jump velocity from the current state.
func _jump_velocity() -> float:
	var impulse := jump_speed * (0.6 / 0.35 if character_index == PortCharacterProfile.Character.BUNGALOW else 1.0)
	var point := global_position + Vector3.UP * 0.3
	var support := ClimbMotion.trace(self, point, point + Vector3.DOWN)
	return impulse * (0.8 if (int(support.get("flags", 0)) >> 4) & 15 == 4 else 1.0)


## Advance the air. Update air mode, air units, and glide gravity.
func _advance_air(units: float, held: bool, pressed: bool) -> float:
	if _air_mode == AirMode.GROUND:
		_air_mode = AirMode.FALL
	if pressed and character_index == PortCharacterProfile.Character.TWEEK \
			and (_air_mode == AirMode.FALL or (_air_mode == AirMode.JUMP and _air_units > 10.0)):
		_air_mode = AirMode.GLIDE
		_air_units = 20.0
		_glide_gravity = (-0.2 - velocity.y / TIME_UNITS_PER_SECOND) * 0.05
	var jumping := _air_mode == AirMode.JUMP
	var reduced := jumping and held and character_index != PortCharacterProfile.Character.BUNGALOW \
		and _air_units > 20.0
	_air_units = maxf(0.0, _air_units - units)
	if (_air_mode == AirMode.GLIDE and not held) or (jumping and _air_units == 0.0):
		_air_mode = AirMode.FALL
	if _air_mode == AirMode.GLIDE:
		if _air_units == 0.0:
			velocity.y = -0.2 * TIME_UNITS_PER_SECOND
		else:
			velocity.y += _glide_gravity * TIME_UNITS_PER_SECOND * units
		return 0.0
	var acceleration := gravity * _zone_gravity_scale * (0.5 if reduced else 1.0)
	velocity.y -= acceleration * units / TIME_UNITS_PER_SECOND
	return 1.5 * acceleration * units / TIME_UNITS_PER_SECOND if jumping else 0.0


## Update the animation. Update current clip and height locked climb.
func _update_animation() -> void:
	if is_instance_valid(_ice_water_shell):
		return
	if _animation == null or (health > 0 and not _rescuing and _dig_state == DigPhase.IDLE \
			and combat != null and combat.owns_melee_animation()):
		return
	var clip := Animations.motion_name(Animations.Motion.IDLE)
	var rate := 1.0
	var sample_by_height := false
	if health <= 0:
		clip = _profile.death_animation if _profile != null else Animations.track_name(int(PortCharacterProfile.Character.ROOFUS), int(Animations.Roofus.DEATH))
		rate = _profile.death_rate if _profile != null else 0.4
	elif not _carrier_clip.is_empty():
		clip = _carrier_clip
		rate = _carrier_rate
	elif _rescuing and _profile != null and not _profile.rescue_animation.is_empty():
		clip = _profile.rescue_animation
		rate = 0.1
	elif _dig_state != DigPhase.IDLE and _profile != null and _profile.dig_animations.size() == 2:
		var slot := Animations.DigSlot.ENTER if _dig_state == DigPhase.ENTERING else Animations.DigSlot.EXIT
		clip = _profile.dig_animations[int(slot)]
		rate = _profile.dig_rates[int(slot)]
	elif _quest_units > 0.0:
		clip = _quest_clip
		rate = _quest_rate
	elif _hurt_pose_units > 0.0 and not _climb.attached and not _swim.active():
		clip = Animations.track_name(character_index, Animations.HIT_CLIPS[character_index])
	elif _climb.ledge_units > 0.0 and _profile != null:
		clip = _profile.ledge_animation
		rate = _profile.ledge_rate
	elif _climb.attached and _profile != null:
		clip = _profile.climb_animation
		rate = 0.0
		sample_by_height = true
		if _climb.side != 0 and _profile.climb_side_animations.size() == 2:
			var side := Animations.ClimbSide.RIGHT if _climb.side > 0 else Animations.ClimbSide.LEFT
			clip = _profile.climb_side_animations[int(side)]
			rate = 0.8
			sample_by_height = false
	elif _swim.active() and _profile != null and _profile.water_animations.size() == 4:
		clip = _profile.water_animations[int(WATER_CLIPS[_swim.mode])]
		rate = 0.5
	elif _air_mode == AirMode.GLIDE and not is_on_floor() and _profile != null:
		clip = _profile.glide_animation
		rate = _profile.glide_rate
	elif not is_on_floor():
		clip = Animations.motion_name(Animations.Motion.JUMP if velocity.y > 0.0 else Animations.Motion.FALL)
	elif _guide or _changer_timer > 0.0 or (_authored_guidance and Vector2(velocity.x, velocity.z).length_squared() > 0.001):
		clip = Animations.motion_name(Animations.Motion.WALK)
	elif _drive.length_squared() > 0.001:
		if absf(_drive.x) >= 2.0 * absf(_drive.y):
			clip = Animations.motion_name(Animations.Motion.STRAFE_LEFT if _drive.x < 0.0 else Animations.Motion.STRAFE_RIGHT)
		elif _drive.y < 0.0:
			clip = Animations.motion_name(Animations.Motion.WALK_BACKWARD)
		else:
			clip = Animations.motion_name(Animations.Motion.WALK if _walking else Animations.Motion.RUN)
			if not _walking and _profile != null:
				rate = _profile.run_animation_rate
	if not _animation.has_animation(clip):
		return
	if character_index == PortCharacterProfile.Character.BUNGALOW \
			and clip in [&"strafe_left", &"strafe_right"]:
		rate = Animations.movement_rate(character_index, clip, _profile.run_animation_rate)
	if clip != _current_clip or sample_by_height != _height_locked_climb:
		_current_clip = clip
		_height_locked_climb = sample_by_height
		_animation.play(clip, 0.08, rate)
	if sample_by_height:
		# Vertical climbing uses a 15-sample cycle over two units of height.
		var phase := fposmod((global_position.y + 0.5) * 7.5, 15.0) / 15.0
		_animation.seek(phase * _animation.current_animation_length, true, true)


## Update the debug collision. Update debug noclip active, debug noclip, and debug collision.
func _update_debug_collision(noclip: bool) -> void:
	if _debug_noclip_active == noclip:
		return
	_debug_noclip_active = noclip
	view.debug_noclip = noclip
	view.reset_follow()
	if noclip:
		_debug_collision = Vector2i(collision_layer, collision_mask)
		collision_layer = 0
		collision_mask = 0
	else:
		collision_layer = _debug_collision.x
		collision_mask = _debug_collision.y
		velocity = Vector3.ZERO


## Step debug flight. Sample player input.
func _step_debug_flight(delta: float, units: float, fire: bool, weapon_input: bool) -> void:
	_climb.reset()
	var input := Input.get_vector(&"move_left", &"move_right", &"move_back", &"move_forward")
	var angles := Basis.from_euler(Vector3(_pitch, _yaw, 0))
	var up := Input.is_action_pressed(&"jump") or Input.is_physical_key_pressed(KEY_E)
	var down := Input.is_physical_key_pressed(KEY_CTRL) or Input.is_physical_key_pressed(KEY_Q)
	var rise := float(int(up) - int(down))
	var speed := maximum_speed * (3.0 if Input.is_physical_key_pressed(KEY_SHIFT) else 1.0)
	var flight_motion := angles * Vector3(input.x, 0, -input.y) + Vector3.UP * rise
	velocity = flight_motion.limit_length() * speed
	if debug_flight == DebugOptions.FlightMode.NOCLIP:
		global_position += velocity * delta
	else:
		move_and_slide()
	presentation.rotation = Vector3(0, _yaw + PI, 0)
	_update_animation()
	_update_view(units)
	if combat != null:
		combat.step(delta, fire, view.global_position, -view.global_basis.z, weapon_input, first_person, true)


## Update the view.
func _update_view(units: float) -> void:
	if _authored_camera:
		return
	if health <= 0 and Settings.death_orbit:
		view.orbit_defeat(defeat_focus(), _yaw + _age_units * 0.018)
		return
	var limit := _pitch_limit()
	_pitch = clampf(_pitch, -limit, limit)
	var direction := Vector3.FORWARD.rotated(Vector3.RIGHT, _pitch).rotated(Vector3.UP, _yaw)
	view.update_view(global_position + Vector3.UP * 0.5, direction,
		velocity / TIME_UNITS_PER_SECOND, units, first_person, eye_height, _yaw,
		bool(arena_rules & MatchRules.Modifier.ROCKET))
