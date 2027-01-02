extends Node3D
## The Museum connects its own input, physical crossings and composite actors to editable SCPT.

const SourceSection := preload("res://scripts/machinery/source_section.gd")
const BulletEmitter := preload("res://scripts/machinery/native_bullet_emitter.gd")
const LevelMemory := preload("res://scripts/machinery/level_memory.gd")
const Crossing := preload("res://scripts/bosses/boss_crossing.gd")
const HubRoutes := preload("res://scripts/hub_routes.gd")
const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const SourcePose := preload("res://scripts/cinematics/cinematic_motion.gd")
const ReleasedChild := preload("res://scripts/museum/released_child.gd")
const RescueAudio := preload("res://scripts/rescue_audio.gd")
const SecurityActor := preload("res://scripts/world_quack/security_actor.gd")
const Beam := preload("res://scripts/vab/beam.gd")
const Shot := preload("res://scripts/combat/projectile.gd")
const Weapon := preload("res://scripts/combat/weapon.gd")
const PLAYER_EXPLOSIVES := [
	Weapon.Id.GRENADE_LAUNCHER, Weapon.Id.CLUSTER_LAUNCHER,
	Weapon.Id.ROCKET_LAUNCHER, Weapon.Id.HOMING_LAUNCHER,
]

const INPUT_OWNER := &"apos_0129"
const ATTACHED_CHILD := &"apos_0124"
const CHILD_CAMERA := &"apos_0383"
const DIAL_POINT := &"apos_0133"
const BOULDER := &"apos_0022"
const BOULDER_SWITCH := &"apos_0243"
const LASER_ALARM := &"apos_0081"
const STATUE_GUNS := [&"apos_0403", &"apos_0404"]
const DIAMOND_GUNS := [&"apos_0085", &"apos_0218", &"apos_0224"]
const WeaponEffects := preload("res://scripts/combat/weapon_effects.gd")
const DIAMOND_AIM_JOINTS := [&"apos_0219", &"apos_0220", &"apos_0225", &"apos_0226"]
const DIAMOND_AMMO_BELTS := [&"apos_0214", &"apos_0507", &"apos_0228"]
const DIAMOND_HATCHES := [&"apos_0232", &"apos_0233", &"apos_0235"]
const HATCH_OPEN := preload("res://generated/audio/samples/newyk_l3/sample_0001.wav")
const HATCH_IMPACT := preload("res://generated/audio/samples/newyk_l3/sample_0002.wav")
const EXHIBIT_GUNS := DIAMOND_GUNS + STATUE_GUNS
const RETIREMENT_LINKS := [
	&"apos_0406", &"apos_0413", &"apos_0453", &"apos_0456", &"apos_0485", &"apos_0685"
]

## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)
## Notifies listeners of the memory written event.
signal memory_written(pid: int)

## Stable placement IDs and their persistent memory ordinals.
@export var memory_ids: Dictionary[StringName, int]
## Beam strip used by the Museum level.
@export var beam_strip: ShaderMaterial
## Beam impact used by the Museum level.
@export var beam_impact: ShaderMaterial

@onready var _caption: Label = $Captions/Subtitle
@onready var _voice: AudioStreamPlayer = $Voice
@onready var _security: SecurityActor = $KeyGuard

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _presentation := HubRoutes.new()
var _speech := Dialogue.new()
var _speech_ready := false
var _speech_owner: StringName
var _speech_sender: StringName
var _child: ReleasedChild
var _child_parent: PortSectionMotion
var _child_local: Transform3D
var _actors: Dictionary[StringName, PortPlacement] = {}
var _crossings: Dictionary[StringName, Crossing] = {}
var _emitters: Dictionary[StringName, BulletEmitter] = {}
var _memory := LevelMemory.new()
var _retirement: Dictionary[StringName, PortSectionMotion] = {}
var _key_mover: PortPlacement
var _key_move: PortPlacement
var _key_turn: PortPlacement
var _key_move_rate := 0.0
var _key_turn_rate := 0.0
var _key_selector := 0
var _key_frame := -1
var _key_track: PortScriptTrack
var _input_owned := false
var _primary_armed := false
var _raw_mouse := 0.0
var _clock := 0.0
var _ticks := 0
var _beams: Array[Beam] = []
var _lasers_enabled := true
var _alarm_pending := false
var _boulder: PortSectionMotion
var _boulder_contact: Area3D
var _boulder_started := false


