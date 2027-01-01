extends RefCounted
## Let the mixer retire active playbacks before the engine destroys AudioServer.

static func quit(scene: Node, exit_code := 0) -> void:
	var tree := scene.get_tree()
	if tree.root.has_meta(&"audio_shutdown"):
		return
	tree.root.set_meta(&"audio_shutdown", true)
	scene.queue_free()
	await scene.tree_exited
	# Stopping a player schedules work for the audio thread. Allow two mix
	# periods after scene removal, even in a paused game or under Dummy.
	var period := AudioServer.get_time_since_last_mix() + AudioServer.get_time_to_next_mix()
	var deadline := Time.get_ticks_usec() + ceili(clampf(period * 2.0, 0.0, 0.5) * 1000000.0)
	while Time.get_ticks_usec() < deadline:
		await tree.process_frame
	tree.quit(exit_code)
