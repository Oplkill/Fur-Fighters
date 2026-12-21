class_name PortCinematicDirector
extends Node3D
## A queued source cutscene stays idle until the section owner calls begin().

## Emitted when the active operation completes.
signal finished
## Notifies listeners of the skipped event.
signal skipped
## Reports why the sequence cannot continue.
signal playback_fault(detail: String)
## Reports the updated shot to listeners.
signal shot_changed(source_id: StringName)

const SkyLayers := preload("res://scripts/cinematics/homew_sky.gd")
const Actor := preload("res://scripts/cinematics/cinematic_actor.gd")
const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const SourcePath := preload("res://scripts/cinematics/cinematic_path.gd")
const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const Views := preload("res://scripts/cinematics/cinematic_views.gd")
const SFX := preload("res://scripts/cinematics/homew_effects.gd")
const FinaleTower := preload("res://scripts/cinematics/finale_tower.gd")
const SurfaceFrames := preload("res://scripts/materials/surface_frame_player.gd")
const Butterflies := preload("res://scripts/environment/butterflies.gd")
const DirectionalParticles := preload("res://scripts/environment/directional_particles.gd")
const WeatherFlashes := preload("res://scripts/environment/weather_flashes.gd")
const VertexLights := preload("res://scripts/environment/vertex_light_control.gd")

## Named ambience values used by the cinematic director.
enum Ambience { INACTIVE = 0, FULL_VOLUME = 1, DISTANCE_FADE = 2 }

## Playback status of the cinematic director.
enum Status { IDLE, PREPARED, PLAYING, COMPLETE, FAULT }
## Known actor families admitted by this cinematic director.
enum Family {
	FINISH = 0x43a0, CONTROLLER = 0xbc3f, STEPPER = 0xd40a,
	VOLUME = 0xd9ac, SHOT = 0x6de3, MOVER = 0x9871, PATH = 0x1a43,
	MODEL = 0x9a02, JOINT = 0x5cc4, SLIDER = 0xb679, ROTOR = 0xe4cc,
	FOLLOW = 0x88e1, UV_FOLLOW = 0x832f, PENDULUM = 0x2e56,
	OSCILLATOR = 0x48aa, CONSTRAINT = 0x5628, SPEECH = 0x0e3d, EFFECT = 0x6d0b,
	HINGE = 0x9a41, SWAY = 0xf11a, FINALE_NPC = 0xe195,
	EMITTER = 0xecb1, SECTION_HIDE = 0xa026, STREAM = 0xf4b4, TOWER = 0xff5a,
	DIRECTIONAL = 0xf401, VERTEX_LIGHT = 0xd9fc,
}

const MOVIE_LEVELS := {&"homew_cs": 8, &"newyk_cs": 17, &"dam_cs": 26, &"dino_cs": 44, &"angkr_cs": 53, &"homew_bs": 4}

## Section level ID used to resolve the authored recipient.
@export var section_level_id := 8
## Canonical map key used for resource lookup and campaign routing.
@export var level_key: StringName = &"homew_cs"
## Authored command tracks routed to placements by stable IDs.
@export var script_tracks: Array[PortScriptTrack]

var _state := Status.IDLE
var _actors: Dictionary = {}
var _order: Array[Actor] = []
var _paths: Dictionary = {}
var _tracks: Dictionary = {}
var _pose_data: Dictionary = {}
var _dialogue := Dialogue.new()
var _effects := SFX.new()
var _surface_frames := SurfaceFrames.new()
var _butterflies := Butterflies.new()
var _directional_particles := DirectionalParticles.new()
var weather := WeatherFlashes.new()
var _wave_waters: Array[PortWaterArea] = []
var vertex_lights := VertexLights.new()
var _camera: Actor
var _views: Views
var _camera_slots: Array[Actor] = [null, null, null]
var _clock := 0.0
var _tick := 0
var _skip_armed := false
var _dispatch_depth := 0
var _finale_fade := 0
var _finale_fade_change := 0
var _finale_music: AudioStreamPlayer
var _finale_ambience: AudioStreamPlayer
var _ambience_state := Ambience.INACTIVE

@onready var _sky: SkyLayers = $SkyLayers
@onready var _subtitle: Label = $Presentation/Subtitle
@onready var _blank: ColorRect = $Presentation/Blank
@onready var _audio: AudioStreamPlayer = $VoiceOutput
@onready var _fade: ColorRect = get_node_or_null("Presentation/Fade") as ColorRect


## Initialize the cinematic director after its scene children become available.
func _ready() -> void:
	set_physics_process(false)
	set_process_unhandled_input(false)