## Follow the feed point and yaw while the belt hangs vertically.
class HangingBelt extends PortSectionMotion:
	func _apply_pose(_extra: Transform3D) -> void:
		var guide := _follow_parent.global_basis * _follow_local.basis.z
		guide.y = 0.0
		if not guide.is_zero_approx():
			global_basis = Basis.looking_at(guide, Vector3.UP, true)
		global_position = _follow_parent.global_position + Vector3.DOWN * _follow_local.origin.length()


## Restore moving joints and ammo belts before the world binds followers and UV motion.
func _ready() -> void:
	var machinery: Node3D = $"../Machinery"
	for id in DIAMOND_AIM_JOINTS + DIAMOND_AMMO_BELTS:
		if machinery.has_node("Section_%s" % id):
			continue
		var source := get_node("../Placements/Placement_%s" % id) as PortPlacement
		var mesh_name := "dynamic_%04d" % source.parameters[0]
		var visual := get_node("../Geometry/" + mesh_name) as Node3D
		var body := get_node("../Collision/UnownedCollision/Unowned_%s_11" % mesh_name) as StaticBody3D
		var section: PortSectionMotion
		if id in DIAMOND_AMMO_BELTS:
			section = HangingBelt.new()
			section.motion = PortSectionMotion.Motion.FOLLOW
		else:
			section = SourceSection.new()
		section.name = "Section_%s" % id
		section.placement_id = id
		section.follow_parent_id = source.parent_id
		section.geometry_section = NodePath(mesh_name)
		section.section_offset = source.global_transform.affine_inverse() * visual.global_transform
		section.sync_to_physics = false
		section.collision_layer = body.collision_layer
		section.collision_mask = body.collision_mask
		section.set_meta(&"prototype_face_flags", body.get_meta(&"prototype_face_flags"))
		machinery.add_child(section)
		section.global_transform = source.global_transform
		body.get_node("Shape").reparent(section)
		body.queue_free()


## Each lid owns one voice so its impact interrupts only its own opening sound.
func _bind_hatch_audio(hatch: PortSectionMotion) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var voice := AudioStreamPlayer3D.new()
	voice.name = "HatchAudio"
	voice.bus = &"Effects"
	voice.unit_size = 48.0
	voice.max_distance = 360.0
	hatch.add_child(voice)
	hatch.motion_sound.connect(_play_hatch_sound.bind(hatch, voice))


func _play_hatch_sound(event: StringName, hatch: PortSectionMotion, voice: AudioStreamPlayer3D) -> void:
	if event == &"start" and hatch._slide_state == PortSectionMotion.SlideState.OPENING:
		voice.stream = HATCH_OPEN
	elif event == &"arrival" and hatch._slide_state == PortSectionMotion.SlideState.OPEN:
		voice.stream = HATCH_IMPACT
	else:
		return
	voice.play()


