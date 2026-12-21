extends RefCounted
## Source-authored 22C6 transfers between existing point markers in one scene.

const ACTOR_TYPE := 0x22c6
const LEVELS := [&"homew_hb", &"angkr_l3", &"final_l1", &"final_l2"]


## Lifecycle states of the local teleports.
enum State { DISABLED = -1, READY = 0, IN_TRANSIT = 1 }

## Runtime state of one entry marker and its paired teleport destination.
class Transfer:
	var source: PortPlacement
	var destination: PortPlacement
	var state := State.READY
	var delay := -1
	var hidden := false


var _ordered: Array[Transfer] = []
var _by_id: Dictionary[StringName, Transfer] = {}
var _player: PortCampaignPlayer


## Initialize the local teleports from the source placements and the active player.
func _init(placements: Dictionary[StringName, PortPlacement], player: PortCampaignPlayer) -> void:
	_player = player
	for actor in placements.values():
		if actor.actor_type != ACTOR_TYPE:
			continue
		var transfer := Transfer.new()
		transfer.source = actor
		transfer.destination = placements.get(actor.parent_id)
		_by_id[actor.source_id] = transfer
		_ordered.append(transfer)
	_ordered.reverse()


## Route an incoming message to the local teleports. Return whether this receiver handled it.
func receive(target: StringName, message: int) -> bool:
	var transfer: Transfer = _by_id.get(target)
	if transfer == null:
		return false
	if message == 17:
		transfer.state = State.READY
	elif message == 18:
		transfer.state = State.DISABLED
	return true


## Advance the local teleports by the supplied simulation ticks.
func advance(ticks: int, player_alive: bool) -> void:
	var hidden := false
	for transfer in _ordered:
		var source := transfer.source
		var destination := transfer.destination
		if transfer.state == State.READY and player_alive and destination != null:
			var radius := source.parameters[1] / 128.0 if source.flags & 2 else 2.0
			var displacement := (_player.rescue_pose().origin - source.global_position).abs()
			var largest := maxf(displacement.x, maxf(displacement.y, displacement.z))
			if (displacement.x + displacement.y + displacement.z + largest) * 0.5 < radius:
				transfer.state = State.IN_TRANSIT
				transfer.delay = source.parameters[0]
				transfer.hidden = true
		elif transfer.state == State.IN_TRANSIT:
			_player.pin_local_transfer(source.global_position)
		for tick in ticks:
			if transfer.delay == 0 and transfer.state == State.IN_TRANSIT:
				_player.complete_local_transfer(destination.global_transform)
				transfer.state = State.READY
				transfer.hidden = false
			if transfer.delay >= 0:
				transfer.delay -= 1
		hidden = hidden or transfer.hidden
	_player.set_local_transfer_hidden(hidden)
