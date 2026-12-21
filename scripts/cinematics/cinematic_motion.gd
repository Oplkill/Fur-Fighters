extends RefCounted
## Source-space helpers. Godot Camera3D conversion belongs to presentation.

## Return the vector for the supplied arguments.
static func vector(values: Array) -> Vector3:
	return Vector3(values[0], values[1], values[2])


## Decode the authored matrix into a Godot transform.
static func matrix(values: Array) -> Transform3D:
	return Transform3D(
		Vector3(values[0], values[1], values[2]),
		Vector3(values[4], values[5], values[6]),
		Vector3(values[8], values[9], values[10]),
		Vector3(values[12], values[13], values[14])
	)


## Return the approximate distance for the supplied arguments.
static func approximate_distance(delta: Vector3) -> float:
	var values := [absf(delta.x), absf(delta.y), absf(delta.z)]
	values.sort()
	return (values[0] + values[1]) * 0.5 + values[2]


## Return the facing using the actor’s current pose.
static func facing(forward: Vector3, up: Vector3, previous: Basis) -> Basis:
	if forward.is_zero_approx():
		return previous
	var z := forward.normalized()
	var x := up.cross(z).normalized()
	if x.is_zero_approx():
		return previous
	return Basis(x, z.cross(x), z)


# proceduralEuler composes negative Y, negative X, then negative Z rotations.
static func rotation(angles: Vector3) -> Basis:
	return Basis(Vector3.UP, -angles.y) * Basis(Vector3.RIGHT, -angles.x) * Basis(Vector3.BACK, -angles.z)


# 0053E308 intersects columns of R-I and encodes a signed full-circle u16.
static func turn_delta(from: Basis, to: Basis) -> Vector4:
	var source := facing(from.z, from.y, from)
	var target := facing(to.z, to.y, to)
	var relative := target * source.transposed()
	var offsets: Array[Vector3] = [relative.x - Vector3.RIGHT, relative.y - Vector3.UP, relative.z - Vector3.BACK]
	var lengths: Array[float] = [offsets[0].length_squared(), offsets[1].length_squared(), offsets[2].length_squared()]
	var least := 0
	if lengths[1] < lengths[least]:
		least = 1
	if lengths[2] < lengths[least]:
		least = 2
	var a := 1 if least == 0 else 0
	var b := 1 if least == 2 else 2
	var cross := offsets[a].cross(offsets[b])
	var axis := cross.normalized()
	if not axis.is_finite() or not axis.is_normalized():
		return Vector4(0.0, 1.0, 0.0, 0.0)
	var component := 0
	if absf(axis.y) < absf(axis[component]):
		component = 1
	if absf(axis.z) < absf(axis[component]):
		component = 2
	var perpendicular := Vector3.ZERO
	match component:
		0:
			perpendicular = Vector3(0.0, -axis.z, axis.y)
		1:
			perpendicular = Vector3(axis.z, 0.0, -axis.x)
		2:
			perpendicular = Vector3(-axis.y, axis.x, 0.0)
	var tangent := perpendicular.cross(axis)
	var column: Vector3 = relative[component]
	var angle := atan2(column.dot(perpendicular), column.dot(tangent)) - atan2(perpendicular[component], tangent[component])
	var source_pi := 3.1415927410125732
	var source_tau := 2.0 * source_pi
	var code := int((angle + source_pi) * 65536.0 / source_tau) & 0xffff
	var quantized := code * source_tau / 65536.0 - source_pi
	return Vector4(axis.x, axis.y, axis.z, quantized)


## Return the turn for the supplied arguments.
static func turn(basis: Basis, target: Basis, rate: float) -> Basis:
	var delta := turn_delta(basis, target)
	var angle := clampf(delta.w, -rate, rate)
	if is_zero_approx(angle):
		return basis
	var rotated := Basis(Vector3(delta.x, delta.y, delta.z), angle) * basis
	return facing(rotated.z, rotated.y, basis)


## Read a value from the indicated position in the sampled data.
static func sample(points: PackedVector3Array, cursor: float) -> Vector3:
	var base := int(floorf(cursor))
	var index := posmod(base, points.size())
	return points[index].lerp(points[(index + 1) % points.size()], cursor - base)


## Advance the cinematic motion through the current update.
static func advance(points: PackedVector3Array, cursor: float, distance: float) -> float:
	var index := posmod(int(floorf(cursor)), points.size())
	var fraction := cursor - floorf(cursor)
	var forward := distance > 0.0
	var remaining := absf(distance)
	for _edge in range(points.size() * 4 + 1):
		if remaining <= 0.0:
			return fposmod(index + fraction, float(points.size()))
		var length := points[index].distance_to(points[(index + 1) % points.size()])
		var available := (1.0 - fraction if forward else fraction) * length
		if remaining <= available:
			fraction += remaining / length * (1.0 if forward else -1.0)
			return fposmod(index + fraction, float(points.size()))
		remaining -= available
		index = posmod(index + (1 if forward else -1), points.size())
		fraction = 0.0 if forward else 1.0
	return NAN


## Find the nearest eligible candidate to the supplied reference position.
static func nearest(points: PackedVector3Array, location: Vector3, closed := true) -> float:
	var best := INF
	var cursor := 0.0
	var edges := points.size() if closed else points.size() - 1
	for i in range(edges):
		var edge := points[(i + 1) % points.size()] - points[i]
		var length := edge.length()
		if length == 0.0:
			continue
		var direction := edge / length
		var along := clampf((location - points[i]).dot(direction), 0.0, maxf(0.0, length - 0.0000001))
		var distance := location.distance_to(points[i] + direction * along)
		if distance <= best:
			best = distance
			cursor = i + along / length
	for i: int in [0, points.size() - 1]:
		var distance := approximate_distance(location - points[i])
		if distance <= best:
			best = distance
			cursor = i
	return fposmod(cursor, float(points.size()))


## Test the crossed volume condition for the supplied state.
static func crossed_volume(from: Vector3, to: Vector3, parameters: PackedInt32Array) -> bool:
	var low := 0.0
	var high := 1.0
	var delta := to - from
	for i in range(3):
		var minimum := -parameters[0] / 128.0 if i == 0 else 0.0
		var maximum := 0.0 if i == 0 else parameters[i] / 128.0
		if delta[i] == 0.0:
			if from[i] < minimum or from[i] > maximum:
				return false
			continue
		var a := (minimum - from[i]) / delta[i]
		var b := (maximum - from[i]) / delta[i]
		low = maxf(low, minf(a, b))
		high = minf(high, maxf(a, b))
		if low > high:
			return false
	return true
