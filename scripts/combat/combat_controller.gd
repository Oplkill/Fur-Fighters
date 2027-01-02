class_name PortCombatController
extends Node3D
## Authored arsenal adapter. The campaign owner supplies fire input after player and view movement.

## Provides the weapon and its remaining ammunition after an inventory change.
signal ammo_changed(weapon_id: int, rounds: int)
## Reports the updated weapon to listeners.
signal weapon_changed(weapon_id: int)
## Notifies listeners of the weapon acquired event.
signal weapon_acquired(weapon_id: int)
## Reports the weapon and muzzle origin for a shot.
signal shot_fired(weapon_id: int, origin: Vector3)
## Cosmetic spawn records for arena replicas; these never authorize damage or spend ammunition.
signal weapon_visual_fired(weapon_id: int, rounds: Array, target: Node3D)
## Notifies listeners of the melee finished event.
signal melee_finished
signal health_pickup_voice(sample: int)
## Supplies the damage packet produced by a projectile contact.
signal projectile_hit(packet: DamagePacket)
## Reports a projectile detonation and its world-space blast range.
signal projectile_detonated(shot: Shot, position: Vector3, radius: float)
## Reports a projectile crossing a water surface.
signal water_impacted(position: Vector3, normal: Vector3, tag: int)

const DamagePacket := preload("res://scripts/combat/damage_packet.gd")
const Abilities := preload("res://scripts/combat/character_combat_abilities.gd")
const MeleeStatus := preload("res://scripts/combat/melee_status.gd")
const MeleeFlame := preload("res://scripts/combat/melee_flame.gd")
const Advanced := preload("res://scripts/combat/projectile_rules.gd")
const Weapon := preload("res://scripts/combat/weapon.gd")
const ShotMath := preload("res://scripts/combat/shot_math.gd")
const Shot := preload("res://scripts/combat/projectile.gd")
const Reticle := preload("res://scripts/interface/aim_reticle.gd")
const FixedCrosshair := preload("res://scripts/interface/fixed_crosshair.gd")
const WaterImpacts := preload("res://scripts/environment/rain_impacts.gd")
const BulletMarks := preload("res://scripts/environment/bullet_marks.gd")
const WeaponEffects := preload("res://scripts/combat/weapon_effects.gd")
const PlayerWeaponPose := preload("res://scripts/combat/player_weapon_pose.gd")
const Settings := preload("res://scripts/game_settings.gd")
const TracerShader := preload("res://scripts/combat/soft_tracer.gdshader")
const DenseTracerShader := preload("res://scripts/combat/dense_tracer.gdshader")
const CATALOG_PATH := "res://generated/combat/arsenal.json"
const RIG_PATH := "res://generated/player/manifest.json"
const MASK_WORLD := 8
const MASK_RECEIVERS := 16
const SOUND_PITCH := 256.0
const CAMERA_RANGE := 2000.0
const HOMING_ACQUIRE_RANGE := 90.0
const NEAR_FLOOR_RANGE := 6.0
const DELIBERATE_DOWNWARD_AIM := -0.258819
const EFFECT_SAMPLE := "res://generated/audio/samples/furfighters/sample_%04d.wav"
const JUMP_VOICES := [0x1e, 0x0e, 0x06, 0x2e, 0x25, 0x15]
const SPACE_JUMP_VOICE := "res://generated/audio/samples/space_bs/sample_0016.wav"
const HURT_VOICES := [0x1d, 0x0d, 0x05, 0x2d, 0x24, 0x14]
const DEATH_VOICES := [0x19, 0x0a, 0x02, 0x29, 0x21, 0x11]
const SPACE_DAMAGE_VOICE := "res://generated/audio/samples/space_bs/sample_%04d.wav"

## Physics layers queried for static surfaces and world obstructions.
@export_flags_3d_physics var world_collision_mask := MASK_WORLD
## Physics layers queried for solid or area-based damage receivers.
@export_flags_3d_physics var receiver_collision_mask := MASK_RECEIVERS
## Physics layers used by the reflective-surface trace.
@export_flags_3d_physics var mirror_collision_mask := 32
## Physics layers sampled below the player for combat effects.
@export_flags_3d_physics var ground_collision_mask := MASK_WORLD
var friendly_shot_mask := 0

var ammo_multiplier := 1
var selected_weapon := Weapon.Id.PISTOL
var cooldown := 0
var neutron_cooldown := 0
var _native_tick := 0
var _last_beam_tick := -1
var recoil := 0.0
var total_shots := 0
var muzzle_position := Vector3.ZERO
var muzzle_direction := Vector3.FORWARD
var reticle_camera: Camera3D
var view_model_enabled := false
var view_model_distance := 0.85
var debug_infinite_ammo := false
var _reticle: Reticle
var _fixed_crosshair: FixedCrosshair
var _catalog: Dictionary = {}
var _definitions: Array = []
var _profile: Dictionary = {}
var _ammo := PackedInt32Array([0, 0, 0, 0, 0, 0, 0])
var _owned := 3
## A round can restrict both local and replicated weapon selection.
var arena_weapon := -1
const INSTAGIB_RELOAD_SECONDS := 2.5
var instagib_reload := 0.0
var _pistol_repeat_left := 0.0
## Imported arena costumes keep movement and weapon effects without hero vocals.
var hero_voice_enabled := true
var _shooter: CollisionObject3D
var _player_model: Node3D
var _skeleton: Skeleton3D
var _animation: AnimationPlayer
var _melee_definition: Dictionary
var _melee_clip: Dictionary
var _melee_bone := -1
var _melee_sample := 0.0
var _melee_active := false
var _melee_sequence := 0
var _replica_melee_sequence := -1
var _replica_melee_sample := -1.0
var _melee_connected := false
var _abilities := Abilities.new()
var _melee_prop: BoneAttachment3D
var _melee_flame: CPUParticles3D
var _weapon_bone := -1
var _shoulder_bone := -1
var _mounted: Node3D
var _view_model: Node3D
var _sound_assets: Dictionary = {}
var _sound_voices: Array[Node] = []
var _seed := ShotMath.new()
var _sound_seed := ShotMath.new()
var _enemy_voice_seed := 1
var _jump_voice_seed := 1
var _damage_voice_seed := 1
var _last_fire := false
var _tick_fraction := 0.0
var _projectiles: Array[Shot] = []
var _advanced := Advanced.new()
var _water_impacts := WaterImpacts.new()
var _last_water_impact := -1000
var _aim_recipient: Node3D
var _water_depth: Callable
var _water_crossing: Callable
var _surface_marks: BulletMarks
var _tracers: MeshInstance3D
var _tracer_mesh: ImmediateMesh
var _tracer_material: StandardMaterial3D
var _soft_tracer_material: ShaderMaterial
var _full_tracer_material: ShaderMaterial
var _beam_mesh: ImmediateMesh
var _beam_material: StandardMaterial3D
var _weapon_effects: WeaponEffects
var _weapon_pose: PlayerWeaponPose
var _pose_weapon: Dictionary = {}
var _pose_rotation := Basis.IDENTITY
var _pose_aim := false


## Bind the shooter, player skeleton and combat data before the controller accepts fire input.
func configure(shooter: CollisionObject3D, player_model: Node3D, character_index: int, world_mask: int = MASK_WORLD,
		receiver_mask: int = MASK_RECEIVERS) -> Error:
	if _shooter != null or not is_inside_tree() or shooter == null or player_model == null or not player_model.is_inside_tree():
		return ERR_INVALID_PARAMETER
	if not FileAccess.file_exists(CATALOG_PATH):
		return ERR_FILE_NOT_FOUND
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(CATALOG_PATH))
	if not data is Dictionary or data.get("format") != "prototype.arsenal.v1":
		return ERR_FILE_CORRUPT
	_catalog = data
	_definitions = _catalog["weapons"]
	_shooter = shooter
	var binding := rebind_player_model(player_model, character_index)
	if binding != OK:
		_shooter = null
		return binding
	_seed.seed = int(_catalog["initial_seed"])
	_sound_seed.seed = 1
	_ammo[0] = int(_catalog["initial_rounds"])
	world_collision_mask = world_mask
	receiver_collision_mask = receiver_mask
	_advanced.configure(self, _catalog)
	_weapon_effects = WeaponEffects.new()
	_weapon_effects.name = "WeaponEffects"
	add_child(_weapon_effects)
	if not projectile_detonated.is_connected(_present_detonation):
		projectile_detonated.connect(_present_detonation)
	_make_tracers()
	_water_impacts.bind(self)
	return OK


