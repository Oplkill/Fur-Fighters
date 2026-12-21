extends Node3D
## Saving Gwynth, tied to the level's editable APOS and SCPT tracks.

## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)

const Boss := preload("res://scripts/bosses/gwynth_boss.gd")
const Cast := preload("res://scripts/bosses/gwynth_cast.gd")
const Effects := preload("res://scripts/bosses/gwynth_effects.gd")
const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const Presentation := preload("res://scripts/hub_routes.gd")
const Crossing := preload("res://scripts/bosses/boss_crossing.gd")
const ASSETS := "res://generated/bosses/newyk_bs/"
const BOSS_ID := &"apos_0006"
const ENTRY_CROSSING := &"apos_0179"
const HELICOPTER_DOOR := &"apos_0108"
const TWEEK_CHANGER := &"apos_0000"
const ACTIVE_LINE_IDS := [10, 20, 30, 40, 50, 60]

var intro_latched := false
var _actors: Dictionary[StringName, PortPlacement] = {}
var _sections: Dictionary[StringName, PortSectionMotion] = {}
var _cast: Array[Cast] = []
var _volumes: Dictionary[StringName, Vector2i] = {}
var _winds: Dictionary[StringName, bool] = {}
var _waiters: Dictionary[StringName, bool] = {}
var _player: PortCampaignPlayer
var _world: PortAuthoredWorld
var _presentation := Presentation.new()
var _entry_crossing := Crossing.new()
var _dialogue := Dialogue.new()
var _player_bounds: Array
var _clock := 0.0
var _tracks: int
var _ready_for_play := false
var _resume_intro := false
var _path_actor: PortPlacement
var _path: PackedVector3Array
var _path_offset: Vector3
var _path_cursor := 0.0
var _path_running := false

@onready var boss: Boss = $Cast/Boss
@onready var _effects: Effects = $Effects
@onready var _subtitle: Label = $Presentation/Subtitle
@onready var _voice: AudioStreamPlayer = $Voice


## Connect the Gwynth encounter to the level scene, the active player, and the authored world. Return
## false when its required bindings cannot be resolved.
func bind(level: Node3D, player: PortCampaignPlayer, world: PortAuthoredWorld,
		tracks: Array[PortScriptTrack], completed: bool, recover_intro: bool) -> bool:
	var assets := Dialogue.read_object(ASSETS + "manifest.json")
	if assets.get("format") != "prototype.gwynth.v1" or boss.source_id != BOSS_ID or boss.parent_id != &"apos_0077":
		return false
	_player = player
	_world = world
	_player_bounds = assets["player_bounds"]
	for node in level.get_node("Placements").get_children():
		var actor := node as PortPlacement
		if actor == null:
			continue
		_actors[actor.source_id] = actor
		if actor.actor_type == 0x12e4:
			_volumes[actor.source_id] = Vector2i(int(not bool(actor.flags & 2)), 0)
		elif actor.actor_type == 0x1221:
			_winds[actor.source_id] = not bool(actor.flags & 4)
	var machinery := level.get_node_or_null("Machinery")
	if machinery == null:
		return false
	for child in machinery.get_children():
		if child is PortSectionMotion:
			var section := child as PortSectionMotion
			_sections[section.placement_id] = section
	for child in $Cast.get_children():
		var actor := child as PortPlacement
		_actors[actor.source_id] = actor
		if actor is Cast:
			_cast.push_front(actor as Cast)
	for actor in _cast:
		if not actor.configure(assets["general_rates"], _pose(actor.parent_id)):
			return false
	var paths: Array[PackedVector3Array] = []
	for node in level.get_node("AuthoredPaths").get_children():
		var path := node as Path3D
		var points := PackedVector3Array()
		for index in path.curve.point_count:
			points.append(path.to_global(path.curve.get_point_position(index)))
		paths.append(points)
	if not boss.configure(player, paths):
		return false
	_path_actor = _actors.get(&"apos_0177") as PortPlacement
	if _path_actor == null or not _sections.has(_path_actor.source_id):
		return false
	_path = paths[_path_actor.parameters[1]]
	_path_cursor = Motion.nearest(_path, _path_actor.global_position)
	_path_offset = _path_actor.global_basis.inverse() * (Motion.sample(_path, _path_cursor) - _path_actor.global_position)
	_path_running = bool(_path_actor.flags & 1)
	var crossing: PortPlacement = _actors.get(ENTRY_CROSSING)
	if crossing == null or crossing.actor_type != 0xd9ac or crossing.parent_id != _path_actor.source_id \
			or not _entry_crossing.bind(crossing, tracks, _pose(crossing.parent_id).origin):
		return false
	if _presentation.configure_presentation(_actors, tracks, player) != OK:
		return false
	_presentation.bind_sections(_sections)
	_presentation.camera_changed.connect(camera_changed.emit)
	if not _dialogue.configure(TranslationServer.get_locale(), _subtitle, _voice, "newyk_bs",
			ASSETS + "manifest.json", PackedInt32Array(ACTIVE_LINE_IDS)):
		push_error(_dialogue.fault)
		return false
	if not _effects.configure(assets, ASSETS, player, boss, boss._random, boss._particle_random, boss.receive):
		return false
	boss.route_selected.connect(_route)
	boss.sound_requested.connect(_effects.sound)
	boss.breath_requested.connect(_effects.breath)
	boss.fireball_requested.connect(_effects.fireball)
	_world.claim_story_path(_path_actor.source_id)
	_world.bind_recipient(receive)
	if _sections.has(HELICOPTER_DOOR):
		level.connect(&"character_changed", _open_helicopter_after_change)
		if _player.character_index == PortCharacterProfile.Character.TWEEK:
			_world._receive(HELICOPTER_DOOR, 6, 0)
			_sections[HELICOPTER_DOOR].settle_at_goal()
	if completed:
		_world._receive(_actors[&"apos_0085"].parent_id, 6, 0)
	intro_latched = recover_intro and not completed
	_resume_intro = intro_latched
	_ready_for_play = true
	return true


