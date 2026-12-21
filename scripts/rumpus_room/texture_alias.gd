extends Node3D
## E8F1 replaces a source secondary texture slot on this scene instance.

## Target slot used by the texture alias.
@export var target_slot := 225
## Source textures lookup table used by this scene.
@export var source_textures: Dictionary[int, Texture2D] = {}

var active_slot := -1
var _materials: Array[StandardMaterial3D] = []


## Initialize the texture alias from its available scene data. Return false when its required
## bindings cannot be resolved.
func bind() -> bool:
	if not source_textures.has(target_slot):
		return false
	var unique: Dictionary[StandardMaterial3D, StandardMaterial3D] = {}
	for mesh: MeshInstance3D in find_children("*", "MeshInstance3D", true, false):
		if mesh.mesh == null:
			continue
		for index in mesh.mesh.get_surface_count():
			var imported := mesh.get_active_material(index) as StandardMaterial3D
			if imported == null:
				return false
			var local := unique.get(imported) as StandardMaterial3D
			if local == null:
				local = imported.duplicate() as StandardMaterial3D
				local.resource_local_to_scene = true
				local.render_priority = 1
				local.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
				unique[imported] = local
				_materials.append(local)
			mesh.set_surface_override_material(index, local)
	_set_slot(target_slot)
	return not _materials.is_empty()


## Route an incoming message to the texture alias. Return whether this receiver handled it.
func receive(actor: PortPlacement, message: int) -> bool:
	if actor == null or actor.actor_type != 0xe8f1 or actor.parameters[0] != target_slot:
		return false
	if message == 6:
		_set_slot(actor.parameters[1])
	elif message in [4, 7]:
		_set_slot(target_slot)
	return true


## Set the slot.
func _set_slot(slot: int) -> void:
	if active_slot == slot or not source_textures.has(slot):
		return
	active_slot = slot
	for material in _materials:
		material.albedo_texture = source_textures[slot]