## Resolve attachment joints and clips for a new character while retaining the active inventory.
func rebind_player_model(player_model: Node3D, character_index: int) -> Error:
	if player_model == null or not player_model.is_inside_tree() or _catalog.is_empty():
		return ERR_INVALID_PARAMETER
	var profiles: Array = _catalog["characters"]
	if character_index < 0 or character_index >= profiles.size():
		return ERR_INVALID_PARAMETER
	var profile: Dictionary = profiles[character_index]
	var skeletons := player_model.find_children("*", "Skeleton3D", true, false)
	if player_model is Skeleton3D:
		skeletons.push_front(player_model)
	if skeletons.is_empty():
		return ERR_DOES_NOT_EXIST
	var skeleton := skeletons[0] as Skeleton3D
	var weapon_bone := skeleton.find_bone("joint_%02d" % int(profile["weapon"]))
	var shoulder_bone := skeleton.find_bone("joint_%02d" % int(profile["shoulder"]))
	if weapon_bone < 0 or shoulder_bone < 0:
		return ERR_INVALID_DATA
	var weapon_model := _weapon_model(selected_weapon)
	if weapon_model == null:
		return ERR_CANT_OPEN
	var players := player_model.find_children("*", "AnimationPlayer", true, false)
	var melee_data: Dictionary = profile["melee"]
	var bone := skeleton.find_bone("joint_%02d" % int(melee_data["bone"]))
	var melee_clip := _read_melee_clip(character_index, int(melee_data["clip"]))
	if players.is_empty() or bone < 0 or melee_clip.is_empty():
		weapon_model.free()
		return ERR_INVALID_DATA
	var animation := players.front() as AnimationPlayer
	if not animation.has_animation(melee_clip["animation_names"][0]):
		weapon_model.free()
		return ERR_INVALID_DATA
	_end_melee()
	_replica_melee_sequence = -1
	_replica_melee_sample = -1.0
	if is_instance_valid(_weapon_pose):
		_weapon_pose.controller = null
		_weapon_pose.queue_free()
	_pose_weapon = {}
	_pose_rotation = Basis.IDENTITY
	_animation = animation
	_melee_definition = melee_data
	_melee_clip = melee_clip
	_melee_bone = bone
	_profile = profile
	_player_model = player_model
	_skeleton = skeleton
	_weapon_bone = weapon_bone
	_shoulder_bone = shoulder_bone
	_replace_mount(weapon_model)
	_weapon_pose = PlayerWeaponPose.new()
	_weapon_pose.name = "WeaponPose"
	_skeleton.add_child(_weapon_pose)
	_weapon_pose.configure(self, animation, character_index)
	_replace_view_model(selected_weapon)
	_mounted.visible = selected_weapon != Weapon.Id.MELEE
	return OK


## Read the melee clip. Return an empty record when the data is unavailable.
func _read_melee_clip(character_index: int, requested_clip: int) -> Dictionary:
	if not FileAccess.file_exists(RIG_PATH):
		return {}
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(RIG_PATH))
	if not manifest is Dictionary:
		return {}
	for rig: Dictionary in manifest.get("players", []):
		if int(rig["character_index"]) == character_index:
			for clip: Dictionary in rig["clips"]:
				if int(clip["source_index"]) == requested_clip:
					return clip
	return {}


## Report whether the owns melee animation condition is satisfied.
func owns_melee_animation() -> bool:
	return _melee_active


## Animation-only state; clients never run hit tests or authorize a new attack.
func melee_pose() -> Array:
	return [_melee_active, _melee_sequence, _melee_sample]


func apply_melee_pose(pose: Array, allowed: bool) -> void:
	if not allowed or pose.size() != 3 or not bool(pose[0]):
		_end_melee()
		return
	var sequence := int(pose[1])
	var sample := float(pose[2])
	if sequence != _replica_melee_sequence:
		_replica_melee_sequence = sequence
		_replica_melee_sample = -1.0
		_start_melee(true)
	if _melee_active and sample != _replica_melee_sample:
		_replica_melee_sample = sample
		_melee_sample = maxf(0.0, sample)
		_present_melee_sample()


## Apply the combat ability resource associated with the active character.
func set_character_abilities(abilities: Abilities) -> void:
	_abilities = abilities if abilities != null else Abilities.new()
	if is_instance_valid(_melee_prop):
		_melee_prop.hide()
		preload("res://scripts/materials/material_lifetime.gd").retire(_melee_prop)
		_melee_prop = null
	if _abilities.melee_prop == null:
		return
	var model := _abilities.melee_prop.instantiate() as Node3D
	if model == null:
		return
	_melee_prop = BoneAttachment3D.new()
	_melee_prop.name = "MeleeProp"
	_melee_prop.bone_idx = _melee_bone
	_skeleton.add_child(_melee_prop)
	_melee_prop.add_child(model)
	model.transform = _abilities.melee_prop_offset
	_melee_prop.hide()


## Set the projectile water provider. Update water depth and water crossing.
func set_projectile_water_provider(depth: Callable, crossing: Callable) -> void:
	_water_depth = depth
	_water_crossing = crossing


## Set the surface marks.
func set_surface_marks(marks: BulletMarks) -> void:
	_surface_marks = marks


## Return the projectile water depth for the supplied arguments.
func projectile_water_depth(at: Vector3) -> float:
	return float(_water_depth.call(at)) if _water_depth.is_valid() else 0.0


## Return the projectile water crossing for the supplied arguments.
func projectile_water_crossing(from: Vector3, finish: Vector3) -> Dictionary:
	return _water_crossing.call(from, finish) if _water_crossing.is_valid() else {}


## Present and publish one projectile water-surface contact.
func present_water_impact(position: Vector3, normal: Vector3, tag: int) -> void:
	var now := Time.get_ticks_msec()
	if now - _last_water_impact < 100:
		return
	_last_water_impact = now
	_water_impacts.start(position, normal)
	water_impacted.emit(position, normal, tag)


## Advance the combat controller through one update.
func step(delta: float, fire_down: bool, aim_origin: Vector3, aim_direction: Vector3, fire_allowed: bool = true,
		first_person: bool = false, show_aim: bool = false, melee_only: bool = false, replica := false) -> void:
	if not is_instance_valid(_shooter) or _mounted == null:
		return
	var units := delta * float(_catalog["simulation_rate"])
	_water_impacts.advance(units)
	_tick_fraction += units
	var ticks := floori(_tick_fraction + 0.0000001)
	_tick_fraction -= ticks
	_native_tick += ticks
	var space := get_world_3d().direct_space_state
	_advance_existing(space, units, ticks)
	# A shot may start between 30 Hz weapon ticks. Measure its own elapsed
	# simulation time so the first partial tick cannot shorten the reload.
	instagib_reload = maxf(0.0, instagib_reload - delta)
	_pistol_repeat_left = maxf(0.0, _pistol_repeat_left - delta)
	cooldown = maxi(0, cooldown - ticks)
	neutron_cooldown = maxi(0, neutron_cooldown - ticks)
	recoil = maxf(0.0, recoil - float(_profile["recoil_decay_per_time_unit"]) * units)
	var press := fire_down and not _last_fire
	_last_fire = fire_down
	var weapon: Dictionary = _definitions[selected_weapon]
	var direction := aim_direction.normalized()
	if melee_only and arena_weapon == Weapon.Id.BEAM_GUN:
		fire_allowed = false
	var melee := selected_weapon == Weapon.Id.MELEE or (melee_only and arena_weapon < 0)
	if melee:
		_weapon_pose.release_pose()
		_pose_weapon = {}
		_pose_aim = false
	var was_melee := _melee_active
	if replica:
		fire_allowed = false
		if _melee_active:
			_melee_sample += units * float(_melee_definition["rate"]) * _abilities.animation_speed
			_present_melee_sample()
			if _melee_sample >= _melee_clip["samples"].size():
				_end_melee()
	elif not fire_allowed:
		_end_melee()
	elif _melee_active:
		_advance_melee(units, space)
	var camera_weapon := _update_view_model(first_person, melee)
	_mounted.visible = not melee and not _melee_active and not camera_weapon
	if not melee and not _melee_active:
		_update_mount(space, aim_origin, direction, weapon, fire_allowed or show_aim, first_person)
	_update_reticle(space, show_aim, direction)
	var attack := (press or (fire_down and _pistol_repeat_left <= 0.000001)) \
		if not melee and selected_weapon == Weapon.Id.PISTOL else fire_down
	var ready := (neutron_cooldown if not melee and selected_weapon == Weapon.Id.NEUTRON_GUN else cooldown) == 0
	ready = ready and (melee or selected_weapon != 11 or _last_beam_tick != _native_tick)
	if arena_weapon == Weapon.Id.BEAM_GUN:
		ready = instagib_reload <= 0.000001
	if attack and fire_allowed and ready and not _melee_active and not was_melee:
		if melee:
			_start_melee()
		elif not direction.is_zero_approx():
			var family := int(weapon["family"])
			if debug_infinite_ammo or _ammo[family] >= int(weapon["ammo_cost"]):
				_fire(space, weapon)
			else:
				_select_best()
	_draw_tracers()
	_draw_beams()


## Return the ammo capacity for the supplied arguments.
func _ammo_capacity(family: int) -> int:
	return mini(32767, int(_catalog["ammo"]["caps"][family]) * ammo_multiplier)


## Grant ammo.
func grant_ammo(family: int, amount: int) -> int:
	if family < 0 or family >= _ammo.size() or _catalog.is_empty():
		return 0
	var was_dry := _dry()
	var added := ((_ammo[family] + amount + 32768) & 0xffff) - 32768
	_ammo[family] = mini(added, _ammo_capacity(family))
	if was_dry:
		_select_best()
	if int(_definitions[selected_weapon]["family"]) == family:
		ammo_changed.emit(selected_weapon, _ammo[family])
	return _ammo[family]


## Report whether the ammo at capacity condition is satisfied.
func ammo_at_capacity(family: int) -> bool:
	return family >= 0 and family < _ammo.size() and not _catalog.is_empty() \
		and _ammo[family] == _ammo_capacity(family)


## Test the dry condition for the supplied state.
func _dry() -> bool:
	for weapon_id in range(1, _definitions.size()):
		if _owned & (1 << weapon_id) and rounds_for(weapon_id) >= int(_definitions[weapon_id]["ammo_cost"]):
			return false
	return true