## Connect the cinematic director to the supplied locale and the supplied character.
func configure(locale: String, character: int) -> Error:
	if _state != Status.IDLE or not is_node_ready() or section_level_id != int(MOVIE_LEVELS.get(level_key, -1)) or character not in range(6):
		return ERR_INVALID_PARAMETER
	if not _dialogue.configure(locale, _subtitle, _audio, String(level_key)):
		return _configuration_fault(_dialogue.fault)
	_effects.configure(self, _dialogue)
	if not _sky.configure():
		return _configuration_fault("Missing %s source PML sky layer." % level_key)

	for node in $Paths.get_children():
		var path := node as SourcePath
		if path == null or _paths.has(path.source_index) or path.points.size() < 2:
			return _configuration_fault("Invalid or duplicate WPTS scene path.")
		_paths[path.source_index] = path.world_points()

	for node in $Actors.get_children():
		var actor := node as Actor
		if actor == null or actor.source_id.is_empty() or _actors.has(actor.source_id) or actor.parameters.size() != 4:
			return _configuration_fault("Invalid or duplicate cinematic APOS binding.")
		actor.initialise()
		_actors[actor.source_id] = actor
		_order.append(actor)

	for track in script_tracks:
		if track == null:
			return _configuration_fault("Missing SCPT track.")
		var ordinal := String(track.source_id).trim_prefix("scpt_")
		if not ordinal.is_valid_int() or _tracks.has(ordinal.to_int()):
			return _configuration_fault("Invalid or duplicate SCPT id " + String(track.source_id))
		_tracks[ordinal.to_int()] = track
		for command in track.commands:
			if command == null or (not command.target_id.is_empty() and not _actors.has(command.target_id)):
				return _configuration_fault("Invalid SCPT recipient in %s." % track.source_id)

	var completion_receivers := 0
	for actor in _order:
		var depth := _parent_depth(actor)
		if depth < 0:
			return _configuration_fault("Invalid or cyclic parent on %s." % actor.source_id)
		actor.priority = _priority(actor.actor_type, depth)
		if not _validate_actor(actor):
			return _configuration_fault("Unresolved cinematic dependency for %s (type %04x)." % [actor.source_id, actor.actor_type])
		if actor.actor_type == Family.FINISH:
			completion_receivers += 1
	if completion_receivers != 1:
		return _configuration_fault("HomeW_CS requires one authored 43A0 section receiver.")
	_order.sort_custom(_native_order)
	if level_key == &"newyk_cs":
		_views = Views.new()
		_views.bind(self)
	if level_key == &"homew_bs" and not _configure_finale():
		return _configuration_fault("The finale music or fade presentation asset is unavailable.")
	if level_key == &"homew_bs":
		for water: PortWaterArea in $Water.get_children():
			var source_water := _actors.get(water.source_id) as Actor
			if source_water != null and water.bind_vertex_waves(source_water.flags):
				_wave_waters.append(water)
	if not _butterflies.bind(level_key, self, $Actors.get_children(), self):
		return _configuration_fault("Missing authored 592F presentation on %s." % level_key)
	var placement := func(id: StringName) -> Node3D: return _actors.get(id) as Node3D
	if not _directional_particles.bind(level_key, self, $Actors.get_children(), placement):
		return _configuration_fault("Missing authored F401 presentation on %s." % level_key)
	weather.bind(self, $Actors.get_children())
	if not vertex_lights.bind(level_key, $Actors.get_children()):
		return _configuration_fault("Missing authored D9FC descriptor binding on %s." % level_key)
	_surface_frames.bind(level_key, self)
	_state = Status.PREPARED
	return OK


## Begin the cinematic director.
func begin() -> void:
	if _state != Status.PREPARED:
		return
	_state = Status.PLAYING
	# The physical key that selected the preceding result does not skip this section.
	_skip_armed = not Input.is_physical_key_pressed(KEY_ESCAPE)
	for actor in _order:
		_prepare_actor(actor)
	set_process_unhandled_input(true)
	set_physics_process(true)


## Request skip.
func request_skip() -> void:
	if _state == Status.PLAYING and section_level_id != 4:
		_complete(true)


## Handle input that was left unconsumed by GUI controls.
func _unhandled_input(event: InputEvent) -> void:
	if section_level_id == 4:
		return
	var key := event as InputEventKey
	if key == null or key.physical_keycode != KEY_ESCAPE or key.echo:
		return
	if not key.pressed:
		_skip_armed = true
	elif _skip_armed:
		get_viewport().set_input_as_handled()
		request_skip()


## Run the cinematic director update on the physics clock.
func _physics_process(delta: float) -> void:
	_clock += delta * 30.0
	while _state == Status.PLAYING and _clock + 0.0000001 >= 1.0:
		_clock -= 1.0
		_step()


## Advance the cinematic director through one update.
func _step() -> void:
	_tick += 1
	_surface_frames.advance(1.0 / 30.0)
	_sky.advance()
	for actor in _order:
		_update_actor(actor)
		# Native completes the update in which 43A0 was delivered.
		if _state == Status.FAULT:
			return
		if not _dialogue.fault.is_empty():
			_fault(_dialogue.fault)
			return
	if _camera != null:
		_sky.position = _camera.position
		_butterflies.advance(1.0, PackedVector3Array(), PackedVector3Array([_camera.global_position]))
	_directional_particles.advance(1.0, _camera.shot.global_basis if _camera != null else Basis.IDENTITY)
	weather.advance(1.0)
	for water in _wave_waters:
		water.advance_vertex_waves(1.0)
	if _views != null:
		_views.update()
	if level_key == &"homew_bs":
		_update_finale()
	_effects.step(_camera)
	_dialogue.step()
	if not _dialogue.fault.is_empty():
		_fault(_dialogue.fault)


