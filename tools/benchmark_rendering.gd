extends SceneTree
## Measure the same live scenes in two Godot release packages.

const SESSION := preload("res://scenes/session.tscn")
const AudioShutdown := preload("res://scripts/audio_shutdown.gd")
const COMBAT_ROOT := Vector3(-122, 34, -203)
const WARMUP_MS := 6000
const MEASURE_US := 4000000

# These fixed viewpoints are near authored entries and AI path points with broad visibility.
const CASES := [
	{"key": &"newyk_l2", "combat": true},
	{"key": &"angkr_l1", "eye": Vector3(105.469, 17.689, 73.352), "direction": Vector3(0.692, -0.208, 0.692)},
	{"key": &"space_l1", "eye": Vector3(-163.450, 9.128, 139.159), "direction": Vector3(0.489, 0.208, -0.847)},
	{"key": &"final_l1", "eye": Vector3(-357.680, 156.858, 255.466), "direction": Vector3(0.253, -0.208, -0.945)},
	{"key": &"dam_l2"},
	{"key": &"final_bs"},
	{"key": &"final_d2", "arena": true, "eye": Vector3(75.083, 34.138, 366.254), "direction": Vector3(-0.489, 0.208, -0.847)},
]


## Start the benchmark rendering command.
func _initialize() -> void:
	call_deferred("_run")


## Advance the benchmark rendering through the current update.
func _run() -> void:
	var session := SESSION.instantiate()
	root.add_child(session)
	if not session._diagnostic or not is_instance_valid(session.player):
		push_error("Start the rendering benchmark with -- --no-mouse-capture --level newyk_l2.")
		AudioShutdown.quit(session, 2)
		return

	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	await process_frame
	print("BENCHMARK " + JSON.stringify({
		"screen": root.current_screen, "window": [root.position.x, root.position.y],
		"size": [root.size.x, root.size.y], "locale": TranslationServer.get_locale(),
		"mouse_mode": Input.mouse_mode, "vsync": DisplayServer.window_get_vsync_mode(),
		"gpu": RenderingServer.get_video_adapter_name(), "user_dir": OS.get_user_data_dir(),
	}))
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		AudioShutdown.quit(session, 2)
		return

	for scenario: Dictionary in CASES:
		var key: StringName = scenario.key
		if session.current_level.level_key != key and not session.load_level(key, false, false, scenario.get("arena", false)):
			push_error("Cannot load benchmark scene %s." % key)
			AudioShutdown.quit(session, 2)
			return
		var player: PortCampaignPlayer = session.player
		player.debug_invulnerable = true
		player.use_remote_controls()
		var camera: Camera3D = player.view
		var observer := _place_observer(player, scenario)
		if observer != null:
			camera = observer
		if scenario.get("combat", false) and not _place_combat(session.current_level, player):
			AudioShutdown.quit(session, 2)
			return
		print("WARMING ", key)
		var deadline := Time.get_ticks_msec() + WARMUP_MS
		while Time.get_ticks_msec() < deadline:
			await process_frame
			camera.make_current()
		var result := await _sample(camera)
		result["key"] = key
		result["synthetic_bears"] = 8 if scenario.get("combat", false) else 0
		var eye := camera.global_position
		result["eye"] = [eye.x, eye.y, eye.z]
		print("RESULT " + JSON.stringify(result))
		if observer != null:
			root.remove_child(observer)
			observer.queue_free()
	AudioShutdown.quit(session)


## Place observer. Return [code]null[/code] when [code]not scenario.has("eye")[/code].
func _place_observer(player: PortCampaignPlayer, scenario: Dictionary) -> Camera3D:
	if not scenario.has("eye"):
		return null
	var eye: Vector3 = scenario.eye
	var direction: Vector3 = scenario.direction
	var heading := Vector3(direction.x, 0.0, direction.z).normalized()
	player.enter(Transform3D(Basis.looking_at(heading), eye - 3.0 * Vector3.UP))
	var observer := Camera3D.new()
	observer.fov = 60.0
	observer.near = player.view.near
	observer.far = player.view.far
	root.add_child(observer)
	observer.look_at_from_position(eye, eye + direction)
	observer.make_current()
	return observer


## Place combat. Return [code]false[/code] when [code]enemy_group.get_child_count() < 8[/code].
func _place_combat(level: PortLevelEntry, player: PortCampaignPlayer) -> bool:
	var enemy_group := level.get_node("GameplayActors/Enemies")
	if enemy_group.get_child_count() < 8:
		return false
	player.place_authored_pose(Transform3D(Basis.IDENTITY, COMBAT_ROOT))
	player.view.reset_follow()
	for index in 8:
		var bear := enemy_group.get_child(index) as PortOrdinaryBear
		if bear == null:
			return false
		var angle := TAU * index / 8.0
		var radial := Vector3(cos(angle), 0.0, sin(angle))
		bear.global_transform = Transform3D(Basis.looking_at(-radial, Vector3.UP, true),
			COMBAT_ROOT + radial * 13.0 - Vector3.UP * 0.5)
		bear._active_target = true
		bear._set_state(PortOrdinaryBear.State.CHASE, int(bear._ai.walk), 5.0 + index)
	return true


## Read a value from the indicated position in the sampled data.
func _sample(camera: Camera3D) -> Dictionary:
	var durations := PackedFloat64Array()
	var draw_calls := PackedInt32Array()
	var start := Time.get_ticks_usec()
	var previous := start
	while previous - start < MEASURE_US:
		await process_frame
		var now := Time.get_ticks_usec()
		durations.append((now - previous) / 1000.0)
		draw_calls.append(int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)))
		previous = now
		camera.make_current()
	durations.sort()
	draw_calls.sort()
	var count := durations.size()
	return {
		"frames": count, "seconds": (previous - start) / 1000000.0,
		"fps": count * 1000000.0 / (previous - start),
		"p95_ms": durations[ceili(count * 0.95) - 1],
		"median_draw_calls": draw_calls[count >> 1],
	}