## Select the best.
func _select_best() -> void:
	for weapon_id in [
		Weapon.Id.FREEZE_GUN, Weapon.Id.NEUTRON_GUN, Weapon.Id.BEAM_GUN, Weapon.Id.AUTO_SHOTGUN,
		Weapon.Id.MACHINE_GUN, Weapon.Id.PLASMA_GUN, Weapon.Id.SHOTGUN, Weapon.Id.SUBMACHINE_GUN,
		Weapon.Id.PISTOL, Weapon.Id.MELEE,
	]:
		if rounds_for(weapon_id) >= int(_definitions[weapon_id]["ammo_cost"]) and select_weapon(weapon_id):
			return


## Return the current reserve for the weapon’s ammunition family.
func rounds_for(weapon_id: int) -> int:
	if weapon_id <= 0 or weapon_id >= _definitions.size():
		return 0
	return _ammo[int(_definitions[weapon_id]["family"])]


## Hide the reticle. Update visibility.
func hide_reticle() -> void:
	if _reticle != null:
		_reticle.hide()
	if _fixed_crosshair != null:
		_fixed_crosshair.hide()


## Resolve the aiming ray from the muzzle and keep the reticle visible from the active camera.
func _update_reticle(space: PhysicsDirectSpaceState3D, enabled: bool, aim_direction: Vector3) -> void:
	if not enabled or selected_weapon == Weapon.Id.MELEE or not is_instance_valid(reticle_camera) or not reticle_camera.current:
		hide_reticle()
		return
	if Settings.fixed_crosshair:
		if _reticle != null:
			_reticle.hide()
		if _fixed_crosshair == null:
			_fixed_crosshair = FixedCrosshair.new()
			add_child(_fixed_crosshair)
		_fixed_crosshair.visible = is_visible_in_tree()
		return
	if _fixed_crosshair != null:
		_fixed_crosshair.hide()
	var start := _shot_probe()
	var hit := _trace(space, start, muzzle_position, world_collision_mask, false)
	var endpoint := muzzle_position
	var floor_obstruction := _near_floor_hit(hit, aim_direction)
	if hit.is_empty() or floor_obstruction:
		if not floor_obstruction:
			start = muzzle_position
		endpoint = start + muzzle_direction * 90.0
		hit = _trace(space, start, endpoint, world_collision_mask, false)
		if _near_floor_hit(hit, aim_direction):
			hit.clear()
	if not hit.is_empty():
		endpoint = hit["position"]
	var receiver := _trace(space, start, endpoint, receiver_collision_mask | friendly_shot_mask)
	var world_hit := receiver.is_empty()
	var contact := hit if world_hit else receiver
	var normal := Vector3.ZERO
	if not world_hit:
		endpoint = receiver["position"]
		normal = start - endpoint
	elif not hit.is_empty():
		normal = hit["normal"]
	var target := _is_reticle_target(contact, world_hit, start.direction_to(endpoint))
	# The chase camera and barrel can be on different sides of nearby geometry.
	var eye := reticle_camera.global_position
	var obstruction := _trace(space, eye, endpoint, world_collision_mask | 1 | 2, false)
	if not obstruction.is_empty() and not _near_floor_hit(obstruction, aim_direction) \
			and eye.distance_squared_to(obstruction.position) < eye.distance_squared_to(endpoint) - 0.0001:
		endpoint = obstruction["position"]
		normal = obstruction["normal"]
		target = target and contact.get("collider") == obstruction["collider"]
		if target and world_hit:
			target = _is_reticle_target(obstruction, true, start.direction_to(endpoint))
	if _reticle == null:
		_reticle = Reticle.new()
		add_child(_reticle)
	_reticle.mark(endpoint, normal, reticle_camera, target)


## Return whether the combat controller is reticle target.
func _is_reticle_target(hit: Dictionary, world: bool, direction: Vector3) -> bool:
	if hit.is_empty():
		return false
	var receiver := _hit_receiver(hit, world)
	if not is_instance_valid(receiver):
		return false
	if receiver.has_method(&"is_shot_target"):
		var flags := _surface_flags(hit["collider"], int(hit.get("face_index", -1))) if world else 0
		var category := int(_definitions[selected_weapon]["category"])
		return receiver.call(&"is_shot_target", direction, category, flags)
	# Ordinary actor receivers are targets. Solid geometry opts in by exposing its shot rule.
	return not world


## Return the body probe for the supplied arguments.
func _body_probe(lift: float) -> Vector3:
	var bounds: Array = _profile["bounds"]
	var base := Vector3((bounds[0] + bounds[1]) * 0.5, bounds[2], (bounds[4] + bounds[5]) * 0.5)
	# The source probe uses the actor root. The Godot body origin is at the feet.
	var actor_root := _shooter.global_position + Vector3.UP * 0.5
	var pose := Transform3D(_player_model.global_basis.orthonormalized(), actor_root)
	return pose * base + Vector3.UP * lift


## Return the ammunition family for the supplied arguments.
func ammunition_family(weapon_id: int) -> int:
	return int(_definitions[weapon_id]["family"])


## Return the owned weapon slots from the current state.
func owned_weapon_slots() -> int:
	var slots := 0
	for weapon_id in ARSENAL_SLOTS.size():
		if _owned & (1 << weapon_id):
			slots |= 1 << int(ARSENAL_SLOTS[weapon_id])
	return slots


## Return the HUD weapon arrows for the supplied arguments.
func hud_weapon_arrows(weapon_id: int) -> int:
	var arrows := 0
	for direction in 2:
		var links := SLOT_NEXT if direction == 0 else SLOT_PREVIOUS
		var cursor := weapon_id
		while links[cursor] != cursor:
			cursor = links[cursor]
			if _owned & (1 << cursor):
				arrows |= 1 << direction
				break
	var slots := owned_weapon_slots()
	var selected: int = ARSENAL_SLOTS[weapon_id]
	for slot in range(selected + 1, 7):
		if slots & (1 << slot):
			arrows |= 4
	for slot in selected:
		if slots & (1 << slot):
			arrows |= 8
	return arrows


## Return whether this exact weapon is owned.
func has_weapon(weapon_id: int) -> bool:
	return weapon_id >= 0 and weapon_id < _definitions.size() and bool(_owned & (1 << weapon_id))


## Give the player access to the full arsenal and refill ammunition.
func debug_fill_arsenal() -> void:
	_owned = (1 << _definitions.size()) - 1
	for family in _ammo.size():
		_ammo[family] = _ammo_capacity(family)
	select_weapon(Weapon.Id.PISTOL if selected_weapon == Weapon.Id.MELEE else selected_weapon)


## Grant ownership and ammunition for a valid non-melee weapon and equip it when first acquired.
func grant_weapon(weapon_id: int, amount: int = 0) -> bool:
	if weapon_id <= 0 or weapon_id >= _definitions.size():
		return false
	if not (_owned & (1 << weapon_id)):
		_owned |= 1 << weapon_id
		select_weapon(weapon_id)
		weapon_acquired.emit(weapon_id)
	grant_ammo(int(_definitions[weapon_id]["family"]), amount)
	return true


## Mount an owned weapon and publish its new selection and ammunition count.
func select_weapon(weapon_id: int) -> bool:
	if arena_weapon >= 0 and weapon_id != arena_weapon:
		return false
	if weapon_id < 0 or weapon_id >= _definitions.size() or (_owned & (1 << weapon_id)) == 0:
		return false
	if weapon_id != selected_weapon and not _mount(weapon_id):
		return false
	selected_weapon = weapon_id as Weapon.Id
	if selected_weapon == Weapon.Id.MELEE and is_instance_valid(_weapon_pose):
		_weapon_pose.release_pose()
		_pose_weapon = {}
		_pose_aim = false
	_mounted.visible = selected_weapon != Weapon.Id.MELEE
	weapon_changed.emit(weapon_id)
	ammo_changed.emit(weapon_id, rounds_for(weapon_id))
	return true


const ARSENAL_SLOTS := [0, 1, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 7, 7]
const SLOT_FIRST := [0, 1, 4, 6, 8, 10, 12, 14]
const SLOT_NEXT := [0, 2, 3, 3, 5, 5, 7, 7, 9, 9, 11, 11, 12, 13, 13]
const SLOT_PREVIOUS := [0, 1, 1, 2, 4, 4, 6, 6, 8, 8, 10, 10, 12, 14, 14]


## Select the slot. Return whether the request succeeded. Return [code]false[/code] when [code]slot <
## 0 or slot >= SLOT_FIRST.size()[/code].
func select_slot(slot: int) -> bool:
	if slot < 0 or slot >= SLOT_FIRST.size():
		return false
	var id: int = SLOT_FIRST[slot]
	var in_current := int(ARSENAL_SLOTS[selected_weapon]) == slot
	if in_current and int(SLOT_NEXT[selected_weapon]) != selected_weapon:
		id = SLOT_NEXT[selected_weapon]
	var candidate := -1
	while true:
		if _owned & (1 << id):
			candidate = id
			if in_current:
				break
		if int(SLOT_NEXT[id]) == id:
			break
		id = SLOT_NEXT[id]
	return candidate >= 0 and select_weapon(candidate)


## Test the next slot condition for the supplied state.
func next_slot() -> bool:
	var from_slot: int = ARSENAL_SLOTS[selected_weapon]
	for step in range(1, SLOT_FIRST.size()):
		if select_slot((from_slot + step) % SLOT_FIRST.size()):
			return true
	return false


## Test the cycle in slot condition for the supplied state.
func cycle_in_slot(ascending: bool) -> bool:
	var links := SLOT_NEXT if ascending else SLOT_PREVIOUS
	var id := selected_weapon
	while int(links[id]) != id:
		id = links[id]
		if _owned & (1 << id):
			return select_weapon(id)
	return false


