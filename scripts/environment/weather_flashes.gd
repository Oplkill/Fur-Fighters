extends RefCounted
## ECB1 subtype 0x12 owns a vertical source light and latches the nearest player's rain bit.

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")

## Weather flash exposure as carried in a presentation snapshot.
enum Exposure { INACTIVE = 0, SHELTERED = 1, EXPOSED = 2 }

## Light instance, source duration and active exposure state for one weather flash.
class Flash:
	var actor: PortPlacement
	var light: DirectionalLight3D
	var duration: int
	var remaining := -1
	var exposure_mode := Exposure.INACTIVE
	var intensity := 0

var flashes: Dictionary[StringName, Flash] = {}
var _players: Callable
var _rain_exposure: Callable
var _clock := 0.0


## Connect the weather flashes to the scene host, the source placements, and the supplied players.
func bind(host: Node3D, placements: Array, players := Callable(), exposure := Callable()) -> void:
	_players = players
	_rain_exposure = exposure
	for node in placements:
		var actor := node as PortPlacement
		if actor == null or actor.actor_type != 0xecb1 or actor.parameters[0] != 0x12:
			continue
		var flash := Flash.new()
		flash.actor = actor
		flash.duration = actor.parameters[1]
		if flash.duration <= 0:
			push_error("Invalid source ECB1/0x12 duration at %s." % actor.source_id)
			continue
		flash.light = DirectionalLight3D.new()
		flash.light.name = "WeatherFlash_" + String(actor.source_id)
		# Keep the light registered so Compatibility reuses the directional shader
		# variants when a flash starts. Zero energy leaves the scene unlit by it.
		flash.light.light_energy = 0.0
		host.add_child(flash.light)
		flash.light.top_level = true
		flash.light.global_transform = Transform3D(Basis(Vector3.RIGHT, -PI / 2.0), actor.global_position)
		flashes[actor.source_id] = flash


## Route an incoming message to the weather flashes. Return whether this receiver handled it.
func receive(id: StringName, message: int, _argument: int) -> bool:
	var flash := flashes.get(id) as Flash
	if flash == null or message == 42:
		return false
	if message == 6:
		var nearest := _nearest(flash.actor.global_position)
		var exposed := nearest == null or (
			_rain_exposure.is_valid() and bool(_rain_exposure.call(nearest.rescue_pose().origin)))
		flash.exposure_mode = Exposure.EXPOSED if exposed else Exposure.SHELTERED
		flash.remaining = flash.duration
		_set_intensity(flash, 0)
	elif message in [3, 4, 7]:
		_stop(flash)
	return true


## Advance the weather flashes by the supplied source time interval. Stop and set intensity.
func advance(units: float) -> void:
	if flashes.is_empty():
		return
	_clock += units
	var ticks := floori(_clock + 0.0000001)
	_clock -= ticks
	for step in ticks:
		for flash in flashes.values():
			if flash.remaining < 0:
				continue
			if flash.remaining == 0:
				_stop(flash)
				continue
			var ratio := float(flash.remaining) / float(flash.duration)
			if ratio < 0.5:
				ratio += ratio * 0.6499999761581421
			_set_intensity(flash, int(ratio * 255.0))
			flash.remaining -= 1


## Encode active flashes as remaining ticks, exposure value and intensity for replication.
func presentation_state() -> Dictionary:
	var state := {}
	for id in flashes:
		var flash := flashes[id]
		if flash.exposure_mode != Exposure.INACTIVE:
			state[id] = Vector3i(flash.remaining, flash.exposure_mode, flash.intensity)
	return state


## Validate and restore flash snapshots. Clear lights whose snapshots are missing or invalid.
func restore_presentation(state: Dictionary) -> void:
	for id in flashes:
		var flash := flashes[id]
		var frame: Variant = state.get(id)
		if not frame is Vector3i or frame.x not in range(flash.duration + 1) or frame.y not in [Exposure.SHELTERED, Exposure.EXPOSED]:
			_stop(flash)
			continue
		flash.remaining = frame.x
		flash.exposure_mode = frame.y as Exposure
		_set_intensity(flash, clampi(frame.z, 0, 255))


## Find the nearest eligible candidate to the supplied reference position.
func _nearest(position: Vector3) -> PortCampaignPlayer:
	if not _players.is_valid():
		return null
	var found: PortCampaignPlayer
	var distance := 100000.0
	for actor in _players.call():
		var player := actor as PortCampaignPlayer
		if not is_instance_valid(player):
			continue
		var candidate := Motion.approximate_distance(position - player.rescue_pose().origin)
		if candidate < distance:
			distance = candidate
			found = player
	return found


## Stop the weather flashes.
static func _stop(flash: Flash) -> void:
	flash.remaining = -1
	flash.exposure_mode = Exposure.INACTIVE
	_set_intensity(flash, 0)


## Set the intensity. Update intensity and light energy.
static func _set_intensity(flash: Flash, value: int) -> void:
	flash.intensity = value
	flash.light.light_energy = value / 255.0
