class_name PortAuthoredWorld
extends RefCounted
## Source update order for the implemented machinery, SCPT, and contact actors.

const CONTACT := 0x4f9f
const CONTROLLER := 0xbc3f
const LINKED_POINT := 0x494f
const CHARACTER_CHECK := 0x7f43
const PLAYER_DAMAGE := 0x885a
const DAMAGE_CATEGORIES := [0, 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 21]
const SCRIPT_MESSAGES := [5, 6, 7, 9, 10, 17, 18, 30, 34, 35, 39, 40, 41, 43]
const HubRoutes := preload("res://scripts/hub_routes.gd")
const LocalTeleports := preload("res://scripts/local_teleports.gd")
const SectionPath := preload("res://scripts/bosses/boss_path_section.gd")
const SourceHazard := preload("res://scripts/bosses/boss_hazard.gd")
const ScriptEvents := preload("res://scripts/script_events.gd")
const UvMotion := preload("res://scripts/materials/source_uv_motion.gd")
const SourceWind := preload("res://scripts/movement/source_wind.gd")
const SourceSection := preload("res://scripts/machinery/source_section.gd")
const GATE_HUBS := [&"homew_hb", &"newyk_hb", &"dam_hb", &"dino_hb", &"space_hb", &"angkr_hb", &"final_hb"]
const BOSS_VOLUME_LEVELS := [&"newyk_bs", &"space_bs", &"dino_bs", &"final_bs"]

## Notifies listeners of the presentation message event.
signal presentation_message(target: StringName, argument: int)
## Notifies listeners of the hub memory written event.
signal hub_memory_written(pid: int)
## Reports the required collectible total and its category.
signal hub_requirement_failed(required: int, babies: bool)
## Reports the hub camera state, including HUD and enemy pause behavior.
signal hub_camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)
## Requests the countdown cue for the current tick.
signal countdown_beep

## Tracks whether an authored contact has entered, left or retired.
enum ContactPhase { OUTSIDE = 0, INSIDE = 1, RETIRED = 256 }

## Contact latch that records whether an authored region has triggered.
class ContactState:
	var enabled := true
	var state := ContactPhase.OUTSIDE
	var toggled := false
	var checked_character := -1

var _ordered: Array[PortPlacement] = []
var _moving_sections: Array[PortSectionMotion] = []
var _machinery: Dictionary[StringName, PortSectionMotion] = {}
var _placements: Dictionary[StringName, PortPlacement] = {}
var _city_order: Array[StringName] = []
var _used_retirements: Dictionary[StringName, bool] = {}
var _city_points: Dictionary[StringName, Transform3D] = {}
var _city_translation_offsets: Dictionary[StringName, Vector3] = {}
var _city_paths: Dictionary[StringName, SectionPath] = {}
var _contacts: Dictionary[StringName, ContactState] = {}
var _controllers: Dictionary[StringName, PortScriptController] = {}
var _hazards: Dictionary[StringName, SourceHazard] = {}
var _hazard_parent_offsets: Dictionary[StringName, Transform3D] = {}
var _exits: Dictionary[StringName, PortCampaignExit] = {}
var _level_key: StringName
var _player: PortCampaignPlayer
var _clock := 0.0
var _arena := false
var _events := ScriptEvents.new()
var _uv_motion := UvMotion.new()
var _wind := SourceWind.new()
var _hub: HubRoutes
var _teleports: LocalTeleports
var _plane_transfers := preload("res://scripts/plane_transfers.gd").new()
var section_queries := preload("res://scripts/machinery/section_query_markers.gd").new()
var _recipients: Array[Callable] = []
var _script_recipient: Callable
var _live_placements: Dictionary[StringName, Node3D] = {}


