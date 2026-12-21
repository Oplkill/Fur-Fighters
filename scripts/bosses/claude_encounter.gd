extends "res://scripts/bosses/late_boss_encounter.gd"
## Space_BS source flyover, arena admission and victory relay.

const Claude := preload("res://scripts/bosses/claude_boss.gd")
const Crossing := preload("res://scripts/bosses/boss_crossing.gd")
const CROSSING_ID := &"apos_0048"
const LATCH_ID := &"apos_0045"
const HAZARD_ID := &"apos_0059"
const COMPLETED_ID := &"apos_0162"
const HAZARD_CATEGORIES := [0, 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 21]

var _crossing := Crossing.new()
var _ambient_id: StringName
## Named ambience values used by the Claude encounter.
enum Ambience { OFF = 0, FADING_IN = 1, FADING_OUT = 2, DISABLED = 3 }

var _ambient_mode := Ambience.OFF
var _ambient_fade := 0.0
var _hazard_armed := false
var _hazard_enabled := true
var _hazard_clock := 0
var _hazard_period := 0

@onready var boss: Claude = $Cast/Boss
@onready var _ambient: AudioStreamPlayer = $SuitStream


## Connect the Claude encounter to the level scene, the active player, and the authored world. Return
## false when its required bindings cannot be resolved.
func bind(level: Node3D, player: PortCampaignPlayer, world: PortAuthoredWorld,
		tracks: Array[PortScriptTrack], completed: PackedStringArray, recover_intro: bool) -> bool:
	if not _bind_stage(level, player, world, tracks, PackedInt32Array([10, 20, 30, 40, 50, 60])):
		return false
	if not boss.configure(player, _actors, _data):
		return false
	var actor := _actors[CROSSING_ID]
	if not _crossing.bind(actor, tracks, _presentation.camera_position(actor.parent_id)):
		return false
	_ambient_id = StringName(_data["stream"]["id"])
	if _ambient.stream == null or not _paths.has(&"apos_0049"):
		return false
	var audio := _ambient.stream.duplicate() as AudioStreamOggVorbis
	audio.loop = true
	_ambient.stream = audio
	var hazard := _actors[HAZARD_ID]
	_hazard_period = ((hazard.flags >> 4) & 15) * 4 + 1
	_hazard_clock = _hazard_period
	_hazard_armed = bool(hazard.flags & 0x200)
	_hazard_enabled = not bool(hazard.flags & 0x400)
	boss.arena_advanced.connect(func(recipient: StringName, selector: int) -> void:
		_world._receive(recipient, 6, selector))
	boss.cue_requested.connect(func(sample: int, position: Vector3) -> void:
		_cue(sample, position))
	var won := String(level_key) in completed
	if won:
		world._receive(_actors[COMPLETED_ID].parent_id, 6, 0)
	intro_latched = recover_intro and not won
	if intro_latched:
		_retry = _actors[LATCH_ID].parent_id
	return true


## Route an incoming message to the Claude encounter.
func receive(id: StringName, message: int, argument: int) -> bool:
	if id == boss.source_id:
		boss.receive(message)
	elif id == CROSSING_ID:
		_crossing.receive(message)
	elif id == _ambient_id:
		_stream_receive(message)
	elif id == HAZARD_ID:
		if _hazard_enabled and message in [6, 7]:
			_hazard_armed = message == 6
		if message in [17, 18]:
			_hazard_enabled = message == 17
	else:
		return super.receive(id, message, argument)
	return true


## Step chapter. Update volume dB and ambient fade.
func _step_chapter() -> void:
	boss.tick()
	_step_hazard()
	if _ambient_mode in [Ambience.FADING_IN, Ambience.FADING_OUT]:
		var gain := _ambient_fade * _actors[_ambient_id].parameters[2] / 255.0
		_ambient.volume_db = linear_to_db(maxf(0.0001, gain))
		var target := 1.0 if _ambient_mode == Ambience.FADING_IN else 0.0
		_ambient_fade = lerpf(_ambient_fade, target, 0.0625)
		if _ambient_mode == Ambience.FADING_OUT and _ambient_fade < 0.002:
			_stream_receive(4)


## Update the Claude encounter after the authored world step.
func after_world() -> void:
	super.after_world()
	if _ready_for_play:
		_crossing.advance(_presentation.camera_position(_crossing.actor.parent_id), _ticks, _world._submit)


## Perform the stream receive step for the Claude encounter.
func _stream_receive(message: int) -> void:
	match message:
		4, 17, 18:
			_ambient.stop()
			_ambient_mode = Ambience.DISABLED if message == 18 else Ambience.OFF
		6:
			if _ambient_mode != Ambience.DISABLED:
				if _ambient_mode == Ambience.OFF and DisplayServer.get_name() != "headless":
					_ambient.play()
				_ambient_mode = Ambience.FADING_IN
		7:
			if _ambient_mode != Ambience.OFF and _ambient_mode != Ambience.DISABLED:
				_ambient_mode = Ambience.FADING_OUT


## Step hazard. Update hazard clock, amount, and category.
func _step_hazard() -> void:
	_hazard_clock -= 1
	if _hazard_clock > 0:
		return
	_hazard_clock = _hazard_period
	if not _hazard_armed or _player.health <= 0:
		return
	var actor := _actors[HAZARD_ID]
	var root := _player.global_position + Vector3.UP * 0.5
	var point := actor.to_local(root)
	var bounds: Array = _data["player_bounds"][_player.character_index]
	var parameters := actor.parameters
	if point.x + bounds[1] < -parameters[0] / 128.0 or point.x + bounds[0] > 0.0 \
			or point.y + bounds[3] < 0.0 or point.y + bounds[2] > parameters[1] / 128.0 \
			or point.z + bounds[5] < 0.0 or point.z + bounds[4] > parameters[2] / 128.0:
		return
	var center := actor.to_global(Vector3(-parameters[0], parameters[1], parameters[2]) / 256.0)
	var packet := PortDamagePacket.new()
	packet.amount = (9999 if actor.flags & 0x100 else actor.flags & 15) - (8 if actor.flags & 0x800 else 0)
	packet.category = HAZARD_CATEGORIES[parameters[3]]
	packet.source_actor = actor
	packet.receiver = _player
	packet.position = root
	packet.direction = center - root
	packet.deliver()
