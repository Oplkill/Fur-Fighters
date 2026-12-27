extends RefCounted
## Move source query faces with edited geometry, preserving their collider and face order.

const COLLIDER_ROOTS: Array[NodePath] = [
	^"Collision", ^"ProjectileSurfaces", ^"EnemySurfaces", ^"WaterContactSurfaces",
	^"RainSurfaces", ^"ButterflySurfaces",
]
const VERTEX_GRID := 0.005
const SEARCH_GAP := 0.18
const MATCH_GAP := 0.12
const MIN_NORMAL_ALIGNMENT := 0.94
const AMBIGUITY_GAP := 0.008


## Surface triangle record owned by the geometry piece colliders.
class SurfaceTriangle:
	var owner: StringName
	var vertices: PackedVector3Array
	var normal: Vector3
	var bounds: AABB

	## Initialize the geometry piece colliders from the supplied piece, the supplied a, and the
	## supplied b.
	func _init(piece: StringName, a: Vector3, b: Vector3, c: Vector3) -> void:
		owner = piece
		vertices = PackedVector3Array([a, b, c])
		normal = (b - a).cross(c - a).normalized()
		bounds = AABB(a, Vector3.ZERO).expand(b).expand(c)

	## Return the distance squared for the supplied arguments.
	func distance_squared(point: Vector3) -> float:
		var a := vertices[0]
		var b := vertices[1]
		var c := vertices[2]
		var height := (point - a).dot(normal)
		var projected := point - normal * height
		if (b - a).cross(projected - a).dot(normal) >= 0.0 \
				and (c - b).cross(projected - b).dot(normal) >= 0.0 \
				and (a - c).cross(projected - c).dot(normal) >= 0.0:
			return height * height
		return minf(
			point.distance_squared_to(Geometry3D.get_closest_point_to_segment(point, a, b)),
			minf(point.distance_squared_to(Geometry3D.get_closest_point_to_segment(point, b, c)),
				point.distance_squared_to(Geometry3D.get_closest_point_to_segment(point, c, a))))


## Section surfaces record owned by the geometry piece colliders.
class SectionSurfaces:
	var exact: Dictionary = {}
	var nearby: Array[SurfaceTriangle] = []

	## Perform the add step for the geometry piece colliders.
	func add(triangle: SurfaceTriangle) -> void:
		var points := triangle.vertices
		var key := _triangle_key(points[0], points[1], points[2])
		if not exact.has(key):
			exact[key] = triangle.owner
		elif exact[key] != triangle.owner:
			exact[key] = &""
		nearby.append(triangle)

	## Return the owner of for the supplied arguments.
	func owner_of(a: Vector3, b: Vector3, c: Vector3) -> StringName:
		var key := _triangle_key(a, b, c)
		if exact.has(key):
			return exact[key]
		# Source collision can simplify a rendered surface into fewer faces.
		# Require coverage at the centre and near every corner by one piece.
		var center := (a + b + c) / 3.0
		var samples := [center, a.lerp(center, 0.08), b.lerp(center, 0.08), c.lerp(center, 0.08)]
		var normal := (b - a).cross(c - a).normalized()
		var region := AABB(a, Vector3.ZERO).expand(b).expand(c).grow(SEARCH_GAP)
		var candidates: Dictionary[StringName, Vector4] = {}
		for triangle in nearby:
			if not region.intersects(triangle.bounds) or absf(normal.dot(triangle.normal)) < MIN_NORMAL_ALIGNMENT:
				continue
			var distances: Vector4 = candidates.get(triangle.owner, Vector4(INF, INF, INF, INF))
			for index in samples.size():
				distances[index] = minf(distances[index], triangle.distance_squared(samples[index]))
			candidates[triangle.owner] = distances
		var owner := &""
		var closest := INF
		var runner_up := INF
		for piece in candidates:
			var distances := candidates[piece]
			var gap := sqrt(maxf(maxf(distances.x, distances.y), maxf(distances.z, distances.w)))
			if gap > MATCH_GAP:
				continue
			if gap < closest:
				runner_up = closest
				closest = gap
				owner = piece
			else:
				runner_up = minf(runner_up, gap)
		return owner if runner_up - closest > AMBIGUITY_GAP else &""

	## Return the triangle key for the supplied arguments.
	func _triangle_key(a: Vector3, b: Vector3, c: Vector3) -> Array[Vector3i]:
		var vertices: Array[Vector3i] = [_vertex_key(a), _vertex_key(b), _vertex_key(c)]
		vertices.sort()
		return vertices

	## Return the vertex key for the supplied arguments.
	func _vertex_key(point: Vector3) -> Vector3i:
		return Vector3i(roundi(point.x / VERTEX_GRID), roundi(point.y / VERTEX_GRID), roundi(point.z / VERTEX_GRID))