## Connect the Museum level to the authored world, the active player, and the authored script tracks.
## Return false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer,
		tracks: Array[PortScriptTrack], memories: PackedInt32Array, children: Array[PortRescueChild]) -> bool:
	_world = world
	_player = player
	_actors = world._placements
	if not _actors.has(INPUT_OWNER) or not _actors.has(DIAL_POINT):
		return false
	_boulder = world.placement_node(BOULDER) as PortSectionMotion
	if _boulder == null or not _security.bind(world):
		return false
	_bind_boulder()
	for actor: PortPlacement in _actors.values():
		if actor.actor_type != 0x7011 or actor.parent_id != LASER_ALARM:
			continue
		var beam := Beam.new()
		beam.name = String(actor.source_id)
		beam.strip_material = beam_strip
		beam.impact_material = beam_impact
		beam.bind_contact(actor, player, _laser_contact)
		add_child(beam)
		_beams.append(beam)
	for section: PortSectionMotion in world._machinery.values():
		if section is SourceSection and not section.setup(player, world.placement_node, world._receive):
			return false
	for child in children:
		if child.source_id == ATTACHED_CHILD:
			_child = child as ReleasedChild
	if _child == null:
		return false
	_child_parent = world.placement_node(_child.parent_id) as PortSectionMotion
	if _child_parent == null:
		return false
	_child_local = _child_parent.global_transform.affine_inverse() * _child.global_transform
	_child.bind_release(player, get_parent().get_node_or_null("RescueAudio") as RescueAudio)
	var sensor_ids := [&"apos_0125"]
	for i in range(134, 142):
		sensor_ids.append(StringName("apos_%04d" % i))
	for id: StringName in sensor_ids:
		var actor := _actors.get(id) as PortPlacement
		var detector := Crossing.new()
		if actor == null or actor.actor_type != 0xd9ac or not detector.bind(actor, tracks, _sensor_position(actor.parent_id)):
			return false
		_crossings[id] = detector
	for id: StringName in DIAMOND_HATCHES:
		var hatch := world.placement_node(id) as PortSectionMotion
		if hatch == null:
			return false
		_bind_hatch_audio(hatch)
	for id: StringName in EXHIBIT_GUNS:
		var actor: PortPlacement = _actors.get(id)
		var emitter := BulletEmitter.new()
		if actor == null or not emitter.configure(actor, world.placement_node(actor.parent_id) as CollisionObject3D):
			return false
		if id == &"apos_0403" or id in DIAMOND_GUNS:
			# The statue muzzle sits 0.362 units inside its barrel, the rotating turrets 0.087.
			var clearance := 0.1 if id in DIAMOND_GUNS else 0.4
			emitter.local = emitter.local.translated_local(Vector3.BACK * clearance)
			emitter.previous = emitter.parent.global_transform * emitter.local
		if id in DIAMOND_GUNS and WeaponEffects.has_muzzle_ray():
			var flash := WeaponEffects.sprite(WeaponEffects.GLOW, 7.0)
			WeaponEffects.configure_automatic_flash(flash, 7.0)
			flash.transform = emitter.local.translated_local(Vector3.BACK * 0.08)
			flash.modulate.a = 0.0
			flash.hide()
			emitter.parent.add_child(flash)
			emitter.muzzle_flash = flash
		if player.combat != null:
			emitter.fired = player.combat.play_enemy_fire.bind(0, 89)
		_emitters[id] = emitter
	for id: StringName in RETIREMENT_LINKS:
		var actor := _actors.get(id) as PortPlacement
		var recipient := world.placement_node(actor.parent_id) as PortSectionMotion
		if recipient != null:
			_retirement[id] = recipient
	var speech_groups := PackedInt32Array([140, 150])
	if not _memory.configure(memory_ids, _actors, tracks, memories):
		return false
	_memory.written.connect(memory_written.emit)
	for track: PortScriptTrack in tracks:
		for command in track.commands:
			var actor := _actors.get(command.target_id) as PortPlacement
			if actor == null or actor.actor_type != 0x0e3d or command.message != 6:
				continue
			var line := command.argument if actor.flags & 2 else actor.parameters[0]
			if line not in speech_groups:
				speech_groups.append(line)
	var actor_subset := _actors.duplicate()
	# The quest key's checked 9871 uses source copy-orientation, separate from camera movers.
	_key_mover = actor_subset[&"apos_0268"]
	_key_track = tracks[_key_mover.parameters[0]]
	actor_subset.erase(_key_mover.source_id)
	if _presentation.configure_presentation(actor_subset, tracks, player) != OK:
		return false
	_presentation.bind_sections(world._machinery)
	_presentation.camera_changed.connect(camera_changed.emit)
	_speech_ready = _speech.configure(TranslationServer.get_locale(), _caption, _voice, "newyk_l3",
		"res://scenes/cinematics/homew_cs_media.json", speech_groups, true, true)
	if not _speech_ready:
		push_error(_speech.fault)
		return false
	world.bind_recipient(receive)
	world.bind_script_recipient(_receive_script)
	return true


## Detect contact all around the rolling mesh and accept blasts from the active player.
func _bind_boulder() -> void:
	_boulder_contact = Area3D.new()
	_boulder_contact.name = "PlayerContact"
	_boulder_contact.collision_layer = 0
	_boulder_contact.collision_mask = _player.collision_layer
	_boulder_contact.monitorable = false
	_boulder_contact.position = _boulder.section_offset.origin
	var shape := SphereShape3D.new()
	shape.radius = _boulder.rolling_radius + _player.safe_margin + 0.08
	var collision := CollisionShape3D.new()
	collision.shape = shape
	_boulder_contact.add_child(collision)
	_boulder.add_child(_boulder_contact)
	_boulder_contact.body_entered.connect(_on_boulder_body_entered)
	_boulder.contact_action = _start_boulder
	if _player.combat != null:
		_player.combat.projectile_detonated.connect(_on_boulder_detonation)


