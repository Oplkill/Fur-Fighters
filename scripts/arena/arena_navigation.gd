extends NavigationRegion3D
## Lazily baked, host-only walking navigation. Never reads render meshes or campaign scenes.

const CELL_SIZE := 0.25
const CELL_HEIGHT := 0.2
const AGENT_RADIUS := 1.25
const AGENT_HEIGHT := 2.6
const MAX_SNAP_DISTANCE := 2.5
const CACHE_VERSION := "arena-walk-v2"
const CACHE_LIMIT := 16

static var _cache: Dictionary[String, NavigationMesh] = {}

var baking := false
var failed := false
var cache_hit := false
var _map := RID()
var _source: NavigationMeshSourceGeometryData3D
var _mesh: NavigationMesh
var _cache_key := ""
var _started := 0
var _install_iteration := 0
var _synchronized := false
var _roam_points := PackedVector3Array()
var _query := NavigationPathQueryParameters3D.new()
var _result := NavigationPathQueryResult3D.new()


## Snapshot only static movement colliders. Moving machinery must retain its live physics.
func build(arena: Node3D) -> void:
	if _map.is_valid():
		return
	_map = NavigationServer3D.map_create()
	NavigationServer3D.map_set_cell_size(_map, CELL_SIZE)
	NavigationServer3D.map_set_cell_height(_map, CELL_HEIGHT)
	NavigationServer3D.map_set_use_edge_connections(_map, false)
	NavigationServer3D.map_set_active(_map, true)
	set_navigation_map(_map)
	_query.map = _map
	_query.metadata_flags = 0
	# Large imported arenas exceed the engine convenience API's default 4096-polygon limit.
	_query.path_search_max_polygons = 0
	use_edge_connections = false
	_mesh = NavigationMesh.new()
	_mesh.cell_size = CELL_SIZE
	_mesh.cell_height = CELL_HEIGHT
	_mesh.agent_radius = AGENT_RADIUS
	_mesh.agent_height = AGENT_HEIGHT
	_mesh.agent_max_climb = 1.0
	_mesh.agent_max_slope = 45.0
	_mesh.region_min_size = 2.0
	_mesh.region_merge_size = 8.0
	_mesh.filter_baking_aabb = AABB()
	_mesh.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	_mesh.geometry_collision_mask = 1
	_mesh.geometry_source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_GROUPS_EXPLICIT
	var group := StringName("_arena_navigation_%d" % get_instance_id())
	_mesh.geometry_source_group_name = group
	var bodies: Array[Node] = []
	_collect_static(arena, bodies)
	for body in bodies:
		body.add_to_group(group)
	_source = NavigationMeshSourceGeometryData3D.new()
	# Parsing is synchronous and main-thread-only; the expensive Recast bake is asynchronous.
	NavigationServer3D.parse_source_geometry_data(_mesh, _source, arena)
	for body in bodies:
		body.remove_from_group(group)
	var inverse := arena.global_transform.affine_inverse()
	_add_backfaces(bodies, inverse)
	_add_hazards(bodies, inverse)
	if not _source.has_data():
		failed = true
		push_warning("Arena bots: no static walking geometry in %s." % arena.name)
		return
	var fingerprint := HashingContext.new()
	fingerprint.start(HashingContext.HASH_SHA256)
	fingerprint.update(var_to_bytes([
		_source.get_vertices(), _source.get_indices(), _source.get_projected_obstructions()
	]))
	_cache_key = CACHE_VERSION + fingerprint.finish().hex_encode()
	_started = Time.get_ticks_msec()
	if _cache.has(_cache_key):
		cache_hit = true
		_mesh = _cache[_cache_key]
		_install()
	else:
		baking = true
		if OS.has_feature("web") and not OS.has_feature("threads"):
			NavigationServer3D.bake_from_source_geometry_data(_mesh, _source, _baked)
		else:
			NavigationServer3D.bake_from_source_geometry_data_async(_mesh, _source, _baked)


## Exclude entire moving subtrees, including auxiliary colliders owned by mechanisms.
func _collect_static(node: Node, result: Array[Node]) -> void:
	if node is AnimatableBody3D or node is RigidBody3D or node is CharacterBody3D:
		return
	if node is StaticBody3D:
		result.append(node)
	for child in node.get_children():
		_collect_static(child, result)


## Imported movement trimeshes are two-sided. Recast otherwise drops reversed-winding floors
## which are perfectly walkable by the actual player's backface-enabled physics shape.
func _add_backfaces(bodies: Array[Node], inverse: Transform3D) -> void:
	for body: StaticBody3D in bodies:
		if not (body.collision_layer & 1):
			continue
		for child in body.get_children():
			var collider := child as CollisionShape3D
			if collider == null or collider.disabled or not collider.shape is ConcavePolygonShape3D:
				continue
			var shape := collider.shape as ConcavePolygonShape3D
			if not shape.backface_collision:
				continue
			var faces := shape.get_faces()
			for index in range(0, faces.size(), 3):
				var swap := faces[index + 1]
				faces[index + 1] = faces[index + 2]
				faces[index + 2] = swap
			_source.add_faces(faces, inverse * collider.global_transform)


