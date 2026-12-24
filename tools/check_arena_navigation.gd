extends SceneTree
## Focused automatic bake/path tests without loading the campaign, frontend or game audio.

const Navigation := preload("res://scripts/arena/arena_navigation.gd")

var _failures := 0


func _initialize() -> void:
	call_deferred("_check")


func _check() -> void:
	var arena := Node3D.new()
	arena.name = "NavigationFixture"
	root.add_child(arena)
	arena.position = Vector3(100.0, 7.0, -50.0)
	arena.rotation.y = 0.3
	_box(arena, Vector3(0, -1, 0), Vector3(50, 2, 40))
	_box(arena, Vector3(0, 4, 0), Vector3(2, 8, 26))
	_reversed_floor(arena)
	# A render-only floor must not create a walkable connection.
	var visual := MeshInstance3D.new()
	var visual_mesh := BoxMesh.new()
	visual_mesh.size = Vector3(70, 2, 12)
	visual.mesh = visual_mesh
	visual.position = Vector3(30, -1, 0)
	arena.add_child(visual)
	# A moving wall must not permanently cut the baked static walking surface.
	var moving := AnimatableBody3D.new()
	moving.collision_layer = 1
	arena.add_child(moving)
	var moving_shape := CollisionShape3D.new()
	var moving_box := BoxShape3D.new()
	moving_box.size = Vector3(2, 10, 40)
	moving_shape.shape = moving_box
	moving_shape.position = Vector3(-8, 4, 0)
	moving.add_child(moving_shape)
	_hazard(arena)
	var navigation := Navigation.new()
	arena.add_child(navigation)
	navigation.build(arena)
	_expect(navigation.route(Vector3.ZERO, Vector3.ONE).is_empty(), "Queries must wait for map synchronization.")
	await _wait_for_navigation(navigation)
	_expect(navigation.ready_for_paths(), "Automatic bake did not produce a usable navigation map.")
	var start := arena.to_global(Vector3(-16, 0, 0))
	var end := arena.to_global(Vector3(16, 0, 0))
	var path := navigation.route(start, end)
	_expect(path.size() >= 4, "Wall route did not contain detour corners.")
	_expect(Navigation.path_length(path) > 40.0, "Route cut directly through the static wall.")
	_expect(not path.is_empty() and path[path.size() - 1].distance_to(end) < 1.0,
		"Transformed arena route does not end at its destination.")
	_expect(navigation.route(start, arena.to_global(Vector3(65, 0, 0))).is_empty(),
		"A partial route to a disconnected island was accepted.")
	_expect(not navigation.route(arena.to_global(Vector3(63, 0, 0)), arena.to_global(Vector3(67, 0, 0))).is_empty(),
		"Reversed-winding, backface-enabled collision floor was not walkable.")
	_expect(navigation.route(start, arena.to_global(Vector3(-16, 12, 0))).is_empty(),
		"A target on a missing upper floor was projected onto the ground.")
	var hazard_path := navigation.route(arena.to_global(Vector3(-21, 0, 9)), arena.to_global(Vector3(-11, 0, 9)))
	_expect(Navigation.path_length(hazard_path) > 11.0, "Damaging floor was not carved out of the walking mesh.")
	var cached := Navigation.new()
	arena.add_child(cached)
	cached.build(arena)
	await _wait_for_navigation(cached)
	_expect(cached.cache_hit, "Unchanged static geometry was not reused between rounds.")
	_expect(not cached.route(start, end).is_empty(), "Cached navmesh did not become queryable.")
	# Editing collision must invalidate the cache automatically.
	var wall: StaticBody3D = arena.get_child(1)
	wall.position.x += 2.0
	var edited := Navigation.new()
	arena.add_child(edited)
	edited.build(arena)
	await _wait_for_navigation(edited)
	_expect(not edited.cache_hit, "Changed collision incorrectly reused the previous navigation mesh.")
	# Leaving a round while the worker is baking must not call into a freed region/map.
	var cancelled_root := Node3D.new()
	root.add_child(cancelled_root)
	_box(cancelled_root, Vector3(0, -1, 0), Vector3(200, 2, 200))
	var cancelled := Navigation.new()
	cancelled_root.add_child(cancelled)
	cancelled.build(cancelled_root)
	var pending_mesh: NavigationMesh = cancelled._mesh
	cancelled_root.free()
	var deadline := Time.get_ticks_msec() + 20000
	while NavigationServer3D.is_baking_navigation_mesh(pending_mesh) and Time.get_ticks_msec() < deadline:
		await physics_frame
	_expect(not NavigationServer3D.is_baking_navigation_mesh(pending_mesh), "Cancelled-round bake did not finish safely.")
	arena.queue_free()
	for frame in 3:
		await physics_frame
	if _failures == 0:
		print("PASS: automatic bake, transforms, wall detour, backface/disconnected floors, hazards, cache/invalidation and in-flight cleanup.")
	quit(0 if _failures == 0 else 1)


func _wait_for_navigation(navigation: Navigation) -> void:
	var deadline := Time.get_ticks_msec() + 20000
	while not navigation.ready_for_paths() and not navigation.failed and Time.get_ticks_msec() < deadline:
		await physics_frame


func _box(parent: Node3D, at: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 9
	body.position = at
	parent.add_child(body)
	var collider := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	collider.shape = shape
	body.add_child(collider)
	return body


func _hazard(parent: Node3D) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 9
	body.set_meta(&"prototype_face_flags", PackedInt32Array([0x250, 0x250]))
	parent.add_child(body)
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(PackedVector3Array([
		Vector3(-18, 0.01, 6), Vector3(-14, 0.01, 12), Vector3(-14, 0.01, 6),
		Vector3(-18, 0.01, 6), Vector3(-18, 0.01, 12), Vector3(-14, 0.01, 12)]))
	var collider := CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)


func _reversed_floor(parent: Node3D) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 9
	parent.add_child(body)
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(PackedVector3Array([
		Vector3(59, 0, -6), Vector3(71, 0, -6), Vector3(71, 0, 6),
		Vector3(59, 0, -6), Vector3(71, 0, 6), Vector3(59, 0, 6)]))
	var collider := CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error(message)