## Return the parent depth using the actor’s current pose.
func _parent_depth(actor: Actor) -> int:
	var visited := {actor.source_id: true}
	var target := actor.parent_id
	var depth := 0
	while not target.is_empty():
		if not _actors.has(target) or visited.has(target):
			return -1
		visited[target] = true
		depth += 1
		target = (_actors[target] as Actor).parent_id
	return depth


## Return the priority for the supplied arguments.
func _priority(actor_type: int, depth: int) -> int:
	match actor_type:
		Family.SHOT:
			return 458
		Family.OSCILLATOR:
			return 64
		Family.CONTROLLER, Family.STEPPER, Family.VOLUME, Family.SPEECH, 0x721c:
			return 256
	return 128 + depth


## Report whether the native order condition is satisfied.
func _native_order(a: Actor, b: Actor) -> bool:
	return a.priority < b.priority if a.priority != b.priority else a.source_index > b.source_index


## Validate the actor. Return [code]false[/code] when [code]not has_model or not
## actor.mesh_group_bound or actor.clips.is_empty()[/code].
func _validate_actor(actor: Actor) -> bool:
	var p := actor.parameters
	if not actor.dynamic_section.is_empty() and not get_node_or_null(actor.dynamic_section) is Node3D:
		return false
	match actor.actor_type:
		Family.SHOT:
			return actor.shot != null
		Family.TOWER:
			var tower := actor.get_node_or_null("Tower") as FinaleTower
			return tower != null and tower.scroll_texture != null and tower.outside.size() == 2 and tower.inside.size() == 2
		Family.MODEL, Family.FINALE_NPC:
			if not _pose_data.has(actor.model_data_path):
				_pose_data[actor.model_data_path] = Dialogue.read_object(actor.model_data_path)
			actor.clips = _pose_data[actor.model_data_path].get("clips", [])
			var has_model := actor.model != null and actor.animation != null and actor.skeleton != null
			if not has_model or not actor.mesh_group_bound or actor.clips.is_empty():
				return false
			if actor.clips[0]["samples"].is_empty():
				return false
			for clip: Dictionary in actor.clips:
				if not clip["samples"].is_empty() and not actor.animation.has_animation(clip["animation_names"][0]):
					return false
			return true
		Family.JOINT:
			var parent := _parent(actor)
			if parent == null or parent.actor_type != Family.MODEL or parent.skeleton == null:
				return false
			return p[0] >= 0 and p[0] < parent.skeleton.get_bone_count()
		Family.PATH:
			return _paths.has(p[1])
		Family.CONTROLLER:
			return _tracks.has(p[0]) and _tracks.has(p[1])
		Family.STEPPER, Family.MOVER:
			return _tracks.has(p[0])
		Family.VOLUME:
			return not actor.parent_id.is_empty() and _tracks.has(p[3])
		Family.SPEECH:
			for track: PortScriptTrack in script_tracks:
				for command in track.commands:
					if command.target_id == actor.source_id and command.message == 6:
						if not _dialogue.has_dialogue(command.argument if actor.flags & 2 else p[0]):
							return false
	return true


## Return the parent for the supplied arguments.
func _parent(actor: Actor) -> Actor:
	return _actors.get(actor.parent_id) as Actor


## Prepare actor. Update reference, visible, and sample.
func _prepare_actor(actor: Actor) -> void:
	var parent := _parent(actor)
	var p := actor.parameters
	var flags := actor.flags
	match actor.actor_type:
		Family.CONTROLLER:
			_controller_message(actor, 1, 0)
		Family.SHOT:
			if parent != null and flags & 2:
				actor.reference = parent.transform.affine_inverse() * actor.source
		Family.MODEL:
			if parent != null and flags & 1:
				actor.reference = parent.transform.affine_inverse() * actor.source
			actor.visible = (flags & 0x100) == 0
			actor.sample = p[3]
			actor.sample_rate = p[1] / 128.0 if flags & 8 else 0.0
			actor.pose_model()
		Family.PATH:
			var points: PackedVector3Array = _paths[p[1]]
			actor.cursor = Motion.nearest(points, actor.position)
			actor.path_offset = actor.source.basis.inverse() * (Motion.sample(points, actor.cursor) - actor.position)
			actor.running = (flags & 1) != 0
		Family.FINALE_NPC:
			actor.visible = not (flags & 0x200)
			actor.selector = p[2]
			actor.switch_clip(p[2], p[3] / 128.0, 10.0)
			actor.pose_model()
		Family.VOLUME:
			actor.previous = parent.position
		Family.FOLLOW, Family.UV_FOLLOW, Family.ROTOR, Family.SLIDER, Family.HINGE, Family.SWAY:
			_capture(actor)
			actor.running = (flags & 1) == 0
			if actor.actor_type == Family.FOLLOW:
				actor.visible = (flags & 4) == 0
			if actor.actor_type in [Family.SLIDER, Family.HINGE] and actor.flags & 0x400:
				actor.motion_samples = PackedInt32Array([1, 2, 3])
			if actor.actor_type == Family.SWAY:
				actor.sway_amplitude = atan(deg_to_rad(p[1] / 128.0))
				actor.sway_tilt = actor.sway_amplitude if actor.running else 0.0
			if actor.actor_type == Family.ROTOR:
				actor.angular_rate = deg_to_rad(p[1]) / 30.0 / 128.0
				actor.angular_speed = 0.0 if flags & 64 else actor.angular_rate
				actor.running = (flags & 16) == 0
		Family.PENDULUM, Family.CONSTRAINT:
			if parent != null:
				actor.anchor = actor.position
				actor.rope_length = Motion.approximate_distance(parent.position - actor.anchor)
				actor.guide = (parent.basis.inverse() * actor.basis.z) if actor.actor_type == Family.PENDULUM else actor.basis.y.normalized()
		Family.EFFECT:
			if parent != null:
				actor.initial_position = parent.transform.affine_inverse() * actor.position
		Family.EMITTER:
			if level_key == &"homew_bs" and p[0] == 5:
				_capture(actor)
				_effects.fire_signal(actor, 1)
		Family.OSCILLATOR:
			_oscillate(actor, 0)
		Family.JOINT:
			_joint(actor)

	# Dynamic world meshes are bound to stable APOS nodes, retaining their editor pose.
	if not actor.dynamic_section.is_empty():
		var section := get_node(actor.dynamic_section) as Node3D
		section.reparent(actor, true)


