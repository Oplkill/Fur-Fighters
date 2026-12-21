extends Node3D
## WPTS control points in source order. The scene inspector can edit the points.

## Placement or path index in the imported source table.
@export var source_index: int
## Points used by the cinematic path.
@export var points: PackedVector3Array


## Return the world points from the current state.
func world_points() -> PackedVector3Array:
	var result := PackedVector3Array()
	result.resize(points.size())
	for i in range(points.size()):
		result[i] = transform * points[i]
	return result