## Initialize the authored world from the map key, the source placements, and the authored script
## tracks.
func _init(key: StringName, placements: Node, tracks: Array[PortScriptTrack],
		geometry: Node3D, machinery: Node, exits: Array[PortCampaignExit],
		player: PortCampaignPlayer = null, hub_flags := PackedInt32Array(),
		completed := PackedStringArray(), paths: Node3D = null, shared_sections: Node = null,
		contact_sections: Node = null, arena_mode := false, physical_objects: Node = null,
		rolling_sections: Node = null) -> void:
	_level_key = key
	_player = player
	_arena = arena_mode
	for portal in exits:
		if not portal.source_id.is_empty():
			_exits[portal.source_id] = portal
	var by_id: Dictionary[StringName, PortPlacement] = {}
	for child in placements.get_children():
		var actor := child as PortPlacement
		if actor == null or actor.parameters.size() < 3:
			continue
		by_id[actor.source_id] = actor
		if actor.actor_type == CONTACT:
			var contact := ContactState.new()
			contact.enabled = not bool(actor.flags & 0x200)
			_contacts[actor.source_id] = contact
		elif actor.actor_type == CONTROLLER:
			_controllers[actor.source_id] = PortScriptController.new(actor, tracks)
	_placements = by_id
	section_queries.bind(by_id)
	if key == &"angkr_l2":
		_wind.bind(by_id)
	_events.configure(key, tracks, _receive, _submit, placement_node)
	_events.last_seconds_beep.connect(countdown_beep.emit)
	if key not in BOSS_VOLUME_LEVELS and (player != null or _arena):
		for actor in by_id.values():
			if actor.actor_type != 0x12e4 or actor.parameters.size() < 4:
				continue
			_hazards[actor.source_id] = SourceHazard.new(actor)
			if by_id.has(actor.parent_id):
				_hazard_parent_offsets[actor.source_id] = by_id[actor.parent_id].global_transform.affine_inverse() * actor.global_transform
	if key in LocalTeleports.LEVELS and player != null:
		_teleports = LocalTeleports.new(by_id, player)
	if player != null and _plane_transfers.bind(by_id):
		player.bind_plane_transfers(_plane_transfers.crossing)
	if key in GATE_HUBS and player != null:
		_hub = HubRoutes.new()
		if _hub.configure(key, by_id, tracks, player, hub_flags):
			_hub.memory_written.connect(hub_memory_written.emit)
			_hub.requirement_failed.connect(hub_requirement_failed.emit)
			_hub.camera_changed.connect(hub_camera_changed.emit)
		else:
			_hub = null
			push_error("%s hub-gate source bindings are incomplete." % key)
	for actor in by_id.values():
		var hub_recipient := _hub != null and _hub.drives_controller(actor.source_id)
		if _events.bind(actor, false) or actor.actor_type in [CONTACT, CONTROLLER] or hub_recipient:
			_ordered.append(actor)
	_ordered.reverse()
	if machinery == null and shared_sections == null and contact_sections == null \
			and physical_objects == null and rolling_sections == null:
		return
	for container in [machinery, shared_sections, contact_sections, physical_objects, rolling_sections]:
		if container == null:
			continue
		for child in container.find_children("*", "AnimatableBody3D", true, false):
			var section := child as PortSectionMotion
			if section == null or not by_id.has(section.placement_id):
				continue
			# Older vehicle scenes also baked 9871 script indices as geometry.
			# Their children must follow the live placement directly.
			if _machinery.has(section.placement_id) or by_id[section.placement_id].actor_type == HubRoutes.MOVER:
				# A map-specific section takes precedence over its shared copy.
				# The rejected copy must not leave a collider at the authored pose.
				section.collision_layer = 0
				for body: CollisionObject3D in section.find_children("*", "CollisionObject3D", true, false):
					body.collision_layer = 0
				section.hide()
				section.queue_free()
				continue
			var placement := by_id[section.placement_id]
			section.bind(placement, geometry)
			section.bind_scripts(tracks, _submit)
			if section.motion == PortSectionMotion.Motion.BUTTON and not placement.parent_id.is_empty():
				section.bind_messages(_route_button.bind(placement.parent_id))
				# The arena switch sends messages to a remote door. Its travel
				# stays relative to its wall even while that door slides open.
				if _arena:
					section.world_space_button = true
					section.follow_parent_id = &""
			_machinery[section.placement_id] = section
			_moving_sections.append(section)
	_moving_sections.reverse()
	for section in _moving_sections:
		if not section.follow_parent_id.is_empty():
			section.bind_follow(_machinery.get(section.follow_parent_id, by_id.get(section.follow_parent_id)))
		if section is SourceSection and (by_id[section.placement_id].actor_type in SourceSection.CONTACT_BODIES
				or (rolling_sections != null and rolling_sections.is_ancestor_of(section))):
			if not section.setup(player, placement_node, _receive):
				push_error("Could not bind source section %s/%s." % [key, section.placement_id])
	if shared_sections != null or contact_sections != null or physical_objects != null \
			or rolling_sections != null or key in [&"newyk_l1", &"newyk_l2"]:
		for id in _machinery.keys():
			_city_order.append(id)
			var section := _machinery[id]
			if section.motion == PortSectionMotion.Motion.PATH and paths != null:
				_bind_city_path(id, section, paths)
		for actor: PortPlacement in _placements.values():
			if actor.actor_type != LINKED_POINT or not _placements.has(actor.parent_id):
				continue
			var original_parent := _placements[actor.parent_id]
			_city_points[actor.source_id] = original_parent.global_transform.affine_inverse() * actor.global_transform
			if actor.flags & 2:
				_city_translation_offsets[actor.source_id] = actor.global_position - original_parent.global_position
			_city_order.append(actor.source_id)
		_city_order.sort_custom(func(left: StringName, right: StringName) -> bool:
			var a := _parent_depth(left)
			var b := _parent_depth(right)
			return a < b if a != b else String(left) > String(right))
	if _hub != null:
		_hub.bind_sections(_machinery)
		_hub.initialize_completion(completed, _receive)
	for actor in _placements.values():
		if actor.actor_type not in [ScriptEvents.MOVING_CONTACT, ScriptEvents.SWEEP_TRIGGER]:
			continue
		if _events.bind(actor, _machinery.has(actor.parent_id) or _city_points.has(actor.parent_id)):
			_ordered.append(actor)
	_ordered.sort_custom(func(a: PortPlacement, b: PortPlacement) -> bool:
		return String(a.source_id) > String(b.source_id))
	_uv_motion.bind(key, _placements, _machinery, _arena)


