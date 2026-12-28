extends SceneTree
## Addon-only format, five-floor traversal, safe parsing, actual arena integration.
const Catalog := preload("res://scripts/arena/arena_catalog.gd")
const Rules := preload("res://scripts/arena/match_rules.gd")
var _failures := 0

class MissingAddonClient extends PortArenaSession:
	func _send_hello() -> void:
		_join_request.rpc_id(1, PROTOCOL, _player_name, _character, _player_skin, _preferred_team, {})


func _initialize() -> void:
	call_deferred("_check")


func _check() -> void:
	Catalog.refresh()
	print("Addon scan errors: ", Catalog.errors)
	_expect(Catalog.available(&"addon_toy_factory"), "Toy Factory is missing/rejected.")
	if not Catalog.available(&"addon_toy_factory"):
		quit(1)
		return
	var host := PortArenaSession.new()
	root.add_child(host)
	var port := 46000 + OS.get_process_id() % 10000
	_expect(host.host(&"addon_toy_factory", port, "Factory check", 4, 0, 0, "127.0.0.1") == OK, "Cannot host addon.")
	_expect(host.request_start(), "Cannot start addon.")
	if host._map == null:
		quit(1)
		return
	host.local_player.set_physics_process(false)
	host._equipment.set_physics_process(false)
	_expect(host._map.spawns.size() == 20 and host._equipment._items.size() == 26, "Addon spawn/equipment counts differ.")
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.far = 1000
	camera.fov = 45
	camera.position = Vector3(125, 95, 125)
	camera.look_at(Vector3(0, 12, 0))
	camera.make_current()
	await _capture("factory-overview")
	camera.position = Vector3(25, 16.8, 0)
	camera.look_at(Vector3(53, 16, 0))
	await _capture("factory-interior")
	var navigation := host._map.ensure_bot_navigation()
	var deadline := Time.get_ticks_msec() + 30000
	while not navigation.ready_for_paths() and not navigation.failed and Time.get_ticks_msec() < deadline:
		await physics_frame
	_expect(navigation.ready_for_paths(), "Addon navigation did not synchronize.")
	var from := Vector3(50, 0.5, 0)
	for floor_index in 5:
		var destination := Vector3(46, floor_index * 7.0 + 0.5, 0)
		var path := navigation.route(from, destination)
		print("House floor ", floor_index + 1, ": ", path.size(), " points, ", navigation.path_length(path), " units")
		_expect(not path.is_empty(), "House floor %d is disconnected." % (floor_index + 1))
	_expect(not navigation.route(from, Vector3(30, 35.5, 14)).is_empty(), "House roof is unreachable.")
	_expect(not navigation.route(from, Vector3(-40, 14.5, 0)).is_empty(), "Factory roof/bridge is unreachable.")
	var outside_stairs := navigation.route(Vector3(-68, 0.5, -35), Vector3(-13, 14.5, -35))
	_expect(not outside_stairs.is_empty() and navigation.path_length(outside_stairs) < 100,
		"Factory's independent exterior staircase is disconnected.")
	for marker in host._map.spawns:
		var at: Vector3 = marker.global_position - Vector3.UP * 0.5
		_expect(not navigation.route(from, at).is_empty(), "A spawn is disconnected: %s" % at)
		var query := PhysicsShapeQueryParameters3D.new()
		var sphere := SphereShape3D.new()
		sphere.radius = 1.25
		query.shape = sphere
		query.transform.origin = at + Vector3.UP * 1.25
		query.collision_mask = 1
		_expect(host.get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty(),
			"A spawn intersects solid geometry: %s" % at)
	for item in host._equipment._items:
		_expect(not navigation.route(from, item.global_position).is_empty(),
			"A pickup is unreachable: %s" % item.global_position)
	_walk_stairs(host, navigation)
	host._connection_closed()
	host.queue_free()
	camera.queue_free()
	await _frames(8)
	await _network()
	await _modes()
	_validation()
	print("PASS: Toy Factory addon, twenty rooms/five floors, navigation, pickups and original-map coexistence." \
		if _failures == 0 else "FAIL: %d checks." % _failures)
	quit(0 if _failures == 0 else 1)


