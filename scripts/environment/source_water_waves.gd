extends RefCounted
## 00554868 / 00556592. Two float grids produce normals for the flat source water.

var dimensions := Vector2i.ZERO
var step := 0.0
var noise_parameter := 0.0
var impulse_scale := 0.0
var forward: PackedFloat32Array
var history: PackedFloat32Array
var gradients: PackedFloat32Array
var ticks := 0
var _seed := 0


## Connect the source water waves to the supplied footprint and the supplied flags. Return false when
## its required bindings cannot be resolved.
func configure(footprint: Vector2, flags: int) -> bool:
	if flags & 0x200 or footprint.x < 0.0 or footprint.y < 0.0:
		return false
	step = 1.0 if flags & 0x10 else (2.0 if flags & 0x20 else (4.0 if flags & 0x40 else 2.0))
	dimensions = Vector2i(ceili(footprint.x / step) + 1, ceili(footprint.y / step) + 1)
	var count := dimensions.x * dimensions.y
	if count < 2 or count > 1000000:
		return false
	noise_parameter = (0.000003 if flags & 1 else (0.00001 if flags & 2 else 0.00003)) * 256.0
	impulse_scale = 0.0 if flags & 8 else 0.4000000059604645
	forward.resize(count)
	history.resize(count)
	gradients.resize(count * 2)
	return true


## Test the impulse condition for the supplied state.
func impulse(local_position: Vector3, footprint: Vector2, amplitude: float, source_time: float) -> bool:
	if forward.is_empty() or local_position.x < 0.0 or local_position.x >= footprint.x \
			or local_position.z < 0.0 or local_position.z >= footprint.y:
		return false
	var index := floori(local_position.x / step) + floori(local_position.z / step) * dimensions.x
	forward[index] = (sin(source_time * 0.5) + 2.0) * amplitude * impulse_scale * 0.30000001192092896
	return true


## Advance the source water waves by the supplied source time interval.
func advance(units: float) -> void:
	var width := dimensions.x
	var height := dimensions.y
	var propagation := units * (0.20000000298023224 / step)
	var damping := pow(0.949999988079071, units)
	var noise_amount := units * noise_parameter
	for z in height:
		var has_up := z > 0
		var has_down := z + 1 < height
		for x in width:
			var has_left := x > 0
			var has_right := x + 1 < width
			var i := x + z * width
			var left := forward[i - 1] if has_left else 0.0
			var right := forward[i + 1] if has_right else 0.0
			var up := forward[i - width] if has_up else 0.0
			var down := forward[i + width] if has_down else 0.0
			var count := int(has_left) + int(has_right) + int(has_up) + int(has_down)
			var diagonals := _gradients(i, width, has_left, has_right, has_up, has_down)
			gradients[i * 2] = (right - left + diagonals.x) * 2.0
			gradients[i * 2 + 1] = (down - up + diagonals.y) * 2.0
			var current := forward[i]
			var previous := history[i]
			var average := (left + right + up + down) / count
			var momentum := (current - previous) * damping + current
			var ripple := (average * 0.800000011920929 - current) * propagation
			_seed = (_seed * 0x41c64e6d + 0x3039) & 0xffff
			var jitter := (_seed / 32768.0 - 1.0) * noise_amount
			history[i] = clampf(momentum + ripple + jitter, -1.0, 1.0)
	var previous_grid := forward
	forward = history
	history = previous_grid
	ticks += 1


## Return the gradients for the supplied arguments.
func _gradients(index: int, width: int, left: bool, right: bool, up: bool, down: bool) -> Vector2:
	var result := Vector2.ZERO
	if up:
		if left:
			result += Vector2(-1.0, -1.0) * forward[index - width - 1]
		if right:
			result += Vector2(1.0, -1.0) * forward[index - width + 1]
	if down:
		if left:
			result += Vector2(-1.0, 1.0) * forward[index + width - 1]
		if right:
			result += Vector2(1.0, 1.0) * forward[index + width + 1]
	return result * 0.5
