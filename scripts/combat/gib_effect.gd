extends Node3D
## Bounded cosmetic debris, with a baked piece of the current character's actual head/skin.
## No collision bodies, damage, inventory changes or gameplay RNG.

const Blood := preload("res://scripts/combat/blood_effect.gd")
const Settings := preload("res://scripts/game_settings.gd")
const SPLAT := preload("res://generated/audio/samples/furfighters/sample_0130.wav")
const LIMIT := 8
const LIFETIME := 3.0
static var _active := 0
var _age := 0.0
var _parts: Array[Dictionary] = []
var _audio: AudioStreamPlayer3D


static func present(parent: Node, model: Node3D, at: Vector3, direction: Vector3, strength: float,
		seed_value := 0, pose: Dictionary = {}, weapon: Node3D = null) -> Node3D:
	if not Settings.gibbing or _active >= LIMIT or not is_instance_valid(parent) or not is_instance_valid(model):
		return null
	var effect := new()
	parent.add_child(effect)
	effect.top_level = true
	effect.global_position = at
	effect._start(model, direction, clampf(strength, 1.0, 2.0), seed_value, pose, weapon)
	return effect


## Record skin matrices, not Mesh/Material resources. The reliable death event can
## bake the identical pose even if a replica is still interpolating an older frame.
static func capture_pose(model: Node3D, at: Vector3, weapon: Node3D = null) -> Dictionary:
	var result := {}
	var inverse := Transform3D(Basis.IDENTITY, -at)
	for instance: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if _body_mesh(instance, model, weapon):
			result[String(model.get_path_to(instance))] = {
				"frame": inverse * instance.global_transform, "bones": _skin_poses(instance)}
	return result


## Do not bake guns, top-level attachments or hidden costume/source groups.
## Ignore visibility outside model: first-person bodies are hidden on purpose.
static func _body_mesh(instance: MeshInstance3D, model: Node3D, weapon: Node3D) -> bool:
	if instance.mesh == null or (weapon != null and (weapon == instance or weapon.is_ancestor_of(instance))):
		return false
	var node: Node = instance
	while node != null and node != model:
		if node is Node3D and (not node.visible or node.is_set_as_top_level()):
			return false
		node = node.get_parent()
	return node == model


func _start(model: Node3D, direction: Vector3, strength: float, seed_value: int,
		pose: Dictionary, weapon: Node3D) -> void:
	_active += 1
	var random := RandomNumberGenerator.new()
	if seed_value != 0:
		random.seed = seed_value
	var baked: Array[Dictionary] = []
	var bounds := AABB()
	var has_bounds := false
	var skin: StandardMaterial3D
	for instance: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if not _body_mesh(instance, model, weapon):
			continue
		var recorded: Dictionary = pose.get(String(model.get_path_to(instance)), {})
		var mesh := _bake(instance, recorded.get("bones", []))
		if mesh == null:
			continue
		var frame: Transform3D = recorded.get("frame", global_transform.affine_inverse() * instance.global_transform)
		baked.append({"mesh": mesh, "frame": frame, "source": instance})
		for surface in mesh.get_surface_count():
			var material := instance.get_active_material(surface) as StandardMaterial3D
			if skin == null and material != null:
				skin = material
			var vertices: PackedVector3Array = mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
			for vertex in vertices:
				var point := frame * vertex
				bounds = bounds.expand(point) if has_bounds else AABB(point, Vector3.ZERO)
				has_bounds = true
	if skin == null:
		skin = StandardMaterial3D.new()
		skin.albedo_color = Color(0.5, 0.08, 0.06)
	var head := _head(baked, bounds)
	var head_mesh := head.get("mesh") as ArrayMesh
	if head_mesh == null:
		var fallback := SphereMesh.new()
		fallback.radius = 0.35
		fallback.height = 0.7
		fallback.material = skin
		_part(fallback, Vector3.UP, Vector3.UP * 8.0 + direction * 5.0, random)
	else:
		_part(head_mesh, head.center, (Vector3.UP * 8.0 + direction * 5.0) * strength, random)
	for index in 12:
		var size := Vector3(random.randf_range(0.18, 0.42), random.randf_range(0.2, 0.5), random.randf_range(0.18, 0.4)) * 1.25
		var flesh := StandardMaterial3D.new()
		flesh.albedo_color = Color(random.randf_range(0.45, 0.62), random.randf_range(0.025, 0.055), random.randf_range(0.035, 0.065))
		flesh.roughness = 0.85
		var chunk := _chunk_mesh(index % 4, size, flesh)
		var spread := Vector3(random.randf_range(-5, 5), random.randf_range(3, 9), random.randf_range(-5, 5))
		_part(chunk, bounds.get_center() + Vector3(random.randf_range(-0.3, 0.3), 0, random.randf_range(-0.3, 0.3)),
			(spread + direction * 5.0) * strength, random)
	Blood.present(get_parent(), global_position, direction, 25, true)
	_audio = AudioStreamPlayer3D.new()
	_audio.stream = SPLAT
	_audio.bus = &"Effects"
	_audio.max_distance = 45.0
	add_child(_audio)
	_audio.play()


