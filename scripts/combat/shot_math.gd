extends RefCounted
## Original floating-point stores and the separate 16-bit-CRT-like game LCG.

var seed := 12345
var _word := PackedByteArray([0, 0, 0, 0])


## Return the draw from the current state.
func draw() -> int:
	seed = (seed * 0x41c64e6d + 0x3039) & 0xffff
	return seed


## Return the single for the supplied arguments.
func single(value: float) -> float:
	_word.encode_float(0, value)
	return _word.decode_float(0)


## Return the bits for the supplied arguments.
func _bits(value: float) -> int:
	_word.encode_float(0, value)
	return _word.decode_u32(0)


## Return the float for the supplied arguments.
func _float(bits: int) -> float:
	_word.encode_u32(0, bits)
	return _word.decode_float(0)


## Return the fast root for the supplied arguments.
func fast_root(value: float) -> float:
	if value <= 0.0:
		return 0.0
	var bits := _bits(value)
	var index := (bits >> 8) & 0xffff
	var base := 0x40000000 if index < 32768 else 0x3f800000
	var fraction := _bits(sqrt(_float(base | ((index & 32767) << 8)))) & 0x7fffff
	var exponent := (((((bits + 0xc0800000) & 0xffffffff) >> 1) + 0x3f800000) & 0x7f800000)
	return _float(fraction | exponent)


## Return the normalized for the supplied arguments.
func normalized(value: Vector3) -> Vector3:
	var length := fast_root(value.x * value.x + value.y * value.y + value.z * value.z)
	return value * single(1.0 / length) if length > 0.0 else value


## Return the spread direction for the supplied arguments.
func spread_direction(direction: Vector3, spread: float, divisor: float, noise_scale: float) -> Vector3:
	var result := direction
	for i in range(3):
		var noise := single(draw() * noise_scale - 1.0)
		var offset := single(spread / divisor * noise)
		result[i] = single(result[i] + offset)
	return normalized(result)


## Return the random offset for the supplied arguments.
func random_offset(noise_scale: float) -> Vector3:
	var direction := normalized(Vector3(
		single(draw() * noise_scale - 1.0),
		single(draw() * noise_scale - 1.0),
		single(draw() * noise_scale - 1.0)
	))
	return Vector3(direction.x * 0.10000000149011612, direction.y * 0.15000000596046448, direction.z * 0.10000000149011612)


## Return the vector for the supplied arguments.
static func vector(value: Array) -> Vector3:
	return Vector3(value[0], value[1], value[2])


## Return the procedural basis for the supplied arguments.
static func procedural_basis(angles: Vector3) -> Basis:
	return Basis(Vector3.UP, -angles.y) * Basis(Vector3.RIGHT, -angles.x) * Basis(Vector3.BACK, -angles.z)


## Return the aim offset for the supplied arguments.
static func aim_offset(pivot: Vector3, target: Vector3, scale_factor: float) -> Transform3D:
	var delta := target - pivot * scale_factor
	var pitch := clampf(native_angle(atan2(delta.y, Vector2(delta.x, delta.z).length())), -0.75, 0.75)
	var yaw := clampf(-native_angle(atan2(delta.x, delta.z)), -1.0, 1.0)
	var axes := procedural_basis(Vector3(pitch, yaw, 0.0))
	return Transform3D(axes, pivot - axes * pivot)


## Return the native angle for the supplied arguments.
static func native_angle(angle: float) -> float:
	var word := int((angle + PI) * 65536.0 / TAU) & 65535
	return word * TAU / 65536.0 - PI
