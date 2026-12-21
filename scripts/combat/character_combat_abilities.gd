class_name PortCharacterCombat
extends Resource
## Character-specific balance, shared by the character's alternate models.

## Named melee effect values used by the character combat abilities.
enum MeleeEffect { NONE, STUN, BLEED, FIRE, KNOCKBACK }

@export_group("Incoming damage")
## Bullet damage multiplier applied to the base value.
@export_range(0.0, 2.0, 0.01) var bullet_damage_multiplier := 1.0
## Enemy evasion chance used by the character combat abilities.
@export_range(0.0, 1.0, 0.01) var enemy_evasion_chance := 0.0

@export_group("Melee")
## Reach used by the character combat abilities.
@export_range(0.5, 10.0, 0.05) var reach := 3.75
## Sweep radius used by the character combat abilities.
@export_range(0.0, 3.0, 0.05) var sweep_radius := 0.65
## Damage multiplier applied to the base value.
@export_range(0.1, 5.0, 0.05) var damage_multiplier := 1.0
## Animation speed used by the character combat abilities.
@export_range(0.1, 3.0, 0.05) var animation_speed := 1.0
## Enable the swimming melee behavior.
@export var swimming_melee := false
## Melee prop scene instantiated by the owning node.
@export var melee_prop: PackedScene
## Melee prop offset relative to its local origin.
@export var melee_prop_offset := Transform3D.IDENTITY

@export_group("Melee effect")
## Melee effect used by the character combat abilities.
@export var melee_effect: MeleeEffect
## Stun seconds in seconds.
@export_range(0.0, 5.0, 0.05, "suffix:s") var stun_seconds := 0.85
## Periodic damage used by the character combat abilities.
@export_range(0, 30) var periodic_damage := 2
## Periodic interval used by the character combat abilities.
@export_range(0.1, 5.0, 0.05, "suffix:s") var periodic_interval := 0.7
## Periodic ticks in source ticks.
@export_range(0, 20) var periodic_ticks := 3
## Knockback distance used by the character combat abilities.
@export_range(0.0, 12.0, 0.05) var knockback_distance := 4.0
## Knockback seconds in seconds.
@export_range(0.05, 2.0, 0.05, "suffix:s") var knockback_seconds := 0.3
## Wall damage multiplier applied to the base value.
@export_range(1.0, 5.0, 0.05) var wall_damage_multiplier := 2.0
