extends AnimatableBody3D
## An owned native projectile receiver with its own position and bounds.

## Enable the radial receiver behavior.
@export var radial_receiver := false

var actor: PortOrdinaryBear


## Apply an incoming damage packet using the gronda part’s own damage rules.
func receive_damage(packet: PortDamagePacket) -> void:
	if is_instance_valid(actor):
		actor.receive_damage(packet)


## Return whether the gronda part allows prototype radial damage.
func allows_radial_damage() -> bool:
	return radial_receiver