## Return the selected weapon, ownership bits and ammo for snapshots and saves.
func inventory_state() -> Dictionary:
	return {"owned": _owned, "selected": selected_weapon, "ammo": Array(_ammo)}


## Restore inventory.
func restore_inventory(state: Dictionary) -> void:
	var rounds: Array = state.get("ammo", [])
	if rounds.size() != _ammo.size():
		return
	for i in range(rounds.size()):
		_ammo[i] = clampi(int(rounds[i]), 0, _ammo_capacity(i))
	_owned = int(state.get("owned", 3)) | 3
	if not select_weapon(int(state.get("selected", Weapon.Id.PISTOL))):
		select_weapon(Weapon.Id.PISTOL)


## Return the weapon scene for the supplied arguments.
func weapon_scene(id: int) -> PackedScene:
	var path := str(_definitions[id]["model_scene"])
	return load(path) as PackedScene if ResourceLoader.exists(path, "PackedScene") else null


## Return the weapon model for the supplied arguments.
func _weapon_model(id: int) -> Node3D:
	var scene := weapon_scene(id)
	var model := scene.instantiate() as Node3D if scene != null else null
	if model != null:
		PortNativeMaterials.apply(model)
	return model


## Attach the requested model or carried object to its current owner.
func _mount(id: int) -> bool:
	var next := _weapon_model(id)
	if next == null:
		return false
	_replace_mount(next)
	_replace_view_model(id)
	return true


## Update mounted and top level.
func _replace_mount(node: Node3D) -> void:
	if is_instance_valid(_mounted):
		preload("res://scripts/materials/material_lifetime.gd").retire(_mounted)
	_mounted = node
	_player_model.add_child(_mounted)
	_mounted.top_level = true


## Keep a separate camera-space weapon for the optional first-person presentation.
func _replace_view_model(id: int) -> void:
	if is_instance_valid(_view_model):
		preload("res://scripts/materials/material_lifetime.gd").retire(_view_model)
	_view_model = _weapon_model(id)
	if _view_model == null:
		return
	_view_model.top_level = true
	add_child(_view_model)
	_view_model.hide()
	for mesh: MeshInstance3D in _view_model.find_children("*", "MeshInstance3D", true, false):
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## Position the view model and return whether the body-mounted copy should be hidden.
func _update_view_model(first_person: bool, melee: bool) -> bool:
	var visible := view_model_enabled and first_person and not melee and is_instance_valid(reticle_camera) \
		and reticle_camera.current and is_instance_valid(_view_model)
	if not is_instance_valid(_view_model):
		return false
	_view_model.visible = visible
	if not visible:
		return false
	# Source grip conversion points the model barrel along +Z; face camera -Z.
	var basis := Basis.from_euler(Vector3(0.0, PI, 0.0)).scaled(Vector3.ONE * 0.55)
	_view_model.global_transform = reticle_camera.global_transform * Transform3D(basis, Vector3(0.45, -0.35, -view_model_distance))
	return true


## Only the flash follows the optional camera-space copy. Gameplay still uses the real muzzle.
func _presentation_muzzle(weapon_id: int, fallback: Vector3) -> Vector3:
	if not is_instance_valid(_view_model) or not _view_model.visible or selected_weapon != weapon_id:
		return fallback
	var weapon: Dictionary = _definitions[weapon_id]
	var grip := Transform3D(ShotMath.procedural_basis(ShotMath.vector(weapon.angles)), ShotMath.vector(weapon.grip))
	var local_barrel := grip.affine_inverse() * ShotMath.vector(weapon.barrel)
	return _view_model.global_transform * local_barrel


## Guided weapons can acquire living arena opponents as well as campaign enemies.
func can_lock_on(target: Node3D) -> bool:
	if not is_instance_valid(target) or target == _shooter or target.is_queued_for_deletion():
		return false
	if target is PortCampaignPlayer:
		if _shooter is PortCampaignPlayer and _shooter.is_teammate(target):
			return false
		return target.health > 0 and (target.collision_layer & receiver_collision_mask) != 0
	var health: Variant = target.get("health")
	return target.is_in_group(&"prototype_enemy") and (not (health is int or health is float) or health > 0)


## Seeker lock is a visible forward cone, not an exact crosshair ray. Ordinary rockets never use it.
func acquire_homing_target(space: PhysicsDirectSpaceState3D, origin: Vector3, direction: Vector3) -> Node3D:
	var best: Node3D
	var best_score := -INF
	for candidate in _advanced._near(space, origin, HOMING_ACQUIRE_RANGE, false):
		if not can_lock_on(candidate):
			continue
		var center: Vector3 = candidate.arena_aim_point() if candidate is PortCampaignPlayer \
			else _advanced._receiver_center(candidate)
		var offset := center - origin
		if offset.length_squared() > HOMING_ACQUIRE_RANGE * HOMING_ACQUIRE_RANGE:
			continue
		var alignment := direction.normalized().dot(offset.normalized())
		if alignment < cos(deg_to_rad(30.0)):
			continue
		if not _trace(space, origin, center, world_collision_mask, false).is_empty():
			continue
		var score := alignment * 1000.0 - offset.length()
		if score > best_score:
			best = candidate
			best_score = score
	return best


## Update the mount. Update aim recipient, basis, and global transform.
func _update_mount(space: PhysicsDirectSpaceState3D, eye: Vector3, direction: Vector3, weapon: Dictionary, aim: bool, first_person: bool) -> void:
	var scale_factor := _skeleton.global_basis.get_scale().abs().x
	var hold := _weapon_pose.holds_weapon()
	var anchor := _weapon_pose.source_anchor(hold)
	var initial_basis := anchor.basis
	var barrel := ShotMath.vector(weapon["barrel"]) * scale_factor
	_pose_weapon = weapon
	_pose_aim = hold and aim and not direction.is_zero_approx()
	_aim_recipient = null
	if _pose_aim:
		var body := _shooter.global_position + Vector3.UP * 3.0
		var minimum := maxf(0.1, (body - eye).dot(direction) + 1.0)
		if first_person:
			minimum = 0.15
		var start := eye + direction * minimum
		var endpoint := eye + direction * CAMERA_RANGE
		var aimed_hit := _trace(space, start, endpoint, world_collision_mask | receiver_collision_mask | friendly_shot_mask)
		var target := endpoint if aimed_hit.is_empty() else Vector3(aimed_hit["position"])
		if not aimed_hit.is_empty():
			var recipient := _receiver(aimed_hit["collider"]) as Node3D
			if can_lock_on(recipient):
				_aim_recipient = recipient
		var pivot := (_skeleton.global_transform * _skeleton.get_bone_global_pose(_shoulder_bone)).origin
		# A close wall can put the camera hit inside the barrel's sweep around
		# the shoulder. Aim along the same ray beyond that sweep and let the
		# reticle and the firing probe continue to report the real obstruction.
		var reach := (anchor * barrel).distance_to(pivot)
		var stable_depth := (pivot - eye).dot(direction) + maxf(1.0, reach * 2.0)
		if _near_floor_hit(aimed_hit, direction):
			target = pivot + direction * CAMERA_RANGE
		elif (target - eye).dot(direction) < stable_depth:
			target = eye + direction * stable_depth
		anchor = _aim_anchor(anchor, pivot, barrel, target)
	_pose_rotation = anchor.basis * initial_basis.inverse()
	_position_mount(anchor, weapon)


## Shared by the physics firing probe and the final post-animation arm pose.
func _position_mount(anchor: Transform3D, weapon: Dictionary) -> void:
	var scale_factor := _skeleton.global_basis.get_scale().abs().x
	var barrel := ShotMath.vector(weapon["barrel"]) * scale_factor
	var grip := Transform3D(ShotMath.procedural_basis(ShotMath.vector(weapon["angles"])), ShotMath.vector(weapon["grip"]) * scale_factor)
	var attachment := anchor * grip
	attachment.basis = attachment.basis.scaled(Vector3.ONE * scale_factor)
	_mounted.global_transform = attachment
	muzzle_position = anchor * barrel
	muzzle_direction = anchor.basis.y


## Return the aim anchor for the supplied arguments.
func _aim_anchor(anchor: Transform3D, pivot: Vector3, barrel: Vector3, target: Vector3) -> Transform3D:
	for _iteration in range(24):
		var current := anchor.basis.y.normalized()
		var desired := (target - anchor * barrel).normalized()
		if desired.is_zero_approx():
			break
		var axis := current.cross(desired)
		var sine := axis.length()
		var cosine := clampf(current.dot(desired), -1.0, 1.0)
		var angle := atan2(sine, cosine)
		if angle < 0.00001:
			break
		if sine < 0.0000001:
			axis = current.cross(Vector3.UP if absf(current.y) < 0.9 else Vector3.RIGHT)
		axis = axis.normalized()
		if not axis.is_normalized():
			break
		var rotation := Basis(axis, angle * 0.5)
		anchor.basis = rotation * anchor.basis
		anchor.origin = pivot + rotation * (anchor.origin - pivot)
	return anchor


