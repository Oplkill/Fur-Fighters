extends Node3D
## Fixed-clock collection, delayed creation and item-use routes for authored quests.

const QuestActor := preload("res://scripts/quests/quest_actor.gd")
const LevelMemory := preload("res://scripts/machinery/level_memory.gd")
const CATALOG := "res://generated/quests/catalog.json"
const PICKUP := 0x0ac2
const USE := 0x4416
const SPAWN := 0x49ef
const SEQUENCE := 0xf3b3
const PERSISTENT_SCRIPT := 0x4bd5
const MUSEUM_COAT_STUB := &"apos_0449"
const MUSEUM_FALLEN_CABINET := &"apos_0445"

## Reports the latest state to observers after an update.
signal changed(actor: PortQuestActor, count: int, collected: bool, spent: bool)
## Reports that the player has started the pickup action.
signal pickup_started(actor: PortQuestActor)

var _actors: Dictionary[StringName, PortQuestActor] = {}
var _order: Array[PortQuestActor] = []
var _tracks: Array[PortScriptTrack]
var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _key: StringName
var _counts: Dictionary[int, int] = {}
var _catalog: Dictionary
var _clock := 0.0


## Connect the quest layer to the map key, the active player, and the authored world. Return false
## when its required bindings cannot be resolved.
func bind(key: StringName, player: PortCampaignPlayer, world: PortAuthoredWorld,
		tracks: Array[PortScriptTrack], counts: Dictionary[int, int], spent: PackedStringArray) -> bool:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(CATALOG))
	if not data is Dictionary or data.get("format") != "prototype.quests.v1":
		return false
	_catalog = data
	_player = player
	_tracks = tracks
	_world = world
	_key = key
	_counts.assign(counts)
	for node in get_children():
		var actor := node as PortQuestActor
		if actor == null:
			continue
		_actors[actor.source_id] = actor
		_order.append(actor)
		actor.configure(world.placement_node(actor.parent_id))
		var fresh := String(actor.source_id) not in spent
		match actor.actor_type:
			USE:
				var starts_ready := (
					fresh or key == &"newyk_l2" or (key == &"dam_l2" and not actor.flags & 0x40)
				)
				actor.use_state = QuestActor.UseState.READY if starts_ready else QuestActor.UseState.RESTORE_USED
			PICKUP:
				actor.pickup_state = QuestActor.PickupState.REMOVED
				if fresh:
					actor.pickup_state = QuestActor.PickupState.WAITING if actor.spawn_on_retirement else QuestActor.PickupState.AVAILABLE
			SPAWN:
				actor.pickup_state = QuestActor.PickupState.WAITING if fresh else QuestActor.PickupState.REMOVED
			SEQUENCE:
				actor.enabled = not bool(actor.flags & 1)
			PERSISTENT_SCRIPT:
				actor.memory_state = LevelMemory.State.ARMED if fresh else LevelMemory.State.REPLAYING
		actor.show_item((actor.actor_type == PICKUP and actor.pickup_state == QuestActor.PickupState.AVAILABLE) \
			or (actor.show_installed_item and not fresh))
	_order.sort_custom(func(a: PortQuestActor, b: PortQuestActor) -> bool:
		return String(a.source_id) < String(b.source_id))
	world.bind_recipient(receive)
	return true


## Spawn a retirement pickup. Return whether the request succeeded. Update global transform, pickup
## state, and spawned.
func spawn_retirement_pickup(id: StringName, pose: Transform3D) -> bool:
	var actor: PortQuestActor = _actors.get(id)
	if actor == null or not actor.spawn_on_retirement or actor.pickup_state != QuestActor.PickupState.WAITING:
		return false
	actor.global_transform = pose
	actor.pickup_state = QuestActor.PickupState.AVAILABLE
	actor.spawned = true
	actor.show_item(true)
	return true


## Return the item name for the supplied arguments.
func item_name(id: int, locale: String) -> String:
	var language := locale.replace("-", "_").get_slice("_", 0)
	var names: Dictionary = _catalog.get("names", {})
	return String(names.get(language, names.get("en", {})).get(str(id), ""))


## Route an incoming message to the quest layer. Return whether this receiver handled it.
func receive(id: StringName, message: int, argument: int) -> bool:
	var actor: PortQuestActor = _actors.get(id)
	if actor == null:
		return false
	match actor.actor_type:
		SEQUENCE: _sequence_message(actor, message, argument)
		USE:
			match message:
				17: actor.enabled = true
				18: actor.enabled = false
				7: actor.use_state = QuestActor.UseState.COMMIT_PENDING
				3:
					if actor.use_state == QuestActor.UseState.COMMIT_PENDING:
						_commit_use(actor)
		PICKUP:
			if message == 18:
				_hide(actor)
			elif message == 6 and actor.pickup_state == QuestActor.PickupState.COLLECTING:
				_collect(actor)
		SPAWN: _spawn_message(actor, message)
		PERSISTENT_SCRIPT:
			match message:
				6:
					if actor.memory_state == LevelMemory.State.ARMED:
						changed.emit(actor, 0, false, true)
				17: actor.memory_state = LevelMemory.State.ARMED
				18: actor.memory_state = LevelMemory.State.DISABLED
	return true


