extends Node3D
## Source security, rail, helipad and briefing tracks share one presentation owner.

const LessonActor := preload("res://scripts/undermill/lesson_actor.gd")
const StoryActor := preload("res://scripts/machinery/story_actor.gd")
const Memory := preload("res://scripts/machinery/level_memory.gd")
const Speech := preload("res://scripts/machinery/level_speech.gd")
const Presentation := preload("res://scripts/hub_routes.gd")
const SecurityActor := preload("res://scripts/world_quack/security_actor.gd")
const Crossing := preload("res://scripts/bosses/boss_crossing.gd")
const Gorilla := preload("res://scripts/world_quack/city_gorilla.gd")
const Destruction := preload("res://scripts/dinos_upstairs/section_destruction.gd")
const TRACKS := [0, 8, 15, 17, 19, 20, 25, 27, 30, 32, 37, 40, 44, 53, 56, 57, 59, 60, 61, 65, 66, 67, 68, 70, 72, 73, 74, 81, 82]
const MOVERS: Array[StringName] = [&"apos_0109", &"apos_0380", &"apos_0430", &"apos_0643", &"apos_0803"]
const FLIGHT_MOVER := &"apos_0643"
const FINALE_CROSSING := &"apos_0663"
const FINALE_SHOT := &"apos_0657"
const COUNTERWEIGHT := &"apos_0202"
const COUNTERWEIGHT_TILT := &"apos_0331"
const COUNTERWEIGHT_START := &"apos_0434"
const COUNTERWEIGHT_RESET := &"apos_0338"
const COUNTERWEIGHT_FIRST_BUTTON := &"apos_0200"
const COUNTERWEIGHT_SECOND_BUTTON := &"apos_0201"
const COUNTERWEIGHT_SETTLED_SECTIONS := [&"apos_0199", COUNTERWEIGHT_TILT, &"apos_0810"]
const COUNTERWEIGHT_START_CONTACTS := [&"apos_0432", &"apos_0435"]
const SCOPED_DESTRUCTION := [
	&"apos_0083", &"apos_0661", &"apos_0662", &"apos_0706", &"apos_0707", &"apos_0709",
]

## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)
## Notifies listeners of the memory written event.
signal memory_written(pid: int)

## Stable placement IDs and their persistent memory ordinals.
@export var memory_ids: Dictionary[StringName, int]
## General rates used by this scene, in authored order.
@export var general_rates: Array[float]
## Number of settled SCPT21 alternating presses present before play begins.
@export_range(0, 5, 1) var counterweight_start_stage := 3

@onready var _voice: AudioStreamPlayer = $Voice
@onready var _mask: TextureRect = $Telescope/Mask
@onready var _general: LessonActor = $General
@onready var _birdie: StoryActor = $Birdie
@onready var _guards: Array[SecurityActor] = [$StreetGuard, $UpperGuard]
@onready var _story_actors: Array[StoryActor] = [_birdie, $LiftBear, $RoofBear]
@onready var _inflatables: Array[Gorilla] = [$Inflatable, $RestoredInflatable]

var _world: PortAuthoredWorld
var _memory := Memory.new()
var _speech := Speech.new()
var _presentation := Presentation.new()
var _destruction := Destruction.new()
var _story_recipients: Dictionary[StringName, StoryActor] = {}
var _finale: Crossing
var _counterweight_track: PortScriptTrack
var _clock := 0.0
var _ticks := 0


## Connect the city briefing to the authored world, the active player, and the authored script
## tracks. Return false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer,
		tracks: Array[PortScriptTrack], saved: PackedInt32Array) -> bool:
	_world = world
	var counterweight: PortScriptController = world._controllers.get(COUNTERWEIGHT)
	if counterweight == null or counterweight.primary == null:
		return false
	_counterweight_track = counterweight.primary
	var selected: Array[PortScriptTrack] = []
	for track in tracks:
		if track.source_id.get_slice("_", 1).to_int() in TRACKS:
			selected.append(track)
	if not _general.bind_placement(world._placements.get(_general.source_id), general_rates) \
			or not world.bind_live_placement(_general.source_id, _general):
		return false
	for actor: StoryActor in _story_actors + _guards:
		if not actor.bind(world) or not world.bind_live_placement(actor.source_id, actor):
			return false
		_story_recipients[actor.source_id] = actor
	for gorilla in _inflatables:
		if not gorilla.bind(world):
			return false
	# 9871 is a marker moved by HubRoutes. Registering its live pose also lets
	# D9AC 645/646/663 sample the ship's actual motion in the usual event pass.
	if not world.bind_live_placement(FLIGHT_MOVER, world._placements[FLIGHT_MOVER]):
		return false
	_finale = world._events._crossings.get(FINALE_CROSSING) as Crossing
	if _finale == null:
		return false
	if not _memory.configure(memory_ids, world._placements, tracks, saved) \
			or not _speech.configure("newyk_l1", world, player, selected, $Captions/Subtitle, _voice) \
			or _presentation.configure_presentation(world._placements, selected, player, true, true, MOVERS) != OK:
		return false
	_destruction.bind(world)
	_presentation.match_camera_stop_owner = true
	_presentation.bind_sections(world._machinery)
	_presentation.bind_live_poses(world.placement_node)
	_presentation.camera_changed.connect(_camera_changed)
	_memory.written.connect(memory_written.emit)
	world.bind_recipient(receive)
	world.bind_script_recipient(_receive_script)
	_seed_counterweight()
	_align_counterweight_start_contacts()
	_memory.advance(1, world._submit)
	return true


## Run the city briefing update scheduled before the authored world step.
func advance_before(delta: float) -> void:
	var units := delta * 30.0
	_clock += units
	_ticks = int(_clock)
	_clock -= _ticks
	_destruction.advance(_ticks)
	_memory.advance(_ticks, _world._submit)
	_presentation.advance_movers(units, _ticks, _world._receive)


