class_name PortReplayRecord
extends Resource
## Offline-decoded demo input and its private starting state.

const Weapon := preload("res://scripts/combat/weapon.gd")

## Level used by the replay record.
@export var level: StringName
## Fingerprint of the source data associated with this resource.
@export var source_sha256: String
## Starting character slot for replay playback.
@export var character: PortCharacterProfile.Character = PortCharacterProfile.Character.ROOFUS
## Health used by the replay record.
@export var health: int
## Weapon selected at the start of the replay.
@export var selected_weapon: Weapon.Id = Weapon.Id.MELEE
## Bitmask of weapons available at the start of the replay.
@export var owned_weapons: int
## Ammo used by the replay record.
@export var ammo: PackedInt32Array
## Starting health for each playable roster slot, in roster order.
@export var character_health: PackedInt32Array
## Starting career pyramid total carried into the replay.
@export var lifetime_tokens: int
## Starting career rescue total carried into the replay.
@export var lifetime_rescues: int
## Horizontal pointer deltas for the recorded ticks.
@export var mouse_x: PackedInt32Array
## Vertical pointer deltas for the recorded ticks.
@export var mouse_y: PackedInt32Array
## Recorded input button bits, sampled once per replay tick.
@export var buttons: PackedInt32Array


## Make progress. Update level, character index, and health.
func make_progress() -> PortProgress:
	var progress := PortProgress.new()
	progress.level = level
	progress.character_index = character
	progress.health = health
	progress.character_health = character_health.duplicate()
	progress.inventory = {"selected": selected_weapon, "owned": owned_weapons, "ammo": Array(ammo)}
	progress.imported_fields = {"token_offset": lifetime_tokens, "rescue_offset": lifetime_rescues}
	return progress


## Test the valid condition for the supplied state.
func valid() -> bool:
	return not level.is_empty() and character in PortCharacterProfile.Character.values() \
		and character_health.size() == PortCharacterProfile.Character.size() \
		and ammo.size() == 7 and not buttons.is_empty() and mouse_x.size() == buttons.size() \
		and mouse_y.size() == buttons.size()