## Apply the level scene for the geometry piece colliders.
static func apply(level: Node3D, pieces: Array[MeshInstance3D],
		changes: Dictionary[StringName, Transform3D], hidden: Array[StringName] = []) -> void:
	if changes.is_empty() and hidden.is_empty():
		return
	var sections: Dictionary[String, SectionSurfaces] = {}
	for piece in pieces:
		if changes.has(piece.name) or piece.name in hidden:
			var sources: PackedStringArray = piece.get_meta(&"source_sections", PackedStringArray())
			for source in sources:
				if not sections.has(source):
					sections[source] = SectionSurfaces.new()
	if sections.is_empty():
		return

	var level_from_world := level.global_transform.affine_inverse()
	_index_surfaces(level, level_from_world, pieces, sections)
	for root_path in COLLIDER_ROOTS:
		var root := level.get_node_or_null(root_path)
		if root == null:
			continue
		for node in root.find_children("*", "StaticBody3D", true, false):
			var body := node as StaticBody3D
			if body is AnimatableBody3D:
				continue
			var section := _section_id(String(body.name))
			if not sections.has(section):
				continue
			var collider := body.get_node_or_null(^"Shape") as CollisionShape3D
			if collider == null and body.get_child_count() == 1:
				collider = body.get_child(0) as CollisionShape3D
			if collider != null and collider.shape is ConcavePolygonShape3D:
				_update_shape(body, collider, sections[section], level_from_world, changes, hidden)


## Return the section ID for the supplied arguments.
static func _section_id(body_name: String) -> String:
	var at := body_name.find("_static_")
	if at == -1 or body_name.length() < at + 12:
		return ""
	var source := body_name.substr(at + 1, 11)
	return source if source.substr(7).is_valid_int() else ""


## Perform the index surfaces step for the geometry piece colliders.
static func _index_surfaces(level: Node3D, level_from_world: Transform3D,
		pieces: Array[MeshInstance3D], sections: Dictionary[String, SectionSurfaces]) -> void:
	var bounds: Dictionary[String, AABB] = {}
	for section in sections:
		var source := level.get_node_or_null(NodePath("Geometry/" + section)) as MeshInstance3D
		if source != null and source.mesh != null:
			var level_from_source := level_from_world * source.global_transform
			bounds[section] = (level_from_source * source.get_aabb()).grow(SEARCH_GAP)

	for piece in pieces:
		var sources: PackedStringArray = piece.get_meta(&"source_sections", PackedStringArray())
		var relevant: Array[String] = []
		for source in sources:
			if sections.has(source):
				relevant.append(source)
		if relevant.is_empty() or piece.mesh == null:
			continue
		var baseline: Transform3D = piece.get_meta(&"base_transform", piece.transform)
		var local := piece.mesh.get_faces()
		for index in range(0, local.size(), 3):
			var face := SurfaceTriangle.new(piece.name,
				baseline * local[index], baseline * local[index + 1], baseline * local[index + 2])
			if face.normal.is_zero_approx():
				continue
			for source in relevant:
				if not bounds.has(source) or bounds[source].intersects(face.bounds):
					sections[source].add(face)


## Update the shape. Update disabled and shape.
static func _update_shape(body: StaticBody3D, collider: CollisionShape3D, surfaces: SectionSurfaces,
		level_from_world: Transform3D, changes: Dictionary[StringName, Transform3D],
		hidden: Array[StringName]) -> void:
	var original := collider.shape as ConcavePolygonShape3D
	var faces := original.get_faces()
	var flags: PackedInt32Array = body.get_meta(&"prototype_face_flags", PackedInt32Array())
	var level_from_shape := level_from_world * collider.global_transform
	if is_zero_approx(level_from_shape.basis.determinant()):
		return
	var shape_from_level := level_from_shape.affine_inverse()
	var hidden_faces := PackedByteArray()
	@warning_ignore("integer_division") # One flag per triangle (three vertices).
	hidden_faces.resize(faces.size() / 3)
	var local_changes: Dictionary[StringName, Transform3D] = {}
	var moved := false
	var removed := false
	for index in range(0, faces.size(), 3):
		var owner := surfaces.owner_of(level_from_shape * faces[index],
			level_from_shape * faces[index + 1], level_from_shape * faces[index + 2])
		if owner in hidden:
			@warning_ignore("integer_division") # Triangle index, not a fractional vertex.
			hidden_faces[index / 3] = 1
			removed = true
		elif changes.has(owner):
			if not local_changes.has(owner):
				local_changes[owner] = shape_from_level * changes[owner] * level_from_shape
			var delta := local_changes[owner]
			var a := delta * faces[index]
			var b := delta * faces[index + 1]
			var c := delta * faces[index + 2]
			faces[index] = a
			# Keep the original facing after a reflected editor transform.
			var reflected := delta.basis.determinant() < 0.0
			faces[index + 1] = c if reflected else b
			faces[index + 2] = b if reflected else c
			moved = true
	if removed:
		var kept := PackedVector3Array()
		var kept_flags := PackedInt32Array()
		for index in hidden_faces.size():
			if hidden_faces[index]:
				continue
			kept.append_array(faces.slice(index * 3, index * 3 + 3))
			if index < flags.size():
				kept_flags.append(flags[index])
		faces = kept
		if body.has_meta(&"prototype_face_flags"):
			body.set_meta(&"prototype_face_flags", kept_flags)
	if not moved and not removed:
		return
	if faces.is_empty():
		collider.disabled = true
		return
	var updated := original.duplicate() as ConcavePolygonShape3D
	updated.set_faces(faces)
	collider.shape = updated
