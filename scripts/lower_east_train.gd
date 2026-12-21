extends RefCounted
## Lower East Quack train stations, source delay and rescue presentation.

## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)

const Crossing := preload("res://scripts/bosses/boss_crossing.gd")
const Presentation := preload("res://scripts/hub_routes.gd")
const SourceData := preload("res://scripts/cinematics/homew_dialogue.gd")
const CARS := [&"apos_0299", &"apos_0252", &"apos_0253"]
const DOORS := [&"apos_0366", &"apos_0367", &"apos_0368"]
const CAMERAS := [&"apos_0447", &"apos_0448", &"apos_0654"]
const DETECTORS := [&"apos_0449", &"apos_0303", &"apos_0300"]
const TIMERS := [&"apos_0304", &"apos_0301"]
const SOUND := &"apos_0526"
const AUDIO := "res://generated/audio/"

## Named timer state values used by the lower east train.
enum TimerState { STOPPED = 0, RUNNING = 1, HELD = 2 }

## Station-specific timer owned by the train route controller.
class StationTimer:
	var placement: PortPlacement
	var state := TimerState.STOPPED
	var elapsed := 0

	## Initialize the lower east train from the source actor.
	func _init(actor: PortPlacement) -> void:
		placement = actor
		state = TimerState.RUNNING if actor.flags & 1 else TimerState.STOPPED

	## Route an incoming message to the lower east train.
	func receive(message: int) -> void:
		match message:
			6:
				if state != TimerState.RUNNING:
					state = TimerState.RUNNING
					elapsed = 0
			7:
				if state == TimerState.RUNNING:
					state = TimerState.STOPPED
			17: state = TimerState.HELD

	## Advance the lower east train by the supplied simulation ticks.
	func advance(ticks: int, send: Callable) -> void:
		if state != TimerState.RUNNING:
			return
		elapsed += ticks
		if elapsed >= placement.parameters[0]:
			send.call(placement.parent_id, 6, 1)
			if placement.flags & 2:
				elapsed = 0
			else:
				state = TimerState.STOPPED

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _actors: Dictionary[StringName, PortPlacement]
var _sections: Dictionary[StringName, PortSectionMotion] = {}
var _detectors: Dictionary[StringName, Crossing] = {}
var _timers: Dictionary[StringName, StationTimer] = {}
var _presentation := Presentation.new()
var _guide_local := Transform3D.IDENTITY
var _sound_node: AudioStreamPlayer3D
var _samples: Array
var _clock := 0.0


## Connect the lower east train to the authored world, the active player, and the authored script
## tracks. Return false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer,
		tracks: Array[PortScriptTrack]) -> bool:
	_world = world
	_player = player
	_actors = _world._placements
	for id in CARS + DOORS + [&"apos_0489"]:
		var body := world.placement_node(id) as PortSectionMotion
		if body == null:
			return false
		_sections[id] = body
	var selected_tracks: Array[PortScriptTrack] = []
	for track in tracks:
		if track.source_id in [&"scpt_0028", &"scpt_0044", &"scpt_0045"]:
			selected_tracks.append(track)
	if _presentation.configure_presentation(_actors, selected_tracks, player, false) != OK:
		return false
	_presentation.bind_sections(_sections)
	_presentation.camera_changed.connect(camera_changed.emit)
	for id in DETECTORS:
		var actor := _actors[id]
		var detector := Crossing.new()
		if not detector.bind(actor, tracks, world.placement_node(actor.parent_id).global_position):
			return false
		_detectors[id] = detector
	for id in TIMERS:
		_timers[id] = StationTimer.new(_actors[id])
	var relay := _actors[&"apos_0604"]
	_guide_local = _actors[relay.parent_id].global_transform.affine_inverse() * relay.global_transform
	if DisplayServer.get_name() != "headless":
		_bind_audio()
	world.bind_recipient(receive)
	return true


## Advance the lower east train for the supplied frame interval.
func advance(delta: float) -> void:
	_clock += delta * 30.0
	var ticks := int(_clock + 0.0000001)
	_clock -= ticks
	_presentation.advance_movers(delta * 30.0, ticks, _world._receive)
	for timer in _timers.values():
		timer.advance(ticks, _world._receive)
	for crossing in _detectors.values():
		var parent := _world.placement_node(crossing.actor.parent_id)
		crossing.advance(parent.global_position, ticks, _world._submit)
	_presentation.advance_camera()


## Route an incoming message to the lower east train. Return whether this receiver handled it.
func receive(id: StringName, message: int, argument: int) -> bool:
	if _detectors.has(id):
		_detectors[id].receive(message)
	elif _timers.has(id):
		_timers[id].receive(message)
	elif id == SOUND:
		_sound_message(message, argument)
	elif id == &"apos_0604":
		if message == 6:
			var actor := _actors[id]
			var target := _sections[actor.parent_id].global_transform * _guide_local
			_player.begin_authored_guidance(target, actor.parameters[0] / 128.0, actor.parameters[1] - 1.0, true)
	elif id in CAMERAS or id == &"apos_0656":
		return _presentation.receive(id, message, argument)
	else:
		return false
	return true


## Bind the audio. Update samples, sound node, and name.
func _bind_audio() -> void:
	_samples = SourceData.read_object(AUDIO + "manifest.json").get("banks", {}).get("newyk_l2", {}).get("samples", [])
	var emitter := _actors[SOUND]
	_sound_node = AudioStreamPlayer3D.new()
	_sound_node.name = &"TrainSound"
	_sound_node.bus = &"Effects"
	_sound_node.unit_size = 24.0
	var local := _actors[emitter.parent_id].global_transform.affine_inverse() * emitter.global_transform
	_sections[emitter.parent_id].add_child(_sound_node)
	_sound_node.transform = local


## Update stream, loop mode, and loop end.
func _sound_message(message: int, selector: int) -> void:
	if _sound_node == null:
		return
	if message in [4, 7]:
		_sound_node.stop()
		_sound_node.stream = null
	if message == 6 and selector > 0:
		for sample: Dictionary in _samples:
			if int(sample["slot_one_based"]) != selector:
				continue
			var audio := load(AUDIO + str(sample["path"])) as AudioStreamWAV
			if audio == null:
				return
			if int(sample["source_record"][0]) & 8:
				audio = audio.duplicate() as AudioStreamWAV
				audio.loop_mode = AudioStreamWAV.LOOP_FORWARD
				audio.loop_end = int(sample["frames"])
			_sound_node.stream = audio
			_sound_node.play()
			break