func _walk_stairs(host: PortArenaSession, navigation: Node) -> void:
	host.set_physics_process(false)
	var id := host.add_bot("Stair clearance", 2)
	var actor := host.actors[id]
	actor.set_physics_process(false)
	actor.enter(Transform3D(Basis.IDENTITY, Vector3(50, 1, 0)))
	var target := Vector3(46, 28.5, 0)
	var path: PackedVector3Array = navigation.route(actor.global_position, target)
	var point := 1
	for tick in 6000:
		while point < path.size() and actor.global_position.slide(Vector3.UP).distance_to(path[point].slide(Vector3.UP)) < 0.9 \
				and absf(actor.global_position.y - path[point].y) < 1.6:
			point += 1
		if point >= path.size():
			break
		var toward := (path[point] - actor.global_position).slide(Vector3.UP)
		actor.set_arena_input(Vector2(0, clampf(toward.length(), 0.25, 1.0)),
			atan2(-toward.x, -toward.z), 0.0, 0)
		actor._physics_process(1.0 / 60.0)
	print("Physical five-floor walk: ", actor.global_position, " waypoint ", point, "/", path.size())
	_expect(actor.global_position.y > 26.5 and actor.global_position.distance_to(target) < 4,
		"Largest hero body could not physically walk the internal staircase to floor five.")


func _network() -> void:
	var host := PortArenaSession.new()
	root.add_child(host)
	var view := SubViewport.new()
	view.own_world_3d = true
	view.size = Vector2i(320, 180)
	root.add_child(view)
	var client := PortArenaSession.new()
	view.add_child(client)
	var port := 47000 + OS.get_process_id() % 10000
	host.host(&"homew_dm", port, "Host", 4, 0, 0, "127.0.0.1")
	client.join("127.0.0.1", port, "Client", 0)
	await _until(func() -> bool: return client.roster.size() == 2, "Addon client did not join.")
	var remote := client._api.get_unique_id()
	host.select_map(&"addon_toy_factory")
	await _until(func() -> bool: return client._arena_key == &"addon_toy_factory", "Addon map selection not replicated.")
	_expect(host.roster[remote].get("map_ok", false), "Matching addon fingerprint was not accepted.")
	client.set_ready(true)
	await _until(func() -> bool: return host.roster[remote].ready, "Addon ready failed.")
	host.request_start()
	await _until(func() -> bool: return client.phase == PortArenaSession.Phase.PLAYING, "Addon round did not start remotely.")
	_expect(client._map.spawns.size() == host._map.spawns.size() and client._equipment._items.size() == 26,
		"Addon geometry/gameplay differs on the client.")
	var late_view := SubViewport.new()
	late_view.own_world_3d = true
	root.add_child(late_view)
	var late := PortArenaSession.new()
	late_view.add_child(late)
	late.join("127.0.0.1", port, "Late addon join", 1)
	await _until(func() -> bool: return late.phase == PortArenaSession.Phase.PLAYING,
		"Live addon bootstrap failed.")
	_expect(late._equipment != null and late._equipment._items.size() == 26,
		"Live addon join has no equipment.")
	late._connection_closed()
	late_view.queue_free()
	await _until(func() -> bool: return host.roster.size() == 2, "Late peer did not disconnect.")
	host.return_room_to_lobby()
	await _until(func() -> bool: return client.phase == PortArenaSession.Phase.LOBBY, "Addon did not return to lobby.")
	host.select_map(&"homew_dm")
	var bad_view := SubViewport.new()
	bad_view.own_world_3d = true
	root.add_child(bad_view)
	var missing := MissingAddonClient.new()
	bad_view.add_child(missing)
	missing.join("127.0.0.1", port, "No map", 1)
	await _until(func() -> bool: return host.roster.size() == 3, "Missing-addon peer cannot join an original arena.")
	var missing_id := missing._api.get_unique_id()
	host.select_map(&"addon_toy_factory")
	await _until(func() -> bool: return not host.roster[missing_id].get("map_ok", true), "Missing addon was not detected.")
	missing.set_ready(true)
	await _frames(4)
	_expect(not host.roster[missing_id].ready and not host.request_start(), "Missing addon can bypass readiness.")
	missing._connection_closed()
	bad_view.queue_free()
	await _until(func() -> bool: return host.roster.size() == 2, "Missing peer did not disconnect.")
	# A fresh join to an addon room is rejected before an avatar/world is created.
	var rejected_view := SubViewport.new()
	rejected_view.own_world_3d = true
	root.add_child(rejected_view)
	var rejected := MissingAddonClient.new()
	rejected_view.add_child(rejected)
	rejected.join("127.0.0.1", port, "Wrong pack", 1)
	await _until(func() -> bool: return rejected.map_error == &"addon_toy_factory", "Wrong addon join has no explicit error.")
	_expect(rejected.actors.is_empty(), "Rejected addon client created an avatar.")
	rejected._connection_closed()
	rejected_view.queue_free()
	host._connection_closed()
	client._connection_closed()
	host.queue_free()
	view.queue_free()
	await _frames(8)


