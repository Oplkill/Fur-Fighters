class_name PortCurrentVolume
extends Node3D
## Scene-owned current volume logic for the Godot port.

## Stable placement ID used to bind authored messages and saved progress.
@export var source_id: StringName
## Footprint used by the current volume.
@export var footprint: Vector3
## Strength used by the current volume.
@export var strength: float
## Tunnel guides assist in the direction of traversal along the same channel.
@export var bidirectional := false


## Return the acceleration at for the supplied arguments.
func acceleration_at(point: Vector3, bounds_height: float) -> Vector3:
	var local := to_local(point)
	var margin := bounds_height * 0.45
	if local.x < -footprint.x - margin or local.x > margin \
			or local.y < -margin or local.y > footprint.y + margin \
			or local.z < -margin or local.z > footprint.z + margin:
		return Vector3.ZERO
	return global_basis.z * strength