## Advance the authored world for the supplied frame interval.
func advance(player_position: Vector3, delta: float, player_alive := true,
		lifetime_tokens := 0, lifetime_babies := 0, arena_roots := PackedVector3Array(),
		arena_players: Array[PortCampaignPlayer] = []) -> void:
	_advance_sections(delta)
	_clock += delta * 30.0
	var ticks := int(_clock)
	_clock -= ticks
	if ticks > 0:
		section_queries.advance()
	if _teleports != null:
		_teleports.advance(ticks, player_alive)
	if _hub != null:
		_hub.set_counts(lifetime_tokens, lifetime_babies)
		_hub.advance_movers(delta * 30.0, ticks, _receive)
	for actor in _ordered:
		if actor.actor_type == CONTACT:
			if not player_alive and not _arena:
				continue
			var village_relay := _level_key == &"homew_hb" \
				and actor.source_id in [&"apos_0026", &"apos_0254", &"apos_0260", &"apos_0385"]
			var uses_root := (
				_level_key in [&"homew_l1", &"newyk_l1", &"newyk_l2", &"newyk_bs", &"dam_bs",
					&"space_bs", &"dino_bs", &"angkr_bs", &"final_bs"]
				or (_level_key in GATE_HUBS and _level_key != &"homew_hb") or village_relay
			)
			var regular_mission := _level_key != &"homew_hb" and not _city_order.is_empty()
			var offset := Vector3.UP * 0.5 if uses_root or regular_mission else Vector3.ZERO
			_contact(actor, player_position + offset, arena_roots)
		elif actor.actor_type == CONTROLLER:
			_controllers[actor.source_id].advance(ticks, _submit.bind(actor.source_id))
		else:
			_events.advance(actor, ticks, player_position + Vector3.UP * 0.5, player_alive)
			if _hub != null and _hub.drives_controller(actor.source_id):
				_hub.advance_controller(actor, _receive)
	if _hub != null:
		_hub.advance_camera()
	_uv_motion.advance(delta)
	if _player != null and _player.health > 0 and _player.authored_damage_bounds.size() == 6 and ticks > 0:
		_advance_hazards(ticks)
	elif _arena and ticks > 0:
		_advance_hazards(ticks, arena_players)


