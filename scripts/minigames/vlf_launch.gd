extends RefCounted
## The launch's source 5921 seat and 885A timeout. Timers and rewards use the level's SCPT.

const SEAT := &"apos_0575"
const DAMAGE := &"apos_0552"
const Animations := preload("res://scripts/player_animations.gd")
const RATES: Array[float] = [0.05, 0.05, 0.05, 0.1, 0.1, 0.1]

var _player: PortCampaignPlayer
var _damage: PortPlacement
var _anchor: Node3D
var _local: Transform3D
var _carrying := false


## Connect the VLF launch to the authored world and the active player. Return false when its required
## bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer) -> bool:
	var seat: PortPlacement = world._placements.get(SEAT)
	_damage = world._placements.get(DAMAGE)
	if seat == null or seat.actor_type != 0x5921 or _damage == null or _damage.actor_type != 0x885a \
			or _damage.flags != 1 or _damage.parameters[0] != 3:
		return false
	var source_anchor: PortPlacement = world._placements.get(seat.parent_id)
	_anchor = world.placement_node(seat.parent_id)
	if source_anchor == null or source_anchor.actor_type != 0x2e56 or not _anchor is PortSectionMotion:
		return false
	_player = player
	_local = source_anchor.global_transform.affine_inverse() * seat.global_transform
	world.bind_recipient(_receive)
	return true


## Advance the VLF launch through the current update.
func advance() -> void:
	if not _carrying:
		return
	if _player.health <= 0:
		release()
		return
	var character := int(_player.character_index)
	var clip := Animations.track_name(character, int(Animations.VLF_SEATED_CLIPS[character]))
	_player.ride_authored_pose(_anchor.global_transform * _local, clip, RATES[character])


## Release the VLF launch.
func release() -> void:
	_carrying = false
	if is_instance_valid(_player):
		_player.end_authored_ride()


## Route an incoming message to the VLF launch. Return whether this receiver handled it.
func _receive(id: StringName, message: int, _argument: int) -> bool:
	if id == SEAT:
		if message == 6 and _player.health > 0:
			_carrying = true
		elif message == 7:
			release()
	elif id == DAMAGE:
		if message == 6:
			var packet := PortDamagePacket.new()
			packet.source_actor = _damage
			packet.receiver = _player
			packet.amount = 2000
			packet.category = _damage.parameters[0]
			packet.position = _player.rescue_pose().origin
			packet.direction = Vector3.UP
			packet.deliver()
	else:
		return false
	return true
