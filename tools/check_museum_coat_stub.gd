extends SceneTree
## Run with --headless --fixed-fps 60 --audio-driver Dummy --script tools/check_museum_coat_stub.gd -- --no-mouse-capture --level newyk_l3

const LEVEL := &"newyk_l3"
const STUB := &"apos_0449"


func _initialize() -> void:
	call_deferred("_check")


func _check() -> void:
	var session := preload("res://scenes/session.tscn").instantiate()
	root.add_child(session)
	if not session._diagnostic or session.current_level.level_key != LEVEL:
		push_error("Start the museum check with -- --no-mouse-capture --level newyk_l3")
		quit(2)
		return
	var player: PortCampaignPlayer = session.player
	player.debug_invulnerable = true
	player.use_remote_controls()
	await physics_frame
	var level: PortLevelEntry = session.current_level
	var stub: PortQuestActor = level._quests._actors[STUB]
	var shot := PortDamagePacket.new()
	shot.kind = PortDamagePacket.Kind.BULLET
	shot.source_actor = player
	shot.receiver = level._world.placement_node(&"apos_0455")
	shot.amount = 1
	shot.deliver()
	for frame in 900:
		await physics_frame
		if stub.spawned and stub.flight_age == 0:
			break
	if not stub.spawned or stub.flight_age != 0 or level._quests._actors[&"apos_0787"].visible:
		push_error("The cabinet sequence did not release the coat stub.")
		quit(1)
		return
	var landing := stub.global_position
	# Start in the aisle and walk towards the drop using the normal player controller.
	player.place_authored_pose(Transform3D(Basis.IDENTITY, Vector3(106, 1.3, 102)))
	for frame in 180:
		var walking := stub.pickup_state == PortQuestActor.PickupState.AVAILABLE
		player.set_arena_input(Vector2.DOWN if walking else Vector2.ZERO, 0.0, 0.0, 0)
		await physics_frame
	if stub.visible or session.progress.quest_items.get(17, 0) != 1:
		push_error("Cannot collect the coat stub from the aisle at %s." % landing)
		quit(1)
		return
	if not session.load_level(LEVEL):
		quit(1)
		return
	for frame in 10:
		await physics_frame
	level = session.current_level
	if level._quests._actors[STUB].visible or level._quests._actors[&"apos_0787"].visible:
		push_error("The collected coat stub reappeared on return.")
		quit(1)
		return
	for id in [&"apos_0454", &"apos_0701"]:
		var part := level._world.placement_node(id) as PortSectionMotion
		if part.visible or part.collision_layer != 0:
			push_error("The broken display case was restored on return.")
			quit(1)
			return
	print("PASS Museum coat stub landed at ", landing, ", collected once and stayed collected.")
	quit()