## Open helicopter after change.
func _open_helicopter_after_change(changer: PortCharacterChanger) -> void:
	if changer.source_id == TWEEK_CHANGER and _player.character_index == PortCharacterProfile.Character.TWEEK:
		_world._receive(HELICOPTER_DOOR, 6, 0)


## Advance the world. Update clock, tracks, and resume intro.
func advance_world(delta: float) -> void:
	if not _ready_for_play:
		return
	_clock += delta * 30.0
	_tracks = floori(_clock + 0.0000001)
	_clock -= _tracks
	if _tracks == 0:
		_presentation.advance_movers(delta * 30.0, 0, _world._receive)
		return
	if not _dialogue.active:
		for listener in _waiters:
			_world._receive(listener, 38, 0)
		_waiters.clear()
	if _resume_intro:
		_resume_intro = false
		_world._receive(_actors[&"apos_0199"].parent_id, 6, 0)
	for tick in _tracks:
		_advance_path()
		for actor in _cast:
			actor.tick(_pose(actor.parent_id), _world._receive)
		_update_joint()
		boss.tick()
		_effects.tick()
		for id in _volumes:
			if _volumes[id].y:
				_damage_at(_actors[id])
		_dialogue.step()
	if not _dialogue.fault.is_empty():
		push_error(_dialogue.fault)
		_dialogue.cancel()
		_ready_for_play = false
		return
	_player.set_authored_wind(_wind_at())
	_presentation.advance_movers(delta * 30.0, _tracks, _world._receive)


## Advance the camera.
func advance_camera() -> void:
	if _ready_for_play:
		_presentation.advance_camera()
		# D9AC/179 watches the path carrier, then SCPT14 releases 6DE3/178.
		_entry_crossing.advance(_pose(_entry_crossing.actor.parent_id).origin, _tracks, _world._submit)