## Update active hazards using the current simulated time.
func _advance_hazards(ticks: int, arena_players: Array[PortCampaignPlayer] = []) -> void:
	var ids := _hazards.keys()
	ids.reverse()
	for id: StringName in ids:
		var hazard := _hazards[id]
		var pose := hazard.actor.global_transform
		if _hazard_parent_offsets.has(id):
			var parent := placement_node(hazard.actor.parent_id)
			pose = parent.global_transform * _hazard_parent_offsets[id]
		for tick in ticks:
			if not hazard.advance_tick():
				continue
			if _arena:
				for avatar in arena_players:
					hazard.affect(avatar, avatar.authored_damage_bounds, pose, false)
			else:
				hazard.affect(_player, _player.authored_damage_bounds, pose, false)


## Return the wind at for the supplied arguments.
func wind_at(root_pose: Transform3D, character: int) -> Vector3:
	if _hub != null:
		return _hub.wind_at(root_pose, character)
	if _player == null or _player.authored_damage_bounds.size() < 6:
		return Vector3.ZERO
	var bounds := _player.authored_damage_bounds
	var center := Vector3(bounds[0] + bounds[1], bounds[2] + bounds[3], bounds[4] + bounds[5]) * 0.5
	return _wind.at(root_pose * center)


## Return the countdown seconds from the current state.
func countdown_seconds() -> Dictionary[int, int]:
	return _events.hud_seconds()


## Forward the world pause state to the systems that respect it.
func set_world_pause(paused: bool) -> void:
	_events.paused_world = paused


## End hub camera.
func end_hub_camera() -> void:
	if _hub != null:
		_hub.end_camera()


## Forward a button event through the authored recipient mapping.
func _route_button(message: int, argument: int, target: StringName) -> void:
	_receive(target, message, argument)


## Register a callback that can consume authored messages.
func bind_recipient(callback: Callable) -> void:
	if callback.is_valid() and callback not in _recipients:
		_recipients.append(callback)


## Register a callback that can consume a routed script command.
func bind_script_recipient(callback: Callable) -> void:
	_script_recipient = callback


## Offer the source message to a registered or built-in recipient.
func _send_to_recipient(target: StringName, message: int, argument: int) -> bool:
	for callback in _recipients:
		if callback.is_valid() and callback.call(target, message, argument):
			return true
	return false


## Bind the live placement. Return whether the request succeeded. Return [code]false[/code] when
## [code]not _placements.has(id) or _machinery.has(id) or _live_placements.has(id)[/code].
func bind_live_placement(id: StringName, body: Node3D) -> bool:
	if not _placements.has(id) or _machinery.has(id) or _live_placements.has(id):
		return false
	_live_placements[id] = body
	for actor in _placements.values():
		if actor.parent_id != id or actor in _ordered:
			continue
		if actor.actor_type in [ScriptEvents.MOVING_CONTACT, ScriptEvents.SWEEP_TRIGGER] and _events.bind(actor, true):
			_ordered.append(actor)
	_ordered.sort_custom(func(a: PortPlacement, b: PortPlacement) -> bool:
		return String(a.source_id) > String(b.source_id))
	return true


## Return the placement node for the supplied arguments.
func placement_node(id: StringName) -> Node3D:
	if _machinery.has(id):
		return _machinery[id]
	return _live_placements.get(id, _placements.get(id))


## Release collision left by the static import now that these sections have moving bodies.
func remove_stationary_attachment_collision(attachments: Node, unowned: Node) -> void:
	if attachments == null or unowned == null:
		return
	var bound_layers := {}
	for entry in attachments.find_children("*", "AnimatableBody3D", true, false):
		var section := entry as PortSectionMotion
		if section == null:
			continue
		var bound := _machinery.get(section.placement_id) as PortSectionMotion
		if bound == null or bound.geometry_section != section.geometry_section:
			continue
		var prefix := "Unowned_%s_" % section.geometry_section
		for body: CollisionObject3D in bound.find_children("*", "CollisionObject3D", true, false):
			if body.collision_layer != 0:
				bound_layers[prefix + str(body.collision_layer)] = true
		if bound.collision_layer != 0:
			bound_layers[prefix + str(bound.collision_layer)] = true
	for body in unowned.get_children():
		if body is StaticBody3D and bound_layers.has(String(body.name)):
			body.collision_layer = 0
			body.queue_free()