## Start the melee. Update melee active, melee connected, and melee sample.
func _start_melee(cosmetic := false) -> void:
	_melee_active = true
	_melee_connected = false
	_melee_sample = 0.0
	cooldown = maxi(1, roundi(int(_definitions[0]["cooldown_ticks"]) / _abilities.animation_speed))
	if is_instance_valid(_melee_prop):
		_melee_prop.show()
	if not cosmetic:
		_melee_sequence += 1
		total_shots += 1
	_animation.play(StringName(_melee_clip["animation_names"][0]))
	_animation.seek(0.0, true)
	_animation.pause()
	if _abilities.melee_effect == Abilities.MeleeEffect.FIRE:
		if _melee_flame == null:
			_melee_flame = MeleeFlame.attach(self, "MeleeFlame", 0.28, 20)
		_melee_flame.global_position = _melee_origin()
		_melee_flame.restart()
		_melee_flame.emitting = true
	_play_sound(str(_melee_definition["sound_file"]), _shooter.global_position, float(240 + _sound_seed.draw() % 32) / SOUND_PITCH)
	if not cosmetic:
		shot_fired.emit(0, _shooter.global_position)


## Advance the melee. Update melee sample, global position, and melee connected.
func _advance_melee(units: float, space: PhysicsDirectSpaceState3D) -> void:
	var frames: Array = _melee_clip["samples"]
	var first := floori(_melee_sample)
	_melee_sample += units * float(_melee_definition["rate"]) * _abilities.animation_speed
	var finish := floori(_melee_sample)
	var last := mini(finish, frames.size() - 1)
	var ended := finish >= frames.size()
	var events := 0
	for i in range(first, last):
		events |= int(frames[i][1])
	if bool(_melee_clip["loop"]) and ended:
		events |= int(frames.back()[1])
		var current := floori(fposmod(_melee_sample, frames.size()))
		for i in range(current):
			events |= int(frames[i][1])
	_present_melee_sample()
	# Several adjacent or separated samples can carry the contact bit.
	# Keep checking until the swing lands, then leave damage to its follow-ups.
	if events & 4 and not _melee_connected:
		_melee_connected = _melee_hit(space)
	if ended:
		_end_melee()


func _present_melee_sample() -> void:
	var seconds := minf(_melee_sample, _melee_clip["samples"].size() - 1.0) / float(_melee_clip["samples_per_second"])
	_animation.seek(seconds, true)
	if _melee_flame != null and _melee_flame.emitting:
		_melee_flame.global_position = _melee_origin()


## Return the melee origin from the current state.
func _melee_origin() -> Vector3:
	var point := _skeleton.get_bone_global_pose(_melee_bone).origin - Vector3.UP * 0.5
	return _skeleton.global_transform * point


## Test the melee hit condition for the supplied state.
func _melee_hit(space: PhysicsDirectSpaceState3D) -> bool:
	var origin := _melee_origin()
	var direction := _player_model.global_basis.z.normalized()
	var destination := origin + direction * _abilities.reach
	var world := _trace(space, origin, destination, world_collision_mask, false)
	var limit := destination if world.is_empty() else Vector3(world["position"])
	var actor := _trace(space, origin, limit, receiver_collision_mask)
	if actor.is_empty() and _abilities.sweep_radius > 0.0:
		actor = _melee_sweep(space, origin, direction)
	if actor.is_empty() and world.is_empty():
		return false
	var shot := Shot.new()
	shot.source = _shooter
	shot.weapon_id = 0
	shot.velocity = direction
	var category := 10 if int(_melee_definition["style"]) == 2 else 6
	var amount := roundi(int(_melee_definition["damage"]) * _abilities.damage_multiplier)
	if actor.is_empty():
		_dispatch_hit(shot, world, true, amount, category)
	else:
		var receiver := _hit_receiver(actor, false) as CharacterBody3D
		var prior_health: Variant = receiver.get("health") if receiver != null else null
		var motion_mask := receiver.collision_mask if receiver != null else 0
		var hit := _dispatch_hit(shot, actor, false, amount, category)
		if _abilities.melee_effect != Abilities.MeleeEffect.NONE and prior_health is int \
				and prior_health > 0 and is_instance_valid(receiver):
			var remaining_health := int(receiver.get("health"))
			var can_affect_corpse := _abilities.melee_effect == Abilities.MeleeEffect.KNOCKBACK
			if remaining_health < prior_health and (remaining_health > 0 or can_affect_corpse):
				var status: Variant = receiver.get_meta(MeleeStatus.STATUS_KEY, false)
				if not status is Node:
					status = MeleeStatus.new()
					status.setup(receiver)
				status.apply(hit, _abilities, motion_mask)
	var sound := str(_catalog["flight_sounds"].get("130", ""))
	_play_sound(sound, origin, 1.0)
	return true


## Return the melee sweep for the supplied arguments.
func _melee_sweep(space: PhysicsDirectSpaceState3D, origin: Vector3, direction: Vector3) -> Dictionary:
	# Widen the swing while still requiring a clear line to each candidate.
	var shape := CapsuleShape3D.new()
	shape.radius = minf(_abilities.sweep_radius, _abilities.reach * 0.5)
	shape.height = _abilities.reach
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.transform = Transform3D(Basis(Quaternion(Vector3.UP, direction)),
		origin + direction * (_abilities.reach * 0.5))
	query.collision_mask = receiver_collision_mask
	query.collide_with_areas = true
	query.exclude = [_shooter.get_rid()]
	var nearest := {}
	var best_range := INF
	for result in space.intersect_shape(query, 16):
		var collider := result["collider"] as CollisionObject3D
		if collider == null:
			continue
		var owner := collider.shape_find_owner(int(result["shape"]))
		var center := (collider.global_transform * collider.shape_owner_get_transform(owner)).origin
		var target := _trace(space, origin, center, receiver_collision_mask)
		if target.is_empty() or target["collider"] != collider:
			continue
		var distance := origin.distance_squared_to(target["position"])
		if distance >= best_range or not _trace(space, origin, target["position"], world_collision_mask, false).is_empty():
			continue
		nearest = target
		best_range = distance
	return nearest


## End melee. Update melee active and emitting.
func _end_melee() -> void:
	if not _melee_active:
		return
	_melee_active = false
	if is_instance_valid(_melee_prop):
		_melee_prop.hide()
	if _melee_flame != null:
		_melee_flame.emitting = false
	melee_finished.emit()


## Return the shot probe from the current state.
func _shot_probe() -> Vector3:
	if selected_weapon < Weapon.Id.GRENADE_LAUNCHER:
		return _body_probe(0.75)
	return _shooter.global_position + Vector3.UP * 3.0


## Test the near floor hit condition for the supplied state.
func _near_floor_hit(hit: Dictionary, aim_direction: Vector3) -> bool:
	if hit.is_empty() or aim_direction.y <= DELIBERATE_DOWNWARD_AIM:
		return false
	var point: Vector3 = hit.position
	var feet := _shooter.global_position
	# The camera arm can meet either face of a low floor lip while rotating uphill.
	return absf(Vector3(hit.normal).y) >= 0.65 and point.y <= feet.y + 1.0 \
		and feet.distance_squared_to(point) < NEAR_FLOOR_RANGE * NEAR_FLOOR_RANGE


## Present local campaign and host-side detonations. Arena clients receive their effect by RPC.
func _present_detonation(_shot: Shot, position: Vector3, radius: float) -> void:
	var effect := PortExplosionEffect.new()
	add_child(effect)
	effect.global_position = position
	effect.start(radius)


## Perform the fire step for the combat controller.
func _fire(space: PhysicsDirectSpaceState3D, weapon: Dictionary) -> void:
	if selected_weapon == Weapon.Id.PISTOL:
		_pistol_repeat_left = 0.25
	var prior_count := _projectiles.size()
	var original := muzzle_position
	var origin := original
	var direction := muzzle_direction
	var probe := _shot_probe()
	var obstruction := _trace(space, probe, muzzle_position, world_collision_mask, false)
	if not obstruction.is_empty():
		origin = probe
		if not _near_floor_hit(obstruction, muzzle_direction):
			direction = original - probe
	direction = _seed.normalized(direction)
	if selected_weapon == Weapon.Id.HOMING_LAUNCHER and not can_lock_on(_aim_recipient):
		_aim_recipient = acquire_homing_target(space, origin, direction)
	if selected_weapon < Weapon.Id.GRENADE_LAUNCHER:
		_fire_ordinary(weapon, origin, direction)
	else:
		_advanced.launch(weapon, origin, direction, _aim_recipient)
	recoil = _seed.single(_seed.draw() * float(_catalog["recoil_scale"]) * float(weapon["recoil_amplitude"]))
	var family := int(weapon["family"])
	if not debug_infinite_ammo:
		_ammo[family] -= int(weapon["ammo_cost"])
	if arena_weapon == Weapon.Id.BEAM_GUN:
		instagib_reload = INSTAGIB_RELOAD_SECONDS
	elif selected_weapon == Weapon.Id.NEUTRON_GUN:
		neutron_cooldown = int(weapon["cooldown_ticks"])
	else:
		cooldown = int(weapon["cooldown_ticks"])
	if selected_weapon == Weapon.Id.BEAM_GUN:
		_last_beam_tick = _native_tick
	total_shots += 1
	_weapon_effects.muzzle(selected_weapon, _presentation_muzzle(selected_weapon, muzzle_position), direction)
	_play_weapon_sound(str(weapon["sound_file"]), float(240 + _sound_seed.draw() % 32) / SOUND_PITCH)
	ammo_changed.emit(selected_weapon, _ammo[family])
	shot_fired.emit(selected_weapon, origin)
	var rounds: Array = []
	for index in mini(64, _projectiles.size() - prior_count):
		var shot := _projectiles[index]
		rounds.append([shot.position, shot.velocity, shot.blast_radius])
	weapon_visual_fired.emit(selected_weapon, rounds, _aim_recipient)


