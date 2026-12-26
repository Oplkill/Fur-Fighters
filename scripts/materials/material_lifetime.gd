extends Node
## Keep renderer dependencies alive when a preview/avatar is replaced before its first draw.

var _materials: Array[Material] = []
var _until := 0


## Overrides can also be replaced before RenderingServer consumes the old RID.
static func retain(context: Node, materials: Array[Material]) -> void:
	if materials.is_empty() or not context.is_inside_tree():
		return
	var guard := new()
	guard._materials = materials
	guard._until = Engine.get_process_frames() + 2
	context.get_tree().root.add_child(guard)


static func retire(model: Node3D) -> void:
	if not model.is_inside_tree():
		model.queue_free()
		return
	var guard := new()
	var geometry := model.find_children("*", "GeometryInstance3D", true, false)
	if model is GeometryInstance3D:
		geometry.push_front(model)
	for instance: GeometryInstance3D in geometry:
		if instance.material_overlay != null:
			guard._materials.append(instance.material_overlay)
		if instance.material_override != null:
			guard._materials.append(instance.material_override)
		if instance is MeshInstance3D and instance.mesh != null:
			for surface in instance.mesh.get_surface_count():
				var material: Material = instance.get_active_material(surface)
				if material != null:
					guard._materials.append(material)
	guard._until = Engine.get_process_frames() + 2
	model.get_tree().root.add_child(guard)
	model.hide()
	model.queue_free()


func _process(_delta: float) -> void:
	if Engine.get_process_frames() >= _until:
		queue_free()