## Advance the quest layer for the supplied frame interval.
func advance(delta: float) -> void:
	_clock += delta * 30.0
	var ticks := floori(_clock)
	_clock -= ticks
	if ticks == 0:
		return
	for actor in _order:
		match actor.actor_type:
			USE: _advance_use(actor, ticks)
			PICKUP, SPAWN: _advance_pickup(actor, ticks)
			PERSISTENT_SCRIPT:
				if actor.memory_state == LevelMemory.State.REPLAYING:
					for tick in ticks:
						if not _dispatch(actor.parameters[0], actor.frame, 10):
							actor.memory_state = LevelMemory.State.COMPLETE
							break
						actor.frame += 1


## Update frame and enabled.
func _sequence_message(actor: PortQuestActor, message: int, argument: int) -> void:
	if message in [7, 17, 18]:
		actor.frame = 0
		if message == 18:
			actor.enabled = false
		elif message == 17:
			var start := 0
			for group in range(maxi(0, argument)):
				var delimiter := actor.sequence_text.find(";", start)
				if delimiter < 0 or delimiter + 1 >= actor.sequence_text.length():
					return
				start = delimiter + 1
			actor.frame = start
			actor.enabled = true
		return
	if message != 6 or not actor.enabled or actor.frame >= actor.sequence_text.length():
		return
	if argument != actor.sequence_text.unicode_at(actor.frame) - 48:
		actor.frame = 0
		if actor.flags & 4:
			actor.enabled = false
		_send_parent(actor, 7, 0)
		return
	actor.frame += 1
	if actor.frame == actor.sequence_text.length() or actor.sequence_text[actor.frame] == ";":
		actor.frame = 0
		if actor.flags & 2:
			actor.enabled = false
		_send_parent(actor, 6, 0)


## Spawn a message. Update pickup state and timer.
func _spawn_message(actor: PortQuestActor, message: int) -> void:
	if actor.pickup_state == QuestActor.PickupState.REMOVED:
		return
	match message:
		17:
			actor.pickup_state = QuestActor.PickupState.WAITING
			actor.show_item(false)
		18:
			actor.pickup_state = QuestActor.PickupState.DISABLED
			actor.show_item(false)
		6:
			if actor.pickup_state != QuestActor.PickupState.WAITING:
				return
			var ballistic := _is_museum_coat_stub(actor) \
				or (_key in [&"space_l1", &"space_l2"] and bool(actor.flags & 2))
			if ballistic:
				_spawn(actor, true)
			elif _key in [&"angkr_l2", &"space_l3"] and actor.flags & 4:
				_spawn(actor)
			else:
				actor.pickup_state = QuestActor.PickupState.QUEUED
				actor.timer = 10
		3:
			if actor.pickup_state == QuestActor.PickupState.QUEUED:
				_spawn(actor)


## Spawn the quest layer.
func _spawn(actor: PortQuestActor, ballistic := false) -> void:
	actor.pickup_state = QuestActor.PickupState.AVAILABLE
	actor.timer = -1
	actor.spawned = true
	actor.global_transform = actor.initial_pose if _key == &"newyk_l2" else _grounded(actor.initial_pose, 0.0, 1.0)
	actor.show_item(true)
	actor.flight_age = 1 if ballistic else 0
	actor.flight_velocity = actor.global_basis.z * (float(actor.parameters[1]) * float(_catalog.toss_scale))


## Advance the pickup.
func _advance_pickup(actor: PortQuestActor, ticks: int) -> void:
	if actor.pickup_state == QuestActor.PickupState.QUEUED and actor.actor_type == SPAWN:
		if _timer_fired(actor, ticks):
			_spawn(actor)
		return
	if actor.pickup_state == QuestActor.PickupState.COLLECTING:
		if _timer_fired(actor, ticks):
			_collect(actor)
		return
	if actor.pickup_state != QuestActor.PickupState.AVAILABLE:
		return
	if actor.actor_type == PICKUP and not actor.flags & 8:
		actor.follow_parent()
	if actor.flight_age > 0:
		_advance_flight(actor, ticks)
	var subway_pickup := _key == &"homew_hb" and actor.source_id == &"apos_0382"
	var can_pick := _player.available_for_rescue() or (subway_pickup and _player.health > 0 and _player.is_on_floor())
	if not actor.flags & 16 and can_pick and _distance(actor) < 3.0:
		_begin_pickup(actor)