## Perform the capture step for the cinematic director.
func _capture(actor: Actor) -> void:
	var parent := _parent(actor)
	actor.reference = parent.transform.affine_inverse() * actor.transform if parent != null else actor.transform


## Test the dispatch condition for the supplied state.
func _dispatch(actor: Actor, script_index: int, frame: int, selector: int, mover := false) -> bool:
	var track := _tracks.get(script_index) as PortScriptTrack
	if track == null or frame > track.last_frame:
		return false
	if _dispatch_depth >= 64:
		_fault("Cyclic SCPT dispatch in %s at frame %d." % [track.source_id, frame])
		return false
	_dispatch_depth += 1
	for command in track.commands:
		if command.frame != frame or (command.selector != -1 and command.selector != selector) or command.target_id.is_empty():
			continue
		var target := _actors[command.target_id] as Actor
		if mover and (command.message in [27, 28] or (level_key == &"dino_cs" and command.message == 33)):
			_mover_command(actor, target, command.message, command.argument)
		else:
			_deliver(target, command.message, command.argument)
	_dispatch_depth -= 1
	return true


## Update frame, selector, and current.
func _deliver(actor: Actor, message: int, argument: int) -> void:
	if message == 42:
		_effects.spatial_cue(actor, argument)
		return
	if actor.actor_type in [Family.SLIDER, Family.HINGE]:
		if message in [39, 40, 41]:
			actor.motion_samples[message - 39] = ((argument + 128) & 255) - 128
			return
		if message == 4:
			_effects.motion(actor, &"release")
			return
		if message in [6, 7]:
			_effects.motion(actor, &"start")
	match actor.actor_type:
		Family.DIRECTIONAL:
			_directional_particles.receive(actor.source_id, message, argument)
		Family.VERTEX_LIGHT:
			vertex_lights.receive(actor.source_id, message, argument)
		Family.FINISH:
			if message == 6 and argument == 0 and _state == Status.PLAYING:
				_complete(false)
			elif message == 6 and _views != null and argument in [1, 2, 3]:
				_views.set_layout(argument - 1)
		Family.CONTROLLER:
			_controller_message(actor, message, argument)
		Family.STEPPER:
			if message == 6 and actor.enabled:
				if not _dispatch(actor, actor.parameters[0], actor.frame, actor.selector):
					actor.frame = 0
				actor.frame += 1
			elif message == 7:
				actor.frame = 0
			elif message == 35:
				actor.selector = argument
			_set_enabled(actor, message)
		Family.SHOT:
			if message == 6:
				_select_shot(actor)
			elif message == 7 and _camera == actor:
				actor.shot.current = false
				_camera = null
				_blank.show()
		Family.MOVER:
			if message in [6, 7]:
				actor.running = message == 6
				actor.frame = 0
			if message in [6, 35]:
				actor.selector = argument
		Family.PATH:
			if message == 6:
				actor.running = true
				if actor.flags & 16:
					actor.direction = argument
				if actor.flags & 8:
					actor.cursor = 0.0
			elif message == 7:
				actor.running = false
		Family.MODEL:
			if message == 6:
				var clip := clampi(argument, 0, actor.clips.size() - 1) if level_key == &"homew_bs" else argument
				actor.switch_clip(clip)
			elif message == 7:
				actor.sample_rate = 0.0
			_set_visible(actor, message)
		Family.FINALE_NPC:
			if message == 6:
				actor.selector = argument
				actor.running = true
			_set_visible(actor, message)
		Family.EMITTER:
			if actor.parameters[0] == 0x12:
				weather.receive(actor.source_id, message, argument)
			elif level_key == &"homew_bs":
				if actor.parameters[0] == 5:
					_effects.fire_signal(actor, message)
				elif actor.parameters[0] == 0x0e:
					if message == 6:
						actor.running = true
						actor.timer = actor.parameters[1] if actor.flags & 4 else -1
					elif message in [3, 4, 7]:
						actor.running = false
				elif actor.parameters[0] == 17 and message in [6, 7]:
					_finale_fade_change = int((255.0 if message == 6 else -255.0) / maxi(1, actor.parameters[1]))
		Family.SECTION_HIDE:
			if level_key == &"homew_bs" and actor.enabled and message in [6, 7]:
				var parent := _parent(actor)
				if parent != null:
					if message == 6:
						_effects.global_cue(0x78, parent.position, 0)
					parent.hide()
					actor.enabled = false
		Family.STREAM:
			if level_key == &"homew_bs" and actor.flags & 0x10 and message == 6 and _finale_music != null:
				_finale_music.play()
		Family.TOWER:
			var tower := actor.get_node("Tower") as FinaleTower
			tower.receive(message)
		Family.ROTOR:
			if message == 6:
				actor.angular_multiplier = argument if actor.flags & 32 else 1.0
				actor.running = true
			elif message == 7:
				actor.running = false
		Family.SLIDER, Family.HINGE:
			if message == 6:
				actor.slider_state = Actor.SlideState.OPENING
			elif message == 7 or (actor.actor_type == Family.HINGE and message == 3):
				actor.slider_state = Actor.SlideState.CLOSING
			_set_enabled(actor, message)
		Family.SWAY:
			if message in [6, 7]:
				actor.running = message == 6
		Family.FOLLOW:
			if message == 6:
				_capture(actor)
				actor.running = true
			elif message == 7:
				actor.running = false
			_set_visible(actor, message)
		Family.VOLUME:
			if message == 6 and actor.enabled:
				actor.running = true
				actor.frame = 0
			_set_enabled(actor, message)
		Family.SPEECH:
			if message == 6:
				_dialogue.start(argument if actor.flags & 2 else actor.parameters[0], actor.parameters[2])
		Family.EFFECT:
			_effects.message(actor, message, argument)


