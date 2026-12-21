class_name PortOceanMotion
extends Node3D
## An authored oscillator and line constraint shared by the related ocean maps.

## Orbit pose used by the ocean motion.
@export var orbit_pose: Transform3D
## Radius used by the ocean motion.
@export var radius: float
## Period used by the ocean motion.
@export var period: int
## Axis flags used by the ocean motion.
@export_flags("No yaw:2", "X:4", "Y:8", "Z:16") var axis_flags: int
## Path to the geometry sections node in this scene.
@export var geometry_sections: Array[NodePath]

var _source_position: Vector3
var _axis: Vector3
var _length: float
var _frame := 0
var _clock := 0.0
var _visuals: Dictionary[Node3D, Transform3D] = {}


## Connect the ocean motion to the editable geometry.
func bind(geometry: Node3D) -> void:
	if period <= 0:
		return
	_source_position = position
	var axis := Vector3.ZERO
	if axis_flags & 4:
		axis += basis.x
	if axis_flags & 8:
		axis += basis.y
	if axis_flags & 16:
		axis += basis.z
	_axis = axis.normalized()
	_length = _source_position.distance_to(_orbit_position(0))
	for path in geometry_sections:
		var node := geometry.get_node_or_null(path) as Node3D
		if node != null:
			_visuals[node] = global_transform.affine_inverse() * node.global_transform


## Advance the ocean motion for the supplied frame interval.
func advance(delta: float) -> void:
	if period <= 0 or _axis.is_zero_approx():
		return
	_clock += delta * 30.0
	var ticks := floori(_clock)
	_clock -= ticks
	for _tick in range(ticks):
		var parent_point := _orbit_position(_frame)
		_frame += 1
		var projection := _source_position + _axis * _axis.dot(parent_point - _source_position)
		var distance_squared := projection.distance_squared_to(parent_point)
		if distance_squared < _length * _length:
			var span := sqrt(_length * _length - distance_squared)
			var first := projection - _axis * span
			var second := projection + _axis * span
			position = second if position.distance_squared_to(second) <= position.distance_squared_to(first) else first
		else:
			position = projection
	if ticks > 0:
		for visual in _visuals:
			visual.global_transform = global_transform * _visuals[visual]


## Return the orbit position for the supplied arguments.
func _orbit_position(frame: int) -> Vector3:
	var phase := float(frame % period) / float(period) * TAU + PI
	return orbit_pose.origin + radius * (orbit_pose.basis.x * cos(phase) + orbit_pose.basis.z * sin(phase))
