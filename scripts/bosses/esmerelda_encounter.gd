extends "res://scripts/bosses/late_boss_encounter.gd"
## Source admission, moving supports and 66B6 shell/world dispatch.

const Esmerelda := preload("res://scripts/bosses/esmerelda_boss.gd")
const Crossing := preload("res://scripts/bosses/boss_crossing.gd")
const Hazard := preload("res://scripts/bosses/boss_hazard.gd")
const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const EXIT_GUARD := &"apos_0030"
const CROSSING_ID := &"apos_0096"
const LATCH_ID := &"apos_0095"
const SECTION_HIT_MASK := 8

## Shell record owned by the Esmerelda encounter.
class Shell:
	var visual: Node3D
	var velocity: Vector3
	var age := 0

## Shell scene scene instantiated by the owning node.
@export var shell_scene: PackedScene

var _crossing := Crossing.new()
var _hazards: Dictionary[StringName, Hazard] = {}
var _shells: Array[Shell] = []

@onready var boss: Esmerelda = $Cast/Boss


## Connect the Esmerelda encounter to the level scene, the active player, and the authored world.
## Return false when its required bindings cannot be resolved.
func bind(level: Node3D, player: PortCampaignPlayer, world: PortAuthoredWorld,
		tracks: Array[PortScriptTrack], completed: PackedStringArray, recover_intro: bool) -> bool:
	if not _bind_stage(level, player, world, tracks, PackedInt32Array([10, 20, 30, 40])):
		return false
	if shell_scene == null or not boss.configure(player, _actors, _data):
		return false
	for id: StringName in [&"apos_0001", &"apos_0015", &"apos_0011", &"apos_0018"]:
		if not _sections.has(id):
			return false
	for actor: PortPlacement in _actors.values():
		if actor.actor_type == 0x12e4:
			_hazards[actor.source_id] = Hazard.new(actor)
	var crossing_actor := _actors[CROSSING_ID]
	if not _crossing.bind(crossing_actor, tracks, _presentation.camera_position(crossing_actor.parent_id)):
		return false
	boss.route_selected.connect(func(recipient: StringName, selector: int) -> void:
		_world._receive(recipient, 6, selector))
	boss.cue_requested.connect(_boss_cue)
	boss.shell_requested.connect(_add_shell)
	var won := String(level_key) in completed
	if won:
		world._receive(_actors[EXIT_GUARD].parent_id, 6, 0)
	intro_latched = recover_intro and not won
	if intro_latched:
		_retry = _actors[LATCH_ID].parent_id
	return true


## Route an incoming message to the Esmerelda encounter.
func receive(id: StringName, message: int, argument: int) -> bool:
	if id == boss.source_id:
		boss.receive(message, argument)
	elif id == CROSSING_ID:
		_crossing.receive(message)
	elif _hazards.has(id):
		_hazards[id].receive(message)
	else:
		return super.receive(id, message, argument)
	return true


## Step chapter.
func _step_chapter() -> void:
	boss.tick()
	_step_shells()
	for trigger: Hazard in _hazards.values():
		trigger.tick(_player, _data["player_bounds"][_player.character_index])


## Update the Esmerelda encounter after the authored world step.
func after_world() -> void:
	super.after_world()
	if _ready_for_play:
		_crossing.advance(_presentation.camera_position(_crossing.actor.parent_id), _ticks, _world._submit)


## Perform the boss cue step for the Esmerelda encounter.
func _boss_cue(sample: int, position: Vector3, global_bank: bool) -> void:
	_cue(sample, position, Vector2(24.0, 0.0), "furfighters" if global_bank else "")


## Add a shell. Update visual, velocity, and global transform.
func _add_shell(position: Vector3, velocity: Vector3) -> void:
	var shell := Shell.new()
	shell.visual = shell_scene.instantiate() as Node3D
	shell.velocity = velocity
	$Shells.add_child(shell.visual)
	var basis := Motion.facing(velocity, Vector3.UP, Basis.IDENTITY).scaled(Vector3.ONE * 0.4)
	shell.visual.global_transform = Transform3D(basis, position)
	_shells.append(shell)


## Step shells. Update hit from inside, hit back faces, and amount.
func _step_shells() -> void:
	var index := _shells.size() - 1
	while index >= 0:
		var shell := _shells[index]
		var from := shell.visual.global_position
		var to := from + shell.velocity
		var query := PhysicsRayQueryParameters3D.create(from, to, SECTION_HIT_MASK | _player.collision_layer)
		query.hit_from_inside = true
		query.hit_back_faces = true
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			var receiver := hit["collider"] as Node3D
			if receiver != _player:
				while receiver != null and not receiver.has_method(&"receive_damage"):
					receiver = receiver.get_parent_node_3d()
			if receiver != null:
				var packet := PortDamagePacket.new()
				packet.amount = 5
				packet.category = 0
				packet.source_actor = boss
				packet.enemy_attack = true
				packet.receiver = receiver
				packet.position = hit["position"]
				packet.direction = shell.velocity
				packet.surface_normal = hit["normal"]
				packet.deliver()
		shell.age += 1
		if shell.age >= 50 or not hit.is_empty():
			shell.visual.queue_free()
			_shells.remove_at(index)
		else:
			shell.visual.global_position = to
		index -= 1