## Only the live campaign player can wake the Museum boulder through body contact.
func _on_boulder_body_entered(body: Node3D) -> void:
	if body == _player:
		_start_boulder()


## Check the gap from the detonation to the sphere surface and respect intervening walls.
func _on_boulder_detonation(shot: Shot, position: Vector3, radius: float) -> void:
	if _boulder_started or shot.source != _player or shot.weapon_id not in PLAYER_EXPLOSIVES or radius <= 0.0:
		return
	var center := _boulder_contact.global_position
	var distance := position.distance_to(center)
	if distance > radius + _boulder.rolling_radius:
		return
	if distance > _boulder.rolling_radius:
		var surface := center + center.direction_to(position) * _boulder.rolling_radius
		var query := PhysicsRayQueryParameters3D.create(position, surface, _player.combat.world_collision_mask,
			[_boulder.get_rid()])
		if not get_world_3d().direct_space_state.intersect_ray(query).is_empty():
			return
	_start_boulder()


## Start the authored path exactly once. Its downstream crossing triggers still own the next events.
func _start_boulder() -> void:
	if _boulder_started:
		return
	_boulder_started = true
	_boulder_contact.set_deferred(&"monitoring", false)
	_world._receive(BOULDER_SWITCH, 6, 0)


## Handle input events used by the Museum level. Consume handled input.
func _input(event: InputEvent) -> void:
	if _input_owned and event is InputEventMouseMotion and _player.accepts_live_pointer():
		_raw_mouse += event.screen_relative.x
		get_viewport().set_input_as_handled()


## Run the Museum level update scheduled before the authored world step.
func advance_before(delta: float) -> void:
	_clock += delta * 30.0
	_ticks = floori(_clock)
	_clock -= _ticks
	if _input_owned and _ticks > 0:
		var input_actor := _actors[INPUT_OWNER]
		_world._receive(StringName("apos_%04d" % input_actor.parameters[1]), 6, int(_raw_mouse * 0.5))
		_raw_mouse = 0.0
		var primary := Input.is_action_pressed(&"jump")
		if not primary:
			_primary_armed = true
		elif _primary_armed and input_actor.flags & 2:
			_primary_armed = false
			_world._receive(input_actor.parent_id, 6, 1)
	_advance_key(delta * 30.0)
	_memory.advance(_ticks, _world._submit)
	_presentation.advance_movers(delta * 30.0, _ticks, _world._receive)


## Run the Museum level update scheduled after the authored world step.
func advance_after(delta: float) -> void:
	_security.step_security(_ticks, _world, 1 if _speech.active else 0)
	if _lasers_enabled:
		for beam in _beams:
			beam.advance(_ticks, not _alarm_pending)
	if _child.follows_parent and not _child.retired and not _player.is_rescuing() \
			and _child_parent._slide_state == 3:
		_child.release_from_carrier(_sensor_pose(ATTACHED_CHILD))
	_actors[ATTACHED_CHILD].global_transform = _sensor_pose(ATTACHED_CHILD)
	for detector: Crossing in _crossings.values():
		detector.advance(_sensor_position(detector.actor.parent_id), _ticks, _world._submit.bind(detector.actor.source_id))
	for emitter: BulletEmitter in _emitters.values():
		emitter.advance(_player.combat, delta * 30.0, _ticks)
	_presentation.advance_camera()
	if _speech.active:
		for tick in _ticks:
			_speech.step()
		if not _speech.active:
			_resume_speech_sender()


## Return the sensor pose for the supplied arguments.
func _sensor_pose(id: StringName) -> Transform3D:
	if id == ATTACHED_CHILD and _child != null:
		if _child.follows_parent and not _child.retired and not _player.is_rescuing():
			return _child_parent.global_transform * _child_local
		return _child.global_transform
	return _world.placement_node(id).global_transform


## Delegate the request to [code]_sensor_pose()[/code] and return its result.
func _sensor_position(id: StringName) -> Vector3:
	return _sensor_pose(id).origin


## Route an authored command to the Museum level. Return whether this receiver handled it.
func _receive_script(command: PortScriptCommand, sender: StringName) -> bool:
	var actor := _actors.get(command.target_id) as PortPlacement
	if actor == null or actor.actor_type != 0x0e3d:
		return false
	return _receive_dialogue(actor, command.message, command.argument, sender)


