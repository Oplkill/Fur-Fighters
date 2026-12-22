class_name PortNativeMaterials
extends RefCounted
## Restore native lighting intent after the legacy exporter marked every GLTF material unlit.


## Correct imported materials on one model while preserving texture and alpha settings.
static func apply(model: Node3D) -> void:
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		for surface in mesh.mesh.get_surface_count():
			var source := mesh.get_active_material(surface) as StandardMaterial3D
			if source == null:
				continue
			var extras: Dictionary = source.get_meta(&"extras", {})
			if not extras.has("native_material") and not extras.has("native_additive"):
				continue
			var material := source.duplicate() as StandardMaterial3D
			if bool(extras.get("native_additive", false)):
				material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
				material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
				material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
			else:
				material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
			mesh.set_surface_override_material(surface, material)
