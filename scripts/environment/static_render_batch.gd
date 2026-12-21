@tool
extends RefCounted
## Group immutable PGMS draw geometry while keeping its source sections in the scene.

const CELL_SIZE := 64.0
const MAX_SECTION_SPAN := 2.0 * CELL_SIZE


## Bake the static render batch from its source records and scene inputs.
static func bake(scene: Node, protected_sections: PackedStringArray) -> void:
	var cells: Dictionary[Vector2i, Array] = {}
	for child in scene.get_children():
		var instance := child as MeshInstance3D
		if instance == null or not _can_batch(instance, protected_sections):
			continue
		var at := instance.transform * instance.get_aabb().get_center()
		var cell := Vector2i(floori(at.x / CELL_SIZE), floori(at.z / CELL_SIZE))
		if not cells.has(cell):
			cells[cell] = []
		cells[cell].append(instance)

	var source_surfaces := 0
	var chunk_surfaces := 0
	var chunks := 0
	for cell in cells:
		var instances: Array = cells[cell]
		var surfaces := _group_surfaces(instances)
		var count := 0
		for instance: MeshInstance3D in instances:
			count += instance.mesh.get_surface_count()
		if surfaces.size() >= count:
			continue
		_add_chunk(scene, cell, instances, surfaces)
		source_surfaces += count
		chunk_surfaces += surfaces.size()
		chunks += 1
	scene.set_meta(&"static_render_batches", {
		"chunks": chunks, "source_surfaces": source_surfaces, "batch_surfaces": chunk_surfaces,
	})


## Return whether the static render batch can batch.
static func _can_batch(instance: MeshInstance3D, protected_sections: PackedStringArray) -> bool:
	var source: Dictionary = instance.get_meta(&"extras", {})
	var section_id := String(source.get("section_id", ""))
	if not section_id.begins_with("static_") or source.get("dynamic", true) or section_id in protected_sections:
		return false
	var mesh := instance.mesh as ArrayMesh
	if mesh == null or not instance.visible or instance.layers != 1 or instance.material_override != null:
		return false
	if instance.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_ON \
			or instance.transform.basis.determinant() <= 0.0:
		return false
	var bounds := instance.transform * instance.get_aabb()
	if bounds.get_longest_axis_size() > MAX_SECTION_SPAN:
		return false
	for surface in mesh.get_surface_count():
		var material := instance.get_active_material(surface) as StandardMaterial3D
		if material == null or material.transparency not in [
				BaseMaterial3D.TRANSPARENCY_DISABLED, BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR,
			] or mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES:
			return false
	return true


## Return the group surfaces for the supplied arguments.
static func _group_surfaces(instances: Array) -> Dictionary:
	var groups := {}
	for instance: MeshInstance3D in instances:
		for surface in instance.mesh.get_surface_count():
			# Merge only equal material resources and vertex layouts.
			var material := instance.get_active_material(surface)
			var layout: int = instance.mesh.surface_get_format(surface)
			var key := [material, layout]
			if not groups.has(key):
				groups[key] = []
			groups[key].append([instance, surface])
	return groups


## Add a chunk. Update origin, name, and mesh.
static func _add_chunk(scene: Node, cell: Vector2i, instances: Array, groups: Dictionary) -> void:
	var origin := Vector3(cell.x * CELL_SIZE, 0.0, cell.y * CELL_SIZE)
	var mesh := ArrayMesh.new()
	for key: Array in groups:
		var builder := SurfaceTool.new()
		builder.begin(Mesh.PRIMITIVE_TRIANGLES)
		builder.set_material(key[0])
		for entry: Array in groups[key]:
			var source: MeshInstance3D = entry[0]
			var pose := source.transform
			pose.origin -= origin
			builder.append_from(source.mesh, entry[1], pose)
		builder.commit(mesh)
	var chunk := MeshInstance3D.new()
	chunk.name = "StaticRender_%d_%d" % [cell.x, cell.y]
	chunk.mesh = mesh
	chunk.position = origin
	scene.add_child(chunk)
	chunk.owner = scene
	# Preserve source nodes and their geometry for mapping and editor inspection.
	for instance: MeshInstance3D in instances:
		instance.hide()
