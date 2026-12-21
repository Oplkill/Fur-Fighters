extends PortCurrentVolume
## Source 8A97 has separate operational and message-admission latches.

## Enable the active behavior.
@export var active := false
var _armed := true


## Route an incoming message to the source current.
func receive(message: int) -> void:
	match message:
		6, 7:
			if _armed:
				active = message == 6
		17, 18:
			_armed = message == 17


## Return the acceleration at for the supplied arguments.
func acceleration_at(point: Vector3, bounds_height: float) -> Vector3:
	return super.acceleration_at(point, bounds_height) if active else Vector3.ZERO
