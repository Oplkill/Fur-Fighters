class_name PortDigPassages
extends Node3D
## Roofus-only rubble transfers with proximity checks, timed fades and a temporary movement lock.

const PHASE_UNITS := 86

## Effect audio resource played by this scene.
@export var effect: AudioStreamWAV

@onready var _cover: ColorRect = $Overlay/Fade
@onready var _audio: AudioStreamPlayer = $Sound

var _sites: Dictionary[StringName, PortDigPassage] = {}
var _player: PortCampaignPlayer
var _timer := 0
var _state := PortCampaignPlayer.DigPhase.IDLE
var _locked_out := false
var _clock := 0.0


## Initialize the dig passages after its scene children become available.
func _ready() -> void:
	_audio.bus = &"Effects"


## Connect the active player to the dig passages and register its player-dependent behavior.
func bind_player(player: PortCampaignPlayer) -> void:
	_player = player
	for child in get_children():
		if child is PortDigPassage:
			_sites[child.source_id] = child
	_player.bind_dig(begin)
	process_physics_priority = -8


## Begin the dig passages.
func begin() -> bool:
	if _state != PortCampaignPlayer.DigPhase.IDLE or _locked_out or not is_instance_valid(_player) or _player.character_index != PortCharacterProfile.Character.ROOFUS:
		return false
	var nearest := _nearest()
	if nearest.is_empty() or float(nearest.distance) >= 2.0:
		return false
	var site: PortDigPassage = nearest.site
	if not site.destination_id.is_empty() and not _sites.has(site.destination_id):
		return false
	_state = PortCampaignPlayer.DigPhase.ENTERING
	_timer = PHASE_UNITS
	_player.set_dig_state(PortCampaignPlayer.DigPhase.ENTERING)
	_play_effect()
	return true


## Run the dig passages update on the physics clock.
func _physics_process(delta: float) -> void:
	if not is_instance_valid(_player) or (_state == PortCampaignPlayer.DigPhase.IDLE and not _locked_out):
		return
	var nearest := _nearest()
	if _locked_out and (nearest.is_empty() or float(nearest.distance) > 2.0499999523):
		_locked_out = false
	if _state == PortCampaignPlayer.DigPhase.IDLE:
		return
	_clock += delta * 30.0
	var ticks := floori(_clock)
	_clock -= ticks
	_timer = maxi(0, _timer - ticks)
	if _timer == 0:
		if _state == PortCampaignPlayer.DigPhase.ENTERING:
			if nearest.is_empty():
				_complete()
				return
			var entry: PortDigPassage = nearest.site
			var exit: PortDigPassage = entry if entry.destination_id.is_empty() else _sites.get(entry.destination_id)
			if exit == null:
				_complete()
				return
			_player.place_after_dig(exit.global_transform)
			_state = PortCampaignPlayer.DigPhase.EMERGING
			_timer = PHASE_UNITS
			_locked_out = true
			_player.set_dig_state(PortCampaignPlayer.DigPhase.EMERGING)
			_play_effect()
		else:
			_complete()
	var alpha := 3.0 * (PHASE_UNITS - _timer) if _state == PortCampaignPlayer.DigPhase.ENTERING else 255.0 - 3.0 * (PHASE_UNITS - _timer)
	_cover.color.a = clampf(alpha / 255.0, 0.0, 1.0)


## Complete the dig passages.
func _complete() -> void:
	_state = PortCampaignPlayer.DigPhase.IDLE
	_player.set_dig_state(PortCampaignPlayer.DigPhase.IDLE)
	_cover.color.a = 0.0


## Find the nearest eligible candidate to the supplied reference position.
func _nearest() -> Dictionary:
	var distance := 200.0
	var closest: PortDigPassage
	var point := _player.global_position + Vector3.UP * 0.5
	for site: PortDigPassage in _sites.values():
		var delta := (site.global_position - point).abs()
		var span := maxf(delta.x, delta.z) + 0.5 * minf(delta.x, delta.z)
		if span < distance and point.y > site.to_global(Vector3.DOWN * 0.5).y - 2.0 \
				and point.y < site.to_global(Vector3.UP * 0.5).y + 8.0:
			closest = site
			distance = span
	return {"site": closest, "distance": distance} if closest != null else {}


## Play the effect.
func _play_effect() -> void:
	if effect != null and DisplayServer.get_name() != "headless":
		_audio.stream = effect
		_audio.play()


## Release resources and restore state when the dig passages leaves the scene tree.
func _exit_tree() -> void:
	if is_instance_valid(_audio):
		_audio.stop()
		_audio.stream = null
