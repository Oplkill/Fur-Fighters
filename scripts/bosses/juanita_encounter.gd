extends Node3D
## Saving Juanita's source recipients, water attachment and campaign exit.

## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)

const Boss := preload("res://scripts/bosses/juanita_boss.gd")
const Fish := preload("res://scripts/bosses/juanita_fish.gd")
const Cast := preload("res://scripts/bosses/gwynth_cast.gd")
const PathSection := preload("res://scripts/bosses/boss_path_section.gd")
const Crossing := preload("res://scripts/bosses/boss_crossing.gd")
const Presentation := preload("res://scripts/hub_routes.gd")
const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const ASSETS := "res://generated/bosses/dam_bs/"
const ENTRY_CROSSING := &"apos_0065"
const PATH_CARRIER := &"apos_0062"

## Fish variant scene instantiated by the owning node.
@export var fish_variant: PackedScene
## Fish metadata path relative to the owning scene when a node path is expected.
@export var fish_metadata_path: String

var intro_latched := false
var current_enabled := true
var _player: PortCampaignPlayer
var _world: PortAuthoredWorld
var _level: Node3D
var _actors: Dictionary[StringName, PortPlacement] = {}
var _sections: Dictionary[StringName, PortSectionMotion] = {}
var _paths: Dictionary[StringName, PathSection] = {}
var _cast: Array[Cast] = []
var _waiters: Dictionary[StringName, bool] = {}
var _fish_clips: Array
var _presentation := Presentation.new()
var _dialogue := Dialogue.new()
var _entry_crossing := Crossing.new()
var _entry_reference_offset: Vector3
var _clock := 0.0
var _ticks := 0
var _ready_for_play := false
var _recover := false
var _water_offset: Transform3D

@onready var boss: Boss = $Cast/Boss
@onready var water: PortWaterArea = $MovingWater
@onready var current: PortCurrentVolume = $Current
@onready var _subtitle: Label = $Presentation/Subtitle
@onready var _health_bar: ProgressBar = $Presentation/ExposedHealth
@onready var _voice: AudioStreamPlayer = $Voice


## Connect the Juanita encounter to the level scene, the active player, and the authored world.
## Return false when its required bindings cannot be resolved.
func bind(level: Node3D, player: PortCampaignPlayer, world: PortAuthoredWorld,
		tracks: Array[PortScriptTrack], completed: PackedStringArray, recover_intro: bool) -> bool:
	var data := Dialogue.read_object(ASSETS + "manifest.json")
	if data.get("format") != "prototype.juanita.v1" or boss.source_id != &"apos_0001" or boss.parent_id != &"apos_0003":
		return false
	_player = player
	_level = level
	_world = world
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
		if not actor.configure([], _pose(actor.parent_id)):
			return false
	var paths: Array[PackedVector3Array] = []
	for node in level.get_node("AuthoredPaths").get_children():
		var path := node as Path3D
		var points := PackedVector3Array()
		for index in path.curve.point_count:
			points.append(path.to_global(path.curve.get_point_position(index)))
		paths.append(points)
	if not boss.configure(player, paths, data["player_bounds"]):
		return false
	for id: StringName in [&"apos_0030", PATH_CARRIER]:
		var actor := _actors[id]
		if not _sections.has(id):
			return false
		var motion := PathSection.new()
		motion.bind(actor, _sections[id], paths[actor.parameters[1]])
		_paths[id] = motion
	var crossing: PortPlacement = _actors.get(ENTRY_CROSSING)
	if crossing == null or crossing.actor_type != 0xd9ac:
		return false
	var reference: PortPlacement = _actors.get(crossing.parent_id)
	if reference == null or reference.actor_type != 0x494f or reference.parent_id != PATH_CARRIER:
		return false
	_entry_reference_offset = _pose(PATH_CARRIER).affine_inverse() * reference.global_position
	if not _entry_crossing.bind(crossing, tracks, reference.global_position):
		return false
	if not _sections.has(&"apos_0017"):
		return false
	_water_offset = _pose(&"apos_0017").affine_inverse() * water.global_transform
	if fish_variant == null or fish_metadata_path.is_empty():
		return false
	_fish_clips = Dialogue.read_object(fish_metadata_path).get("clips", [])
	if _fish_clips.size() != 2 or _presentation.configure_presentation(_actors, tracks, player) != OK:
		return false
	_presentation.bind_sections(_sections)
	_presentation.camera_changed.connect(camera_changed.emit)
	if not _dialogue.configure(TranslationServer.get_locale(), _subtitle, _voice, "dam_bs",
			ASSETS + "manifest.json", PackedInt32Array([10, 20, 30]), true):
		push_error(_dialogue.fault)
		return false
	var return_anchor := _actors.get(&"apos_0078") as PortPlacement
	if return_anchor == null or return_anchor.actor_type != 0x6d0b or not return_anchor.parent_id.is_empty():
		return false
	var portal := _world._exits.get(&"apos_0026") as PortCampaignExit
	if portal == null:
		return false
	portal.has_return_reference = true
	portal.return_reference = level.to_local(return_anchor.global_position)
	boss.route_selected.connect(_route)
	boss.fish_requested.connect(_fish)
	boss.sound_requested.connect(_cue)
	boss.health_presentation.connect(_present_health)
	for id in _paths:
		_world.claim_story_path(id)
	_world.bind_recipient(receive)
	var won := "dam_bs" in completed
	if won:
		_world._receive(_actors[&"apos_0024"].parent_id, 6, 0)
	if "final_bs" in completed:
		_world._receive(_actors[&"apos_0094"].parent_id, 6, 0)
	intro_latched = recover_intro and not won
	_recover = intro_latched
	_ready_for_play = true
	return true