## Begin pickup. Update pickup state, timer, and flight age.
func _begin_pickup(actor: PortQuestActor) -> void:
	var profile: Dictionary = _catalog.profiles[str(_player.character_index)]
	actor.pickup_state = QuestActor.PickupState.COLLECTING
	actor.timer = int(profile.pickup_event_after)
	actor.flight_age = 0
	if actor.actor_type == SPAWN and _key != &"newyk_l2":
		changed.emit(actor, _counts.get(actor.item_id, 0), false, true)
	elif actor.spawn_on_retirement or (actor.flags & 8 and _key in [&"final_l1", &"space_l2", &"space_l3"]):
		_send_parent(actor, 6, 0)
	var coat_stub := _is_museum_coat_stub(actor)
	if _key not in [&"newyk_l1", &"newyk_l2"]:
		actor.global_transform = _grounded(Transform3D(Basis.IDENTITY, actor.global_position), 0.0, 1.0)
	var pose := _player.rescue_pose()
	var offset := pose.basis * Vector3(0.16, 0.0, -1.2)
	pose.origin.x = actor.global_position.x + offset.x
	pose.origin.z = actor.global_position.z + offset.z
	# The coat stub can settle beside an exhibit. Keep the player's safe pose
	# if snapping to the pickup animation anchor would cross its collision.
	if coat_stub and _player.test_move(_player.global_transform, pose.origin - _player.rescue_pose().origin):
		pose.origin = _player.rescue_pose().origin
	_player.begin_quest_action(pose, StringName(profile.pickup), float(profile.pickup_rate), 100)
	pickup_started.emit(actor)


## Collect the source actor for the quest layer.
func _collect(actor: PortQuestActor) -> void:
	_hide(actor)
	_counts[actor.item_id] = mini(127, _counts.get(actor.item_id, 0) + 1)
	changed.emit(actor, _counts[actor.item_id], true, true)


## Advance the use. Update frame and use state.
func _advance_use(actor: PortQuestActor, ticks: int) -> void:
	if not actor.enabled:
		return
	if actor.flags & 0x20:
		actor.follow_parent()
	if actor.use_state == QuestActor.UseState.COMMIT_PENDING:
		if _timer_fired(actor, ticks):
			_commit_use(actor)
		return
	var distance := _distance(actor)
	var reach := float(actor.parameters[0]) / (100.0 if _key == &"newyk_l1" else 128.0)
	if actor.use_state == QuestActor.UseState.READY and _player.available_for_changer() and distance < reach:
		actor.frame = 0
		if _counts.get(actor.item_id, 0) == 0:
			actor.use_state = QuestActor.UseState.MISSING_ITEM
		else:
			_begin_use(actor)
	elif actor.use_state in [QuestActor.UseState.PLAY_USED, QuestActor.UseState.MISSING_ITEM, QuestActor.UseState.RESTORE_USED]:
		var missing_item := actor.use_state == QuestActor.UseState.MISSING_ITEM
		var after_playback := QuestActor.UseState.WAIT_FOR_EXIT if missing_item else QuestActor.UseState.COMMIT_PENDING
		var scripted := bool(actor.flags & 2) or (_key in [&"space_l1", &"space_l2"] and bool(actor.flags & 0x20))
		if not scripted:
			actor.use_state = after_playback
		else:
			var index := actor.parameters[3 if missing_item else 2]
			var selector := 10 if actor.use_state == QuestActor.UseState.RESTORE_USED else 1
			for tick in ticks:
				if not _dispatch(index, actor.frame, selector):
					actor.use_state = after_playback
					break
				actor.frame += 1
	elif actor.use_state == QuestActor.UseState.WAIT_FOR_EXIT and distance > reach + 6.0:
		actor.use_state = QuestActor.UseState.READY


## Begin use. Update use state, timer, and Y.
func _begin_use(actor: PortQuestActor) -> void:
	actor.use_state = QuestActor.UseState.COMMIT_PENDING
	actor.timer = int(_catalog.use_duration) if actor.flags & 0x80 else 5
	if not actor.flags & 0x80:
		return
	var approach := Vector3.RIGHT if actor.flags & 0x200 else Vector3.BACK
	if actor.flags & 0x400:
		approach = -approach
	var target := actor.global_position + actor.global_basis * approach * float(_catalog.use_offset)
	var profile: Dictionary = _catalog.profiles[str(_player.character_index)]
	var pose := _grounded(Transform3D(Basis.IDENTITY, target), -1.0, _player.rescue_pose().origin.y - _player.global_position.y + 1.0)
	var direction := actor.global_position - pose.origin
	direction.y = 0.0
	if not direction.is_zero_approx():
		pose.basis = Basis.looking_at(direction, Vector3.UP, true)
	_player.begin_quest_action(pose, StringName(profile.use), float(profile.use_rate), actor.timer)


