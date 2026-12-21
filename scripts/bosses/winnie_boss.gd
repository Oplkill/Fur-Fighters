extends "res://scripts/bosses/battle_cast_actor.gd"
## B909 turns through the source orbit and releases/reconnects 5379.

## Reports the authored route chosen by the actor.
signal route_selected(recipient: StringName, selector: int)
## Requests cue from the owning scene.
signal cue_requested(sample: int, position: Vector3)

const GROUND_MASK := 512

## Named operating modes of the Winnie boss.
enum Mode { DORMANT = 0, ORBIT = 1, HIT = 2, REVERSING = 3, SENDING_MAI = 4, WAITING_FOR_MAI = 5, REJOINING = 6, FINAL_ORBIT = 7, DEFEATED = 9 }

## The clip names describe their use by this model. Values are the unchanged source indices.
enum Clip {
	ORBIT_SWIM = 0,
	HIT_REACTION = 1,
	REJOIN_MAI = 3,
	SEND_MAI = 4,
	TURN_AROUND = 5,
	DEFEAT = 6,
}

var health := 4
var stage := 0
var orbit_center: PortPlacement
var _facing := 1.0

@onready var _receiver: Area3D = $Receiver


## Connect the Winnie boss to the active player, the supplied center, and the supplied data. Return
## false when its required bindings cannot be resolved.
func configure(player: PortCampaignPlayer, center: PortPlacement, data: Dictionary) -> bool:
	if not _bind_actor(player, data["player_bounds"], 4, 7) or center == null:
		return false
	orbit_center = center
	_set_mode(Mode.DORMANT, Clip.ORBIT_SWIM, 20)
	return true


## Route an incoming message to the Winnie boss.
func receive(message: int) -> void:
	if message == 7:
		_set_mode(Mode.DORMANT, Clip.ORBIT_SWIM, 0)
	if message != 6:
		return
	if mode == Mode.DORMANT:
		_set_mode(Mode.ORBIT, Clip.ORBIT_SWIM, 20)
		_route(parameters[0], 0)
	elif mode == Mode.WAITING_FOR_MAI:
		_cue(16)
		_set_mode(Mode.REJOINING, Clip.REJOIN_MAI, 120)
		_route(parameters[1], 2)


## Run one simulation update for the Winnie boss.
func tick() -> void:
	if mode == Mode.DORMANT:
		return
	_animate(0.44444445 if mode == Mode.DEFEATED else 0.5)
	if mode in [Mode.ORBIT, Mode.FINAL_ORBIT]:
		var center := orbit_center.global_position
		var delta := global_position - center
		var angle := atan2(delta.x, delta.z) + _facing / 128.0
		_face(Vector3(_facing * cos(angle), 0.0, -_facing * sin(angle)))
		global_position = Vector3(center.x + 128.0 * sin(angle), global_position.y, center.z + 128.0 * cos(angle))
		var floor_hit := _query(global_position + Vector3.UP * 5.0, global_position - Vector3.UP * 20.0, GROUND_MASK)
		if not floor_hit.is_empty():
			global_position = floor_hit["position"]
	_receiver.global_transform = _joint(3)
	timer -= 1
	if timer > 0:
		return
	match mode:
		Mode.ORBIT, Mode.WAITING_FOR_MAI, Mode.FINAL_ORBIT: timer = 20
		Mode.HIT: _set_mode(Mode.REVERSING, Clip.TURN_AROUND, 60)
		Mode.REVERSING:
			_facing = -_facing
			_set_mode(Mode.FINAL_ORBIT if stage == 2 else Mode.ORBIT, Clip.ORBIT_SWIM, 20)
		Mode.SENDING_MAI:
			health = 4
			_set_mode(Mode.WAITING_FOR_MAI, Clip.SEND_MAI, 120)
		Mode.REJOINING:
			if stage == 2:
				health = 6
			_set_mode(Mode.FINAL_ORBIT if stage == 2 else Mode.ORBIT, Clip.ORBIT_SWIM, 20)
		Mode.DEFEATED:
			if _player.health > 0:
				_set_mode(Mode.DORMANT, Clip.ORBIT_SWIM, 0)
				_route(parameters[1], 0)


## Delegate the request to [code]_joint()[/code] and return its result.
func head() -> Transform3D:
	return _joint(3)


## Return whether a shot approaching with the supplied properties can target the current receiver.
func is_shot_target(direction: Vector3, _category: int, _surface_flags: int) -> bool:
	return mode in [Mode.ORBIT, Mode.FINAL_ORBIT] and direction.dot(global_basis.z) > 0.0


## Apply an incoming damage packet using the Winnie boss’s own damage rules.
func receive_damage(packet: PortDamagePacket) -> void:
	if not is_shot_target(packet.direction, packet.category, packet.surface_flags):
		return
	health -= 2 if packet.category in [3, 5] else 1
	if health >= 1:
		_cue(5)
		_set_mode(Mode.HIT, Clip.HIT_REACTION, 30)
	elif stage == 2:
		_cue(7)
		_set_mode(Mode.DEFEATED, Clip.DEFEAT, 120)
	else:
		_cue(16)
		stage += 1
		_set_mode(Mode.SENDING_MAI, Clip.SEND_MAI, 30)
		_route(parameters[0], 0)
		_route(parameters[1], 1)


## Route the requested source sound cue through the local presentation owner.
func _cue(sample: int) -> void:
	cue_requested.emit(sample, global_position)


## Send the selected route to its authored recipient.
func _route(index: int, selector: int) -> void:
	route_selected.emit(StringName("apos_%04d" % index), selector)


## Enter the requested mode and initialize its timing and presentation state.
func _set_mode(state: Mode, next: Clip, duration: int) -> void:
	mode = state
	_active_clip = int(next)
	timer = duration
	_show_state(mode != Mode.DORMANT, _receiver)