## Small rounded/chamfered silhouettes rather than twelve identical atlas cubes.
## The actual head keeps the character's skin; loose flesh has its own dark-red material.
static func _chunk_mesh(kind: int, size: Vector3, material: Material) -> Mesh:
	if kind == 1 or kind == 3:
		var rounded: PrimitiveMesh
		if kind == 1:
			var sphere := SphereMesh.new()
			sphere.radius = 0.5
			sphere.height = 1.0
			sphere.radial_segments = 8
			sphere.rings = 4
			rounded = sphere
		else:
			var capsule := CapsuleMesh.new()
			capsule.radius = 0.32
			capsule.height = 1.0
			capsule.radial_segments = 8
			capsule.rings = 2
			rounded = capsule
		var mesh := ArrayMesh.new()
		var arrays := rounded.surface_get_arrays(0)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		for vertex in points.size():
			points[vertex] *= size
			normals[vertex] = (normals[vertex] / size).normalized()
		arrays[Mesh.ARRAY_VERTEX] = points
		arrays[Mesh.ARRAY_NORMAL] = normals
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, material)
		return mesh
	var corners := PackedVector2Array([Vector2(-0.5, -0.4), Vector2(0.5, -0.4), Vector2(0, 0.5)]) \
		if kind == 0 else PackedVector2Array([Vector2(-0.5, -0.5), Vector2(0.5, -0.5),
			Vector2(0.5, 0.5), Vector2(-0.5, 0.5)])
	var outline := PackedVector2Array()
	for index in corners.size():
		outline.append(corners[index].lerp(corners[posmod(index - 1, corners.size())], 0.2))
		outline.append(corners[index].lerp(corners[(index + 1) % corners.size()], 0.2))
	var builder := SurfaceTool.new()
	builder.begin(Mesh.PRIMITIVE_TRIANGLES)
	builder.set_material(material)
	var rings: Array[Vector2] = [Vector2(-0.5, 0.72), Vector2(-0.32, 1.0), Vector2(0.32, 1.0), Vector2(0.5, 0.72)]
	var caps := Geometry2D.triangulate_polygon(outline)
	for ring in [0, 3]:
		for start in range(0, caps.size(), 3):
			for corner in 3:
				var index := caps[start + (2 - corner if ring == 0 else corner)]
				var point := outline[index] * rings[ring].y
				builder.add_vertex(Vector3(point.x, rings[ring].x, point.y) * size)
	for ring in 3:
		for index in outline.size():
			var next := (index + 1) % outline.size()
			var a := Vector3(outline[index].x * rings[ring].y, rings[ring].x, outline[index].y * rings[ring].y) * size
			var b := Vector3(outline[next].x * rings[ring].y, rings[ring].x, outline[next].y * rings[ring].y) * size
			var c := Vector3(outline[next].x * rings[ring + 1].y, rings[ring + 1].x, outline[next].y * rings[ring + 1].y) * size
			var d := Vector3(outline[index].x * rings[ring + 1].y, rings[ring + 1].x, outline[index].y * rings[ring + 1].y) * size
			for point in [a, b, c, a, c, d]:
				builder.add_vertex(point)
	builder.generate_normals()
	return builder.commit()


## CPU skinning also works on headless servers and models spawned this same frame.
## Skin bind indices need not match Skeleton3D bone indices (including addon rigs).
static func _skin_poses(instance: MeshInstance3D) -> Array[Transform3D]:
	var skeleton := instance.get_node_or_null(instance.skeleton) as Skeleton3D
	var skin := instance.skin
	var poses: Array[Transform3D] = []
	if skeleton != null and skin != null:
		skeleton.force_update_all_bone_transforms()
		var frame := instance.global_transform.affine_inverse() * skeleton.global_transform
		for bind in skin.get_bind_count():
			var bone := skin.get_bind_bone(bind)
			if bone < 0:
				bone = skeleton.find_bone(skin.get_bind_name(bind))
			poses.append(frame * skeleton.get_bone_global_pose(bone) * skin.get_bind_pose(bind) \
				if bone >= 0 and bone < skeleton.get_bone_count() else Transform3D.IDENTITY)
	return poses


