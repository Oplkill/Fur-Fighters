extends "res://scripts/bosses/battle_cast_actor.gd"
## 4152 battle states, two authored roles and four torso-bone valves.

## Reports the authored route chosen by the actor.
signal route_selected(recipient: StringName, selector: int)
## Requests cue from the owning scene.
signal cue_requested(sample: int, position: Vector3)

const Valve := preload("res://scripts/bosses/viggo_valve.gd")
const TURN := deg_to_rad(75.0)

## Named operating modes of the Viggo boss.
enum Mode { DORMANT = 0, ATTACK = 1, TURN_NEGATIVE = 2, TURN_POSITIVE = 3, RECOVERING = 4, DEFEATED = 5, SHRINKING = 6, GROWING = 7, ARMOUR_HIT = 8, RETIRED = 9 }

## The clip names describe their use by this model. Values are the unchanged source indices.
enum Clip {
	IDLE = 0,
	FIRE = 1,
	ADVANCE = 2,
	DEFEAT = 3,
	SHRINK = 6,
	TURN_NEGATIVE_YAW = 7,
	TURN_POSITIVE_YAW = 8,
	COMBAT_READY = 10,
	TRANSFORM_AND_RECOVER = 11,
	ARMOUR_HIT = 12,
}

var health := 0
var stage := 0
var armour := 64
var hit_age := 0
var _age := 0
var _visual_flags := 0
var _scale := 1.5
var _rotation_per_tick := 0.0
var _valves: Array[Valve] = []
var _muzzle_bone: int
var _valve_bone: int
var _skin_groups: Dictionary[int, Array] = {}
var _skin_materials: Dictionary[int, Array] = {}

@onready var _receiver: Area3D = $Receiver
@onready var _box: CollisionShape3D = $Receiver/Box


## Connect the Viggo boss to the active player and the supplied data. Return false when its required
## bindings cannot be resolved.
func configure(player: PortCampaignPlayer, data: Dictionary) -> bool:
	_muzzle_bone = int(data["gun"]["muzzle_bone"])
	_valve_bone = int(data["valves"]["bone"])
	if not _bind_actor(player, data["player_bounds"], _muzzle_bone + 1, 13):
		return false
	stage = 4 if flags & 1 else 0
	health = 64 if stage > 0 else 48
	_visual_flags = flags | (0x10000 if flags & 1 else 0)
	for child in get_children():
		var valve := child as Valve
		if valve != null:
			_valves.append(valve)
			valve.depleted.connect(_valve_depleted)
			valve.hide()
	if stage > 0 and _valves.size() != 4:
		return false
	for mesh: MeshInstance3D in model.find_children("SourceGroup*", "MeshInstance3D", true, false):
		# Imported skin chunks are siblings under Skeleton3D, outside their wrappers.
		var suffix := String(mesh.name).get_slice("_", 0).trim_prefix("SourceGroup")
		if not suffix.is_valid_int():
			continue
		var index := suffix.to_int()
		if not _skin_groups.has(index):
			_skin_groups[index] = []
		_skin_groups[index].append(mesh)
	for index in [2, 3]:
		if _skin_groups.has(index):
			_make_skin_fade_materials(index)
	_box.shape = _box.shape.duplicate()
	_set_mode(Mode.DORMANT, Clip.IDLE, -1)
	return true


## Route an incoming message to the Viggo boss.
func receive(message: int) -> void:
	if message == 18:
		health = 0
		_set_mode(Mode.DORMANT, Clip.IDLE, -1)
	elif message == 6 and mode == Mode.DORMANT and health > 0:
		if stage > 0:
			_set_mode(Mode.GROWING, Clip.TRANSFORM_AND_RECOVER, 60)
		else:
			_set_mode(Mode.ATTACK, Clip.COMBAT_READY, -1)


## Run one simulation update for the Viggo boss.
func tick() -> void:
	if mode == Mode.DORMANT:
		return
	hit_age += 1
	_age += 1
	if mode in [Mode.SHRINKING, Mode.GROWING]:
		var portion := timer / 60.0 if mode == Mode.SHRINKING else 1.0 - minf(timer, 60.0) / 60.0
		_scale = lerpf(1.5, 3.0, portion)
		model.scale = Vector3.ONE * _scale
		var box := _box.shape as BoxShape3D
		box.size = Vector3(2.0, 5.0, 2.0) * _scale
		_box.position.y = box.size.y * 0.5
	var events := _animate(0.5)
	if stage == 0 and mode == Mode.DEFEATED:
		if events & 2:
			_cue(14)
		if events & 1:
			_cue(12)
	if mode == Mode.GROWING and timer == 60:
		_cue(10)
	match mode:
		Mode.ATTACK: _attack()
		Mode.TURN_NEGATIVE, Mode.TURN_POSITIVE:
			var yaw := atan2(global_basis.z.x, global_basis.z.z) + _rotation_per_tick
			_face(Vector3(sin(yaw), 0.0, cos(yaw)))
	if timer >= 0:
		timer -= 1
		if timer <= 0:
			_finish_mode()
	_update_models()


## Return whether a shot approaching with the supplied properties can target the current receiver.
func is_shot_target(_direction: Vector3, _category: int, _surface_flags: int) -> bool:
	return stage == 0 and health >= 0 and _hittable()


## Apply an incoming damage packet using the Viggo boss’s own damage rules.
func receive_damage(packet: PortDamagePacket) -> void:
	_hit(packet.amount, packet.category)


