extends "res://scripts/cinematics/cinematic_actor.gd"
## An imported SKL with local material overrides and source-sample playback.

var _surfaces: Array[StandardMaterial3D] = []


## Attach the requested model or carried object to its current owner.
func mount(host: Node3D, scene: PackedScene, metadata: Array, pose: Transform3D, group := 0) -> void:
	top_level = true
	var rig := scene.instantiate() as Node3D
	rig.name = "Model"
	add_child(rig)
	host.add_child(self)
	global_transform = pose
	initialise()
	clips = metadata
	for element in rig.find_children("SourceGroup*", "Node3D", true, false):
		if element.name.length() == "SourceGroup00".length():
			(element as Node3D).visible = element.name == "SourceGroup%02d" % group
	pose_model()


## Update transparency and a.
func fade(alpha: float) -> void:
	for material in _unique_surfaces():
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.albedo_color.a = alpha


## Update emission enabled, emission, and emission energy multiplier.
func flash(intensity: float) -> void:
	for material in _unique_surfaces():
		material.emission_enabled = intensity > 0.0
		material.emission = Color.WHITE
		material.emission_energy_multiplier = intensity


## Return the unique surfaces from the current state.
func _unique_surfaces() -> Array[StandardMaterial3D]:
	if _surfaces.is_empty():
		for element in model.find_children("*", "MeshInstance3D", true, false):
			var mesh := element as MeshInstance3D
			for index in mesh.get_surface_override_material_count():
				var original := mesh.get_active_material(index) as StandardMaterial3D
				if original != null:
					var copy := original.duplicate() as StandardMaterial3D
					mesh.set_surface_override_material(index, copy)
					_surfaces.append(copy)
	return _surfaces
