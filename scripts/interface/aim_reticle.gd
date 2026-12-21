extends Sprite3D
## A depth-tested mark on the posed weapon's line of fire.

const WORLD := preload("res://generated/pickup_presentation/reticle-world.png")
const TARGET := preload("res://generated/pickup_presentation/reticle-target.png")


## Initialize the aim reticle after its scene children become available.
func _ready() -> void:
	top_level = true
	texture = WORLD
	pixel_size = 2.6 / 32.0
	hide()


## Perform the mark step for the aim reticle.
func mark(point: Vector3, normal: Vector3, camera: Camera3D, target: bool) -> void:
	texture = TARGET if target else WORLD
	var facing := normal.normalized()
	if facing.is_zero_approx():
		global_transform = Transform3D(camera.global_basis, point)
	else:
		var toward_eye := (camera.global_position - point).normalized()
		if facing.dot(toward_eye) < 0.0:
			facing = -facing
		var up := Vector3.RIGHT if absf(facing.dot(Vector3.UP)) > 0.98 else Vector3.UP
		var center := point + facing * 0.012 + toward_eye * 0.012
		global_transform = Transform3D(Basis.looking_at(facing, up, true), center)
	show()
