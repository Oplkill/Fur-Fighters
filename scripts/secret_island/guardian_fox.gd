extends "res://scripts/combat/enemies/fox.gd"
## Secret Island AB76 owns a separate retirement pickup, with no lethal-parent count.

## Reports that the actor associated with a source placement has retired.
signal source_retired(id: StringName, pose: Transform3D)

## Stable ID of the placement that controls this node.
@export var placement_id: StringName


## Connect the guardian fox to the source record, the supplied waypoint, and the active player.
## Return false when its required bindings cannot be resolved.
func bind(source: PortPlacement, waypoint: Node3D,
		player: PortCampaignPlayer, send: Callable) -> bool:
	if source == null or waypoint == null or source.actor_type != 0xab76 or source.flags != 0:
		return false
	_waypoint = waypoint
	return _bind_profile(source, player, send)


## Apply an incoming damage packet using the guardian fox’s own damage rules.
func receive_damage(packet: PortDamagePacket) -> void:
	if state in [State.DEAD, State.RETIRED] or packet.amount <= 0 or packet.category == 17:
		return
	if state == State.IDLE:
		_set_state(State.TAUNT, 0, 20)
		return
	health = maxi(0, health - packet.amount)
	var front := packet.direction.dot(global_basis.z) < 0.0
	if health == 0:
		_spawn_drop()
		_hitbox.collision_layer = 0
		_set_state(State.DEAD, 2 if front else 3, 121)
	else:
		_set_state(State.RECOIL, 7 if front else 9, 20)


## Remove this instance from active updates and release its presentation.
func _retire() -> void:
	if state == State.RETIRED:
		return
	source_retired.emit(_source.source_id, global_transform)
	super._retire()
