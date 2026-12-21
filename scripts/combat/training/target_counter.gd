class_name PortTargetCounter
extends Marker3D
## Typed A52E recipient with flags and parent taken from its authored placement.

## Notifies listeners of the forward event.
signal forward(target_id: StringName, message: int, argument: int)

## Stable placement ID used to bind authored messages and saved progress.
@export var source_id: StringName
## Stable ID of the authored parent or recipient, as defined by this actor family.
@export var parent_id: StringName
## Authored flags interpreted by this actor family.
@export var flags: int
## Threshold used by the target counter.
@export var threshold := 0

var tally := 0
var enabled := true
var _remaining := 0


## Initialize the target counter after its scene children become available.
func _ready() -> void:
	enabled = not (flags & 0x80)
	_remaining = threshold


## Route an incoming message to the target counter.
func receive(message: int, _argument: int) -> void:
	match message:
		6:
			if not enabled:
				return
			if flags & 1:
				_remaining -= 1
				if _remaining == 0:
					forward.emit(parent_id, 6, 1)
					enabled = false
			else:
				tally += 1
				if tally == threshold:
					forward.emit(parent_id, 6, 1)
		7:
			tally -= 1
		17:
			enabled = true
		18:
			enabled = false
			_remaining = threshold