## Claim story path.
func claim_story_path(id: StringName) -> void:
	# A chapter can advance this carrier at its own authored stage. Keep it
	# available as live geometry, but release the generic path cursor.
	_city_paths.erase(id)


## Return the parent depth using the actor’s current pose.
func _parent_depth(id: StringName) -> int:
	var seen: Dictionary[StringName, bool] = {}
	while _placements.has(id) and not seen.has(id):
		seen[id] = true
		id = _placements[id].parent_id
	return seen.size() - 1


## Bind the city path.
func _bind_city_path(id: StringName, section: PortSectionMotion, tracks: Node3D) -> void:
	var placement := _placements[id]
	var curve := tracks.get_node_or_null("wpts_%04d" % placement.parameters[1]) as Path3D
	if curve == null or curve.curve == null or curve.curve.point_count < 2:
		push_error("Missing authored WPTS for %s/%s" % [_level_key, id])
		return
	var points := PackedVector3Array()
	for index in curve.curve.point_count:
		points.append(curve.to_global(curve.curve.get_point_position(index)))
	var motion := SectionPath.new()
	motion.bind(placement, section, points)
	_city_paths[id] = motion


## Capture section offsets only once the rig has evaluated its initial joint poses.
## APOS joint markers can be far from the bones they represent in the editor.
func bind_joint_sections(joints: Array[PortPlacement]) -> Array[PortSectionMotion]:
	var followers: Array[PortSectionMotion] = []
	for section in _moving_sections:
		if section.follow_parent_id.is_empty():
			continue
		var joint: PortPlacement = _placements.get(section.follow_parent_id)
		if joint != null and joint in joints:
			section.bind_follow(joint)
			followers.append(section)
	return followers


## Advance the sections. Update origin, basis, and global transform.
func _advance_sections(delta: float) -> void:
	if _city_order.is_empty():
		for section in _moving_sections:
			if section.follow_parent_id.is_empty():
				section.advance(delta)
		for section in _moving_sections:
			if not section.follow_parent_id.is_empty():
				section.advance(delta)
		return
	for id in _city_order:
		if _machinery.has(id) and _machinery[id]._retired:
			continue
		if _city_paths.has(id):
			_city_paths[id].advance(_receive, delta * 30.0)
			continue
		if _machinery.has(id):
			_machinery[id].advance(delta)
			continue
		var point := _placements[id]
		var live_parent := placement_node(point.parent_id)
		var relative := _city_points[id]
		var live_pose := live_parent.global_transform * relative
		if _city_translation_offsets.has(id):
			live_pose.origin = live_parent.global_position + _city_translation_offsets[id]
		if point.flags & 1:
			live_pose.basis = point.global_basis
		point.global_transform = live_pose


## Perform the submit step for the authored world.
func _submit(command: PortScriptCommand, sender := &"") -> void:
	var target := command.target_id
	if target.is_empty() and _level_key == &"newyk_l2" and command.target_index == -1:
		target = sender
	if target.is_empty():
		return
	if _script_recipient.is_valid() and _script_recipient.call(command, sender):
		return
	if command.message == 42:
		if not _send_to_recipient(target, 42, command.argument):
			presentation_message.emit(target, command.argument)
	elif command.message in SCRIPT_MESSAGES:
		if _machinery.has(target) and not _machinery[target].accepts_script_commands:
			return
		_receive(target, command.message, command.argument)