func _modes() -> void:
	for index in Rules.Mode.size():
		var host := PortArenaSession.new()
		root.add_child(host)
		var port := 48000 + OS.get_process_id() % 10000
		_expect(host.host(&"addon_toy_factory", port, "Mode check", 4, 0, 0, "127.0.0.1",
			Rules.encode(index, 0)) == OK, "Cannot host addon mode.")
		host.add_bot("Mode partner", 0)
		_expect(host.request_start(), "Cannot start addon mode %d." % index)
		await _frames(4)
		_expect(host._map != null and host.objectives != null, "Missing addon mode world/objectives.")
		if index == Rules.Mode.CTF:
			_expect(host.objectives._bases[1].distance_to(Vector3(-58, 0.15, 0)) < 0.1
				and host.objectives._bases[2].distance_to(Vector3(50, 0.15, 0)) < 0.1,
				"CTF did not use authored addon bases.")
		host._connection_closed()
		host.queue_free()
		await _frames(8)
	print("All seven addon modes initialized.")


func _validation() -> void:
	var base := "/tmp/opencode/addon-validation-%d" % OS.get_process_id()
	DirAccess.make_dir_recursive_absolute(base)
	var contents := {}
	for file in ["level.json", "geometry.json", "gameplay.json"]:
		contents[file] = FileAccess.get_file_as_string("res://addons/levels/toy_factory/" + file)
		_write(base.path_join(file), contents[file])
	var original := Catalog._read_addon(base)
	_expect(not original.is_empty(), "External JSON addon failed to load.")
	_write(base.path_join("level.json"), contents["level.json"] + "\n")
	_expect(Catalog._read_addon(base).fingerprint != original.fingerprint, "Addon content changes do not affect fingerprint.")
	_write(base.path_join("level.json"), contents["level.json"])
	var geometry: Dictionary = JSON.parse_string(contents["geometry.json"])
	geometry.parts[0].kind = "res://arbitrary_script.gd"
	_write(base.path_join("geometry.json"), JSON.stringify(geometry))
	_expect(Catalog._read_addon(base).is_empty(), "Addon accepted an executable/custom node type.")
	geometry.parts[0].kind = "box"
	geometry.parts[0].size[0] = -1
	_write(base.path_join("geometry.json"), JSON.stringify(geometry))
	_expect(Catalog._read_addon(base).is_empty(), "Addon accepted negative collision dimensions.")
	for file in contents:
		DirAccess.remove_absolute(base.path_join(file))
	DirAccess.remove_absolute(base)


func _write(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)


func _until(predicate: Callable, message: String) -> void:
	for index in 240:
		if predicate.call():
			return
		await physics_frame
	_expect(false, message)


func _capture(name_id: String) -> void:
	if DisplayServer.get_name() == "headless" or "--capture-addon" not in OS.get_cmdline_user_args():
		return
	await _frames(4)
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("/tmp/opencode/" + name_id + ".png")


func _frames(count: int) -> void:
	for index in count:
		await physics_frame


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error(message)