## Recreate host-approved visuals only. Never call _fire(), alter inventory or deliver damage.
func present_replica_fire(weapon_id: int, rounds: Array, target: Node3D = null) -> void:
	if weapon_id <= Weapon.Id.MELEE or weapon_id >= _definitions.size() or rounds.size() > 64:
		return
	var first_origin := Vector3.INF
	var first_velocity := Vector3.ZERO
	for record: Variant in rounds:
		if not record is Array or record.size() != 3 or not record[0] is Vector3 \
				or not record[1] is Vector3 or not record[2] is float:
			continue
		var origin: Vector3 = record[0]
		var velocity: Vector3 = record[1]
		if not origin.is_finite() or not velocity.is_finite() or not is_finite(record[2]):
			continue
		var shot := _submit(_definitions[weapon_id], origin, velocity)
		if not first_origin.is_finite():
			first_origin = origin
			first_velocity = velocity
		shot.visual_only = true
		shot.blast_radius = record[2]
		shot.target = target
		if weapon_id >= Weapon.Id.GRENADE_LAUNCHER:
			_advanced._prepare_presentation(shot)
	if first_origin.is_finite():
		_weapon_effects.muzzle(weapon_id, _presentation_muzzle(weapon_id, first_origin), first_velocity)
		_play_weapon_sound(str(_definitions[weapon_id]["sound_file"]), 1.0)


## Fire ordinary.
func _fire_ordinary(weapon: Dictionary, origin: Vector3, direction: Vector3) -> void:
	var count := int(weapon["pellets"]) if int(weapon["category"]) == 1 else 1
	var noise := float(_catalog["noise_scale"])
	for i in range(count):
		var location := origin + _seed.random_offset(noise) if count > 1 else origin
		var spread := _seed.spread_direction(direction, float(weapon["spread"]), float(_catalog["spread_divisor"]), noise)
		_submit(weapon, location, _seed.normalized(spread) * float(weapon["speed"]))
	var effects_draws := 35 if selected_weapon == Weapon.Id.PISTOL else (25 if count > 1 else 10)
	for i in range(effects_draws):
		_seed.draw()

## Submit enemy shot. Return [code]null[/code] when [code]not is_instance_valid(source) or _shooter
## == null or direction.is_zero_approx()[/code].
func submit_enemy_shot(source: CollisionObject3D, origin: Vector3, direction: Vector3,
		speed: float, damage: int, weapon_id: int, category := 0, lifetime := 21,
		show_muzzle := true) -> Shot:
	if not is_instance_valid(source) or _shooter == null or direction.is_zero_approx():
		return null
	var definition := {"id": weapon_id, "category": category, "damage": damage, "lifetime": lifetime}
	var shot := _submit(definition, origin, _seed.normalized(direction) * speed)
	shot.hostile = true
	shot.source = source
	# Level emitters and ordinary enemies also use slot zero for live bullets.
	if show_muzzle and weapon_id < Weapon.Id.GRENADE_LAUNCHER and category in [0, 1]:
		_weapon_effects.muzzle(Weapon.Id.PISTOL if weapon_id == 0 else weapon_id, origin, direction)
	return shot


## Submit helper shot.
func submit_helper_shot(origin: Vector3, direction: Vector3) -> void:
	if not is_instance_valid(_shooter) or direction.is_zero_approx():
		return
	var spread := _seed.spread_direction(direction, 0.1, 10.0, 1.0 / 32768.0)
	_submit({"id": Weapon.Id.PISTOL, "category": 0, "damage": 2, "lifetime": 21}, origin, spread * 8.0)


## Return the helper aim target for the supplied arguments.
func helper_aim_target(pose: Transform3D, windows: Array, range_limit: float) -> Node3D:
	if not is_instance_valid(_shooter) or selected_weapon not in range(windows.size()) \
			or not (int(_definitions[selected_weapon]["flags"]) & 0xf):
		return null
	var yaw: Array = windows[selected_weapon]
	var space := get_world_3d().direct_space_state
	var eye := pose.origin + pose.basis.y * _helper_height(_shooter, 0.7)
	# Later births precede earlier ones in the source live search list.
	var candidates := get_tree().get_nodes_in_group(&"prototype_enemy")
	for i in range(candidates.size() - 1, -1, -1):
		var target := candidates[i] as CollisionObject3D
		if target == null or target == _shooter or target.collision_layer & receiver_collision_mask == 0:
			continue
		var center := target.global_transform * Vector3(0.0, _helper_height(target, 0.5), 0.0)
		var relative := pose.basis.inverse() * (center - eye)
		if relative.length_squared() >= range_limit * range_limit:
			continue
		var heading := atan2(-relative.x, relative.z)
		if heading <= float(yaw[0]) or heading >= float(yaw[1]):
			continue
		var pitch := atan2(relative.y, Vector2(relative.x, relative.z).length())
		if pitch <= -0.2617993950843811 or pitch >= 0.3490658700466156:
			continue
		if _trace(space, eye, center, world_collision_mask, false).is_empty():
			return target
	return null


## Return the helper contact center for the supplied arguments.
static func helper_contact_center(target: Node3D) -> Vector3:
	return target.global_transform * Vector3(0.0, _helper_height(target, 0.75), 0.0)


## Return the helper height for the supplied arguments.
static func _helper_height(target: Node3D, fraction: float) -> float:
	var bounds: Variant = target.get("authored_damage_bounds")
	if bounds == null:
		var profile: Variant = target.get("profile")
		if profile is Dictionary:
			bounds = profile.get("bounds", [])
	if bounds is Array and bounds.size() >= 4:
		return lerpf(float(bounds[2]), float(bounds[3]), fraction)
	return 0.0


## Submit enemy weapon.
func submit_enemy_weapon(source: CollisionObject3D, origin: Vector3, direction: Vector3,
		weapon_id: int, category: int) -> void:
	if weapon_id >= 0 and weapon_id < _definitions.size():
		var weapon: Dictionary = _definitions[weapon_id]
		var shot := submit_enemy_shot(source, origin, direction, float(weapon["speed"]), int(weapon["damage"]),
			weapon_id, category, int(weapon["lifetime"]))
		if shot != null and weapon_id == Weapon.Id.PLASMA_GUN:
			_advanced._prepare_presentation(shot)


## Submit viggo round. Update hostile, source, and blast radius.
func submit_viggo_round(source: CollisionObject3D, origin: Vector3, direction: Vector3) -> void:
	if not is_instance_valid(source) or _shooter == null or direction.is_zero_approx():
		return
	# Source native shot kind1 enters the Grenade Launcher projectile handler.
	var definition: Dictionary = _definitions[6].duplicate()
	definition["damage"] = 3
	definition["category"] = 0
	var shot := _submit(definition, origin, _seed.normalized(direction) * 30.0)
	shot.hostile = true
	shot.source = source
	shot.blast_radius = 15.0
	_advanced._prepare_presentation(shot)
	_play_sound("res://generated/audio/samples/furfighters/sample_0072.wav", origin, 1.0)


## Submit native grenade.
func submit_native_grenade(source: CollisionObject3D, origin: Vector3, direction: Vector3) -> void:
	var weapon: Dictionary = _definitions[Weapon.Id.GRENADE_LAUNCHER]
	var shot := submit_enemy_shot(source, origin, direction, float(weapon["speed"]), int(weapon["damage"]),
		Weapon.Id.GRENADE_LAUNCHER, 5, int(weapon["lifetime"]))
	if shot != null:
		shot.blast_radius = 15.0
		_advanced._prepare_presentation(shot)
		_advanced._sound(0x43, origin)


## Submit scripted rocket. Return [code]null[/code] when there is no shot.
func submit_scripted_rocket(source: CollisionObject3D, origin: Vector3, direction: Vector3,
		damage := 25, radius := 15.0, world_category := 0, speed := 1.5) -> Shot:
	var shot := submit_enemy_shot(source, origin, direction, speed, damage, int(Weapon.Id.ROCKET_LAUNCHER), 5, 90)
	if shot == null:
		return null
	shot.blast_radius = radius
	shot.world_category_override = world_category
	_advanced._prepare_presentation(shot)
	return shot


## Submit native shell. Return [code]null[/code] when there is no shot.
func submit_native_shell(source: CollisionObject3D, origin: Vector3, direction: Vector3,
		model: PackedScene) -> Shot:
	var shot := submit_enemy_shot(source, origin, direction, 1.7999999523162842, 60, 8, 20, 100)
	if shot == null:
		return null
	shot.native_shell = true
	shot.blast_radius = 8.0
	_advanced._prepare_presentation(shot, model)
	_advanced._sound(0x78, origin)
	return shot


## Return the submit for the supplied arguments.
func _submit(weapon: Dictionary, origin: Vector3, velocity: Vector3) -> Shot:
	var shot := Shot.new()
	shot.source = _shooter
	shot.weapon_id = int(weapon["id"])
	shot.category = int(weapon["category"])
	shot.amount = int(weapon["damage"])
	shot.maximum_age = int(weapon["lifetime"])
	shot.position = origin
	shot.previous = origin
	shot.velocity = velocity
	_projectiles.push_front(shot)
	return shot


## Intersect a segment against the requested physics layers while honoring source exclusions.
func _trace(space: PhysicsDirectSpaceState3D, start: Vector3, finish: Vector3, mask: int, areas: bool = true, allow_self: bool = false, source: CollisionObject3D = null) -> Dictionary:
	if mask == 0 or start.is_equal_approx(finish):
		return {}
	var exclusions: Array[RID] = []
	if not allow_self:
		var owner := source if is_instance_valid(source) else _shooter
		exclusions.append(owner.get_rid())
	var query := PhysicsRayQueryParameters3D.create(start, finish, mask, exclusions)
	query.collide_with_areas = areas
	query.hit_from_inside = areas
	query.hit_back_faces = true
	return space.intersect_ray(query)


