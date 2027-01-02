extends SceneTree
## Focused validation of the actual startup scene using the exported source data.


## Run the focused start check.
func _initialize() -> void:
	call_deferred("_check")


## Update fresh start, health, and global position.
func _check() -> void:
	var scene := load("res://scenes/session.tscn") as PackedScene
	var session := scene.instantiate()
	session.fresh_start = true
	root.add_child(session)
	var progress := session.get("progress") as PortProgress
	var intro := session.get("_cinematic") as Node
	if intro == null or intro.get("section_level_id") != 8 or progress.pending.size() != 2:
		_fail("A fresh campaign did not open HomeW_CS.")
		return
	intro.request_skip()
	for _frame in 5:
		await process_frame
	var level := session.get("current_level") as PortLevelEntry
	var player := session.get("player") as PortCampaignPlayer
	if level == null or level.level_key != &"homew_hb" or player == null \
			or not progress.homew_intro_seen or not progress.pending.is_empty() \
			or progress.visited.has(&"homew_l1"):
		_fail("Skipping the opening did not lead straight to the village.")
		return
	# Exercise the optional tutorial and its return portal separately.
	if not session.load_level(&"homew_l1"):
		_fail("The optional Undermill level could not be loaded.")
		return
	level = session.get("current_level") as PortLevelEntry
	player = session.get("player") as PortCampaignPlayer
	var locales := TranslationServer.get_loaded_locales()
	locales.sort()
	var selector := session.get("language") as OptionButton
	var russian := locales.find("ru")
	if selector == null or russian < 0:
		_fail("Pause language selection is missing its Russian locale.")
		return
	selector.item_selected.emit(russian)
	var settings := ConfigFile.new()
	if not TranslationServer.get_locale().begins_with("ru") or settings.load("user://settings.cfg") != OK \
			or settings.get_value("interface", "locale", "") != "ru":
		_fail("The language selection was not applied and persisted.")
		return
	print("Language selection applied and persisted in the isolated settings file.")
	if level.player_entry.global_position.distance_to(Vector3(182.80348, 8.37137, 61.45324)) > 0.001:
		_fail("The scene entry does not match source LPTS[0].")
		return
	if level.get_node("Placements").get_child_count() != 425 or level.script_tracks.size() != 50:
		_fail("The authored placement or script inventory was not retained.")
		return
	if level.music == null or not level.music.resource_path.ends_with("/undermill.ogg"):
		_fail("The source-selected Undermill track is not attached.")
		return
	if player.presentation.get_child_count() == 0:
		_fail("The player has no source mesh.")
		return
	for frame in 100:
		await physics_frame
	if not player.is_on_floor():
		_fail("The player did not reach the authored floor.")
		return
	var start := player.global_position
	Input.action_press(&"move_forward")
	for frame in 16:
		await physics_frame
	Input.action_release(&"move_forward")
	if player.global_position.distance_to(start) < 0.1:
		_fail("Forward input did not move the player.")
		return
	if player.view.global_position.distance_to(player.global_position) < 1.0:
		_fail("Follow camera appears attached to the player's head.")
		return
	print("Optional Undermill visit: entry, placements, scripts, player, movement, camera and music verified.")
	var portal: PortCampaignExit
	for candidate in level.exits:
		if candidate.source_id == &"apos_0016":
			portal = candidate
			break
	if portal == null or portal.destination != &"homew_hb":
		_fail("APOS 16 is missing or points to the wrong destination.")
		return
	if level.tokens.size() != 100:
		_fail("The 100 verified token positions were not loaded.")
		return
	var token := level.tokens[0]
	player.health = 90
	player.global_position = token.global_position
	for _frame in 5:
		await physics_frame
	var tokens: PackedStringArray = progress.collected.get(&"homew_l1", PackedStringArray())
	if str(token.source_id) not in tokens or token.visible or player.health < 92:
		_fail("Authored token contact failed to grant and record its reward.")
		return
	print("Authored token contact hid the token, awarded health and recorded its APOS ID.")
	player.global_position = portal.to_global(Vector3(0.0, 0.0, 1.5)) - Vector3.UP * 0.5
	for _frame in 190:
		await physics_frame
		if not progress.pending.is_empty():
			break
	var sections := progress.pending.map(func(entry: Dictionary) -> StringName: return entry.section)
	if sections != [&"results", &"level"] or progress.pending[1].key != &"homew_hb" or not progress.homew_intro_seen:
		_fail("Contact, countdown or ordered source transition is missing.")
		return
	var reopened := PortProgress.new()
	if reopened.load_profile() != OK or reopened.pending != progress.pending or reopened.collected != progress.collected:
		_fail("Could not reopen the committed transition queue.")
		return
	print("HomeW_CS starts the campaign. APOS 16 saves results -> homew_hb without replaying it.")
	quit(0)


## Report the error and stop the current operation.
func _fail(detail: String) -> void:
	push_error(detail)
	quit(1)
