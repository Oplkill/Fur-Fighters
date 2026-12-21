extends Node3D
## Two source-owned Ogg stream slots with proximity and scripted envelopes.

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")

## Lifecycle states of the level ambience.
enum State { IDLE, EDGE, NEAR, RISING, FADING, DISABLED }

## Zone record owned by the level ambience.
class Zone:
	var source: PortPlacement
	var stream: AudioStreamOggVorbis
	var anchor: Node3D
	var offset: Vector3
	var previous_height: float
	var radius: float
	var volume: float
	var replaces_music: bool
	var scripted: bool
	var state := State.IDLE
	var fade := 0.0
	var voice: AudioStreamPlayer

## Streams audio resource played by this scene.
@export var streams: Dictionary[StringName, AudioStreamOggVorbis] = {}

var music_gain := 1.0
var _zones: Dictionary[StringName, Zone] = {}
var _slots: Array[Zone] = [null, null]
var _device_enabled := false


## Connect the level ambience to the authored world. Return false when its required bindings cannot
## be resolved.
func bind(world: PortAuthoredWorld) -> bool:
	_device_enabled = DisplayServer.get_name() != "headless"
	var ids := streams.keys()
	ids.sort()
	ids.reverse()
	for id: StringName in ids:
		var actor: PortPlacement = world._placements.get(id)
		if actor == null or actor.actor_type != 0xf4b4 or streams[id] == null:
			return false
		var zone := Zone.new()
		zone.source = actor
		zone.stream = streams[id]
		zone.anchor = world.placement_node(actor.parent_id)
		if zone.anchor != null:
			zone.offset = zone.anchor.to_local(actor.global_position)
			zone.previous_height = zone.anchor.global_position.y
		zone.radius = maxf(1.0, actor.parameters[0] / 128.0 - 25.0)
		zone.volume = clampf(actor.parameters[2] / 255.0, 0.0, 1.0) if actor.flags & 4 else 1.0
		zone.replaces_music = bool(actor.flags & 2)
		zone.scripted = bool(actor.flags & 8)
		_zones[id] = zone
	world.bind_recipient(receive)
	return true


## Route an incoming message to the level ambience. Return whether this receiver handled it.
func receive(id: StringName, message: int, _argument: int) -> bool:
	var zone := _zones.get(id) as Zone
	if zone == null:
		return false
	match message:
		4, 17: _stop(zone)
		18:
			_stop(zone)
			zone.state = State.DISABLED
		6:
			if zone.scripted and zone.state != State.DISABLED and (zone in _slots or _start(zone)):
				zone.state = State.RISING
		7:
			if zone.scripted and zone in _slots:
				zone.state = State.FADING
	return true


## Advance the level ambience for the supplied frame interval.
func advance(listener: Vector3, delta: float) -> void:
	music_gain = 1.0
	for zone: Zone in _zones.values():
		var gain := _update_zone(zone, listener, delta * 30.0)
		if zone in _slots:
			if zone.voice != null:
				zone.voice.volume_db = linear_to_db(maxf(0.0001, gain))
			if zone.replaces_music:
				music_gain = 1.0 - gain


## Update the zone. Update fade, previous height, and state.
func _update_zone(zone: Zone, listener: Vector3, units: float) -> float:
	if zone.state in [State.RISING, State.FADING]:
		var leaving := zone.state == State.FADING
		var gain := zone.fade * zone.volume
		zone.fade = lerpf(zone.fade, 0.0 if leaving else 1.0, 1.0 - pow(15.0 / 16.0, units))
		if leaving and zone.fade < 0.002:
			_stop(zone)
			return 0.0
		return gain
	if zone.scripted or zone.state == State.DISABLED:
		return 0.0
	var point := zone.source.global_position
	if zone.anchor != null:
		var height := zone.anchor.global_position.y
		var moving := not is_equal_approx(zone.previous_height, height)
		zone.previous_height = height
		if not moving:
			if zone.state != State.IDLE:
				_stop(zone)
			return 0.0
		point = zone.anchor.to_global(zone.offset)
	var distance := Motion.approximate_distance(point - listener)
	var radius := zone.radius
	if zone.state == State.IDLE:
		if distance < radius + 40.0 and _start(zone):
			zone.state = State.EDGE
		return 0.0
	if distance < radius:
		zone.state = State.NEAR
		return zone.volume
	if zone.state == State.NEAR:
		zone.state = State.EDGE
		return zone.volume
	if distance > radius + 45.0:
		_stop(zone)
		return 0.0
	return zone.volume * clampf((radius + 40.0 - distance) * 0.025, 0.0, 1.0)


## Start the level ambience.
func _start(zone: Zone) -> bool:
	var free := _slots.find(null)
	if free < 0:
		return false
	_slots[free] = zone
	if _device_enabled:
		var voice := AudioStreamPlayer.new()
		voice.stream = zone.stream.duplicate()
		(voice.stream as AudioStreamOggVorbis).loop = true
		voice.volume_db = -80.0
		voice.bus = &"Music" if zone.replaces_music else &"Effects"
		add_child(voice)
		voice.play()
		zone.voice = voice
	return true


## Stop the level ambience.
func _stop(zone: Zone) -> void:
	var index := _slots.find(zone)
	if index >= 0:
		_slots[index] = null
	if is_instance_valid(zone.voice):
		zone.voice.stop()
		zone.voice.queue_free()
		zone.voice = null
	zone.state = State.IDLE