## Advance the existing. Update impact seconds, position, and age.
func _advance_existing(space: PhysicsDirectSpaceState3D, units: float, ticks: int) -> void:
	var active := _projectiles.duplicate()
	for shot: Shot in active:
		if shot.weapon_id >= Weapon.Id.GRENADE_LAUNCHER:
			if not shot.impacted:
				if shot.native_shell:
					_advanced.step_native_shell(shot, space, units, ticks)
				else:
					_advanced.step(shot, space, ticks)
				continue
			shot.impact_seconds -= units / 30.0
			if shot.impact_seconds > 0.0:
				continue
		if not shot.can_advance():
			shot.clear_presentation()
			_projectiles.erase(shot)
			continue
		var endpoint := shot.advance(units)
		if shot.weapon_id < Weapon.Id.GRENADE_LAUNCHER:
			var splash := projectile_water_crossing(shot.position, endpoint)
			if not splash.is_empty():
				if not shot.visual_only:
					present_water_impact(splash.position, splash.normal, int(splash.get("tag", -1)))
		var world := _trace(space, shot.position, endpoint, world_collision_mask, false)
		var limit := endpoint if world.is_empty() else Vector3(world["position"])
		var receiver_mask := receiver_collision_mask | (_shooter.collision_layer if shot.hostile else friendly_shot_mask)
		var actor := _trace(space, shot.position, limit, receiver_mask, true,
			shot.hostile and not is_instance_valid(shot.source), shot.source)
		if not actor.is_empty() and Vector3(actor["position"]).distance_squared_to(shot.position) < limit.distance_squared_to(shot.position):
			_impact(shot, actor, false)
		elif not world.is_empty():
			_impact(shot, world, true)
		else:
			shot.position = endpoint
		shot.age += ticks


## Update position and impacted.
func _impact(shot: Shot, hit: Dictionary, world: bool) -> void:
	var normal: Vector3 = hit["normal"]
	var packet := _dispatch_hit(shot, hit, world, shot.amount, shot.category)
	shot.position = packet.position
	if world:
		if _surface_marks != null and _is_bullet(shot):
			_surface_marks.stamp(hit["collider"] as Node3D, packet.position, normal, packet.surface_flags)
		var material := packet.surface_flags & 15
		var count := 4 if material == 0 or material == 6 or material >= 13 else (3 if material == 11 else 1)
		for i in range(count):
			shot.position += normal * float(_catalog["projectile_constants"]["collision_epsilon"])
	shot.impacted = true


## Convert the trace result into the appropriate recipient damage packet and surface effects.
func _dispatch_hit(shot: Shot, hit: Dictionary, world: bool, amount: int, category: int) -> DamagePacket:
	var flags := _surface_flags(hit["collider"], int(hit.get("face_index", -1))) if world else 0
	return _packet(shot, _hit_receiver(hit, world), amount, category, hit["position"],
		_seed.normalized(shot.velocity), hit["normal"], flags, world)


func _is_bullet(shot: Shot) -> bool:
	return shot.category in [0, 1] and shot.weapon_id < Weapon.Id.GRENADE_LAUNCHER \
		and (shot.weapon_id >= Weapon.Id.PISTOL or shot.hostile)


## Return the packet for the supplied arguments.
func _packet(shot: Shot, receiver: Node, amount: int, category: int, position_hint: Vector3, direction: Vector3, normal: Vector3, flags: int, world := false) -> DamagePacket:
	var packet := DamagePacket.new()
	packet.source_actor = shot.source if is_instance_valid(shot.source) else null
	packet.receiver = receiver
	packet.weapon_id = shot.weapon_id
	packet.amount = amount
	packet.category = category
	packet.position = position_hint
	packet.direction = direction
	packet.surface_normal = normal
	packet.surface_flags = flags
	packet.enemy_attack = shot.hostile
	if packet.is_explosive() or shot.weapon_id in Advanced.GRENADE_AND_ROCKET_WEAPONS:
		packet.kind = DamagePacket.Kind.EXPLOSION
	elif shot.weapon_id < Weapon.Id.GRENADE_LAUNCHER and category in [0, 1]:
		packet.kind = DamagePacket.Kind.BULLET
	if world and _is_bullet(shot):
		_weapon_effects.bullet_contact(position_hint, normal)
	elif _is_bullet(shot) and is_instance_valid(receiver) \
			and (receiver is PortCampaignPlayer or receiver.is_in_group(&"prototype_enemy")):
		_weapon_effects.character_contact(position_hint, normal, direction, receiver is PortCampaignPlayer)
	elif shot.weapon_id != Weapon.Id.MELEE:
		_weapon_effects.impact(shot.weapon_id, position_hint, normal)
	if not shot.visual_only:
		packet.deliver()
		projectile_hit.emit(packet)
	return packet


## Return the hit receiver for the supplied arguments.
func _hit_receiver(hit: Dictionary, world: bool) -> Node:
	var object: Variant = hit.get("collider")
	if not is_instance_valid(object):
		return null
	var collider := object as Node
	if world and collider != null and collider.has_meta(&"prototype_damage_owner"):
		return collider.get_meta(&"prototype_damage_owner") as Node
	return _receiver(collider)

## Resolve the damage or message receiver for the current actor.
func _receiver(collider: Node) -> Node:
	var node := collider
	while is_instance_valid(node) and node != get_tree().root:
		if node.has_method(&"receive_damage"):
			return node
		node = node.get_parent()
	return null


## Return the surface flags for the supplied arguments.
func _surface_flags(collider: Node, face: int) -> int:
	if collider == null:
		return 0
	if collider.has_meta(&"prototype_face_flags"):
		var flags: PackedInt32Array = collider.get_meta(&"prototype_face_flags")
		if face >= 0 and face < flags.size():
			return flags[face]
	return int(collider.get_meta(&"prototype_surface_flags", 0x400))


## Make tracers. Update tracer mesh, tracer material, and shading mode.
func _make_tracers() -> void:
	_tracer_mesh = ImmediateMesh.new()
	_tracer_material = StandardMaterial3D.new()
	_tracer_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_tracer_material.albedo_color = Color(1.0, 1.0, 0.25)
	_tracers = MeshInstance3D.new()
	_tracers.name = "ProjectileTracers"
	_tracers.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_tracers.mesh = _tracer_mesh
	_soft_tracer_material = ShaderMaterial.new()
	_soft_tracer_material.shader = TracerShader
	_full_tracer_material = ShaderMaterial.new()
	_full_tracer_material.shader = DenseTracerShader
	add_child(_tracers)
	_tracers.top_level = true
	_tracers.global_transform = Transform3D.IDENTITY
	_beam_mesh = ImmediateMesh.new()
	_beam_material = StandardMaterial3D.new()
	_beam_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_beam_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_beam_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_beam_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_beam_material.vertex_color_use_as_albedo = true
	var path := str(_catalog.get("projectile_sprites", {}).get("133", ""))
	if not path.is_empty() and ResourceLoader.exists(path, "Texture2D"):
		_beam_material.albedo_texture = load(path)
	var beams := MeshInstance3D.new()
	beams.name = "PlasmaRibbons"
	beams.mesh = _beam_mesh
	beams.material_override = _beam_material
	beams.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(beams)
	beams.top_level = true
	beams.global_transform = Transform3D.IDENTITY


## Draw the tracers.
func _draw_tracers() -> void:
	if _tracer_mesh.get_surface_count() > 0:
		_tracer_mesh.clear_surfaces()
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	for legacy in [true, false]:
		var started := false
		for shot in _projectiles:
			if shot.weapon_id >= Weapon.Id.GRENADE_LAUNCHER or shot.category == 1 \
					or shot.previous.is_equal_approx(shot.position):
				continue
			var old_pistol := shot.weapon_id == Weapon.Id.PISTOL and Settings.legacy_pistol_effects
			if old_pistol != legacy:
				continue
			if not started:
				_tracer_mesh.surface_begin(Mesh.PRIMITIVE_LINES if legacy else Mesh.PRIMITIVE_TRIANGLES,
					_tracer_material if legacy else (
						_full_tracer_material if Settings.bullet_style == Settings.BulletStyle.FULL else _soft_tracer_material))
				started = true
			if legacy:
				_tracer_mesh.surface_add_vertex(shot.previous)
				_tracer_mesh.surface_add_vertex(shot.position)
				continue
			var b := shot.position
			var direction := shot.previous.direction_to(b)
			var dense := Settings.bullet_style == Settings.BulletStyle.FULL
			var a := b - direction * minf(shot.previous.distance_to(b), 1.8 if dense else 3.0)
			var view := b.direction_to(camera.global_position)
			var side := direction.cross(view).normalized()
			if side.is_zero_approx():
				side = camera.global_basis.x
			if dense:
				# Leave room for a round nose even when looking down the flight path.
				var forward := view.cross(side).normalized()
				b += forward * 0.13
				a -= forward * 0.13
				# Pad the quad for the halo. The droplet still occupies UV 0..1.
				var padding := (b - a) * 0.2
				a -= padding
				b += padding
				side *= 0.48
			else:
				side *= 0.12
			var points := [a - side, b - side, b + side, a + side]
			var uv := [Vector2.ZERO, Vector2(1, 0), Vector2.ONE, Vector2(0, 1)]
			for corner: int in [0, 1, 2, 0, 2, 3]:
				_tracer_mesh.surface_set_uv(uv[corner])
				_tracer_mesh.surface_add_vertex(points[corner])
		if started:
			_tracer_mesh.surface_end()