## Route an incoming message to the authored world.
func _receive(target: StringName, message: int, argument: int) -> void:
	if _send_to_recipient(target, message, argument):
		return
	var placement: PortPlacement = _placements.get(target)
	if placement != null and placement.actor_type == CHARACTER_CHECK:
		if message == 6 and _player != null and not placement.parent_id.is_empty():
			var matched := _player.character_index in placement.parameters
			_receive(placement.parent_id, 6 if matched else 7, 0)
		return
	if placement != null and placement.actor_type == PLAYER_DAMAGE:
		if message == 6 and is_instance_valid(_player):
			_apply_script_damage(placement)
		return
	if _controllers.has(target):
		_controllers[target].receive(message, argument)
	elif _hazards.has(target):
		_hazards[target].receive(message)
	elif _city_paths.has(target):
		_city_paths[target].receive(message, argument)
	elif _machinery.has(target):
		_machinery[target].receive(message, argument)
	elif _live_placements.has(target) and _live_placements[target].has_method(&"receive"):
		_live_placements[target].call(&"receive", message, argument)
	elif _exits.has(target):
		_exits[target].receive(message)
	elif _contacts.has(target):
		var contact := _contacts[target]
		if message == 17:
			contact.enabled = true
			if contact.state != ContactPhase.RETIRED:
				contact.state = ContactPhase.OUTSIDE
		elif message == 18:
			contact.enabled = false
	elif _teleports != null and _teleports.receive(target, message):
		return
	elif _uv_motion.receive(target, message, argument):
		return
	elif _wind.receive(target, message):
		return
	elif placement != null and _events.receive(placement, message, argument):
		return
	elif _hub != null and _hub.receive(target, message, argument):
		return
	elif placement != null and placement.actor_type == 0xa026 and message in [6, 7] \
			and _level_key in [&"angkr_hb", &"angkr_l1", &"final_l1", &"final_l2", &"final_l3"]:
		if not _used_retirements.has(target) and _machinery.has(placement.parent_id):
			_used_retirements[target] = true
			_machinery[placement.parent_id].retire()


## Apply the script damage. Update receiver, category, and amount.
func _apply_script_damage(placement: PortPlacement) -> void:
	var category := placement.parameters[0]
	if category < 0 or category >= DAMAGE_CATEGORIES.size():
		return
	var packet := PortDamagePacket.new()
	packet.receiver = _player
	packet.category = DAMAGE_CATEGORIES[category]
	packet.amount = 2000 if placement.flags & 1 else placement.parameters[1]
	packet.position = _player.rescue_pose().origin
	packet.direction = Vector3.UP
	packet.deliver()


## Update toggled and state.
func _contact(actor: PortPlacement, position: Vector3, arena_roots: PackedVector3Array) -> void:
	var flags := actor.flags
	var contact := _contacts[actor.source_id]
	if not contact.enabled or not (flags & 0x3f):
		return
	var inside := false
	if _arena:
		for root in arena_roots:
			if _contains(actor, root):
				inside = true
				break
	else:
		inside = _contains(actor, position)
	# The Village lava relay selects the damage track by character. A switch
	# inside the same volume must reevaluate it without repeating other events.
	if inside and _level_key == &"homew_hb" and actor.source_id == &"apos_0260" and _player != null:
		if contact.checked_character != _player.character_index:
			contact.checked_character = _player.character_index
			contact.state = ContactPhase.OUTSIDE
	if inside and contact.state == ContactPhase.OUTSIDE and not actor.parent_id.is_empty() and not (flags & 0xc0):
		var message := 7 if flags & 2 else 6
		if flags & 8:
			message = 7 if contact.toggled else 6
			contact.toggled = not contact.toggled
		_receive(actor.parent_id, message, 1)
		contact.state = ContactPhase.RETIRED if flags & 0x30 else ContactPhase.INSIDE
	elif not inside and contact.state == ContactPhase.INSIDE:
		if flags & 4:
			_receive(actor.parent_id, 7, 1)
		contact.state = ContactPhase.OUTSIDE


## Test the contains condition for the supplied state.
func _contains(actor: PortPlacement, root: Vector3) -> bool:
	var local := actor.to_local(root)
	return local.x >= -actor.parameters[0] / 128.0 and local.x <= 0.0 \
		and local.y >= 0.0 and local.y <= actor.parameters[1] / 128.0 \
		and local.z >= 0.0 and local.z <= actor.parameters[2] / 128.0
