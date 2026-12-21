extends RefCounted
## SRF one-shots and actor-owned loops. Godot supplies attenuation and output.

const Actor := preload("res://scripts/cinematics/cinematic_actor.gd")
const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")

var _world: Node3D
var _media: Dialogue
var _live: Array[Node] = []
var _loops: Dictionary = {}
var _pending: Array[Dictionary] = []
var _ranges: Array = []
var _creation := 0.0
var _fade := 1.0
var _bus := Dialogue.BUS
var _gameplay_bank := false
var _device_enabled := true


## Connect the cinematic effects to the authored world, the supplied media, and the supplied gameplay
## bank.
func configure(world: Node3D, media: Dialogue, gameplay_bank := false) -> void:
	_world = world
	_media = media
	_gameplay_bank = gameplay_bank
	if gameplay_bank:
		_bus = &"Effects"
		_device_enabled = DisplayServer.get_name() != "headless"
	var config := Dialogue.read_object(_media.media_path)
	_ranges = config["effect_ranges"]
	_creation = config["creation_range"]
	_fade = config["loop_fade_divisor"]


## Perform the message step for the cinematic effects.
func message(actor: Actor, code: int, argument: int) -> void:
	if code == 39:
		actor.sound_override = ((argument + 128) & 255) - 128
	elif code == 7:
		_stop_loop(actor)
	elif code == 6 and not (actor.flags & 1):
		var selector := argument if actor.sound_override == -1 else actor.sound_override
		var data := _source_sample(selector)
		if data.is_empty():
			return
		_stop_loop(actor)
		if actor.parameters[1] < 0 or actor.parameters[1] >= _ranges.size():
			return
		var volume := (actor.parameters[0] & 255) if actor.flags & 4 else 255
		var spatial := (actor.flags & 8) == 0
		var is_loop := (int(data["source_record"][0]) & 8) != 0
		var limits: Array = _ranges[actor.parameters[1]]
		if is_loop:
			_loops[actor.source_id] = {
				"actor": actor, "data": data, "volume": volume, "spatial": spatial, "limits": limits,
				"voice": null,
			}
		else:
			_pending.append({
				"data": data, "volume": volume, "spatial": spatial,
				"limits": limits, "position": actor.position,
			})


## Perform the motion step for the cinematic effects.
func motion(actor: Actor, event: StringName) -> void:
	if event == &"move":
		return  # Owned spatial loops already follow the current actor position.
	_stop_loop(actor)
	if event == &"release":
		return
	if event == &"start":
		_motion_sample(actor, actor.motion_samples[0], false)
		_motion_sample(actor, actor.motion_samples[1], true)
	elif event == &"arrival":
		_motion_sample(actor, actor.motion_samples[2], false)


## Perform the motion sample step for the cinematic effects.
func _motion_sample(actor: Actor, selector: int, allow_loop: bool) -> void:
	var data := _source_sample(selector)
	if data.is_empty():
		return
	var looped := (int(data["source_record"][0]) & 8) != 0
	var limits: Array = _ranges[3]
	if looped and allow_loop:
		_loops[actor.source_id] = {"actor": actor, "data": data, "volume": 255,
			"spatial": true, "limits": limits, "voice": null}
	elif not looped:
		_pending.append({"data": data, "volume": 255, "spatial": true,
			"limits": limits, "position": actor.position})


## Perform the spatial cue step for the cinematic effects.
func spatial_cue(actor: Actor, selector: int) -> void:
	spatial_at(actor.position, selector)


## Perform the spatial at step for the cinematic effects.
func spatial_at(position: Vector3, selector: int) -> void:
	var data := _source_sample(selector)
	if not data.is_empty():
		_pending.append({
			"data": data, "volume": 255, "spatial": true,
			"limits": [32.0, 10000.0], "position": position,
		})


## Return the source sample for the supplied arguments.
func _source_sample(selector: int) -> Dictionary:
	if selector == 0 and (_gameplay_bank or _media.level_key in ["homew_bs", "angkr_cs"]):
		return _media.sample("furfighters", 0)
	return _media.sample(_media.level_key, selector - 1)


