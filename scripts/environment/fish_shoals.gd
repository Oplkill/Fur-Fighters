extends Node3D
## Stable editable D09C mappings share the two source RNG algorithms per resident map.

const Shoal := preload("res://scripts/environment/fish_shoal.gd")

var _random: Dictionary[StringName, int] = {&"spawn": 1, &"motion": 1}


## Connect the fish shoals to the authored world and the supplied roots. Return false when its
## required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, roots: Callable) -> bool:
	for child in get_children():
		var shoal := child as Shoal
		if shoal == null:
			continue
		if not shoal.bind(world._placements.get(shoal.source_id), roots, _random):
			push_error("Cannot bind source fish shoal %s." % shoal.source_id)
			return false
	return true
