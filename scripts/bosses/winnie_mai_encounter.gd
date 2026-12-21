extends "res://scripts/bosses/late_boss_encounter.gd"
## Angkr_BS paired boss recipients, water, flyover and authored travel.

const Winnie := preload("res://scripts/bosses/winnie_boss.gd")
const Mai := preload("res://scripts/bosses/mai_boss.gd")
const Crossing := preload("res://scripts/bosses/boss_crossing.gd")
const CROSSING_ID := &"apos_0122"
const LATCH_ID := &"apos_0105"
const COMPLETION_ID := &"apos_0027"

var _crossing := Crossing.new()
var _phase_channels: Array[AudioStreamPlayer3D] = []

@onready var winnie: Winnie = $Cast/Winnie
@onready var mai: Mai = $Cast/Mai


## Connect the Winnie Mai encounter to the level scene, the active player, and the authored world.
## Return false when its required bindings cannot be resolved.
func bind(level: Node3D, player: PortCampaignPlayer, world: PortAuthoredWorld,
		tracks: Array[PortScriptTrack], completed: PackedStringArray, recover_intro: bool) -> bool:
	if not _bind_stage(level, player, world, tracks, PackedInt32Array([10, 20, 30, 40, 50, 60, 70])):
		return false
	if not winnie.configure(player, _actors.get(winnie.parent_id), _data):
		return false
	var surfaces: Array[Node] = get_children()
	for section in _sections.values():
		surfaces.append(section)
		surfaces.append_array(section.get_children())
	if not mai.configure(player, winnie, level.water_depth, level.water_crossing, _data, surfaces):
		return false
	var actor := _actors[CROSSING_ID]
	if not _crossing.bind(actor, tracks, _presentation.camera_position(actor.parent_id)):
		return false
	winnie.route_selected.connect(func(recipient: StringName, selector: int) -> void:
		_world._receive(recipient, 6, selector))
	mai.parent_notified.connect(func(id: StringName) -> void: _world._receive(id, 6, 0))
	winnie.cue_requested.connect(_winnie_cue)
	mai.cue_requested.connect(_mai_cue)
	var won := String(level_key) in completed
	if won:
		world._receive(_actors[COMPLETION_ID].parent_id, 6, 0)
	intro_latched = recover_intro and not won
	if intro_latched:
		_retry = _actors[LATCH_ID].parent_id
	return true


## Route an incoming message to the Winnie Mai encounter.
func receive(id: StringName, message: int, argument: int) -> bool:
	if id == winnie.source_id:
		winnie.receive(message)
	elif id == mai.source_id:
		mai.receive(message)
	elif id == CROSSING_ID:
		_crossing.receive(message)
	else:
		return super.receive(id, message, argument)
	return true


## Step chapter. Release owned nodes.
func _step_chapter() -> void:
	# These placements share their priority, so the child updates before its parent.
	mai.tick()
	winnie.tick()
	for index in range(_phase_channels.size() - 1, -1, -1):
		var channel := _phase_channels[index]
		if channel.global_position.distance_to(_player.view.global_position) > 500.0:
			channel.stop()
			channel.queue_free()
			_phase_channels.remove_at(index)


## Update the Winnie Mai encounter after the authored world step.
func after_world() -> void:
	super.after_world()
	if _ready_for_play:
		_crossing.advance(_presentation.camera_position(_crossing.actor.parent_id), _ticks, _world._submit)


## Perform the winnie cue step for the Winnie Mai encounter.
func _winnie_cue(sample: int, position: Vector3) -> void:
	var record := _dialogue.sample(String(level_key), sample)
	var loop_frames := int(record.get("frames", 0)) if sample == 16 else 0
	var output := _cue(sample, position, Vector2(64.0, 500.0), "", loop_frames)
	if loop_frames > 0 and output != null:
		_phase_channels.append(output)


## Perform the mai cue step for the Winnie Mai encounter.
func _mai_cue(sample: int, position: Vector3, global_bank: bool) -> void:
	_cue(sample, position, Vector2(24.0, 0.0) if global_bank else Vector2(48.0, 360.0),
		"furfighters" if global_bank else "")