## Run the city briefing update scheduled after the authored world step.
func advance_after() -> void:
	_presentation.advance_camera()
	# SCPT70's last command ends the roof finale. Its final door shot has a hold
	# flag and no explicit clear command, so relinquish the gameplay camera once
	# the original timeline is complete.
	var shot: PortPlacement = _presentation._camera
	if shot != null and shot.source_id == FINALE_SHOT \
			and _finale.state != 1 and _finale.frame > _finale.track.last_frame:
		_presentation.end_camera()
	_speech.advance(_ticks)
	var speaker := _speech.dialogue.speaking_family()
	for tick in _ticks:
		_general.tick(Transform3D.IDENTITY, _world._receive, speaker)
	for actor in _story_actors:
		actor.step(_ticks, _world)
	for guard in _guards:
		guard.step_security(_ticks, _world, speaker)
	for gorilla in _inflatables:
		gorilla.advance(_ticks)


## Route an incoming message to the city briefing.
func receive(id: StringName, message: int, argument: int) -> bool:
	if id == _general.source_id:
		_general.receive(message, argument)
		return true
	if _story_recipients.has(id):
		_story_recipients[id].receive(message, argument)
		return true
	if id in SCOPED_DESTRUCTION and _destruction.receive(id, message):
		return true
	if id in [&"apos_0567", &"apos_0568"]:
		# SCPT57 uses the fixed locker-room cameras without moving the player.
		return true
	return _memory.receive(id, message) or _speech.receive(id, message, argument) \
		or _presentation.receive(id, message, argument)


## Route an authored command to the city briefing.
func _receive_script(command: PortScriptCommand, sender: StringName) -> bool:
	if counterweight_start_stage > 0:
		if sender == COUNTERWEIGHT_START and command.target_id == COUNTERWEIGHT_FIRST_BUTTON:
			_enable_counterweight_start_button()
			return true
		if sender == COUNTERWEIGHT_RESET and command.target_id == COUNTERWEIGHT and command.message == 35:
			# Selector 5 starts this same track on success. In that case keep the
			# original flat platform and let the final commands retire both buttons.
			if _world._controllers[COUNTERWEIGHT]._counter < 5:
				_seed_counterweight()
				_enable_counterweight_start_button()
				return true
		if sender == COUNTERWEIGHT_RESET and command.target_id in [
				COUNTERWEIGHT_FIRST_BUTTON, COUNTERWEIGHT_SECOND_BUTTON]:
			if _world._controllers[COUNTERWEIGHT]._counter == counterweight_start_stage:
				_enable_counterweight_start_button()
				return true
	if command.message == 29 and command.argument == 0 and command.target_id == &"apos_0430":
		# SCPT40 addresses the camera mover directly, outside its own frame loop.
		_presentation.face_player(command.target_id)
		return true
	return _speech.receive(command.target_id, command.message, command.argument, sender)


## Perform the seed counterweight step for the city briefing.
func _seed_counterweight() -> void:
	if counterweight_start_stage == 0:
		return
	# Reuse the last persistent motion command from the skipped selectors.
	# Dialogue, sounds, launches and the finale still come from the live track.
	var goals: Dictionary[StringName, PortScriptCommand] = {}
	for command: PortScriptCommand in _counterweight_track.commands:
		if command.selector < 0 or command.selector >= counterweight_start_stage \
				or command.target_id not in COUNTERWEIGHT_SETTLED_SECTIONS:
			continue
		var previous: PortScriptCommand = goals.get(command.target_id)
		if previous == null or command.selector > previous.selector \
				or (command.selector == previous.selector and command.frame >= previous.frame):
			goals[command.target_id] = command
	for target: StringName in COUNTERWEIGHT_SETTLED_SECTIONS:
		if goals.has(target):
			_world._submit(goals[target], COUNTERWEIGHT)
			_world._machinery[target].settle_at_goal()
	_world._receive(COUNTERWEIGHT, 35, counterweight_start_stage)


## Align counterweight start contacts.
func _align_counterweight_start_contacts() -> void:
	# The two optional intro volumes keep their original script parent. Their
	# position follows the initial platform tilt so approaching either button
	# still starts SCPT41 before a button can be pressed.
	var authored: PortPlacement = _world._placements[COUNTERWEIGHT_TILT]
	var moved: Node3D = _world.placement_node(COUNTERWEIGHT_TILT)
	var adjustment := moved.global_transform * authored.global_transform.affine_inverse()
	for id: StringName in COUNTERWEIGHT_START_CONTACTS:
		var contact: PortPlacement = _world._placements[id]
		contact.global_transform = adjustment * contact.global_transform


## Enable counterweight start button.
func _enable_counterweight_start_button() -> void:
	var left_starts := counterweight_start_stage % 2 == 1
	_world._receive(COUNTERWEIGHT_FIRST_BUTTON, 18 if left_starts else 17, 0)
	_world._receive(COUNTERWEIGHT_SECOND_BUTTON, 17 if left_starts else 18, 0)
	_world._receive(&"apos_0337", 17, 0)
	_world._receive(&"apos_0389", 17, 0)


## Reconcile camera ownership and presentation with the incoming camera state.
func _camera_changed(active: bool, hide_hud: bool, pause_enemies: bool) -> void:
	var source := _presentation._camera
	_mask.visible = active and source != null and bool(source.flags & 0x200)
	camera_changed.emit(active, hide_hud, pause_enemies)


## Release resources and restore state when the city briefing leaves the scene tree.
func _exit_tree() -> void:
	_speech.stop()
	if is_instance_valid(_voice):
		_voice.stop()
		_voice.stream = null
