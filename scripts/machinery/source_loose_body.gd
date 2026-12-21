extends RigidBody3D
## Source crate and soap share the same translating body and damage response.

const TYPES := [0x88ef, 0x88b3]
const TICKS_PER_SECOND := 30.0

## Stable ID of the placement that controls this node.
@export var placement_id: StringName

var _source: PortPlacement
var _retired := false


## Connect the source loose body to the source actor. Return false when its required bindings cannot
## be resolved.
func bind(actor: PortPlacement) -> bool:
	if actor == null or actor.actor_type not in TYPES:
		return false
	_source = actor
	global_transform = actor.global_transform.orthonormalized()
	return true


## Return whether the source loose body accepts player push.
func accepts_player_push() -> bool:
	return not _retired and not freeze


## Handle contact with the player using the source loose body’s own contact rules.
func receive_contact(_point: Vector3, _normal: Vector3, impulse: Vector3) -> void:
	if not _retired:
		apply_central_impulse(impulse * TICKS_PER_SECOND * mass)


## Apply an incoming damage packet using the source loose body’s own damage rules.
func receive_damage(packet: PortDamagePacket) -> void:
	if _retired:
		return
	if _source.flags == 0:
		_retired = true
		hide()
		set_deferred(&"freeze", true)
		set_deferred(&"collision_layer", 0)
		set_deferred(&"collision_mask", 0)
	else:
		var impulse := packet.direction.normalized() * minf(packet.amount * 0.1, 1.0)
		apply_central_impulse(impulse * TICKS_PER_SECOND * mass)


## Update the rigid body inside the physics integration step.
func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if _retired:
		return
	var units := state.step * TICKS_PER_SECOND
	state.linear_velocity += Vector3.DOWN * (0.05 * units * TICKS_PER_SECOND)
	for index in state.get_contact_count():
		var normal := state.get_contact_local_normal(index)
		if normal.y <= 0.0:
			continue
		var normal_speed := normal * state.linear_velocity.dot(normal)
		state.linear_velocity = normal_speed + (state.linear_velocity - normal_speed) * pow(0.85, units)
		if normal.y < 0.95:
			var downhill := Vector3(normal.x, 0.0, normal.z).normalized()
			state.linear_velocity += downhill * (1.0 - normal.y) * 0.3 * units * TICKS_PER_SECOND
		break