## Draw the beams.
func _draw_beams() -> void:
	if _beam_mesh.get_surface_count() > 0:
		_beam_mesh.clear_surfaces()
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var started := false
	for shot in _projectiles:
		for i in range(0, shot.beam.size(), 2):
			var a := shot.beam[i]
			var b := shot.beam[i + 1]
			var side := (b - a).cross(camera.global_position - (a + b) * 0.5).normalized()
			if side.is_zero_approx():
				continue
			if not started:
				_beam_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, _beam_material)
				started = true
			for layer in range(2):
				var width := 1.2 if layer == 1 else 1.0
				var half := side * width
				var points := [a - half, a + half, b + half, b - half]
				var uv := [Vector2.ZERO, Vector2(1, 0), Vector2.ONE, Vector2(0, 1)]
				var color := Color.BLUE if layer == 1 else Color.WHITE
				for corner: int in [0, 1, 2, 0, 2, 3]:
					_beam_mesh.surface_set_color(color)
					_beam_mesh.surface_set_uv(uv[corner])
					_beam_mesh.surface_add_vertex(points[corner])
	if started:
		_beam_mesh.surface_end()


## Play the enemy cue.
func play_enemy_cue(actor_type: int, cue: int, at: Vector3) -> void:
	const Cues := preload("res://scripts/combat/enemy_cues.gd")
	var sample := Cues.path(actor_type, cue)
	if sample.is_empty():
		return
	var pitch := 256
	if cue in [Cues.MELEE_HIT, Cues.MELEE_MISS]:
		pitch = 240 + (_next_enemy_voice() & 31)
	elif cue in [Cues.HURT, Cues.DEATH] and actor_type != 0x698a:
		pitch = 235 + _next_enemy_voice() % 40
	_start_voice(sample, at, pitch / 256.0, false, 32.0)


## Play the enemy idle.
func play_enemy_idle(actor_type: int, at: Vector3) -> void:
	const Cues := preload("res://scripts/combat/enemy_cues.gd")
	var samples := Cues.idle(actor_type)
	if samples.is_empty() or _next_enemy_voice() % 10 != 1:
		return
	var sample: String = samples[_next_enemy_voice() % samples.size()]
	var pitch := 235 + _next_enemy_voice() % 40
	_start_voice(sample, at, pitch / 256.0, false, 32.0)


## Return the next enemy voice from the current state.
func _next_enemy_voice() -> int:
	_enemy_voice_seed = (_enemy_voice_seed * 214013 + 2531011) & 0xffffffff
	return (_enemy_voice_seed >> 16) & 32767


## Play the enemy fire.
func play_enemy_fire(at: Vector3, pitch_byte := 0, sample := 50) -> void:
	var pitch := (240 + (_next_enemy_voice() & 31)) if pitch_byte == 0 else pitch_byte
	_start_voice(EFFECT_SAMPLE % sample,
		at, pitch / 256.0, false, 48.0, 360.0, 1.0, &"Gunfire")


## Play the enemy shatter.
func play_enemy_shatter(at: Vector3) -> void:
	_start_voice("res://generated/audio/samples/furfighters/sample_0070.wav", at, 1.0, false, 48.0, 360.0)


## Play the sound.
func _play_sound(path: String, location: Vector3, pitch: float) -> void:
	_start_voice(path, location, pitch, false)


## Play the weapon sound.
func _play_weapon_sound(path: String, pitch: float) -> void:
	_play_player_cue(path, pitch, 1.0, &"Gunfire")


## Equipment effects use the centered source route for the collector.
func play_equipment_pickup(sample: int) -> void:
	if sample > 0 and _is_local_listener():
		_play_centered(EFFECT_SAMPLE % sample, 1.0, 1.0)


## Health cans have a character voice, not the generic equipment cue.
## Addon skins keep the standard rig; Temple/Spacesuit models remain silent.
func play_health_pickup(at := Vector3.INF) -> void:
	var player := _shooter as PortCampaignPlayer
	if not hero_voice_enabled or player == null or player.character_variant != PortCharacterProfile.ModelVariant.STANDARD:
		return
	var samples := [28, 12, 4, 44, 35, 19]
	var sample: int = samples[player.character_index]
	health_pickup_voice.emit(sample)
	if _is_local_listener():
		_play_centered(EFFECT_SAMPLE % sample, 1.0, 1.0)
	else:
		_start_voice(EFFECT_SAMPLE % sample, at if at.is_finite() else player.global_position, 1.0, false)


## 004AF54C dispatches both cues immediately after a successful ground jump.
func play_movement_jump(character: int, grunt: bool, space_voice := false) -> void:
	_play_player_cue(EFFECT_SAMPLE % 0x4e, 1.0, 50.0 / 255.0)
	if grunt and hero_voice_enabled:
		var path := SPACE_JUMP_VOICE if space_voice and character == 1 else EFFECT_SAMPLE % JUMP_VOICES[character]
		_jump_voice_seed = (_jump_voice_seed * 214013 + 2531011) & 0xffffffff
		var random := (_jump_voice_seed >> 16) & 32767
		var pitch := float(240 + random % 48) / SOUND_PITCH
		_play_player_cue(path, pitch, 127.0 / 255.0)


## Damage voices use their own pitch stream and the same Effects bus as jumping.
func play_damage_voice(character: int, death: bool, space_voice: bool) -> void:
	if not hero_voice_enabled:
		return
	var sample: int = DEATH_VOICES[character] if death else HURT_VOICES[character]
	var path := EFFECT_SAMPLE % sample
	if space_voice and character == 1:
		path = SPACE_DAMAGE_VOICE % (0x11 if death else 0x12)
	_damage_voice_seed = (_damage_voice_seed * 214013 + 2531011) & 0xffffffff
	var random := (_damage_voice_seed >> 16) & 32767
	var pitch := float(224 + random % 64) / SOUND_PITCH
	_play_player_cue(path, pitch)


## Return whether the combat controller is local listener.
func _is_local_listener() -> bool:
	var shooter := _shooter as PortCampaignPlayer
	# A scripted camera can own the viewport while this player still hears
	# their own feedback. Arena players have an explicit local identity.
	return shooter != null and shooter.local_audio_listener


## Play the player cue.
func _play_player_cue(path: String, pitch: float, gain := 1.0, bus := &"Effects") -> void:
	if _is_local_listener():
		_play_centered(path, pitch, gain, bus)
	elif is_instance_valid(_shooter):
		_start_voice(path, _shooter.global_position, pitch, false, 7.5, 500.0, gain, bus)


## Play the centered. Update bus, stream, and pitch scale.
func _play_centered(path: String, pitch: float, gain: float, bus := &"Effects") -> void:
	var stream := _cached_sound(path)
	if stream == null:
		return
	var voice := AudioStreamPlayer.new()
	voice.bus = bus
	voice.stream = stream
	voice.pitch_scale = pitch
	voice.volume_db = linear_to_db(gain)
	add_child(voice)
	_start_sound_voice(voice, false)


## Start the flight.
func _start_flight(path: String, location: Vector3) -> AudioStreamPlayer3D:
	return _start_voice(path, location, 1.0, str(path) in _catalog.get("loop_samples", []))


## Return the sound asset for the supplied arguments.
func _sound_asset(path: String) -> AudioStreamWAV:
	return null if DisplayServer.get_name() == "headless" else _cached_sound(path)


## Return [code]null[/code] when [code]path.is_empty()[/code].
func _cached_sound(path: String) -> AudioStreamWAV:
	if path.is_empty():
		return null
	if not _sound_assets.has(path):
		if not ResourceLoader.exists(path, "AudioStreamWAV"):
			return null
		_sound_assets[path] = load(path) as AudioStreamWAV
	return _sound_assets[path]


## Start the voice. Return [code]null[/code] when there is no stream.
func _start_voice(path: String, location: Vector3, pitch: float, looped: bool,
		minimum_distance := 7.5, maximum_distance := 500.0, gain := 1.0, bus := &"Effects") -> AudioStreamPlayer3D:
	var stream := _sound_asset(path)
	if stream == null:
		return null
	if looped:
		stream = stream.duplicate() as AudioStreamWAV
		stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
		stream.loop_begin = 0
		stream.loop_end = roundi(stream.get_length() * stream.mix_rate)
	var voice := AudioStreamPlayer3D.new()
	voice.bus = bus
	voice.stream = stream
	voice.pitch_scale = pitch
	voice.volume_db = linear_to_db(gain)
	voice.unit_size = minimum_distance
	voice.max_distance = maximum_distance
	add_child(voice)
	voice.top_level = true
	voice.global_position = location
	_start_sound_voice(voice, looped)
	return voice


## Start the sound voice. Connect scene signals.
func _start_sound_voice(voice: Node, looped: bool) -> void:
	_sound_voices.append(voice)
	voice.tree_exiting.connect(_forget_voice.bind(voice), CONNECT_ONE_SHOT)
	if not looped:
		voice.finished.connect(_release_voice.bind(voice), CONNECT_ONE_SHOT)
	voice.play()


## Release voice.
func _release_voice(voice: Node) -> void:
	voice.queue_free()


## Perform the forget voice step for the combat controller.
func _forget_voice(voice: Node) -> void:
	_sound_voices.erase(voice)


## Release resources and restore state when the combat controller leaves the scene tree.
func _exit_tree() -> void:
	for voice in _sound_voices:
		if is_instance_valid(voice):
			voice.stop()
			voice.stream = null
	_sound_voices.clear()
	for shot in _projectiles:
		shot.clear_presentation()
	_projectiles.clear()