## Set the enabled.
func _set_enabled(actor: Actor, message: int) -> void:
	if message in [17, 18]:
		actor.enabled = message == 17


## Set the visible. Update visibility.
func _set_visible(actor: Actor, message: int) -> void:
	if message in [17, 18]:
		actor.visible = message == 17


## Update mode, frame, and selector.
func _controller_message(actor: Actor, message: int, argument: int) -> void:
	if message == 1 and actor.enabled and actor.flags & 4:
		actor.mode = 1
		actor.frame = 0
		actor.selector = 0
	if message in [6, 7] and actor.enabled:
		actor.mode = 1 if message == 6 else 2
		actor.frame = 0
		actor.selector = actor.counter if actor.flags & 8 else argument
	_set_enabled(actor, message)
	if message == 30 and actor.mode != 0:
		actor.frame = argument
	if message == 34 and actor.mode != 0:
		actor.frame = 0
	if message == 35 and actor.flags & 8:
		actor.counter = argument
	if message in [37, 43]:
		actor.saved_controller = Vector3i(actor.mode, actor.frame, actor.selector)
		actor.mode = 0
		actor.waiting = message == 43
	if message == 38:
		actor.mode = actor.saved_controller.x
		actor.frame = actor.saved_controller.y + 1
		actor.selector = actor.saved_controller.z


## Update the actor. Update fire timer, running, and timer.
func _update_actor(actor: Actor) -> void:
	match actor.actor_type:
		Family.CONTROLLER:
			_update_controller(actor)
		Family.SHOT:
			_update_shot(actor, false)
		Family.PATH:
			_update_path(actor)
		Family.MOVER:
			_update_mover(actor)
		Family.VOLUME:
			_update_volume(actor)
		Family.MODEL:
			_update_model(actor)
		Family.FINALE_NPC:
			if actor.visible:
				actor.advance_clip()
				var family := 0 if actor.flags & 0x20 else (4 if actor.flags & 0x2000 else 1)
				var next := actor.parameters[2] if actor.running and _dialogue.speaking_family() != family else actor.selector
				if actor.clip != next:
					actor.switch_clip(next, actor.parameters[3] / 128.0, 10.0)
		Family.EMITTER:
			if level_key == &"homew_bs" and actor.parameters[0] == 5:
				if actor.flags & 1 and not actor.parent_id.is_empty():
					_relative_pose(actor, actor.reference)
				if actor.fire_timer == 0:
					_effects.fire_signal(actor, 3)
				elif actor.fire_timer > 0:
					actor.fire_timer -= 1
			elif level_key == &"homew_bs" and actor.parameters[0] == 0x0e and actor.running:
				for water in _wave_waters:
					water.impose_vertex_wave(actor.global_position, actor.parameters[2] / 128.0, _tick)
				if actor.timer == 0:
					actor.running = false
				elif actor.timer > 0:
					actor.timer -= 1
		Family.TOWER:
			var tower := actor.get_node("Tower") as FinaleTower
			tower.tick()
		Family.JOINT:
			_joint(actor)
		Family.SLIDER, Family.HINGE:
			_update_slider(actor)
		Family.SWAY:
			_update_sway(actor)
		Family.ROTOR:
			_update_rotor(actor)
		Family.FOLLOW, Family.UV_FOLLOW:
			if actor.running or actor.actor_type == Family.UV_FOLLOW:
				_relative_pose(actor, actor.reference)
		Family.OSCILLATOR:
			_oscillate(actor, _tick - 1)
		Family.PENDULUM:
			_update_pendulum(actor)
		Family.CONSTRAINT:
			_update_constraint(actor)
		Family.EFFECT:
			var parent := _parent(actor)
			if parent != null:
				actor.position = parent.transform * actor.initial_position