## Advance the world. Update clock, ticks, and recover.
func advance_world(delta: float) -> void:
	if not _ready_for_play:
		return
	_clock += delta * 30.0
	_ticks = floori(_clock + 0.0000001)
	_clock -= _ticks
	if _ticks == 0:
		_presentation.advance_movers(delta * 30.0, 0, _world._receive)
		return
	if not _dialogue.active:
		for listener in _waiters:
			_world._receive(listener, 38, 0)
		_waiters.clear()
	if _recover:
		_recover = false
		_world._receive(_actors[&"apos_0093"].parent_id, 6, 0)
	for tick in _ticks:
		for path in _paths.values():
			path.advance(_world._receive)
		for actor in _cast:
			actor.tick(_pose(actor.parent_id), _world._receive)
		_update_joint()
		boss.tick(_pose(boss.parent_id))
		for fish: Fish in $Fish.get_children():
			if not fish.is_queued_for_deletion():
				fish.tick(_player, boss.player_center(), _level.water_depth)
		_dialogue.step()
	if not _dialogue.fault.is_empty():
		push_error(_dialogue.fault)
		_dialogue.cancel()
		_ready_for_play = false
		return
	_presentation.advance_movers(delta * 30.0, _ticks, _world._receive)


## Update the Juanita encounter after the authored world step.
func after_world() -> void:
	if _ready_for_play:
		water.global_transform = _pose(&"apos_0017") * _water_offset
		_presentation.advance_camera()
		# D9AC/65 sees the linked reference at its live offset from 1A43/62.
		# SCPT8 stops the carrier and hands the camera back at frame 60.
		var reference := _pose(PATH_CARRIER) * _entry_reference_offset
		_entry_crossing.advance(reference, _ticks, _world._submit)


## Route an incoming message to the Juanita encounter. Return whether this receiver handled it.
func receive(id: StringName, message: int, argument: int) -> bool:
	var actor := _actors.get(id) as PortPlacement
	if actor == null:
		return false
	if message == 42:
		_cue(argument, _pose(id).origin, false)
		return true
	if _presentation.receive(id, message, argument):
		return true
	match actor.actor_type:
		0xc749:
			boss.receive(message)
		0x7f43:
			if message == 6:
				_world._receive(actor.parent_id, 6 if _player.character_index in actor.parameters else 7, 0)
		0x58a6:
			if message in [6, 7]:
				intro_latched = message == 6
		0xd9ac:
			if id != ENTRY_CROSSING:
				return false
			_entry_crossing.receive(message)
		0xe3d:
			if message == 6:
				_dialogue.start(argument if actor.flags & 2 else actor.parameters[0], actor.parameters[2])
			elif message == 7:
				_dialogue.cancel()
		0xbc3f:
			if message == 43:
				_world._receive(id, 37, 0)
				_waiters[id] = true
			else:
				return false
		0x8a97:
			if message in [6, 7]:
				current_enabled = message == 6
		0x9a02:
			(actor as Cast).receive(message, argument)
		0x1a43:
			if _paths.has(id):
				_paths[id].receive(message, argument)
		_: return false
	return true


## Send the selected route to its authored recipient.
func _route(selector: int) -> void:
	_world._receive(boss.parent_id, 6, selector)


## Return the current transform in the coordinate space used by this controller.
func _pose(id: StringName) -> Transform3D:
	if _sections.has(id):
		return _sections[id].global_transform
	var actor := _actors.get(id) as PortPlacement
	return actor.global_transform if actor != null else Transform3D.IDENTITY


## Update the joint. Update origin and global transform.
func _update_joint() -> void:
	for actor in _actors.values():
		if actor.actor_type != 0x5cc4 or actor.parent_id.is_empty():
			continue
		var model := _actors.get(actor.parent_id) as Cast
		if model != null and model.skeleton != null and actor.parameters[0] < model.skeleton.get_bone_count():
			var pose := model.skeleton.get_bone_global_pose(actor.parameters[0])
			pose.origin *= actor.parameters[2] / 128.0
			actor.global_transform = model.global_transform * pose


## Release owned nodes.
func _fish(origin: Vector3, velocity: Vector3, initial: float, surface: bool) -> void:
	var fish := fish_variant.instantiate() as Fish
	$Fish.add_child(fish)
	fish.global_position = origin
	if not fish.configure(_fish_clips, boss._random, velocity, initial, surface):
		fish.queue_free()


## Update value and visible.
func _present_health(amount: int, exposed: bool) -> void:
	_health_bar.value = clampi(amount, 0, 300)
	_health_bar.visible = exposed


## Route the requested source sound cue through the local presentation owner.
func _cue(sample: int, position: Vector3, long_range: bool) -> void:
	if DisplayServer.get_name() == "headless" or _player.view.global_position.distance_to(position) >= 500.0:
		return
	var path := "res://generated/audio/samples/dam_bs/sample_%04d.wav" % sample
	if not ResourceLoader.exists(path, "AudioStreamWAV"):
		return
	var voice := AudioStreamPlayer3D.new()
	voice.stream = load(path) as AudioStreamWAV
	voice.unit_size = 64.0 if long_range else 24.0
	voice.max_distance = 500.0 if long_range else 0.0
	add_child(voice)
	voice.global_position = position
	voice.finished.connect(voice.queue_free)
	voice.play()