## Perform the hit step for the Viggo boss.
func _hit(amount: int, category: int) -> void:
	if not _hittable() or health < 0:
		return
	if stage > 0 and category != 9:
		armour -= amount
		if armour < 0:
			_cue(16)
			armour = 64
			_set_mode(Mode.ARMOUR_HIT, Clip.ARMOUR_HIT, 60 + stage * 40)
		return
	if hit_age <= 4:
		return
	hit_age = 0
	var damage := 1
	match category:
		3: damage = 8
		5: damage = 4
		9: damage = 999
		10, 17: damage = 3
	health -= damage
	if health >= 0:
		if stage == 0 and (health & 7) == 0:
			_cue(15)
		return
	if stage == 0:
		_set_mode(Mode.DEFEATED, Clip.DEFEAT, 250)
	else:
		_cue(15)
		stage -= 1
		health = 14 if stage > 0 else 64
		_set_mode(Mode.RECOVERING, Clip.TRANSFORM_AND_RECOVER, 60)


## Perform the valve depleted step for the Viggo boss.
func _valve_depleted(ordinal: int) -> void:
	if stage == ordinal + 1 and hit_age > 4:
		_hit(999, 9)


## Update rotation per tick and active clip.
func _attack() -> void:
	var delta := global_position - _player_root()
	var relative := atan2(delta.x, delta.z) - atan2(global_basis.z.x, global_basis.z.z)
	var code := int((relative + PI) * 65536.0 / TAU) & 0xffff
	var turn := code * TAU / 65536.0 - PI
	if absf(turn) > TURN:
		_rotation_per_tick = TURN / 50.0 * signf(turn)
		_set_mode(Mode.TURN_POSITIVE if turn > 0.0 else Mode.TURN_NEGATIVE, Clip.TURN_POSITIVE_YAW if turn > 0.0 else Clip.TURN_NEGATIVE_YAW, 50)
		return
	var firing := _player.health > 0 and (_age & 255) >= 33
	_active_clip = int(Clip.FIRE if firing else Clip.ADVANCE)
	if firing and (_age & 3) == 0 and _player.combat != null:
		var origin := _joint(_muzzle_bone) * (Vector3(0.0, 0.95, 4.5) * _scale)
		_player.combat.submit_viggo_round(_receiver, origin, _player_center() - origin)


## Finish mode.
func _finish_mode() -> void:
	match mode:
		Mode.TURN_NEGATIVE, Mode.TURN_POSITIVE, Mode.GROWING, Mode.ARMOUR_HIT:
			if mode == Mode.ARMOUR_HIT:
				_cue(15)
			_set_mode(Mode.ATTACK, Clip.COMBAT_READY, -1)
		Mode.RECOVERING:
			if stage == 0:
				_cue(11)
				_set_mode(Mode.SHRINKING, Clip.SHRINK, 60)
			else:
				_set_mode(Mode.ATTACK, Clip.COMBAT_READY, -1)
		Mode.DEFEATED:
			if _player.health > 0:
				_set_mode(Mode.RETIRED, Clip.DEFEAT, -1)
				route_selected.emit(parent_id, 0)
		Mode.SHRINKING:
			_visual_flags &= ~1
			_cue(15)
			_set_mode(Mode.ATTACK, Clip.COMBAT_READY, -1)


## Enter the requested mode and initialize its timing and presentation state.
func _set_mode(state: Mode, next: Clip, duration: int) -> void:
	mode = state
	_active_clip = int(next)
	timer = duration
	visible = mode != Mode.DORMANT and mode != Mode.RETIRED
	_receiver.set_deferred(&"collision_layer", 16 if _hittable() else 0)


## Report whether the hittable condition is satisfied.
func _hittable() -> bool:
	return mode in [Mode.ATTACK, Mode.TURN_NEGATIVE, Mode.TURN_POSITIVE, Mode.ARMOUR_HIT]


## Route the requested source sound cue through the local presentation owner.
func _cue(sample: int) -> void:
	cue_requested.emit(sample, global_position)


## Make skin fade materials.
func _make_skin_fade_materials(index: int) -> void:
	var materials: Array = []
	for mesh: MeshInstance3D in _skin_groups[index]:
		for surface in mesh.mesh.get_surface_count():
			var source := mesh.get_active_material(surface) as StandardMaterial3D
			if source == null:
				continue
			var instance := source.duplicate() as StandardMaterial3D
			mesh.set_surface_override_material(surface, instance)
			materials.append([instance, source.albedo_color.a, source.transparency])
	_skin_materials[index] = materials


## Update the models. Update visible, transparency, and a.
func _update_models() -> void:
	var chosen := 3 if _visual_flags & 1 else (2 if _visual_flags & 0x10000 else 1)
	var mix_body := bool(_visual_flags & 1) and mode in [Mode.SHRINKING, Mode.GROWING]
	var large_alpha := (1.0 - _scale / 1.5) + 1.0
	for index in _skin_groups:
		for mesh: MeshInstance3D in _skin_groups[index]:
			mesh.visible = index == chosen or (mix_body and index == 2)
		if _skin_materials.has(index):
			var alpha := large_alpha if index == 2 else 1.0 - large_alpha
			for entry: Array in _skin_materials[index]:
				var material := entry[0] as StandardMaterial3D
				material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA if mix_body else entry[2]
				material.albedo_color.a = float(entry[1]) * (clampf(alpha, 0.0, 1.0) if mix_body else 1.0)
	for valve in _valves:
		valve.update_from(_joint(_valve_bone), _scale, stage == valve.ordinal + 1, _hittable(), visible)
		valve.admits_damage = valve.admits_damage and hit_age > 4