## Update the controller. Update waiting, mode, and frame.
func _update_controller(actor: Actor) -> void:
	if actor.waiting:
		if _dialogue.active:
			return
		actor.waiting = false
		_controller_message(actor, 38, 0)
	if actor.mode == 0 or (not actor.enabled and actor.flags & 32):
		return
	if not _dispatch(actor, actor.parameters[actor.mode - 1], actor.frame, actor.selector):
		if not (actor.flags & 1):
			actor.mode = 0
			return
		actor.frame = 0
	actor.frame += 1


## Select the shot. Update camera remaining and camera.
func _select_shot(actor: Actor) -> void:
	if _views != null:
		var slot := clampi(actor.parameters[2], 0, 2)
		if _camera_slots[slot] != actor:
			_camera_slots[slot] = actor
			actor.camera_remaining = maxi(1, actor.parameters[0])
			_views.select(slot, actor.shot)
			if slot == 0:
				_camera = actor
				actor.shot.make_current()
				_blank.hide()
			shot_changed.emit(actor.source_id)
		_update_shot(actor, true)
		return
	if _camera != actor:
		_camera = actor
		actor.camera_remaining = maxi(1, actor.parameters[0])
		actor.shot.make_current()
		_blank.hide()
		shot_changed.emit(actor.source_id)
	_update_shot(actor, true)


## Update the shot. Update camera remaining and transform.
func _update_shot(actor: Actor, just_selected: bool) -> void:
	var fraction := 1.0 - actor.camera_remaining / maxi(1, actor.parameters[0])
	if not just_selected:
		actor.camera_remaining = maxf(0.0, actor.camera_remaining - 1.0)
	var pose := actor.reference
	var parent := _parent(actor)
	if actor.flags & 2 and parent != null:
		pose = parent.transform * pose
	var target := pose.origin - pose.basis.x * actor.parameters[1] / 128.0 * fraction
	var forward := pose.basis.z
	if actor.flags & 1 and parent != null:
		forward = parent.position - target
	actor.transform = Transform3D(Motion.facing(forward, Vector3.DOWN, pose.basis), target)


## Update the path. Update running, direction, and cursor.
func _update_path(actor: Actor) -> void:
	var p := actor.parameters
	var points: PackedVector3Array = _paths[p[1]]
	var speed := actor.direction * p[2] / 128.0 if actor.running else 0.0
	var next := Motion.advance(points, actor.cursor, speed)
	var lead := Motion.advance(points, next, p[3] / 128.0) if is_finite(next) else NAN
	if not is_finite(lead):
		_fault("Unbounded WPTS distance for " + String(actor.source_id))
		return
	var ended_forward := speed > 0.0 and (lead < actor.cursor or ((actor.flags & 64) and lead > points.size() - 1))
	var ended_backward := speed < 0.0 and actor.cursor < next
	var path_end := ended_forward or ended_backward
	if path_end and actor.flags & 2:
		actor.running = false
		actor.direction = 0
		lead = points.size() - 1 if speed > 0.0 else Motion.advance(points, 0.0, p[3] / 128.0)
		next = Motion.advance(points, lead, -p[3] / 128.0) if speed > 0.0 else 0.0
	actor.cursor = next
	var location := Motion.sample(points, next)
	var forward := Motion.sample(points, lead) - location
	if actor.flags & 128:
		forward.y = 0.0
	var axes := Motion.facing(forward, actor.basis.y if actor.flags & 256 else Vector3.UP, actor.basis)
	actor.transform = Transform3D(axes, location - axes * actor.path_offset)


## Update move target, move speed, and turn target.
func _mover_command(actor: Actor, target: Actor, message: int, argument: int) -> void:
	if message == 27:
		actor.move_target = target.source_id
		actor.move_speed = actor.parameters[1] / 128.0
		if argument == 1:
			actor.move_speed = 99999.0
		elif argument != 0:
			actor.move_speed = maxf(0.05, Motion.approximate_distance(target.position - actor.position) / argument)
	else:
		actor.turn_target = target.source_id
		actor.copy_orientation = message == 33
		actor.turn_speed = actor.parameters[2] / 128.0 * PI / 180.0
		if argument == 1:
			actor.turn_speed = 99999.0
		elif argument != 0:
			var forward := actor.position - target.position
			var axes := actor.basis if actor.copy_orientation else Motion.facing(forward, Vector3.UP, actor.basis)
			# The native rate calculation negates the temporary right axis,
			# then reconstructs the right axis while extracting the delta.
			var delta := Motion.turn_delta(actor.basis, axes)
			actor.turn_speed = maxf(0.01, absf(delta.w) / argument)


## Update the mover. Update position, basis, and frame.
func _update_mover(actor: Actor) -> void:
	var destination := _actors.get(actor.move_target) as Actor
	if destination != null:
		actor.position = actor.position.move_toward(destination.position, actor.move_speed)
	var target := _actors.get(actor.turn_target) as Actor
	if target != null:
		var axes := target.basis if actor.copy_orientation else Motion.facing(target.position - actor.position, Vector3.UP, actor.basis)
		actor.basis = Motion.turn(actor.basis, axes, actor.turn_speed)
	if actor.running:
		var frame := actor.frame
		actor.frame += 1
		actor.running = _dispatch(actor, actor.parameters[0], frame, actor.selector, true)


