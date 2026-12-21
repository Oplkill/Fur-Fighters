extends Node3D
## A transient pickup ejected once from the armed actor's source bone.

const RocketAmmo := preload("res://generated/models/pickups-rocket/pickups-rocket.glb")
const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const MASK := 1 | 2 | 8 | (1 << 15) | (1 << 16)
const PISTOL := [1, 0, 10]
const SUBMACHINE_GUN := [2, 0, 24]
const DROPS := {
	0xc258: [4, 1, 6],
	0xe11d: SUBMACHINE_GUN,
	0x8f72: SUBMACHINE_GUN,
	0xb9e8: SUBMACHINE_GUN,
	0x7dd2: SUBMACHINE_GUN,
	0x7327: PISTOL,
	0xf5ba: PISTOL,
	0x767e: PISTOL,
	0xab76: PISTOL,
	0x96f2: [3, 0, 24],
	0x95df: [4, 1, 6],
	0xfc52: [-1, 3, 1],
}

var _player: PortCampaignPlayer
var _velocity: Vector3
var _clock := 0.0
var _age := 0
var _moving := true
var _weapon_id: int
var _family: int
var _amount: int


## Report whether the allowed condition is satisfied.
static func allowed(actor_type: int, config_flags: int, actor_flags: int) -> bool:
	return (config_flags & 4) != 0 and (actor_flags & 0x10) != 0 and DROPS.has(actor_type)


## Update player, weapon ID, and family.
func launch(player: PortCampaignPlayer, world: Transform3D, velocity: Vector3, actor_type: int) -> void:
	_player = player
	var values: Array = DROPS[actor_type]
	_weapon_id = values[0]
	_family = values[1]
	_amount = values[2]
	global_transform = world
	_velocity = Vector3(velocity.x * 0.5, 0.4, velocity.z * 0.5)
	var model := RocketAmmo if _weapon_id < 0 else load(str(player.combat._definitions[_weapon_id]["model_scene"])) as PackedScene
	if model != null:
		add_child(model.instantiate())


## Run the enemy drop update on the physics clock. Release owned nodes.
func _physics_process(delta: float) -> void:
	if not is_instance_valid(_player):
		queue_free()
		return
	_clock += delta * 30.0
	var ticks := int(_clock)
	_clock -= ticks
	for tick in ticks:
		if _moving:
			_move_drop()
		if _player.health > 0 and _player.combat != null \
				and Motion.approximate_distance(_player.rescue_pose().origin - global_position) < 2.0 and _collect():
			queue_free()
			return
		if _age >= 200:
			queue_free()
			return
		visible = _age <= 140 or _age % 2 == 0
		var spin := Basis(Vector3.RIGHT, sin(float(_age) * 0.1) * 0.1) \
			* Basis(Vector3.UP, 0.046724699437618256) * Basis(Vector3.BACK, 0.0237697996199131)
		global_basis = (global_basis * spin).orthonormalized()
		_age += 1


## Collect the enemy drop.
func _collect() -> bool:
	var combat := _player.combat
	if _weapon_id < 0:
		if combat.ammo_at_capacity(_family):
			return false
		combat.grant_ammo(_family, _amount)
	elif not combat.grant_weapon(_weapon_id, _amount):
		return false
	# 004931DF calls the normal collection effect. All supported dropped
	# weapons and the small rocket box belong to the first equipment group.
	combat.play_equipment_pickup(0x30)
	return true


## Move drop. Update Y, hit back faces, and velocity.
func _move_drop() -> void:
	_velocity.y -= 0.02
	var origin := global_position - Vector3.UP * 0.5
	var end := origin + _velocity
	var query := PhysicsRayQueryParameters3D.create(origin, end, MASK)
	query.hit_back_faces = true
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		var normal: Vector3 = hit.normal
		end = Vector3(hit.position) + normal * 0.001
		if _velocity.y > -0.15 and _velocity.y < 0.0 and normal.y > 0.5:
			_velocity = Vector3.ZERO
			_moving = false
		else:
			_velocity = _velocity.bounce(normal) * 0.4
	global_position = end + Vector3.UP * 0.5
