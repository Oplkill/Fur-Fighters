class_name PortDamagePacket
extends RefCounted
## Authored message 5 payload. A receiver interprets the category for its family.

## Supported categories used by the damage packet.
enum Kind { AUTHORED, BULLET, EXPLOSION, TERRAIN }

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
	var enemy := receiver is Node3D and receiver.is_in_group(&"prototype_enemy")
	var before: Variant = receiver.get("health") if enemy else null
	receiver.call(&"receive_damage", self)
	if enemy and is_instance_valid(receiver) and before is int and amount > 0:
		var after: Variant = receiver.get("health")
		if after is int and after < before:
			if before > 0 and after <= 0:
				preload("res://scripts/combat/fluff_effect.gd").death(receiver.get_parent(), receiver.global_position)
			preload("res://scripts/combat/blood_effect.gd").present(receiver.get_parent(), position, direction, before - after)
	return true
