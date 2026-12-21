@tool
extends RefCounted
## Use the actual opaque aft-hangar triangles to keep doors and other openings visible.

const SECTIONS := [&"static_0068", &"static_0078", &"static_0112", &"static_0113"]


## Bake the HMS hangar occlusion from its source records and scene inputs.
static func bake(geometry: Node) -> void:
	var vertices := PackedVector3Array()
	var indices := PackedInt32Array()
	for key in SECTIONS:
		var section := geometry.get_node_or_null(NodePath(key)) as MeshInstance3D
		if section == null or section.mesh == null:
			continue
		var placement: Dictionary = section.get_meta(&"extras", {})
		if placement.get("dynamic", true):
			continue
		for surface in section.mesh.get_surface_count():
			if not _is_opaque(section.get_active_material(surface) as StandardMaterial3D):
				continue
			if section.mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var arrays := section.mesh.surface_get_arrays(surface)
			var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var corners: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			if corners.is_empty() or _has_vertex_alpha(arrays[Mesh.ARRAY_COLOR]):
				continue
			var offset := vertices.size()
			for point in points:
				vertices.append(section.transform * point)
			for index in corners:
				indices.append(offset + index)
	if indices.is_empty():
		return
	var occluder := ArrayOccluder3D.new()
	occluder.set_arrays(vertices, indices)
	var instance := OccluderInstance3D.new()
	instance.name = "AftHangarOccluder"
	instance.occluder = occluder
	geometry.add_child(instance)
	instance.owner = geometry


## Return whether the HMS hangar occlusion is opaque.
static func _is_opaque(material: StandardMaterial3D) -> bool:
	if material == null or material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED \
			or material.cull_mode != BaseMaterial3D.CULL_DISABLED:
		return false
	var source: Dictionary = material.get_meta(&"extras", {})
	return int(source.get("native_material", -1)) == 0 and not source.get("native_additive", true)


## Return whether the HMS hangar occlusion has a vertex alpha.
static func _has_vertex_alpha(colors: Variant) -> bool:
	if colors is PackedColorArray:
		for color: Color in colors:
			if color.a < 1.0:
				return true
	return false