## Update the volume. Update frame, running, and volume state.
func _update_volume(actor: Actor) -> void:
	var parent := _parent(actor)
	if actor.running:
		var frame := actor.frame
		actor.frame += 1
		if not _dispatch(actor, actor.parameters[3], frame, 0):
			actor.running = false
			actor.volume_state = Actor.VolumeState.WAITING_FOR_EXIT
	else:
		var inverse := actor.transform.affine_inverse()
		var crossed := Motion.crossed_volume(inverse * actor.previous, inverse * parent.position, actor.parameters)
		if actor.flags & 4:
			crossed = not crossed
		if not crossed and actor.volume_state == Actor.VolumeState.WAITING_FOR_EXIT:
			actor.volume_state = Actor.VolumeState.ARMED
		if crossed and actor.volume_state == Actor.VolumeState.ARMED:
			_deliver(actor, 6, 0)
	actor.previous = parent.position


## Update the model. Update transform and visible.
func _update_model(actor: Actor) -> void:
	var parent := _parent(actor)
	if actor.flags & 1 and parent != null:
		actor.transform = parent.transform * actor.reference
	var events := actor.advance_clip()
	if events & 0x800000:
		if actor.flags & 2 and parent != null:
			_deliver(parent, 6, 0)
		if actor.flags & 0x200:
			actor.visible = false
	if actor.flags & 0x1000 and parent != null:
		for bit in range(4):
			if events & (1 << bit):
				_deliver(parent, 6, bit + 1)


## Resolve the requested model joint transform.
func _joint(actor: Actor) -> void:
	var parent := _parent(actor)
	var joint := parent.skeleton.get_bone_global_pose(actor.parameters[0])
	joint.origin *= actor.parameters[2] / 128.0
	actor.transform = parent.transform * joint


## Perform the relative pose step for the cinematic director.
func _relative_pose(actor: Actor, pose: Transform3D) -> void:
	var parent := _parent(actor)
	actor.transform = parent.transform * pose if parent != null else pose


## Update the slider. Update phase, slider state, and timer.
func _update_slider(actor: Actor) -> void:
	var p := actor.parameters
	var before := actor.slider_state
	if actor.enabled:
		var closing := before in [Actor.SlideState.CLOSING, Actor.SlideState.CLOSED]
		var target := 0.0 if closing else 1.0
		actor.phase = target if p[2] == 0 else move_toward(actor.phase, target, absf(1.0 / p[2]))
		if actor.phase == target and actor.slider_state in [Actor.SlideState.CLOSING, Actor.SlideState.OPENING]:
			actor.slider_state = Actor.SlideState.CLOSED if closing else Actor.SlideState.OPEN
	if before != actor.slider_state and actor.slider_state in [Actor.SlideState.CLOSED, Actor.SlideState.OPEN]:
		_effects.motion(actor, &"arrival")
	if before != Actor.SlideState.OPEN and actor.slider_state == Actor.SlideState.OPEN and not (actor.flags & 1):
		actor.timer = p[3]
	var fraction := actor.phase
	if actor.flags & 8:
		fraction = (cos(actor.phase * PI + PI) + 1.0) * 0.5
	var local := actor.reference
	if actor.actor_type == Family.HINGE:
		local.basis *= Basis(Vector3.UP, -deg_to_rad(p[1] / 128.0 * fraction))
	else:
		local = local.translated_local(Vector3(-p[1] / 128.0 * fraction, 0.0, 0.0))
	_relative_pose(actor, local)
	if actor.timer == 0:
		_effects.motion(actor, &"start")
		actor.slider_state = Actor.SlideState.CLOSING
	if actor.timer >= 0:
		actor.timer -= 1


## Update the rotor.
func _update_rotor(actor: Actor) -> void:
	var rate := actor.angular_rate
	var goal := actor.angular_multiplier * rate if actor.running else 0.0
	var ramp := (actor.flags & (64 if actor.running else 128)) != 0
	actor.angular_speed = move_toward(actor.angular_speed, goal, absf(rate) / 60.0) if ramp else goal
	for i in range(3):
		if actor.flags & (2 << i):
			actor.angular_phase[i] = fmod(actor.angular_phase[i] + actor.angular_speed, TAU)
	_relative_pose(actor, actor.reference * Transform3D(Motion.rotation(actor.angular_phase), Vector3.ZERO))


## Update the sway. Update cursor and sway tilt.
func _update_sway(actor: Actor) -> void:
	actor.cursor += 1.0
	var target := actor.sway_amplitude if actor.running else 0.0
	actor.sway_tilt += (target - actor.sway_tilt) * 0.1
	var angle := actor.cursor * TAU / actor.parameters[2]
	var up := Vector3(sin(angle) * actor.sway_tilt, 1.0, cos(angle) * actor.sway_tilt).normalized()
	var right := up.cross(Vector3.BACK).normalized()
	var axes := Basis(right, up, right.cross(up))
	_relative_pose(actor, actor.reference * Transform3D(axes, Vector3.ZERO))