## Update use state, frame, and timer.
func _commit_use(actor: PortQuestActor) -> void:
	if _key == &"dam_l1" and not actor.flags & 0x20:
		_send_parent(actor, 6, 1)
	if actor.flags & 1:
		_counts[actor.item_id] = maxi(0, _counts.get(actor.item_id, 0) - 1)
	if actor.show_installed_item:
		actor.show_item(true)
	changed.emit(actor, _counts.get(actor.item_id, 0), false, true)
	actor.use_state = QuestActor.UseState.PLAY_USED
	actor.frame = 0
	actor.timer = -1


## Update pickup state and timer.
func _hide(actor: PortQuestActor) -> void:
	actor.pickup_state = QuestActor.PickupState.REMOVED
	actor.timer = -1
	actor.show_item(false)


## Test the timer fired condition for the supplied state.
func _timer_fired(actor: PortQuestActor, ticks: int) -> bool:
	for tick in ticks:
		if actor.timer == 0:
			actor.timer = -1
			return true
		if actor.timer > 0:
			actor.timer -= 1
	return false


## Test the dispatch condition for the supplied state.
func _dispatch(index: int, frame: int, selector: int) -> bool:
	if index < 0 or index >= _tracks.size() or frame > _tracks[index].last_frame:
		return false
	for command in _tracks[index].commands:
		if command.frame == frame and (command.selector == -1 or command.selector == selector) and not command.target_id.is_empty():
			_world._receive(command.target_id, command.message, command.argument)
	return true


## Send parent.
func _send_parent(actor: PortQuestActor, message: int, argument: int) -> void:
	if not actor.parent_id.is_empty():
		_world._receive(actor.parent_id, message, argument)


## Measure separation using the distance function used by this controller.
func _distance(actor: PortQuestActor) -> float:
	var span := (_player.rescue_pose().origin - actor.global_position).abs()
	var largest := maxf(span.x, maxf(span.y, span.z))
	return (span.x + span.y + span.z + largest) * 0.5


## Return whether the quest layer is museum coat stub.
func _is_museum_coat_stub(actor: PortQuestActor) -> bool:
	return _key == &"newyk_l3" and actor.source_id == MUSEUM_COAT_STUB


## Return the grounded for the supplied arguments.
func _grounded(pose: Transform3D, bottom: float, top: float) -> Transform3D:
	var origin := pose.origin + Vector3.UP * top
	var hit := _trace(origin, origin + Vector3.DOWN * 100.0)
	if not hit.is_empty():
		pose.origin = Vector3(hit.position) - Vector3.UP * bottom + Vector3(hit.normal) * 0.01
	return pose


## Trace the supplied segment against the relevant physics layers. An empty result means the trace
## found no contact.
func _trace(start: Vector3, end: Vector3, exclude: CollisionObject3D = null) -> Dictionary:
	var ray := PhysicsRayQueryParameters3D.create(start, end, 1 | 2 | 8 | 64)
	if exclude != null:
		ray.exclude = [exclude.get_rid()]
	ray.hit_back_faces = true
	return get_world_3d().direct_space_state.intersect_ray(ray)


## Advance the flight. Update flight age, Y, and flight velocity.
func _advance_flight(actor: PortQuestActor, ticks: int) -> void:
	var coat_stub := _is_museum_coat_stub(actor)
	for tick in ticks:
		actor.flight_age += 1
		actor.flight_velocity.y -= 0.04
		# The source rejects intersections with the underside of the floor.
		# Imported faces use different winding. Probe from the grounded root
		# on ascent so the tip offset below the floor cannot cause a bounce.
		var from := actor.global_position
		var exclude: CollisionObject3D
		if not coat_stub or actor.flight_velocity.y <= 0.0:
			from.y -= 0.5
		else:
			# SCPT60 launches the stub inside the fallen cabinet. Let it clear
			# the side wall on ascent, then restore normal landing collisions.
			exclude = _world.placement_node(MUSEUM_FALLEN_CABINET) as CollisionObject3D
		var target := from + actor.flight_velocity
		var hit := _trace(from, target, exclude)
		if hit.is_empty():
			actor.flight_velocity *= float(_catalog.toss_damping)
		else:
			actor.flight_velocity = (target - Vector3(hit.position)).bounce(hit.normal) * 0.5
		actor.global_position += actor.flight_velocity
		if actor.flight_age > 91:
			actor.flight_age = 0
			return
