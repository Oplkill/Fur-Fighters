extends SceneTree
## Audit every imported PGMS level material against its retained native blend tag.
var _failures := 0
var _materials := 0
var _maps := 0
var _counts := {}


func _initialize() -> void:
	call_deferred("_check")


func _check() -> void:
	for key in DirAccess.get_directories_at("res://generated"):
		var path := "res://generated/%s/level.gltf" % key
		if not ResourceLoader.exists(path, "PackedScene"):
			continue
		var geometry := (load(path) as PackedScene).instantiate()
		root.add_child(geometry)
		var visited := {}
		for mesh: MeshInstance3D in geometry.find_children("*", "MeshInstance3D", true, false):
			for surface in mesh.mesh.get_surface_count():
				var material := mesh.get_active_material(surface) as StandardMaterial3D
				if material == null or visited.has(material):
					continue
				visited[material] = true
				var source: Dictionary = material.get_meta(&"extras", {})
				if not source.has("native_material"):
					continue
				var preset := int(source.native_material)
				_materials += 1
				_counts[preset] = int(_counts.get(preset, 0)) + 1
				var additive := preset == 2 or bool(source.get("native_additive", false))
				var correct := material.blend_mode == (BaseMaterial3D.BLEND_MODE_ADD if additive else BaseMaterial3D.BLEND_MODE_MIX)
				if preset in [1, 2]:
					correct = correct and material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA \
						and material.vertex_color_use_as_albedo
				if additive:
					correct = correct and material.depth_draw_mode == BaseMaterial3D.DEPTH_DRAW_DISABLED
				if not correct:
					_failures += 1
					push_error("%s / %s has incorrect native blend %d." % [key, material.resource_name, preset])
		_maps += 1
		preload("res://scripts/materials/material_lifetime.gd").retire(geometry)
		for index in 5:
			await process_frame
	print("%s: %d maps / %d unique material instances, native presets %s, mismatches %d." % [
		"PASS" if _failures == 0 else "FAIL", _maps, _materials, _counts, _failures])
	var skies := 0
	var sky_additive := 0
	for directory in DirAccess.get_directories_at("res://generated/models"):
		if not directory.begins_with("skys-"):
			continue
		var path := "res://generated/models/%s/%s.glb" % [directory, directory]
		if not ResourceLoader.exists(path, "PackedScene"):
			continue
		var sky := preload("res://scripts/cinematics/homew_sky.gd").new()
		sky.add_child((load(path) as PackedScene).instantiate())
		root.add_child(sky)
		if not sky.configure():
			_failures += 1
		for mesh: MeshInstance3D in sky.find_children("*", "MeshInstance3D", true, false):
			for surface in mesh.mesh.get_surface_count():
				var source := mesh.mesh.surface_get_material(surface) as StandardMaterial3D
				var extras: Dictionary = source.get_meta(&"extras", {})
				var expected := bool(extras.get("native_additive", false)) or int(extras.get("native_material", 0)) == 2
				var material := mesh.get_active_material(surface) as ShaderMaterial
				if bool(material.get_shader_parameter("additive")) != expected \
					or material.shader.code.contains("blend_add") != expected:
					_failures += 1
					push_error("%s / %s has incorrect sky blending." % [directory, source.resource_name])
				if expected:
					sky_additive += 1
		skies += 1
		preload("res://scripts/materials/material_lifetime.gd").retire(sky)
		for index in 5:
			await process_frame
	print("%s: %d sky models, %d additive surfaces." % ["PASS" if _failures == 0 else "FAIL", skies, sky_additive])
	quit(0 if _failures == 0 else 1)
