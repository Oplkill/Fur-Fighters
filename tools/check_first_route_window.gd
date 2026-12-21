extends SceneTree
## Uses the authored exit contact and production queue. The launcher admits the
## test only after confirming the test window is fully on the selected screen.

var _output: String
var _intro_finished := false
var _intro_skipped := false
var _fault := ""
var _shots := PackedStringArray()


## Run the focused first route window check.
func _initialize() -> void:
	call_deferred("_check")


## Update output, fresh start, and global position.
func _check() -> void:
	_output = OS.get_environment("PROTOTYPE_ROUTE_OUTPUT")
	if _output.is_empty() or DisplayServer.get_name() == "headless" \
			or "--no-mouse-capture" not in OS.get_cmdline_user_args():
		_fail("Use a left-monitor window, an isolated directory and --no-mouse-capture.")
		return
	var deadline := Time.get_ticks_msec() + 12000
	while not FileAccess.file_exists(_output.path_join("left-monitor-verified")):
		if Time.get_ticks_msec() > deadline:
			_fail("The launcher could not confirm window placement.")
			return
		await process_frame
	print("Left monitor confirmed. Opening HomeW_CS in a fresh profile.")
	var main := load("res://scenes/session.tscn") as PackedScene
	var session := main.instantiate()
	session.fresh_start = true
	root.add_child(session)
	var intro: Node
	deadline = Time.get_ticks_msec() + 18000
	while not is_instance_valid(intro):
		await process_frame
		intro = session.get("_cinematic") as Node
		if Time.get_ticks_msec() > deadline:
			_fail("Waiting for the queued intro: " + str(session.get("_message_key")))
			return
	if intro.get("section_level_id") != 8:
		_fail("Unexpected intro section.")
		return
	intro.connect(&"finished", _finished)
	intro.connect(&"skipped", _skipped)
	intro.connect(&"playback_fault", _playback_fault)
	intro.connect(&"shot_changed", _shot_changed)
	var initial_camera := intro.get("_camera") as Node
	if initial_camera != null:
		_shot_changed(StringName(initial_camera.get("source_id")))
	print("HomeW_CS opened from the queue. Waiting for its authored completion.")

	var last_tick := -1
	var peak_db := -100.0
	var intro_frame_written := false
	deadline = Time.get_ticks_msec() + 320000
	while not _intro_finished and not _intro_skipped and _fault.is_empty():
		await process_frame
		if not is_instance_valid(intro):
			break
		peak_db = maxf(peak_db, AudioServer.get_bus_peak_volume_left_db(0, 0))
		var tick: int = intro.get("_tick")
		if tick % 150 == 0 and tick != last_tick:
			last_tick = tick
			print("Intro tick %d, shots %d, master peak %.1f dBFS" % [tick, _shots.size(), peak_db])
		if tick > 80 and not intro_frame_written and not _shots.is_empty():
			intro_frame_written = true
			await _capture("homew_cs.png")
		if Time.get_ticks_msec() > deadline:
			_fail("Intro timed out at tick %d, shots %s, peak %.1f dBFS" % [tick, _shots, peak_db])
			return
	if not _intro_finished or _intro_skipped or not _fault.is_empty():
		_fail("Intro did not complete naturally: " + _fault)
		return
	if peak_db <= -60.0 or _shots.size() < 2:
		_fail("Intro completed without evidence of audio and camera changes.")
		return
	if AudioServer.get_bus_index(&"Cinematic") >= 0 and peak_db > 0.0:
		_fail("The cinematic mix exceeded the master clipping threshold.")
		return
	print("Authored intro completion received; %d camera changes, master peak %.1f dBFS." % [_shots.size(), peak_db])
	for _frame in 15:
		await process_frame
	var level := session.get("current_level") as Node3D
	var player := session.get("player") as CharacterBody3D
	if level == null or player == null or level.get("level_key") != &"homew_l1":
		_fail("Unexpected first playable scene after the opening.")
		return
	var portal: Node3D
	for candidate: Node3D in level.get("exits"):
		if candidate.get("source_id") == &"apos_0016":
			portal = candidate
			break
	if portal == null or portal.get("destination") != &"homew_hb":
		_fail("The authored APOS 16 exit is unavailable.")
		return
	for _frame in 12:
		await physics_frame
	player.global_position = portal.to_global(Vector3(0, 0, 1.5)) - Vector3.UP * 0.5
	print("Entered authored exit volume APOS 16 in homew_l1.")

	deadline = Time.get_ticks_msec() + 18000
	while session.get("current_level") == level:
		await process_frame
		if is_instance_valid(session.get("_cinematic")) or Time.get_ticks_msec() > deadline:
			_fail("Village did not load directly after the Undermill results.")
			return
	var arrival := session.get("current_level") as Node3D
	var save := ConfigFile.new()
	if arrival == null or arrival.get("level_key") != &"homew_hb" or save.load("user://campaign.cfg") != OK \
			or save.get_value("campaign", "level", "") != "homew_hb" \
			or not save.get_value("campaign", "pending", []).is_empty():
		_fail("The expected arrival and persisted queue state did not match.")
		return
	await _capture("homew_hb.png")
	print("PASS: homew_cs (natural) -> homew_l1 -> homew_hb; arrival saved and queue empty.")
	quit(0)


## Perform the finished step for the check first route window.
func _finished() -> void:
	_intro_finished = true


## Perform the skipped step for the check first route window.
func _skipped() -> void:
	_intro_skipped = true


## Perform the playback fault step for the check first route window.
func _playback_fault(detail: String) -> void:
	_fault = detail


## Perform the shot changed step for the check first route window.
func _shot_changed(source_id: StringName) -> void:
	_shots.append(String(source_id))
	print("Camera selected: ", source_id)


## Perform the capture step for the check first route window.
func _capture(filename: String) -> void:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image != null and not image.is_empty():
		var result := image.save_png(_output.path_join(filename))
		if result != OK:
			push_warning("Could not save route frame " + filename)


## Report the error and stop the current operation.
func _fail(detail: String) -> void:
	push_error(detail)
	quit(1)
