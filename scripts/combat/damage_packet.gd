class_name PortDamagePacket
extends RefCounted
## Authored message 5 payload. A receiver interprets the category for its family.

## Supported categories used by the damage packet.
enum Kind { AUTHORED, BULLET, EXPLOSION }

var source_actor: Node3D
var receiver: Node
var weapon_id: int
var amount: int
var category: int
var position: Vector3
var direction: Vector3
var surface_normal: Vector3
var surface_flags: int
var kind := Kind.AUTHORED
var enemy_attack := false
## Periodic and wall damage belong to the initial hit's existing evasion roll.
var follow_up := false


## Return whether the damage packet is explosive.
func is_explosive() -> bool:
	return kind == Kind.EXPLOSION or category in [5, 20]


## Test the deliver condition for the supplied state.
func deliver() -> bool:
	if not is_instance_valid(receiver) or not receiver.has_method(&"receive_damage"):
		return false
	receiver.call(&"receive_damage", self)
	return true
