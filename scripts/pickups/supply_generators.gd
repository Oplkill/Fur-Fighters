extends PortEquipmentPool
## E75C creates one normal supply child per authored request. Existing equipment rules grant it.

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const GROUND_MASK := 1 | 2 | 8 | 64

## Supply record owned by the supply generators.
class Supply:
	var pickup: PortEquipmentPickup
	var base_height := 0.0
	var bob := 0.1
	var velocity := 0.0

## Start Y offset relative to its local origin.
@export var start_y_offset := 0.2
## Cast distance used by the supply generators.
@export var cast_distance := 100.0
## Ground offset relative to its local origin.
@export var ground_offset := 0.8
## Bob spring used by the supply generators.
@export var bob_spring := 0.01
## Collection range used by the supply generators.
@export var collection_range := 2.0

var _world: PortAuthoredWorld
var _supplies: Dictionary[StringName, Supply] = {}


## Connect the supply generators to the authored world and the active player. Return false when its
## required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer) -> bool:
	_world = world
	bind_player(player, player.combat)
	set_physics_process(false)
	if _definitions.is_empty() or _equipment_rules.is_empty():
		return false
	for item in _items:
		var source: PortPlacement = world._placements.get(item.source_id)
		if source == null or source.actor_type != 0xe75c or source.flags != 0:
			return false
		item.consume(-1)
		var supply := Supply.new()
		supply.pickup = item
		_supplies[item.source_id] = supply
	world.bind_recipient(receive)
	return true


## Route an incoming message to the supply generators. Return whether this receiver handled it.
func receive(id: StringName, message: int, _argument: int) -> bool:
	var supply := _supplies.get(id) as Supply
	if supply == null:
		return false
	if message == 6 and not supply.pickup.active:
		var parent := _world.placement_node(id)
		var start := parent.global_position + Vector3.UP * start_y_offset
		var end := start - Vector3.UP * cast_distance
		var query := PhysicsRayQueryParameters3D.create(start, end, GROUND_MASK)
		query.hit_back_faces = true
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		var point: Vector3 = hit.get("position", end)
		supply.base_height = point.y + ground_offset
		supply.bob = 0.1
		supply.velocity = 0.0
		supply.pickup.global_position = Vector3(point.x, supply.base_height + supply.bob, point.z)
		supply.pickup.restore()
	return true


## Advance the supply generators for the supplied frame interval.
func advance(delta: float) -> void:
	var player := _player as PortCampaignPlayer
	if not is_instance_valid(player):
		return
	_time_fraction += delta * 30.0
	var ticks := floori(_time_fraction)
	_time_fraction -= ticks
	for supply: Supply in _supplies.values():
		var item := supply.pickup
		if not item.active:
			continue
		for tick in ticks:
			supply.velocity -= supply.bob * bob_spring
			supply.bob += supply.velocity
		item.global_position.y = supply.base_height + supply.bob
		var health := player.health
		if health <= 0 or Motion.approximate_distance(player.rescue_pose().origin - item.global_position) >= collection_range:
			continue
		if not _reject(item, health, _weapon) and _apply(item, player, health, _weapon):
			item.consume(-1)
			equipment_collected.emit(item.source_id, item.pickup_id, player)