## Route an incoming message to the Gwynth encounter. Return whether this receiver handled it.
func receive(id: StringName, message: int, argument: int) -> bool:
	var actor := _actors.get(id) as PortPlacement
	if actor == null:
		return false
	if message == 42:
		_effects.cue_index(argument, _pose(id).origin)
		return true
	if _presentation.receive(id, message, argument):
		return true
	match actor.actor_type:
		0xe6ca:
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
		0xb61e:
			if message == 6:
				_player.begin_authored_flight(actor.global_transform, actor.parameters[0], actor.parameters[1])
		0x12e4:
			var switches := _volumes[id]
			if switches.x and message in [6, 7]:
				switches.y = int(message == 6)
			if message in [17, 18]:
				switches.x = int(message == 17)
			_volumes[id] = switches
		0x1221:
			if message in [6, 7]:
				_winds[id] = message == 6
		0x9a02, 0xb30:
			(actor as Cast).receive(message, argument)
		0x1a43:
			if actor == _path_actor and message in [6, 7]:
				_path_running = message == 6
		0x73b0:
			if message in [6, 7] and _sections.has(actor.parent_id):
				_sections[actor.parent_id].retire()
		0x6d0b:
			if message == 6 and actor.parameters[0] == 255:
				_effects.cue_index(argument, _pose(id).origin)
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
	var joint := _actors.get(&"apos_0161") as PortPlacement
	var parent := _actors.get(joint.parent_id) as Cast
	if parent != null and parent.skeleton != null and joint.parameters[0] < parent.skeleton.get_bone_count():
		var pose := parent.skeleton.get_bone_global_pose(joint.parameters[0])
		pose.origin *= joint.parameters[2] / 128.0
		joint.global_transform = parent.global_transform * pose


## Advance the path. Update path running, path cursor, and global transform.
func _advance_path() -> void:
	var speed := _path_actor.parameters[2] / 128.0 if _path_running else 0.0
	var look_ahead := _path_actor.parameters[3] / 128.0
	var next := Motion.advance(_path, _path_cursor, speed)
	var lead := Motion.advance(_path, next, look_ahead)
	if speed > 0.0 and (lead < _path_cursor or lead > float(_path.size() - 1)):
		_path_running = false
		lead = float(_path.size() - 1)
		next = Motion.advance(_path, lead, -look_ahead)
	_path_cursor = next
	var location := Motion.sample(_path, next)
	var tangent := Motion.sample(_path, lead) - location
	var basis := Motion.facing(tangent, Vector3.UP, _path_actor.global_basis)
	var at := Transform3D(basis, location - basis * _path_offset)
	_path_actor.global_transform = at
	_sections[_path_actor.source_id].global_transform = at


## Perform the damage at step for the Gwynth encounter.
func _damage_at(actor: PortPlacement) -> void:
	if _player.health <= 0:
		return
	var root := _player.global_position + Vector3.UP * 0.5
	var location := actor.to_local(root)
	var p := actor.parameters
	var bounds: Array = _player_bounds[_player.character_index]
	var hit := (
		location.x + float(bounds[1]) >= -p[0] / 128.0 and location.x + float(bounds[0]) <= 0.0
		and location.y + float(bounds[3]) >= 0.0 and location.y + float(bounds[2]) <= p[1] / 128.0
		and location.z + float(bounds[5]) >= 0.0 and location.z + float(bounds[4]) <= p[2] / 128.0
	)
	if hit:
		var center := actor.to_global(Vector3(-p[0], p[1], p[2]) / 256.0)
		_effects.hurt_player(4, root, center - root)


## Return the wind at from the current state.
func _wind_at() -> Vector3:
	var bounds: Array = _player_bounds[_player.character_index]
	var middle := Vector3(bounds[0] + bounds[1], bounds[2] + bounds[3], bounds[4] + bounds[5]) * 0.5
	var center := _player.rescue_pose() * middle
	var force := Vector3.ZERO
	for id in _winds:
		if not _winds[id]:
			continue
		var actor := _actors[id]
		var local := actor.to_local(center)
		var p := actor.parameters
		var inside := (
			local.x >= -p[0] / 128.0 and local.x <= 0.0
			and local.y >= 0.0 and local.y <= p[1] / 128.0
			and local.z >= 0.0 and local.z <= p[2] / 128.0
		)
		if inside:
			force += actor.global_basis.z * (p[3] / 128.0)
	return force