## Damaging floor materials are obstacles, not tempting shortcuts across lava.
func _add_hazards(bodies: Array[Node], inverse: Transform3D) -> void:
	for body: StaticBody3D in bodies:
		var flags: PackedInt32Array = body.get_meta(&"prototype_face_flags", PackedInt32Array())
		if flags.is_empty() or not (body.collision_layer & 1):
			continue
		for child in body.get_children():
			var collider := child as CollisionShape3D
			if collider == null or collider.disabled or not collider.shape is ConcavePolygonShape3D:
				continue
			var faces := (collider.shape as ConcavePolygonShape3D).get_faces()
			var pose := inverse * collider.global_transform
			for index in mini(flags.size(), faces.size() / 3):
				var material := (flags[index] >> 4) & 15
				if material not in [5, 7]:
					continue
				var a := pose * faces[index * 3]
				var b := pose * faces[index * 3 + 1]
				var c := pose * faces[index * 3 + 2]
				if absf((b - a).cross(c - a).normalized().y) < 0.5:
					continue
				var low := minf(a.y, minf(b.y, c.y)) - CELL_HEIGHT
				var high := maxf(a.y, maxf(b.y, c.y)) + AGENT_HEIGHT
				_source.add_projected_obstruction(PackedVector3Array([a, b, c]), low, high - low, false)


func _baked() -> void:
	if not is_inside_tree():
		return
	baking = false
	if _mesh.get_polygon_count() == 0:
		failed = true
		push_warning("Arena bots: automatic walking navmesh is empty.")
		return
	if _cache.size() >= CACHE_LIMIT:
		_cache.erase(_cache.keys()[0])
	_cache[_cache_key] = _mesh
	_install()


func _install() -> void:
	_install_iteration = NavigationServer3D.map_get_iteration_id(_map)
	navigation_mesh = _mesh
	_source = null
	var vertices := _mesh.get_vertices()
	for index in _mesh.get_polygon_count():
		var polygon := _mesh.get_polygon(index)
		var center := Vector3.ZERO
		for vertex in polygon:
			center += vertices[vertex]
		_roam_points.append(to_global(center / polygon.size()))
	print("Arena bots: %d navigation polygons, %s in %d ms." % [
		_mesh.get_polygon_count(), "cached" if cache_hit else "baked", Time.get_ticks_msec() - _started])


## Wait for the NavigationServer sync before allowing any path queries.
func ready_for_paths() -> bool:
	if not is_inside_tree() or baking or failed or navigation_mesh == null or not _map.is_valid():
		return false
	if not _synchronized and NavigationServer3D.map_get_iteration_id(_map) > _install_iteration \
			and not _roam_points.is_empty():
		# A map iteration may contain the new region but not its asynchronously built polygons yet.
		_synchronized = NavigationServer3D.map_get_closest_point_owner(_map, _roam_points[0]) == get_rid()
	return _synchronized


func map_rid() -> RID:
	return _map


## Reject distant projections and partial paths: a different floor is not a reachable pickup.
func route(from: Vector3, destination: Vector3) -> PackedVector3Array:
	if not ready_for_paths() or not from.is_finite() or not destination.is_finite():
		return PackedVector3Array()
	var start := NavigationServer3D.map_get_closest_point(_map, from)
	var end := NavigationServer3D.map_get_closest_point(_map, destination)
	if from.distance_to(start) > 4.0 or destination.distance_to(end) > MAX_SNAP_DISTANCE:
		return PackedVector3Array()
	_query.start_position = start
	_query.target_position = end
	NavigationServer3D.query_path(_query, _result)
	var path := _result.get_path()
	if path.is_empty() or path[path.size() - 1].distance_to(end) > CELL_SIZE:
		return PackedVector3Array()
	return path


static func path_length(path: PackedVector3Array) -> float:
	var distance := 0.0
	for index in range(1, path.size()):
		distance += path[index - 1].distance_to(path[index])
	return distance


## Infected actors may deliberately approach the end of a partial walking path,
## then use real wall collision to climb. Ordinary path goals still reject it.
func wall_approach(from: Vector3, destination: Vector3) -> PackedVector3Array:
	if not ready_for_paths() or not from.is_finite() or not destination.is_finite():
		return PackedVector3Array()
	var start := NavigationServer3D.map_get_closest_point(_map, from)
	if from.distance_to(start) > 4.0:
		return PackedVector3Array()
	_query.start_position = start
	_query.target_position = NavigationServer3D.map_get_closest_point(_map, destination)
	NavigationServer3D.query_path(_query, _result)
	return _result.get_path()


## Deterministic per-bot sampling; points still need a connectivity check via route().
func roam_point(random: RandomNumberGenerator) -> Vector3:
	if _roam_points.is_empty():
		return Vector3.INF
	return _roam_points[random.randi_range(0, _roam_points.size() - 1)]


func _exit_tree() -> void:
	if _map.is_valid():
		set_navigation_map(RID())
		NavigationServer3D.free_rid(_map)
		_map = RID()