## Perform the global cue step for the cinematic effects.
func global_cue(index: int, source: Vector3, category: int) -> void:
	var data := _media.sample("furfighters", index)
	if data.is_empty():
		return
	_pending.append({"data": data, "volume": 255, "spatial": true,
		"limits": _ranges[category], "position": source})


## Fire signal.
func fire_signal(actor: Actor, message: int) -> void:
	if message == 1 and not (actor.flags & 2):
		return
	if message in [3, 4, 7]:
		_stop_loop(actor)
		actor.fire_timer = -1
		return
	if message not in [1, 6]:
		return
	var data := _media.sample("furfighters", 0x3f)
	if data.is_empty():
		return
	var category := 1 if message == 1 else 2
	_stop_loop(actor)
	_loops[actor.source_id] = {"actor": actor, "data": data, "volume": 255,
		"spatial": true, "limits": _ranges[category], "voice": null}
	if message == 6 and actor.flags & 4:
		actor.fire_timer = actor.parameters[1]


## Advance the cinematic effects through one update.
func step(camera: Actor) -> void:
	for i in range(_live.size() - 1, -1, -1):
		if not _live[i].playing:
			_live[i].queue_free()
			_live.remove_at(i)
	for record in _pending:
		if record["spatial"]:
			if camera == null or camera.position.distance_to(record["position"]) > _creation:
				continue
		var voice := _start(record["data"], record["position"], record["volume"], record["spatial"], record["limits"], false)
		if voice != null:
			_live.append(voice)
	_pending.clear()
	for record: Dictionary in _loops.values():
		var actor := record["actor"] as Actor
		var distance := INF if camera == null else camera.position.distance_to(actor.position)
		var limits: Array = record["limits"]
		var voice := record["voice"] as Node
		var spatial := bool(record["spatial"])
		if voice == null:
			if not spatial or (distance < float(limits[1]) and distance <= _creation):
				record["voice"] = _start(record["data"], actor.position, record["volume"], spatial, limits, true)
		elif spatial:
			if distance > float(limits[1]):
				voice.queue_free()
				record["voice"] = null
			else:
				var actor_voice := voice as AudioStreamPlayer3D
				actor_voice.position = actor.position
				var margin := float(limits[1]) / maxf(_fade, 1.0)
				var ratio := clampf((float(limits[1]) - distance) / maxf(margin, 0.0001), 0.0, 1.0)
				actor_voice.volume_db = linear_to_db(maxf(0.0001, ratio * float(record["volume"]) / 255.0))


## Start the cinematic effects.
func _start(data: Dictionary, location: Vector3, volume: int, spatial: bool, limits: Array, looped: bool) -> Node:
	if not _device_enabled:
		return null
	var stream := _media.stream(data)
	if stream == null:
		return null
	if looped:
		stream = stream.duplicate() as AudioStreamWAV
		stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
		stream.loop_begin = 0
		stream.loop_end = int(data["frames"])
	var db := linear_to_db(maxf(0.0001, volume / 255.0))
	if spatial:
		var voice := AudioStreamPlayer3D.new()
		voice.bus = _bus
		voice.stream = stream
		voice.unit_size = maxf(1.0, float(limits[0]))
		voice.max_distance = float(limits[1])
		voice.volume_db = db
		_world.add_child(voice)
		voice.position = location
		voice.play()
		return voice
	var voice := AudioStreamPlayer.new()
	voice.bus = _bus
	voice.stream = stream
	voice.volume_db = db
	_world.add_child(voice)
	voice.play()
	return voice


## Stop the loop. Release owned nodes.
func _stop_loop(actor: Actor) -> void:
	var voice := _loops.get(actor.source_id, {}).get("voice") as Node
	if voice != null:
		voice.stop()
		voice.queue_free()
	_loops.erase(actor.source_id)


## Cancel the cinematic effects.
func cancel() -> void:
	for voice in _live:
		voice.stop()
		voice.queue_free()
	_live.clear()
	for record: Dictionary in _loops.values():
		var voice := record["voice"] as Node
		if voice != null:
			voice.stop()
			voice.queue_free()
	_loops.clear()
	_pending.clear()
