@tool
class_name PortCharacterProfile
extends Resource
## Editable movement, animation and combat settings for one playable character model.

const Animations := preload("res://scripts/player_animations.gd")
const CombatAbilities := preload("res://scripts/combat/character_combat_abilities.gd")

## Ordinals are shared by the roster, existing profiles and campaign saves.
enum Character { ROOFUS = 0, JULIETTE = 1, BUNGALOW = 2, TWEEK = 3, RICO = 4, CHANG = 5 }
## Only these model variants are available in the port.
enum ModelVariant { STANDARD = 0, TEMPLE = 1, SPACESUIT = 3 }

## Playable roster slot associated with this profile.
@export var character_index: Character = Character.ROOFUS:
	set(value):
		character_index = value
		notify_property_list_changed()
## Model variant for this character profile.
@export var variant: ModelVariant = ModelVariant.STANDARD
## Model scene instantiated by the owning node.
@export var model: PackedScene
## Portrait scene instantiated by the owning node.
@export var portrait: PackedScene
## Combat abilities used by the character profile.
@export var combat_abilities: CombatAbilities
## Radius used by the character profile.
@export var radius: float
## Maximum speed used by the character profile.
@export var maximum_speed: float
## Run animation rate used by the character profile.
@export var run_animation_rate := 1.0
## Death animation used by the character profile.
@export_storage var death_animation: StringName
## Death rate used by the character profile.
@export var death_rate: float
## Water probe height used by the character profile.
@export var water_probe_height := 1.0
## Water animations used by this scene, in authored order.
@export_storage var water_animations: Array[StringName] = []
## Water bounds height used by the character profile.
@export var water_bounds_height := 0.0
## Rescue animation used by the character profile.
@export_storage var rescue_animation: StringName
## Dig animations used by this scene, in authored order.
@export_storage var dig_animations: Array[StringName] = []
## Dig rates used by the character profile.
@export var dig_rates: PackedFloat32Array
## Climb bounds bottom used by the character profile.
@export var climb_bounds_bottom := -1.0
## Damage bounds used by the character profile.
@export var damage_bounds: PackedFloat32Array
## Climb animation used by the character profile.
@export_storage var climb_animation: StringName
## Climb rate used by the character profile.
@export var climb_rate := 1.0
## Ledge animation used by the character profile.
@export_storage var ledge_animation: StringName
## Ledge rate used by the character profile.
@export var ledge_rate := 0.5
## Glide animation used by the character profile.
@export_storage var glide_animation: StringName
## Glide rate used by the character profile.
@export var glide_rate := 1.0
## Climb side animations used by this scene, in authored order.
@export_storage var climb_side_animations: Array[StringName] = []

@export_group("Movement abilities")
## Multiplier for swimming strokes, including steering and side thrust.
@export_range(0.1, 4.0, 0.05) var swim_speed_multiplier := 1.0
## Drop height equivalent of the landing speed that starts to inflict damage.
@export_range(0.0, 100.0, 0.01, "or_greater", "suffix: units") var fall_damage_start_height := 16.53125
## Fall damage multiplier applied to the base value.
@export_range(0.0, 2.0, 0.05) var fall_damage_multiplier := 1.0


## Inspector fields are backed by the old track keys so existing profiles also preserve custom tracks.
const ANIMATION_FIELDS := {
	&"animation_clips/death": [&"death_animation", -1],
	&"animation_clips/rescue_child": [&"rescue_animation", -1],
	&"animation_clips/climb": [&"climb_animation", -1],
	&"animation_clips/climb_over_ledge": [&"ledge_animation", -1],
	&"animation_clips/glide": [&"glide_animation", -1],
	&"animation_clips/swim_surface": [&"water_animations", int(Animations.WaterSlot.SURFACE)],
	&"animation_clips/tread_water": [&"water_animations", int(Animations.WaterSlot.TREAD)],
	&"animation_clips/swim_underwater": [&"water_animations", int(Animations.WaterSlot.DIVE)],
	&"animation_clips/idle_underwater": [&"water_animations", int(Animations.WaterSlot.UNDERWATER_IDLE)],
	&"animation_clips/dig_enter": [&"dig_animations", int(Animations.DigSlot.ENTER)],
	&"animation_clips/dig_exit": [&"dig_animations", int(Animations.DigSlot.EXIT)],
	&"animation_clips/climb_left": [&"climb_side_animations", int(Animations.ClimbSide.LEFT)],
	&"animation_clips/climb_right": [&"climb_side_animations", int(Animations.ClimbSide.RIGHT)],
}


## Show a model-specific list for each animation slot that this profile provides.
func _get_property_list() -> Array[Dictionary]:
	var properties: Array[Dictionary] = []
	var choices := Animations.inspector_choices(int(character_index))
	for field in ANIMATION_FIELDS:
		var binding: Array = ANIMATION_FIELDS[field]
		if binding[1] >= 0 and binding[1] >= get(binding[0]).size():
			continue
		var field_choices := choices + ",Custom Track:-2" if _get(field) == -2 else choices
		properties.append({
			"name": field, "type": TYPE_INT, "hint": PROPERTY_HINT_ENUM, "hint_string": field_choices,
			"usage": PROPERTY_USAGE_EDITOR,
		})
	return properties


## Present an existing clip key as its source index without modifying the saved profile.
func _get(property: StringName) -> Variant:
	if not ANIMATION_FIELDS.has(property):
		return null
	var binding: Array = ANIMATION_FIELDS[property]
	var track: Variant = get(binding[0])
	if binding[1] >= 0:
		if binding[1] >= track.size():
			return null
		track = track[binding[1]]
	return Animations.track_index(int(character_index), track)


## Store the imported track key for the selected clip. The custom entry preserves an existing key.
func _set(property: StringName, value: Variant) -> bool:
	if not ANIMATION_FIELDS.has(property) or not value is int:
		return false
	if value == -2:
		return _get(property) == -2
	if value != -1 and not Animations.has_source_clip(int(character_index), value):
		return false
	var binding: Array = ANIMATION_FIELDS[property]
	var track := Animations.track_name(int(character_index), int(value))
	if binding[1] < 0:
		set(binding[0], track)
	else:
		var tracks: Array[StringName] = get(binding[0])
		if binding[1] >= tracks.size():
			return false
		tracks[binding[1]] = track
	return true
