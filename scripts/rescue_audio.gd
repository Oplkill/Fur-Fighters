extends Node3D
## Positional departure effects and a level-owned looping lift sound.

const CATALOG := "res://generated/rescues/catalog.json"

var _configuration: Dictionary
var _loop: AudioStreamPlayer3D
var _voices: Array[Node] = []
var _random := 1


## Initialize the rescue audio from its available scene data.
func configure() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(CATALOG))
	if data is Dictionary:
		_configuration = data.get("audio", {})


## Begin the rescue audio.
func begin() -> void:
	if not _configuration.is_empty():
		_play_center(_configuration.begin)


## Perform the phase changed step for the rescue audio.
func phase_changed(child: PortRescueChild, phase: PortRescueChild.Phase) -> void:
	if _configuration.is_empty():
		return
	if phase == PortRescueChild.Phase.LIFT:
		_play_spatial(_configuration.lift_start, child.global_position)
		_loop = _play_spatial(_configuration.lift_loop, child.global_position, true)
	elif phase == PortRescueChild.Phase.DEPARTURE:
		_play_spatial(_configuration.departure[child.species], child.global_position)


## Return the waiting range from the current state.
func waiting_range() -> float:
	return float(_configuration.get("cry_range", 0.0))


## Return the cry waiting for the supplied arguments.
func cry_waiting(child: PortRescueChild, distance: float) -> int:
	var fraction := distance / waiting_range()
	if not child.flags & 0x80:
		var pitch: Array = _configuration.cry_pitch
		var ranges: Array = _configuration.cry_distance
		_play_spatial(_configuration.waiting[child.species], child.global_position, false,
			(int(pitch[0]) + (1.0 - fraction) * int(pitch[1])) / 256.0,
			Vector2(float(ranges[0]), float(ranges[1])))
	return 20 + _draw(30) + int(fraction * (120 + _draw(90)))


## Perform the cry hit step for the rescue audio.
func cry_hit(child: PortRescueChild) -> void:
	if _configuration.has("hit"):
		_play_spatial(_configuration.hit[child.species], child.global_position,
			false, float(_configuration.hit_pitch) / 256.0)


## Perform the position lift step for the rescue audio.
func position_lift(point: Vector3) -> void:
	if is_instance_valid(_loop):
		_loop.global_position = point


## Complete the rescue audio.
func complete(player: PortCampaignPlayer, credited: bool, level: StringName) -> void:
	if is_instance_valid(_loop):
		_release(_loop)
		_loop = null
	if not credited or _configuration.is_empty():
		return
	var pitch: Array = _configuration.reaction_pitch
	var sound: String = _configuration.reaction[player.character_index]
	if level == &"space_bs" and player.character_index == PortCharacterProfile.Character.JULIETTE:
		sound = _configuration.reaction_space
	_play_center(sound, (int(pitch[0]) + _draw(int(pitch[1]))) / 256.0)


## Draw the rescue audio from its current presentation state.
func _draw(count: int) -> int:
	_random = (_random * 214013 + 2531011) & 0xffffffff
	return ((_random >> 16) & 32767) % count


## Play the center. Update bus, stream, and pitch scale.
func _play_center(path: String, pitch := 1.0) -> void:
	var wave := load(path) as AudioStreamWAV
	if wave == null:
		return
	var voice := AudioStreamPlayer.new()
	voice.bus = &"Effects"
	voice.stream = wave
	voice.pitch_scale = pitch
	_start(voice, true)


## Play the spatial. Return [code]null[/code] when there is no wave.
func _play_spatial(path: String, point: Vector3, loop := false, pitch := 1.0,
		distance := Vector2.ZERO) -> AudioStreamPlayer3D:
	var wave := load(path) as AudioStreamWAV
	if wave == null:
		return null
	if loop:
		wave = wave.duplicate() as AudioStreamWAV
		wave.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wave.loop_begin = 0
		wave.loop_end = roundi(wave.get_length() * wave.mix_rate)
	var voice := AudioStreamPlayer3D.new()
	voice.bus = &"Effects"
	voice.stream = wave
	voice.pitch_scale = pitch
	voice.unit_size = distance.x if distance.x > 0.0 else float(_configuration.distance[0])
	voice.max_distance = distance.y if distance.y > 0.0 else float(_configuration.distance[1])
	add_child(voice)
	voice.global_position = point
	_start(voice, not loop)
	return voice


## Start the rescue audio.
func _start(voice: Node, one_shot: bool) -> void:
	if voice.get_parent() == null:
		add_child(voice)
	_voices.append(voice)
	if one_shot:
		voice.finished.connect(_release.bind(voice), CONNECT_ONE_SHOT)
	voice.play()


## Release the supplied voice for the rescue audio.
func _release(voice: Node) -> void:
	_voices.erase(voice)
	voice.stop()
	voice.stream = null
	voice.queue_free()


## Release resources and restore state when the rescue audio leaves the scene tree.
func _exit_tree() -> void:
	for voice in _voices:
		voice.stop()
		voice.stream = null
	_voices.clear()