func _bake(instance: MeshInstance3D, recorded: Array = []) -> ArrayMesh:
	var poses: Array = recorded if not recorded.is_empty() else _skin_poses(instance)
	var result := ArrayMesh.new()
	for surface in instance.mesh.get_surface_count():
		if instance.mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES:
			continue
		var arrays := instance.mesh.surface_get_arrays(surface)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES] if arrays[Mesh.ARRAY_BONES] != null else PackedInt32Array()
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS] if arrays[Mesh.ARRAY_WEIGHTS] != null else PackedFloat32Array()
		if not poses.is_empty() and not points.is_empty() and not bones.is_empty():
			@warning_ignore("integer_division") # Bind slots per vertex.
			var count := bones.size() / points.size()
			for vertex in points.size():
				var point := Vector3.ZERO
				var total := 0.0
				for slot in count:
					var index := vertex * count + slot
					if bones[index] >= 0 and bones[index] < poses.size() and weights[index] > 0:
						point += (poses[bones[index]] * points[vertex]) * weights[index]
						total += weights[index]
				if total > 0:
					points[vertex] = point / total
			arrays[Mesh.ARRAY_VERTEX] = points
		arrays[Mesh.ARRAY_BONES] = null
		arrays[Mesh.ARRAY_WEIGHTS] = null
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return result


func _head(baked: Array[Dictionary], bounds: AABB) -> Dictionary:
	var cutoff := bounds.position.y + bounds.size.y * 0.62
	var vertices_by_material := {}
	var head_bounds := AABB()
	var has_head := false
	for record in baked:
		var mesh: ArrayMesh = record.mesh
		for surface in mesh.get_surface_count():
			var arrays := mesh.surface_get_arrays(surface)
			var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
			var material: Material = record.source.get_active_material(surface)
			if not vertices_by_material.has(material):
				vertices_by_material[material] = []
			var count := indices.size() if not indices.is_empty() else points.size()
			for start in range(0, count - 2, 3):
				var triangle: Array[Dictionary] = []
				var average := 0.0
				for corner in 3:
					var index := indices[start + corner] if not indices.is_empty() else start + corner
					var point: Vector3 = record.frame * points[index]
					average += point.y / 3.0
					triangle.append({"point": point, "uv": uv[index] if uv.size() > index else Vector2.ZERO})
				if average < cutoff:
					continue
				for vertex in triangle:
					head_bounds = head_bounds.expand(vertex.point) if has_head else AABB(vertex.point, Vector3.ZERO)
					has_head = true
					vertices_by_material[material].append(vertex)
	if not has_head:
		return {}
	var result := ArrayMesh.new()
	var center := head_bounds.get_center()
	for material in vertices_by_material:
		var vertices: Array = vertices_by_material[material]
		if vertices.is_empty():
			continue
		var builder := SurfaceTool.new()
		builder.begin(Mesh.PRIMITIVE_TRIANGLES)
		builder.set_material(material)
		for vertex in vertices:
			builder.set_uv(vertex.uv)
			builder.add_vertex(vertex.point - center)
		builder.generate_normals()
		builder.commit(result)
	return {"mesh": result, "center": center}


func _part(mesh: Mesh, at: Vector3, velocity: Vector3, random: RandomNumberGenerator) -> void:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.position = at
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	_parts.append({"node": node, "velocity": velocity,
		"spin": Vector3(random.randf_range(-5, 5), random.randf_range(-5, 5), random.randf_range(-5, 5))})


func _physics_process(delta: float) -> void:
	_age += delta
	var space := get_world_3d().direct_space_state
	for part in _parts:
		part.velocity += Vector3.DOWN * 16.0 * delta
		var start: Vector3 = part.node.global_position
		var end: Vector3 = start + part.velocity * delta
		var query := PhysicsRayQueryParameters3D.create(start, end, 1 | 8)
		var hit := space.intersect_ray(query)
		if not hit.is_empty():
			part.node.global_position = hit.position + hit.normal * 0.08
			part.velocity = part.velocity.bounce(hit.normal) * 0.3
			part.spin *= 0.5
		else:
			part.node.global_position = end
		part.node.rotation += part.spin * delta
		part.node.scale = Vector3.ONE * minf(1.0, maxf(0.0, (LIFETIME - _age) / 0.5))
	if _age >= LIFETIME:
		preload("res://scripts/materials/material_lifetime.gd").retire(self)


func _exit_tree() -> void:
	if is_instance_valid(_audio):
		_audio.stop()
		_audio.stream = null
	_active -= 1
