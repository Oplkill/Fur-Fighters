extends Area3D
## Native editor-authored area that enters the campaign's normal save and transition queue.

## Destination used by the native level portal.
@export var destination: StringName
## Duration of the transition before entering the destination map.
@export_range(0.0, 12.0, 0.1) var transition_seconds := 0.0

var _player: PortCampaignPlayer
var _exit: PortCampaignExit


## Connect the active player to the native level portal and register its player-dependent behavior.
func bind_player(player: PortCampaignPlayer) -> PortCampaignExit:
	if destination.is_empty():
		return null
	_player = player
	_exit = PortCampaignExit.new()
	_exit.name = "CampaignTransition"
	_exit.destination = destination
	_exit.initially_active = true
	_exit.countdown_units = transition_seconds * 30.0
	_exit.reset()
	add_child(_exit)
	body_entered.connect(_on_body_entered)
	return _exit


## Handle entry of the body into the monitored region.
func _on_body_entered(body: Node3D) -> void:
	if body == _player and _player.health > 0:
		_exit.receive(6)
