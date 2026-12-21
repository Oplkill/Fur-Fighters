@tool
extends EditorScenePostImport
## Post-import hook that prepares converted character sphere meshes for reuse in the editor.


## Adjust the imported scene before Godot stores it as an editor resource.
func _post_import(scene: Node) -> Object:
	# The frame's translucent PML group adds reflections over the portrait.
	# glTF BLEND alone imports it as an alpha layer that can write depth.
	for mesh: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		for surface in mesh.mesh.get_surface_count():
			var material := mesh.get_active_material(surface) as StandardMaterial3D
			if material == null or material.transparency not in [
				BaseMaterial3D.TRANSPARENCY_ALPHA, BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS,
			]:
				continue
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
			material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	return scene