## Route an incoming message to the Museum level. Return whether this receiver handled it.
func receive(id: StringName, message: int, argument: int) -> bool:
	if id == _security.source_id:
		_security.receive(message, argument)
		return true
	if id == LASER_ALARM and message in [17, 18]:
		_lasers_enabled = message == 17
		_alarm_pending = false
		for beam in _beams:
			beam.visible = _lasers_enabled
		# The controller still owns activation and playback of SCPT14/19.
		return false
	if id == INPUT_OWNER:
		if message == 7 or (message == 6 and not _input_owned):
			_input_owned = message == 6
			_primary_armed = false
			_raw_mouse = 0.0
		return true
	if id == _key_mover.source_id:
		if message == 6:
			_key_selector = argument
			_key_frame = 0
		elif message == 7:
			_key_frame = -1
		return true
	if _crossings.has(id):
		_crossings[id].receive(message)
		return true
	if _emitters.has(id):
		_emitters[id].receive(message)
		return true
	if _memory.receive(id, message):
		return true
	if _retirement.has(id):
		if message in [6, 7]:
			_retirement[id].retire()
		return true
	var actor := _actors.get(id) as PortPlacement
	if actor != null and actor.actor_type == 0x0e3d:
		return _receive_dialogue(actor, message, argument, &"")
	return _presentation.receive(id, message, argument)


## Perform the laser contact step for the Museum level.
func _laser_contact() -> void:
	if not _alarm_pending:
		_alarm_pending = true
		_world._receive(LASER_ALARM, 6, 0)


## Receive dialogue. Update speech owner and speech sender.
func _receive_dialogue(actor: PortPlacement, message: int, argument: int, sender: StringName) -> bool:
	if message == 7 and actor.source_id == _speech_owner:
		_speech.cancel()
		_resume_speech_sender()
	elif message == 6 and _speech_ready:
		var line := argument if actor.flags & 2 else actor.parameters[0]
		if _speech.has_dialogue(line):
			if _speech.active:
				_speech.cancel()
				_resume_speech_sender()
			_speech.start(line, actor.parameters[2], _player.character_index)
			if _speech.active:
				_speech_owner = actor.source_id
				if actor.flags & 1 and _world._controllers.has(sender):
					_speech_sender = sender
					_world._receive(sender, 37, 0)
	return true


## Update speech owner and speech sender.
func _resume_speech_sender() -> void:
	_speech_owner = &""
	if not _speech_sender.is_empty():
		var sender := _speech_sender
		_speech_sender = &""
		_world._receive(sender, 38, 0)


## Advance the key. Update global position, global basis, and key frame.
func _advance_key(units: float) -> void:
	if _key_move != null:
		_key_mover.global_position = _key_mover.global_position.move_toward(_key_move.global_position, _key_move_rate * units)
	if _key_turn != null:
		_key_mover.global_basis = SourcePose.turn(_key_mover.global_basis, _key_turn.global_basis, units * _key_turn_rate)
	for tick in _ticks:
		if _key_frame < 0 or _key_frame > _key_track.last_frame:
			_key_frame = -1
			return
		for command in _key_track.commands:
			if command.frame != _key_frame or command.selector not in [-1, _key_selector]:
				continue
			var target: PortPlacement = _actors.get(command.target_id)
			if target == null:
				continue
			if command.message == 27:
				_key_move = target
				var distance := SourcePose.approximate_distance(target.global_position - _key_mover.global_position)
				_key_move_rate = _mover_rate(command.argument, _key_mover.parameters[1] / 128.0, distance, 0.05)
			elif command.message == 33:
				_key_turn = target
				var angle := absf(SourcePose.turn_delta(_key_mover.global_basis, target.global_basis).w)
				_key_turn_rate = _mover_rate(command.argument, deg_to_rad(_key_mover.parameters[2] / 128.0), angle, 0.01)
			else:
				_world._submit(command, _key_mover.source_id)
		_key_frame += 1


## Return the mover rate for the supplied arguments.
func _mover_rate(duration: int, authored_default: float, span: float, minimum: float) -> float:
	match duration:
		0: return authored_default
		1: return 99999.0
	return maxf(minimum, span / duration)


## Release resources and restore state when the Museum level leaves the scene tree.
func _exit_tree() -> void:
	if _speech.active:
		_speech.cancel()
	if is_instance_valid(_voice):
		_voice.stop()
		_voice.stream = null
