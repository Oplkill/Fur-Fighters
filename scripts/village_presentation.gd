extends Node3D
## Village projections, scripted FPP waits and the subway token close-up.

## Reports a change in authored camera ownership or presentation.
signal camera_changed(active: bool, hide_hud: bool, pause_enemies: bool)

const Cast := preload("res://scripts/bosses/gwynth_cast.gd")
const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const TrainingChildren := preload("res://scripts/training_children.gd")
const MEDIA := "res://generated/bosses/newyk_bs/manifest.json"
const CLIPS := "res://generated/bosses/newyk_bs/skeletons/npc-general/npc-general.json"
const BRISTOL := preload("res://generated/bosses/newyk_bs/skeletons/npc-general/npc-general.glb")
const UNDERMILL_VOICE := &"apos_0122"
const SUBWAY_VOICE := &"apos_0209"
const GATE_VOICE := &"apos_0250"
const TOKEN := &"apos_0382"
const TOKEN_TICKS := 130.0
const WINDOW := &"Glass_home_glass1_0082_1_0000"
const GLASS_SOUND := preload("res://generated/audio/samples/furfighters/sample_0070.wav")
const ColliderEdits := preload("res://scripts/environment/geometry_piece_colliders.gd")
const ButterflyFlight := preload("res://scripts/environment/butterfly_flight.gd")

@onready var _training: TrainingChildren = $TrainingChildren

var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _cast: Dictionary[StringName, Cast] = {}
var _speech := Dialogue.new()
var _source: StringName
var _sender: StringName
var _locks_for_reply := false
var _tick_credit := 0.0
var _token_elapsed := -1.0


## The upstairs window shares static_0082 with a distant sea surface. Keep
## both editor pieces when the level prepares its static render batches.
func _enter_tree() -> void:
	var parts := get_node_or_null(^"../GeometryParts")
	if parts != null and parts.has_node(NodePath(WINDOW)):
		parts.detached_pieces[WINDOW] = &"static_0082"


## Use the pane's authored pose for the breakable body, including editor edits.
func _bind_window() -> void:
	var pane := get_node_or_null(NodePath("../GeometryParts/" + String(WINDOW))) as MeshInstance3D
	if pane == null:
		return
	# Flight surfaces only exist after the level has bound its butterflies.
	# Remove the original triangles even if the designer hid or moved the pane.
	ColliderEdits.apply(get_parent(), [pane], {}, [pane.name])
	if not pane.visible:
		return
	var window := PortSectionMotion.new()
	window.name = "UpstairsWindow"
	add_child(window)
	# Replace the original body, camera and butterfly query faces together.
	window.collision_layer = 1 | 2 | 8 | ButterflyFlight.FLIGHT_LAYER
	window.set_meta(&"prototype_surface_flags", 0x8008ef08)
	window.glass_sound = GLASS_SOUND
	window.bind_static_glass(pane)


## Connect the village presentation to the authored world, the active player, and the supplied
## completed. Return false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer, completed := PackedStringArray()) -> bool:
	_world = world
	_player = player
	_bind_window()
	var rates: Array = Dialogue.read_object(MEDIA).get("general_rates", [])
	if rates.size() != 4:
		return false
	for id: StringName in [&"apos_0074", &"apos_0130"]:
		var source := world.placement_node(id) as PortPlacement
		if source == null or source.actor_type != 0x0b30:
			return false
		var projection := Cast.new()
		projection.name = String(id)
		projection.source_id = id
		projection.actor_type = source.actor_type
		projection.parameters = source.parameters
		projection.flags = source.flags
		projection.model_data_path = CLIPS
		var model := BRISTOL.instantiate() as Node3D
		model.name = "Model"
		projection.add_child(model)
		add_child(projection)
		# Retained 0B30 constructor pose from story-npc-positions.json, relative to APOS.
		var height := -1.016855 if id == &"apos_0074" else -0.1759524
		projection.global_transform = source.global_transform.translated_local(Vector3(0.0, height, 1.0))
		source.global_transform = projection.global_transform
		if not projection.configure(rates, Transform3D.IDENTITY):
			return false
		_cast[id] = projection
	var lines := PackedInt32Array([10, 12, 15, 17, 20, 30, 40, 50, 60, 70, 180, 190, 200, 210, 220, 230])
	if not _speech.configure(TranslationServer.get_locale(), $Interface/Subtitle, $Voice, "homew_hb", MEDIA, lines, true, true):
		push_error(_speech.fault)
		return false
	world.bind_recipient(receive)
	return _training.bind(world, player, completed)


