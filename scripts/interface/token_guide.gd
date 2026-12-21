extends SubViewportContainer
## Keep an elevated view of the arrow so both forward and backward stay readable.

const MAX_TILT := PI * 35.0 / 180.0
const TOP := 12.0
const BELOW_CLOCK := 50.0

@onready var _arrow: Node3D = $Viewport/Arrow
@onready var _distance: Label = $Distance


## Update rotation, text, and Y.
func point_towards(direction: Vector3, camera_basis: Basis, below_clock: bool) -> void:
	var right := camera_basis.x.slide(Vector3.UP).normalized()
	var forward := Vector3.UP.cross(right)
	var horizontal := Vector2(direction.dot(right), direction.dot(forward))
	var range_on_floor := horizontal.length()
	var heading := atan2(-horizontal.x, horizontal.y) if range_on_floor > 0.001 \
		else (0.0 if direction.y >= 0.0 else PI)
	var tilt := clampf(atan2(direction.y, range_on_floor), -MAX_TILT, MAX_TILT)
	_arrow.rotation = Vector3(tilt, heading, 0.0)
	_distance.text = "%dm" % roundi(direction.length())
	position.y = BELOW_CLOCK if below_clock else TOP
	show()
