extends Node3D
## Shared authored cast, cameras, paths and dialogue waits for late boss chapters.

## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)
## Requests ending from the owning scene.
signal ending_requested

const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const Cast := preload("res://scripts/bosses/gwynth_cast.gd")
const PathSection := preload("res://scripts/bosses/boss_path_section.gd")
const Presentation := preload("res://scripts/hub_routes.gd")
const ASSETS := "res://generated/bosses/%s/manifest.json"
const SAMPLES := "res://generated/audio/samples/%s/sample_%04d.wav"

## Canonical map key used for resource lookup and campaign routing.
@export var level_key: StringName

var intro_latched := false
var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _actors: Dictionary[StringName, PortPlacement] = {}
var _sections: Dictionary[StringName, PortSectionMotion] = {}
var _paths: Dictionary[StringName, PathSection] = {}
var _cast: Array[Cast] = []
var _joint_points: Array[PortPlacement] = []
var _linked_points: Dictionary[StringName, Transform3D] = {}
var _translation_offsets: Dictionary[StringName, Vector3] = {}
var _sound_selectors: Dictionary[StringName, int] = {}
var _effect_outputs: Dictionary[StringName, AudioStreamPlayer3D] = {}
var _waiters: Dictionary[StringName, bool] = {}
var _presentation := Presentation.new()
var _dialogue := Dialogue.new()
var _data: Dictionary
var _tick_credit := 0.0
var _ticks := 0
var _ready_for_play := false
var _retry: StringName

@onready var _subtitle: Label = $Presentation/Subtitle
@onready var _voice: AudioStreamPlayer = $Voice


## Initialize the late boss encounter from its available scene data. Return false when its required
## bindings cannot be resolved.
func bind(_level: Node3D, _character: PortCampaignPlayer, _source_world: PortAuthoredWorld,
		_tracks: Array[PortScriptTrack], _completed: PackedStringArray, _recover_intro: bool) -> bool:
	return false


## Restore latches.
func restore_latches(_identifiers: PackedStringArray) -> void:
	pass


## Return the active latches from the current state.
func active_latches() -> PackedStringArray:
	return PackedStringArray()


## Bind the stage. Return whether the request succeeded. Return [code]false[/code] when there is no
## machinery.
func _bind_stage(level: Node3D, player: PortCampaignPlayer, world: PortAuthoredWorld,
		tracks: Array[PortScriptTrack], required_lines: PackedInt32Array, variants := false) -> bool:
	var manifest := ASSETS % level_key
	_data = Dialogue.read_object(manifest)
	if _data.get("format") != "prototype.late_boss.v1" or _data.get("level_key") != String(level_key):
		return false
	_world = world
	_player = player
	for node in level.get_node("Placements").get_children():
		var actor := node as PortPlacement
		if actor != null:
			_actors[actor.source_id] = actor
	for child in $Cast.get_children():
		var actor := child as PortPlacement
		_actors[actor.source_id] = actor
		if actor is Cast:
			_cast.push_front(actor as Cast)
	var machinery := level.get_node_or_null("Machinery")
	if machinery == null:
		return false
	for body in machinery.get_children():
		var section := body as PortSectionMotion
		if section != null:
			_sections[section.placement_id] = section
	for actor in _cast:
		if not actor.configure(_data.get("general_rates", []), _pose(actor.parent_id)):
			return false
	var paths: Array[PackedVector3Array] = []
	var paths_node := level.get_node_or_null("AuthoredPaths")
	if paths_node != null:
		for path: Path3D in paths_node.get_children():
			var points := PackedVector3Array()
			for index in path.curve.point_count:
				points.append(path.to_global(path.curve.get_point_position(index)))
			paths.append(points)
	for actor: PortPlacement in _actors.values():
		if actor.actor_type == 0x1a43 and _sections.has(actor.source_id):
			var index := actor.parameters[1]
			if index < 0 or index >= paths.size():
				return false
			var path := PathSection.new()
			path.bind(actor, _sections[actor.source_id], paths[index])
			_paths[actor.source_id] = path
		elif actor.actor_type == 0x5cc4:
			var actor_parent := _actors.get(actor.parent_id) as Cast
			if actor_parent == null or actor_parent.skeleton == null:
				continue
			var bone := actor.parameters[0]
			if bone < actor_parent.skeleton.get_bone_count():
				_joint_points.append(actor)
		elif actor.actor_type == 0x494f and _actors.has(actor.parent_id):
			_linked_points[actor.source_id] = _pose(actor.parent_id).affine_inverse() * actor.global_transform
			if actor.flags & 2:
				_translation_offsets[actor.source_id] = actor.global_position - _pose(actor.parent_id).origin
	if _presentation.configure_presentation(_actors, tracks, player) != OK:
		return false
	_presentation.bind_sections(_sections)
	_presentation.camera_changed.connect(camera_changed.emit)
	if not _dialogue.configure(TranslationServer.get_locale(), _subtitle, _voice, String(level_key),
			manifest, required_lines, true, variants):
		push_error(_dialogue.fault)
		return false
	for id in _paths:
		_world.claim_story_path(id)
	_world.bind_recipient(receive)
	_ready_for_play = true
	return true