## Route an incoming message to the village presentation. Return whether this receiver handled it.
func receive(id: StringName, message: int, argument: int) -> bool:
	if _cast.has(id):
		_cast[id].receive(message, argument)
		return true
	if id not in [UNDERMILL_VOICE, SUBWAY_VOICE, GATE_VOICE]:
		return false
	if message == 7 and id == _source:
		_finish_speech()
	elif message == 6:
		var actor := _world.placement_node(id) as PortPlacement
		var line := argument if actor.flags & 2 else actor.parameters[0]
		if not _speech.has_dialogue(line):
			return false
		_finish_speech()
		_source = id
		_sender = &"apos_0106" if id == UNDERMILL_VOICE else (&"apos_0126" if id == SUBWAY_VOICE else &"")
		if not _sender.is_empty():
			_world._receive(_sender, 37, 0)
		_locks_for_reply = id == GATE_VOICE and line == 30
		if _locks_for_reply:
			_player.set_authored_talking(true)
		_speech.start(line, actor.parameters[2], _player.character_index)
	return true


## Perform the pickup started step for the village presentation.
func pickup_started(actor: PortQuestActor) -> void:
	if actor.source_id != TOKEN:
		return
	_world.end_hub_camera()
	_player.end_authored_guidance()
	_token_elapsed = 0.0
	camera_changed.emit(true, true, true)
	_update_token_camera(0.0)


## Restore token collected.
func restore_token_collected() -> void:
	_world._receive(&"apos_0144", 6, 0)


## Advance the village presentation for the supplied frame interval. Finish speech and update token
## camera.
func advance(delta: float) -> void:
	_tick_credit += delta * 30.0
	var ticks := floori(_tick_credit + 0.0000001)
	_tick_credit -= ticks
	_training.advance(ticks)
	for tick in ticks:
		if _speech.active:
			_speech.step()
		elif not _source.is_empty():
			_finish_speech()
		for actor in _cast.values():
			actor.tick(Transform3D.IDENTITY, _world._receive)
	if _token_elapsed >= 0.0:
		_update_token_camera(delta * 30.0)


## Finish speech. Update locks for reply, source, and sender.
func _finish_speech() -> void:
	_speech.cancel()
	if not _sender.is_empty():
		_world._receive(_sender, 38, 0)
	if _locks_for_reply:
		_player.set_authored_talking(false)
	_locks_for_reply = false
	_source = &""
	_sender = &""


## Update the token camera. Update token elapsed and hit back faces.
func _update_token_camera(units: float) -> void:
	_token_elapsed += units
	if _token_elapsed >= TOKEN_TICKS:
		_token_elapsed = -1.0
		_player.clear_authored_camera()
		camera_changed.emit(false, false, false)
		return
	var t := _token_elapsed
	var eye := Vector3(3.0, -0.5, 4.0)
	var aim := Vector3(0.0, 0.7, 0.0)
	if t < 30.0:
		eye = Vector3(1.0 + t / 60.0, 5.0, 3.0)
		aim = Vector3(0.0, -0.8 + t * 1.6 / 30.0, 1.5)
	elif t < 50.0:
		eye = Vector3(1.5 + (t - 30.0) * 0.075, 5.0 - (t - 30.0) * 0.275, 3.0 + (t - 30.0) * 0.05)
		aim = Vector3(0.0, 0.8 - (t - 30.0) * 0.005, 1.5 - (t - 30.0) * 0.075)
	var root := _player.rescue_pose()
	var from := root * aim
	var to := root * eye
	var query := PhysicsRayQueryParameters3D.create(from, to, 1 | 2 | 8)
	query.hit_back_faces = true
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		to = hit.position
	var basis := Motion.facing(from - to, Vector3.DOWN, _player.view.global_basis) * Basis(Vector3.RIGHT, PI)
	_player.set_authored_camera(Transform3D(basis, to))
