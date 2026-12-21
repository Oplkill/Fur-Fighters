extends SceneTree
## Build command that publishes editable water scenes and their linked character animation
## references.

const DIRECTORY := "res://scenes/water/"
const MOTION_DIRECTORY := "res://scenes/water_motion/"
const WATER_SHADER := preload("res://scripts/water_surface.gdshader")


## Build water scenes from the project’s converted data.
func _initialize() -> void:
	var file := "res://generated/water/catalog.json"
	var catalog: Variant = JSON.parse_string(FileAccess.get_file_as_string(file))
	if not catalog is Dictionary or catalog.get("format") != "prototype.water.v1":
		push_error("Water catalog unavailable.")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIRECTORY))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(MOTION_DIRECTORY))
	for row: Dictionary in catalog.profiles:
		var path := "res://generated/characters/profiles/%d.tres" % int(row.id)
		var profile := load(path) as PortCharacterProfile
		if profile == null:
			quit(1)
			return
		var updated := false
		if profile.water_bounds_height <= 0.0:
			profile.water_bounds_height = float(row.bounds_height)
			updated = true
		if profile.water_animations.is_empty():
			profile.water_probe_height = float(row.probe_height)
			for clip: String in row.clips:
				profile.water_animations.append(StringName(clip))
			updated = true
		if updated and ResourceSaver.save(profile, path) != OK:
			quit(1)
			return
	for key: String in catalog.levels:
		var rows: Array = catalog.levels[key]
		var still := rows.filter(func(row: Dictionary) -> bool: return not row.get("moving", false))
		var result := _bake(key, still) if not still.is_empty() else OK
		if result == OK and catalog.get("ocean", {}).has(key):
			var motion := rows.filter(func(row: Dictionary) -> bool: return row.get("moving", false))
			result = _bake_motion(key, motion, catalog.ocean[key], catalog.get("currents", {}).get(key, []))
		if result != OK:
			push_error("Cannot bake the water areas for %s: %s" % [key, error_string(result)])
			quit(1)
			return
	quit()


## Bake the prototype water scenes from its source records and scene inputs.
func _bake(key: String, rows: Array) -> Error:
	var path := DIRECTORY + key + ".tscn"
	if FileAccess.file_exists(path):
		return OK
	var container := Node3D.new()
	container.name = "Water"
	for row: Dictionary in rows:
		var area := _water_area(row)
		container.add_child(area)
		area.owner = container
		if row.texture == null:
			continue
		var texture := load(row.texture) as Texture2D
		if texture == null:
			container.free()
			return ERR_FILE_MISSING_DEPENDENCIES
		var material := ShaderMaterial.new()
		material.shader = WATER_SHADER
		var flags := int(row.flags)
		var opacity := 0x70 if flags & 0x100 else (0xff if flags & 0x80 else 0xc0)
		material.set_shader_parameter(&"surface_opacity", float(opacity) / 255.0)
		material.set_shader_parameter(&"surface_texture", texture)
		var mesh := PlaneMesh.new()
		mesh.size = area.footprint
		mesh.center_offset = Vector3(area.footprint.x * 0.5, 0.0, area.footprint.y * 0.5)
		mesh.material = material
		var surface := MeshInstance3D.new()
		surface.name = "Surface"
		surface.mesh = mesh
		area.add_child(surface)
		surface.owner = container
	var packed := PackedScene.new()
	var result := packed.pack(container)
	container.free()
	if result == OK:
		result = ResourceSaver.save(packed, path)
	if result == OK:
		print("%s: %d water areas" % [key, rows.size()])
	return result


## Bake motion. Update name, orbit pose, and transform.
func _bake_motion(key: String, waters: Array, data: Dictionary, currents: Array) -> Error:
	var output := MOTION_DIRECTORY + key + ".tscn"
	if FileAccess.file_exists(output):
		return OK
	var root_node := Node3D.new()
	root_node.name = "WaterMotion"
	var motion := PortOceanMotion.new()
	motion.name = "Ocean"
	motion.orbit_pose = _matrix(data.orbit_pose)
	motion.transform = _matrix(data.constraint_pose)
	motion.radius = float(data.radius)
	motion.period = int(data.period)
	motion.axis_flags = int(data.axis_flags)
	for section: String in data.geometry:
		motion.geometry_sections.append(NodePath(section))
	root_node.add_child(motion)
	motion.owner = root_node
	for row: Dictionary in waters:
		var water := _water_area(row)
		water.transform = motion.transform.affine_inverse() * water.transform
		motion.add_child(water)
		water.owner = root_node
	if not currents.is_empty():
		var forces := Node3D.new()
		forces.name = "Currents"
		root_node.add_child(forces)
		forces.owner = root_node
		for row: Dictionary in currents:
			var volume := PortCurrentVolume.new()
			volume.name = "Current_" + str(row.id)
			volume.source_id = StringName(row.id)
			volume.transform = _matrix(row.matrix)
			volume.footprint = Vector3(row.size[0], row.size[1], row.size[2])
			volume.strength = float(row.strength)
			forces.add_child(volume)
			volume.owner = root_node
	var scene := PackedScene.new()
	var result := scene.pack(root_node)
	root_node.free()
	if result == OK:
		result = ResourceSaver.save(scene, output)
	if result == OK:
		print("%s: %d moving water areas and %d current volumes" % [key, waters.size(), currents.size()])
	return result


## Return the water area for the supplied arguments.
func _water_area(row: Dictionary) -> PortWaterArea:
	var area := PortWaterArea.new()
	area.source_id = StringName(row.id)
	area.source_parent_id = StringName(row.get("parent_id", ""))
	area.name = "Water_" + str(row.id)
	area.footprint = Vector2(row.size[0], row.size[1])
	area.water_tag = int(row.tag)
	area.source_flags = int(row.flags)
	area.bottom_y = float(row.get("bottom_y", -INF))
	area.transform = _matrix(row.matrix)
	return area


## Decode the authored matrix into a Godot transform.
func _matrix(m: Array) -> Transform3D:
	return Transform3D(Vector3(m[0], m[1], m[2]), Vector3(m[4], m[5], m[6]),
		Vector3(m[8], m[9], m[10]), Vector3(m[12], m[13], m[14]))
