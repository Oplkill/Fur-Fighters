extends Node
## Short-lived combat effects tick on the recipient and disappear with the level.

const Abilities := preload("res://scripts/combat/character_combat_abilities.gd")
const Packet := preload("res://scripts/combat/damage_packet.gd")
const MeleeFlame := preload("res://scripts/combat/melee_flame.gd")
const STATUS_KEY := &"prototype_melee_status"
const WALL_LAYERS := 1 | 8

## Periodic record owned by the melee status.
class Periodic:
	var hit: Packet
	var amount: int
	var interval: float
	var wait: float
	var ticks: int

var _body: CharacterBody3D
var _stun := 0.0
var _periodic: Dictionary[int, Periodic] = {}
var _push_hit: Packet
var _push_direction: Vector3
var _push_speed := 0.0
var _push_left := 0.0
var _push_mask := 0
var _wall_bonus := 0
var _fire: CPUParticles3D


## Report whether the blocks control condition is satisfied.
static func blocks_control(target: Node) -> bool:
	var status: Variant = target.get_meta(STATUS_KEY, false)
	return status is Node and (status._stun > 0.0 or status._push_left > 0.0)


## Clear the melee status and discard its transient state.
static func clear(target: Node) -> void:
	var status: Variant = target.get_meta(STATUS_KEY, false)
	if status is Node:
		status.reset()


## Connect the melee status to the supplied body.
func setup(body: CharacterBody3D) -> void:
	_body = body
	body.set_meta(STATUS_KEY, self)
	body.add_child(self)


## The hot floor already deals contact damage. Keep the flame visible and
## postpone its four half-second damage ticks until the player steps off.
static func sustain_floor_fire(body: CharacterBody3D) -> void:
	var status: Variant = body.get_meta(STATUS_KEY, false)
	if not status is Node:
		status = new()
		status.setup(body)
	var effect := status._periodic.get(Abilities.MeleeEffect.FIRE) as Periodic
	if effect == null or effect.hit.kind != Packet.Kind.TERRAIN:
		effect = Periodic.new()
		effect.hit = Packet.new()
		effect.hit.kind = Packet.Kind.TERRAIN
		effect.hit.direction = Vector3.UP
		effect.amount = 2
		effect.interval = 0.5
		status._periodic[Abilities.MeleeEffect.FIRE] = effect
		status._sync_fire()
		status.set_physics_process(true)
	effect.wait = effect.interval
	effect.ticks = 4


## A character change must not transfer a terrain burn to the next hero.
static func extinguish_floor_fire(body: CharacterBody3D) -> void:
	var status: Variant = body.get_meta(STATUS_KEY, false)
	if status is Node:
		var effect := status._periodic.get(Abilities.MeleeEffect.FIRE) as Periodic
		if effect != null and effect.hit.kind == Packet.Kind.TERRAIN:
			status._periodic.erase(Abilities.MeleeEffect.FIRE)
			status._sync_fire()


## Apply the supplied hit for the melee status.
func apply(hit: Packet, abilities: Abilities, hit_motion_mask := 0) -> void:
	match abilities.melee_effect:
		Abilities.MeleeEffect.STUN:
			_stun = maxf(_stun, abilities.stun_seconds)
		Abilities.MeleeEffect.BLEED, Abilities.MeleeEffect.FIRE:
			var effect := Periodic.new()
			effect.hit = hit
			effect.amount = abilities.periodic_damage
			effect.interval = maxf(0.1, abilities.periodic_interval)
			effect.wait = effect.interval
			effect.ticks = abilities.periodic_ticks
			if effect.amount > 0 and effect.ticks > 0:
				_periodic[abilities.melee_effect] = effect
		Abilities.MeleeEffect.KNOCKBACK:
			var heading := hit.direction.slide(Vector3.UP).normalized()
			var motion_mask := hit_motion_mask if hit_motion_mask != 0 else _body.collision_mask
			if not heading.is_zero_approx() and motion_mask != 0:
				_push_hit = hit
				_push_mask = motion_mask
				_push_direction = heading
				_push_left = abilities.knockback_distance
				_push_speed = _push_left / maxf(0.05, abilities.knockback_seconds)
				_wall_bonus = roundi(hit.amount * maxf(0.0, abilities.wall_damage_multiplier - 1.0))
	_sync_fire()
	set_physics_process(_stun > 0.0 or _push_left > 0.0 or not _periodic.is_empty())


## Reset the melee status.
func reset() -> void:
	_stun = 0.0
	_periodic.clear()
	_push_hit = null
	_push_left = 0.0
	_sync_fire()
	set_physics_process(false)


## Run the melee status update on the physics clock.
func _physics_process(delta: float) -> void:
	if int(_body.get("health")) <= 0:
		_stun = 0.0
		_periodic.clear()
		_advance_push(delta)
		_sync_fire()
		set_physics_process(_push_left > 0.0)
		return
	_stun = maxf(0.0, _stun - delta)
	_advance_push(delta)
	for id in _periodic.keys():
		var effect := _periodic[id]
		effect.wait -= delta
		while effect.wait <= 0.00001 and effect.ticks > 0 and int(_body.get("health")) > 0:
			effect.wait += effect.interval
			effect.ticks -= 1
			var category := 10 if id == Abilities.MeleeEffect.FIRE else 6
			_apply_follow_up(effect.hit, effect.amount, category, _body.global_position)
		if effect.ticks <= 0:
			_periodic.erase(id)
	_sync_fire()
	set_physics_process(_stun > 0.0 or _push_left > 0.0 or not _periodic.is_empty())


## Advance the push. Update push left, collision mask, and push hit.
func _advance_push(delta: float) -> void:
	if _push_left <= 0.0:
		return
	var distance := minf(_push_left, _push_speed * delta)
	_push_left -= distance
	# A dying bear clears its motion mask; retain its pre-impact wall sweep
	# just for the shove without making the corpse a target again.
	var previous_mask := _body.collision_mask
	if previous_mask == 0:
		_body.collision_mask = _push_mask & WALL_LAYERS
	var contact := _body.move_and_collide(_push_direction * distance)
	if previous_mask == 0:
		_body.collision_mask = previous_mask
	if contact == null or absf(contact.get_normal().y) >= 0.65:
		if _push_left <= 0.0:
			_push_hit = null
		return
	var wall := contact.get_collider() as CollisionObject3D
	var hit := _push_hit
	_push_hit = null
	_push_left = 0.0
	if wall != null and wall.collision_layer & WALL_LAYERS and _wall_bonus > 0 and int(_body.get("health")) > 0:
		_apply_follow_up(hit, _wall_bonus, hit.category, contact.get_position())


## Apply the follow up. Update source actor, receiver, and weapon ID.
func _apply_follow_up(original: Packet, amount: int, category: int, at: Vector3) -> void:
	var packet := Packet.new()
	packet.source_actor = original.source_actor if is_instance_valid(original.source_actor) else null
	packet.receiver = _body
	packet.weapon_id = original.weapon_id
	packet.amount = amount
	packet.category = category
	if original.kind == Packet.Kind.TERRAIN:
		packet.kind = Packet.Kind.TERRAIN
	packet.direction = original.direction
	packet.position = at
	packet.enemy_attack = original.enemy_attack
	packet.follow_up = true
	packet.deliver()


## Sync the fire. Update fire, position, and emitting.
func _sync_fire() -> void:
	var burning := _periodic.has(Abilities.MeleeEffect.FIRE)
	if burning and _fire == null:
		_fire = MeleeFlame.attach(_body, "MeleeBurn", 0.62, 16)
		_fire.position = Vector3.UP
	if _fire != null:
		_fire.emitting = burning
