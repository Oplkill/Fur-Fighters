class_name PortEquipmentPickup
extends Node3D
## One pooled pickup's authored identity and editable ground placement.

const Weapon := preload("res://scripts/combat/weapon.gd")

## Stable placement ID used to bind authored messages and saved progress.
@export var source_id: StringName
## Source actor type code used for dispatch.
@export var actor_type: int
## Source order of this equipment pickup within its pool.
@export var pool_ordinal: int
## Source effect ID used to select what collecting this pickup does.
@export var pickup_id: int
## Raw source bits used when applying the rules for this pickup.
@export var native_flags := 7
## Authored position used by the equipment pickup.
@export var authored_position := Vector3.ZERO
## Source ground used by the equipment pickup.
@export var source_ground: String
## Source section index associated with the pickup support surface.
@export var source_ground_section := -1
## Only used for a pickup that grants a weapon.
@export var weapon_id: Weapon.Id = Weapon.Id.MELEE
## Weapon grant slot used by the equipment pickup.
@export var weapon_grant_slot := -1

var active := true
var return_ticks := -1
var _materials_ready := false


## Both baked scenes and runtime pickups need the source additive/alpha material modes.
func prepare_materials() -> void:
	if not _materials_ready:
		PortNativeMaterials.apply(self)
		_materials_ready = true


## Test the touched condition for the supplied state.
func touched(at: Vector3) -> bool:
	var distance := (global_position - at).abs()
	if maxf(distance.x, distance.z) + 0.5 * minf(distance.x, distance.z) >= 3.0:
		return false
	var components := [distance.x, distance.y, distance.z]
	components.sort()
	return components[2] + 0.5 * (components[0] + components[1]) < 2.0


## Perform the consume step for the equipment pickup.
func consume(delay: int) -> void:
	active = false
	hide()
	return_ticks = delay


## Advance the equipment pickup by the supplied simulation ticks.
func advance(ticks: int) -> bool:
	if active or return_ticks < 0:
		return false
	return_ticks -= ticks
	if return_ticks >= 1:
		return false
	restore()
	return true


## Restore the equipment pickup.
func restore() -> void:
	return_ticks = -1
	active = true
	show()