## Advance the world. Update tick credit, ticks, and retry.
func advance_world(delta: float) -> void:
	if not _ready_for_play:
		return
	_tick_credit += delta * 30.0
	_ticks = floori(_tick_credit + 0.0000001)
	_tick_credit -= _ticks
	if _ticks > 0:
		if not _dialogue.active:
			for listener in _waiters:
				_world._receive(listener, 38, 0)
			_waiters.clear()
		if not _retry.is_empty():
			var recipient := _retry
			_retry = &""
			_world._receive(recipient, 6, 0)
		for tick in _ticks:
			for path in _paths.values():
				path.advance(_world._receive)
			for actor in _cast:
				actor.tick(_pose(actor.parent_id), _world._receive)
			for actor in _joint_points:
				var parent := _actors[actor.parent_id] as Cast
				var joint := parent.skeleton.get_bone_global_pose(actor.parameters[0])
				joint.origin *= actor.parameters[2] / 128.0
				actor.global_transform = parent.global_transform * joint
			_dialogue.step()
			_step_chapter()
	if not _dialogue.fault.is_empty():
		push_error(_dialogue.fault)
		_dialogue.cancel()
		_ready_for_play = false
		return
	_presentation.advance_movers(delta * 30.0, _ticks, _world._receive)


## Update the late boss encounter after the authored world step.
func after_world() -> void:
	if _ready_for_play:
		for id in _linked_points:
			var actor := _actors[id]
			var parent := _pose(actor.parent_id)
			var pose := parent * _linked_points[id]
			if actor.flags & 2:
				pose.origin = parent.origin + _translation_offsets[id]
			if actor.flags & 1:
				pose.basis = actor.global_basis
			actor.global_transform = pose
		_presentation.advance_camera()


## Route an incoming message to the late boss encounter. Return whether this receiver handled it.
func receive(id: StringName, message: int, argument: int) -> bool:
	var actor := _actors.get(id) as PortPlacement
	if actor == null:
		return false
	if message == 42:
		_play_script_sample(argument, _pose(id).origin, Vector2(32.0, 0.0))
		return true
	if _presentation.receive(id, message, argument):
		return true
	match actor.actor_type:
		0x58a6:
			if message in [6, 7]:
				intro_latched = message == 6
		0xe3d:
			if message == 6:
				_dialogue.start(argument if actor.flags & 2 else actor.parameters[0], actor.parameters[2], _player.character_index)
			elif message == 7:
				_dialogue.cancel()
		0xfb99:
			if message in [6, 7]:
				_player.set_authored_talking(message == 6)
		0xbc3f:
			if message == 43:
				_world._receive(id, 37, 0)
				_waiters[id] = true
			else:
				return false
		0x9a02, 0xe195, 0x0b30:
			(actor as Cast).receive(message, argument)
		0x1a43:
			if not _paths.has(id):
				return false
			_paths[id].receive(message, argument)
		0x6d0b:
			_script_sound(actor, message, argument, actor.parameters[1])
		_: return false
	return true


## Step chapter.
func _step_chapter() -> void:
	pass


## Return the current transform in the coordinate space used by this controller.
func _pose(id: StringName) -> Transform3D:
	if _sections.has(id):
		return _sections[id].global_transform
	var actor := _actors.get(id) as PortPlacement
	return actor.global_transform if actor != null else Transform3D.IDENTITY


## Release owned nodes.
func _script_sound(actor: PortPlacement, message: int, argument: int, category: int) -> void:
	var id := actor.source_id
	if message == 39:
		_sound_selectors[id] = ((argument + 128) & 255) - 128
		return
	if DisplayServer.get_name() == "headless" or message not in [4, 6, 7]:
		return
	if _effect_outputs.has(id):
		var previous := _effect_outputs[id]
		previous.stop()
		previous.queue_free()
		_effect_outputs.erase(id)
	if message != 6:
		return
	var selector := int(_sound_selectors.get(id, -1))
	if selector == -1:
		selector = argument
	var effect_ranges: Array = _data["effect_ranges"]
	if category not in range(effect_ranges.size()):
		return
	var distance := Vector2(effect_ranges[category][0], effect_ranges[category][1])
	var output := _play_script_sample(selector, _pose(id).origin, distance)
	if output != null and (output.stream as AudioStreamWAV).loop_mode != AudioStreamWAV.LOOP_DISABLED:
		_effect_outputs[id] = output


## Play the script sample. Return [code]null[/code] when [code]selector < 0 or
## DisplayServer.get_name() == "headless"[/code].
func _play_script_sample(selector: int, position: Vector3, distance: Vector2) -> AudioStreamPlayer3D:
	if selector < 0 or DisplayServer.get_name() == "headless":
		return null
	var bank := String(level_key) if selector > 0 else "furfighters"
	var sample := maxi(0, selector - 1)
	var record := _dialogue.sample(bank, sample)
	if record.is_empty():
		return null
	var loop_frames := int(record["frames"]) if int(record["source_record"][0]) & 8 else 0
	return _cue(sample, position, distance, bank, loop_frames)


## Route the requested source sound cue through the local presentation owner.
func _cue(sample: int, position: Vector3, attenuation := Vector2(24.0, 0.0), bank := "",
		loop_frames := 0) -> AudioStreamPlayer3D:
	if DisplayServer.get_name() == "headless":
		return null
	var path := SAMPLES % [String(level_key) if bank.is_empty() else bank, sample]
	if not ResourceLoader.exists(path, "AudioStreamWAV"):
		return null
	var voice := AudioStreamPlayer3D.new()
	voice.bus = &"Effects"
	var clip := load(path) as AudioStreamWAV
	if loop_frames > 0:
		clip = clip.duplicate() as AudioStreamWAV
		clip.loop_mode = AudioStreamWAV.LOOP_FORWARD
		clip.loop_end = loop_frames
	voice.stream = clip
	voice.unit_size = attenuation.x
	voice.max_distance = attenuation.y
	add_child(voice)
	voice.global_position = position
	voice.finished.connect(voice.queue_free)
	voice.play()
	return voice