## Perform the oscillate step for the cinematic director.
func _oscillate(actor: Actor, frame: int) -> void:
	var p := actor.parameters
	var angle := float(frame) / p[1] * TAU + PI
	var extent := p[0] / 128.0
	actor.position = actor.initial_position + extent * (actor.source.basis.x * cos(angle) + actor.source.basis.z * sin(angle))


## Update the pendulum. Update velocity, anchor, and transform.
func _update_pendulum(actor: Actor) -> void:
	var parent := _parent(actor)
	var toward := parent.position - actor.anchor
	if actor.rope_length <= 0.0:
		return
	var direction := toward.normalized()
	var factor := 0.1 * (toward.length() - actor.rope_length) / actor.rope_length
	actor.velocity = actor.velocity * 0.95 + Vector3.DOWN * 0.05 + direction * factor
	actor.anchor += actor.velocity
	var axis := parent.basis * actor.guide
	var right := direction.cross(axis).normalized()
	var axes := Basis(right, direction, right.cross(direction))
	actor.transform = Transform3D(axes, parent.position - direction * actor.rope_length)


## Update the constraint.
func _update_constraint(actor: Actor) -> void:
	var parent := _parent(actor)
	var along := (parent.position - actor.initial_position).dot(actor.guide)
	var projection := actor.initial_position + actor.guide * along
	var distance := Motion.approximate_distance(parent.position - projection)
	if distance < actor.rope_length:
		var span := sqrt(actor.rope_length * actor.rope_length - distance * distance)
		var high := projection + actor.guide * span
		var low := projection - actor.guide * span
		projection = high if Motion.approximate_distance(high - actor.position) <= Motion.approximate_distance(low - actor.position) else low
	actor.position = projection


## Configure the finale. Return [code]false[/code] when [code]_fade == null or not sources.has("37")
## or not sources.has("47")[/code].
func _configure_finale() -> bool:
	var sources: Dictionary = Dialogue.read_object(_dialogue.media_path).get("music", {})
	if _fade == null or not sources.has("37") or not sources.has("47"):
		return false
	_finale_ambience = _looping_music(str(sources["37"]))
	_finale_music = _looping_music(str(sources["47"]))
	return _finale_ambience != null and _finale_music != null


## Return [code]null[/code] when [code]not ResourceLoader.exists(path,
## "AudioStreamOggVorbis")[/code].
func _looping_music(resource: String) -> AudioStreamPlayer:
	var path := Dialogue.ROOT + resource
	if not ResourceLoader.exists(path, "AudioStreamOggVorbis"):
		return null
	var raw := load(path) as AudioStreamOggVorbis
	var stream := raw.duplicate() as AudioStreamOggVorbis
	stream.loop = true
	var player := AudioStreamPlayer.new()
	player.bus = Dialogue.BUS
	player.stream = stream
	add_child(player)
	return player


## Update the finale. Update finale fade, a, and ambience state.
func _update_finale() -> void:
	_finale_fade = clampi(_finale_fade + _finale_fade_change, 0, 255)
	_fade.color.a = _finale_fade / 255.0
	if _camera == null:
		return
	var emitter := _actors.get(&"apos_0154") as Actor
	if emitter == null:
		return
	var distance := Motion.approximate_distance(emitter.position - _camera.position)
	var radius := maxf(1.0, emitter.parameters[0] / 128.0 - 25.0)
	var volume := 0.0
	match _ambience_state:
		Ambience.INACTIVE:
			if distance < radius + 40.0:
				_finale_ambience.play()
				_ambience_state = Ambience.DISTANCE_FADE
		Ambience.FULL_VOLUME:
			if distance > radius:
				_ambience_state = Ambience.DISTANCE_FADE
			volume = 1.0
		Ambience.DISTANCE_FADE:
			if distance < radius:
				_ambience_state = Ambience.FULL_VOLUME
				volume = 1.0
			elif distance > radius + 45.0:
				_ambience_state = Ambience.INACTIVE
				_finale_ambience.stop()
			else:
				volume = maxf(0.0, (radius + 40.0 - distance) * 0.025)
	_finale_ambience.volume_db = linear_to_db(maxf(0.0001, volume))


## Complete the cinematic director.
func _complete(was_skipped: bool) -> void:
	_state = Status.COMPLETE
	set_physics_process(false)
	set_process_unhandled_input(false)
	# The scene owner can replace the world safely after the current actor dispatch.
	call_deferred("_emit_completion", was_skipped)


## Emit a completion.
func _emit_completion(was_skipped: bool) -> void:
	if _state != Status.COMPLETE:
		return
	_dialogue.cancel()
	_effects.cancel()
	if _finale_music != null:
		_finale_music.stop()
	if _finale_ambience != null:
		_finale_ambience.stop()
	if was_skipped:
		skipped.emit()
	else:
		finished.emit()


## Perform the fault step for the cinematic director.
func _fault(detail: String) -> void:
	_state = Status.FAULT
	set_physics_process(false)
	set_process_unhandled_input(false)
	_dialogue.cancel()
	_effects.cancel()
	playback_fault.emit(detail)


## Return the configuration fault for the supplied arguments.
func _configuration_fault(detail: String) -> Error:
	_state = Status.FAULT
	playback_fault.emit(detail)
	return ERR_FILE_CORRUPT
