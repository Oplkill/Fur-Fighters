extends RefCounted
## Free exploration of the imported film sets. No director, camera tracks,
## scripted actors or dialogue are instantiated. Campaign playback is unchanged.

## Stand on an accessible triangle in each set, above the floor by one root offset.
const ENTRIES := {
	&"homew_cs": Vector3(701.83, -25.2, -409.27),
	&"homew_bs": Vector3(288.78, -0.03, 588.33),
	&"newyk_cs": Vector3(19.59, 31.92, 400.27),
	&"dam_cs": Vector3(140.4, 192.32, -15.56),
	&"dino_cs": Vector3(506.48, 7.98, -42.86),
	&"angkr_cs": Vector3(-384.67, 78.94, -304.67),
}


## Use the same free-play controller as F2 arena previews, without advertising
## unfinished sets to network clients. Bake physical surfaces only on entry.
static func create(key: StringName) -> PortArenaMap:
	var packed := load("res://generated/%s/level.gltf" % key) as PackedScene
	if packed == null:
		return null
	var arena := PortArenaMap.new()
	arena.arena_key = key
	arena.arena_title = String(key)
	var geometry := packed.instantiate() as Node3D
	geometry.name = "Geometry"
	arena.add_child(geometry)
	for mesh: MeshInstance3D in geometry.find_children("*", "MeshInstance3D", true, false):
		if not mesh.name.begins_with("static_") or mesh.mesh == null:
			continue
		var shape := mesh.mesh.create_trimesh_shape()
		if shape == null:
			continue
		shape.backface_collision = true
		var body := StaticBody3D.new()
		body.collision_layer = 1 | 2 | 8
		var collider := CollisionShape3D.new()
		collider.shape = shape
		body.add_child(collider)
		mesh.add_child(body)
	var spawn := Marker3D.new()
	spawn.position = ENTRIES[key] + Vector3.UP * 0.65
	arena.add_child(spawn)
	arena.spawns.append(spawn)
	return arena
