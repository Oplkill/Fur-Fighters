extends Node3D
## Source query geometry that follows the lifetime of moving sections.

var _parents: Dictionary[AnimatableBody3D, PortSectionMotion] = {}
var _layers: Dictionary[AnimatableBody3D, int] = {}


## Connect the enemy surfaces to the supplied sections.
func bind(sections: Dictionary[StringName, PortSectionMotion]) -> void:
	var geometry: Dictionary[StringName, PortSectionMotion] = {}
	for owner: PortSectionMotion in sections.values():
		geometry[StringName(owner.geometry_section)] = owner
	for node in get_children():
		var collider := node as AnimatableBody3D
		if collider == null:
			continue
		var section: StringName = collider.get_meta(&"source_section", collider.get_meta(&"source_dynamic_section", &""))
		var owner: PortSectionMotion = geometry.get(section)
		if owner != null:
			_parents[collider] = owner
			_layers[collider] = collider.collision_layer
			collider.reparent(owner, true)
	advance()


## Advance the enemy surfaces through the current update.
func advance() -> void:
	for body in _parents:
		var owner := _parents[body]
		if not is_instance_valid(owner):
			continue
		var wanted := _layers[body] if owner._collision_enabled and not owner._retired else 0
		if body.collision_layer != wanted:
			body.collision_layer = wanted
