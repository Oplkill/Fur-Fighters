extends Node3D
## 8789 selector 8: authored timer, live hull muzzle and dedicated shell.

## Shell model scene instantiated by the owning node.
@export var shell_model: PackedScene
## Stable ID of the placement that controls this node.
@export var placement_id := &"apos_0037"

var _source: PortPlacement
var _hull: PortSectionMotion
var _player: PortCampaignPlayer
var _muzzle: Transform3D
var _enabled := true
var _active := false
var _interval := 0
var _cooldown := 0.0


## Connect the tank launcher to the authored world and the active player. Return false when its
## required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer) -> bool:
	_source = world._placements.get(placement_id)
	if _source == null or _source.actor_type != 0x8789 or _source.parameters[0] != 8 or shell_model == null:
		return false
	_hull = world.placement_node(_source.parent_id) as PortSectionMotion
	_player = player
	if _hull == null or _player.combat == null:
		return false
	_muzzle = _hull.global_transform.affine_inverse() * _source.global_transform
	return true


## Route an incoming message to the tank launcher.
func receive(message: int) -> void:
	match message:
		6:
			if _enabled and (_source.flags & 1 or _interval == 0):
				_active = true
				_interval = _source.parameters[1]
		7:
			if _source.flags & 1:
				_active = false
		17: _enabled = true
		18: _enabled = false


## Advance the tank launcher by the supplied simulation ticks.
func advance(units: float, ticks: int) -> void:
	_interval = maxi(0, _interval - ticks)
	var ready := _cooldown == 0.0
	_cooldown = maxf(0.0, _cooldown - units)
	if not _active or not _enabled or not ready or _interval != 0:
		return
	var muzzle := _hull.global_transform * _muzzle
	_player.combat.submit_native_shell(_hull, muzzle.origin, muzzle.basis.z, shell_model)
	_cooldown = 16.0
	if _source.flags & 1:
		_interval = _source.parameters[1]
	else:
		_active = false
