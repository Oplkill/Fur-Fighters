extends RefCounted
## Preserve the source single-sphere contact solver against editable 0x2000 shapes.

const CELL := 16.0
const RADIUS := 0.75
const RADIUS_SQUARED := RADIUS * RADIUS
const CENTER := Vector3(0.0, 1.25, 0.0)
const LAYER := 1024

## Mesh source record owned by the Mai collision.
class MeshSource:
	var body: CollisionObject3D
	var shape: CollisionShape3D
	var faces: PackedVector3Array
	var buckets: Dictionary[Vector2i, PackedInt32Array] = {}

## Contact result record owned by the Mai collision.
class ContactResult:
	var position: Vector3
	var vertical_speed: float
	var grounded: bool

var _geometry: Array[MeshSource] = []


## Connect the Mai collision to the supplied nodes.
func configure(nodes: Array[Node]) -> bool:
	for node in nodes:
		var body := node as CollisionObject3D
		if body == null or not (body.collision_layer & LAYER):
			continue
		for child in body.get_children():
			var collider := child as CollisionShape3D
			if collider == null or not collider.shape is ConcavePolygonShape3D:
				continue
			var mesh := MeshSource.new()
			mesh.body = body
			mesh.shape = collider
			mesh.faces = (collider.shape as ConcavePolygonShape3D).get_faces()
			for start in range(0, mesh.faces.size(), 3):
				var a := mesh.faces[start]
				var b := mesh.faces[start + 1]
				var c := mesh.faces[start + 2]
				var lower := _cell(a.min(b).min(c) - Vector3.ONE * RADIUS)
				var upper := _cell(a.max(b).max(c) + Vector3.ONE * RADIUS)
				for x in range(lower.x, upper.x + 1):
					for z in range(lower.y, upper.y + 1):
						var key := Vector2i(x, z)
						var entries: PackedInt32Array = mesh.buckets.get(key, PackedInt32Array())
						entries.append(start)
						mesh.buckets[key] = entries
			_geometry.append(mesh)
	return not _geometry.is_empty()


## Return the move for the supplied arguments.
func move(origin: Vector3, displacement: Vector3, vertical_speed: float) -> ContactResult:
	var position := origin
	var grounded := false
	var steps := maxi(1, ceili(displacement.length() / 0.4))
	var step := displacement / steps
	for substep in steps:
		position += step
		for pass_index in range(3):
			var old_position := position
			for mesh in _geometry:
				if not (mesh.body.collision_layer & LAYER):
					continue
				var pose := mesh.shape.global_transform
				var center := pose.affine_inverse() * (position + CENTER)
				var bucket := _cell(center)
				if not mesh.buckets.has(bucket):
					continue
				for start in mesh.buckets[bucket]:
					var a := mesh.faces[start]
					var b := mesh.faces[start + 1]
					var c := mesh.faces[start + 2]
					if center.distance_squared_to(center.clamp(a.min(b).min(c), a.max(b).max(c))) >= RADIUS_SQUARED:
						continue
					var delta := center - _closest(center, a, b, c)
					var distance := delta.length()
					if distance >= RADIUS or distance < 0.000001:
						continue
					var normal := pose.basis * (delta / distance)
					var correction := normal * (RADIUS - distance + 0.001)
					position += correction
					center += (delta / distance) * (RADIUS - distance + 0.001)
					grounded = grounded or (normal.y > 0.6 and vertical_speed <= 0.0)
					if (normal.y > 0.6 and vertical_speed <= 0.0) or (normal.y < -0.6 and vertical_speed > 0.0):
						vertical_speed = 0.0
			if old_position == position:
				break
	var result := ContactResult.new()
	result.position = position
	result.vertical_speed = vertical_speed
	result.grounded = grounded
	return result


## Return [code]{}[/code] when [code]nearest >= limit[/code].
func wall_ray(origin: Vector3, direction: Vector3, limit: float) -> Dictionary:
	var nearest := limit
	var hit_normal := Vector3.ZERO
	for mesh in _geometry:
		if not (mesh.body.collision_layer & LAYER):
			continue
		var pose := mesh.shape.global_transform
		var local := pose.affine_inverse()
		var start := local * origin
		var end := local * (origin + direction * limit)
		var ray := local.basis * direction
		var lower := _cell(start.min(end))
		var upper := _cell(start.max(end))
		var visited: Dictionary[int, bool] = {}
		for x in range(lower.x, upper.x + 1):
			for z in range(lower.y, upper.y + 1):
				var bin := Vector2i(x, z)
				if not mesh.buckets.has(bin):
					continue
				for offset in mesh.buckets[bin]:
					if visited.has(offset):
						continue
					visited[offset] = true
					var a := mesh.faces[offset]
					var along := _ray_distance(start, ray, a, mesh.faces[offset + 1], mesh.faces[offset + 2])
					if along >= 0.0 and along < nearest:
						nearest = along
						hit_normal = pose.basis * (mesh.faces[offset + 1] - a).cross(mesh.faces[offset + 2] - a).normalized()
	if nearest >= limit:
		return {}
	if hit_normal.dot(direction) > 0.0:
		hit_normal = -hit_normal
	return {"distance": nearest, "normal": hit_normal}


## Return the ray distance for the supplied arguments.
func _ray_distance(start: Vector3, ray: Vector3, a: Vector3, b: Vector3, c: Vector3) -> float:
	var ab := b - a
	var ac := c - a
	var cross_ac := ray.cross(ac)
	var determinant := ab.dot(cross_ac)
	if absf(determinant) < 0.0000001:
		return -1.0
	var inverse := 1.0 / determinant
	var away := start - a
	var u := away.dot(cross_ac) * inverse
	if u < 0.0 or u > 1.0:
		return -1.0
	var crossed := away.cross(ab)
	var v := ray.dot(crossed) * inverse
	if v < 0.0 or u + v > 1.0:
		return -1.0
	return ac.dot(crossed) * inverse


## Return the result of [code]Vector2i(floori(position.x / CELL), floori(position.z / CELL))[/code].
func _cell(position: Vector3) -> Vector2i:
	return Vector2i(floori(position.x / CELL), floori(position.z / CELL))


## Return the closest for the supplied arguments.
func _closest(point: Vector3, a: Vector3, b: Vector3, c: Vector3) -> Vector3:
	var ab := b - a
	var ac := c - a
	var ap := point - a
	var d1 := ab.dot(ap)
	var d2 := ac.dot(ap)
	if d1 <= 0.0 and d2 <= 0.0:
		return a
	var bp := point - b
	var d3 := ab.dot(bp)
	var d4 := ac.dot(bp)
	if d3 >= 0.0 and d4 <= d3:
		return b
	var vc := d1 * d4 - d3 * d2
	if vc <= 0.0 and d1 >= 0.0 and d3 <= 0.0:
		return a + ab * (d1 / (d1 - d3))
	var cp := point - c
	var d5 := ab.dot(cp)
	var d6 := ac.dot(cp)
	if d6 >= 0.0 and d5 <= d6:
		return c
	var vb := d5 * d2 - d1 * d6
	if vb <= 0.0 and d2 >= 0.0 and d6 <= 0.0:
		return a + ac * (d2 / (d2 - d6))
	var va := d3 * d6 - d5 * d4
	if va <= 0.0 and d4 >= d3 and d5 >= d6:
		var edge_ratio := (d4 - d3) / ((d4 - d3) + (d5 - d6))
		return b + (c - b) * edge_ratio
	var denominator := va + vb + vc
	if absf(denominator) < 0.0000000001:
		return a
	return a + ab * (vb / denominator) + ac * (vc / denominator)
