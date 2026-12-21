extends Resource
## One authored DBDF direction sequence and its frame window.

## Authored arrow order used by the V-100 timing challenge.
enum Direction { UP = 0, DOWN = 1, LEFT = 2, RIGHT = 3 }

## Source frame at which the trial starts displaying this sequence.
@export var show_start: int
## First source frame that accepts input for the stage.
@export var input_start: int
## Last source frame that accepts input for the stage.
@export var end_frame: int
## Source presentation style value retained with the timing record.
@export var style: int
## Expected direction presses in order during the response window.
@export var input_sequence: Array[Direction]


## Convert a legacy packed array into the typed direction sequence when an older stage is loaded.
func _set(property: StringName, value: Variant) -> bool:
	# Read stages saved before the editable enum sequence was added.
	if property != &"directions" or not value is PackedInt32Array:
		return false
	var sequence: Array[Direction] = []
	for direction: int in value:
		if direction not in Direction.values():
			return false
		sequence.append(direction as Direction)
	input_sequence = sequence
	return true
