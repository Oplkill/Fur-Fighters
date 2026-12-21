@tool
extends EditorScenePostImport
## Preserve PGMS vertex-alpha blending and batch immutable geometry for active maps.

const StaticBatch := preload("res://tools/asset_pipeline/pgms_static_batch.gd")
const HmsHangarOcclusion := preload("res://tools/asset_pipeline/hms_hangar_occlusion.gd")
const SecondaryGround := preload("res://scripts/materials/ground_secondary.gdshader")
const SectionCutout := preload("res://scripts/materials/section_cutout.gdshader")
const MAP_SCENES := ["levels", "arenas", "cinematics"]
const SCRIPTED_STATIC_SECTIONS := {
	# The Bomber Cabinet replaces this section's screen texture with a viewport.
	"dino_l3": ["static_0156"],
}


## Adjust the imported scene before Godot stores it as an editor resource.
func _post_import(scene: Node) -> Object:
	var visited: Dictionary[StandardMaterial3D, bool] = {}
	var overlays: Dictionary[StandardMaterial3D, ShaderMaterial] = {}
	var source_file := get_source_file()
	var key := source_file.get_base_dir().get_file()
	for instance: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		if instance.mesh == null:
			continue
		for surface in instance.mesh.get_surface_count():
			var material := instance.get_active_material(surface) as StandardMaterial3D
			if material == null or visited.has(material):
				continue
			var source: Dictionary = material.get_meta(&"extras", {})
			if bool(source.get("native_secondary_ground", false)):
				if not overlays.has(material):
					var overlay := ShaderMaterial.new()
					overlay.shader = SecondaryGround
					overlay.set_shader_parameter(&"surface_texture", material.albedo_texture)
					overlay.set_shader_parameter(&"one_sided", material.cull_mode != BaseMaterial3D.CULL_DISABLED)
					overlays[material] = overlay
				instance.set_surface_override_material(surface, overlays[material])
				continue
			visited[material] = true
			var preset := int(source.get("native_material", 0))
			var texture := material.resource_name.get_slice(":", 0)
			# The end of the snow-covered road is a cap. Wrapping samples
			# snow from its opposite edge and leaves a bright line in the asphalt.
			if key == "newyk_hb" and texture == "ny_road4":
				material.texture_repeat = false
			# The solid facade behind the pool windows is an exterior face.
			# Culling its back keeps it from covering glass viewed from the room.
			if key == "newyk_l1" and texture == "skyscraper1.5":
				material.cull_mode = BaseMaterial3D.CULL_BACK
			if preset not in [1, 2]:
				continue
			# glTF imports can disable vertex modulation when only A varies.
			# Use the translucent pass so the solid depth prepass cannot hide the glass.
			material.vertex_color_use_as_albedo = true
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			if preset == 1 and texture in ["window1", "window1!00"]:
				material.albedo_color.a *= 0.72
				material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
			if preset == 2:
				# Light beams and smoke add their light without masking the scenery.
				material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
				material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	if source_file.get_file() == "level.gltf" and _has_map_scene(key):
		if key == "final_l1":
			HmsHangarOcclusion.bake(scene)
		if key == "newyk_l1":
			_trim_stairwell_facade(scene)
		if key == "newyk_l2":
			# These bridge supports carry a fallback checker material. Their
			# separately baked colliders stay in place behind the facade.
			for path in [^"static_0009", ^"static_0010"]:
				var section := scene.get_node_or_null(path) as MeshInstance3D
				if section != null:
					section.hide()
		StaticBatch.bake(scene, PackedStringArray(SCRIPTED_STATIC_SECTIONS.get(key, [])))
	return scene


## Perform the trim stairwell facade step for the ground blend import.
func _trim_stairwell_facade(scene: Node) -> void:
	var section := scene.get_node_or_null(^"dynamic_0047") as MeshInstance3D
	if section == null or section.mesh == null:
		return
	for surface in section.mesh.get_surface_count():
		var source := section.get_active_material(surface) as StandardMaterial3D
		if source == null or source.resource_name.get_slice(":", 0) not in ["skyscraper1.3", "skyscraper1.12"]:
			continue
		# Cut out only the part of the exterior shell protruding above the
		# tiled landing. Section-space coordinates also follow this moving mesh.
		var cutout := ShaderMaterial.new()
		cutout.shader = SectionCutout
		cutout.set_shader_parameter(&"surface_texture", source.albedo_texture)
		cutout.set_shader_parameter(&"cut_min", Vector3(-44.1, 1024.15, -87.57) - section.position)
		cutout.set_shader_parameter(&"cut_max", Vector3(-42.85, 1024.6, -78.67) - section.position)
		section.set_surface_override_material(surface, cutout)


## Return whether the ground blend import has a map scene.
func _has_map_scene(key: String) -> bool:
	for directory in MAP_SCENES:
		if FileAccess.file_exists("res://scenes/%s/%s.tscn" % [directory, key]):
			return true
	return false
