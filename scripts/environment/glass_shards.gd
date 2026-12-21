extends MultiMeshInstance3D
## A short burst of translucent shards released from the pane's render triangles.

const GRAVITY := 13.5
const MAX_LIFETIME := 2.4

var _poses: Array[Transform3D] = []
var _velocity := PackedVector3Array()
var _spin := PackedVector3Array()
var _age := 0.0


## Update transform format, use colors, and mesh.
func launch(pane: MeshInstance3D, count: int, impact: Vector3, direction: Vector3) -> void:
	var faces := pane.mesh.get_faces() if pane.mesh != null else PackedVector3Array()
	if faces.size() < 3 or count <= 0:
		queue_free()
		return
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_colors = true
	batch.mesh = _shard_mesh()
	batch.instance_count = count
	batch.custom_aabb = AABB(Vector3(-110.0, -110.0, -110.0), Vector3.ONE * 220.0)
	multimesh = batch
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	global_position = pane.global_position
	_poses.resize(count)
	_velocity.resize(count)
	_spin.resize(count)
	var random := RandomNumberGenerator.new()
	var impact_direction := direction.normalized()
	for index in count:
		var face := random.randi_range(0, int(faces.size() / 3.0) - 1) * 3
		var u := random.randf()
		var v := random.randf()
		if u + v > 1.0:
			u = 1.0 - u
			v = 1.0 - v
		var point := faces[face] * (1.0 - u - v) + faces[face + 1] * u + faces[face + 2] * v
		var at := pane.to_global(point)
		var offset := (at - impact).slide(impact_direction)
		var energy := sqrt(maxf(0.05, (8.0 - offset.length()) * 0.125))
		var scatter := Vector3(random.randf_range(-1.0, 1.0), random.randf_range(-1.0, 1.0),
			random.randf_range(-1.0, 1.0))
		_velocity[index] = impact_direction * (energy * 19.0) + scatter * 4.0
		_spin[index] = scatter * 7.0
		var shard_scale := Vector3(random.randf_range(0.22, 0.78), random.randf_range(0.22, 0.64), 1.0)
		_poses[index] = Transform3D(Basis.from_euler(scatter * PI).scaled(shard_scale), at - global_position)
		multimesh.set_instance_transform(index, _poses[index])
		multimesh.set_instance_color(index, Color(0.76, 0.93, 1.0, 0.78))


## Run the glass shards update on the physics clock. Release owned nodes.
func _physics_process(delta: float) -> void:
	if multimesh == null:
		return
	_age += delta
	if _age >= MAX_LIFETIME:
		queue_free()
		return
	var opacity := 0.78 * (1.0 - smoothstep(0.65, MAX_LIFETIME, _age))
	for index in _poses.size():
		var pose := _poses[index]
		_velocity[index] += Vector3.DOWN * GRAVITY * delta
		pose.origin += _velocity[index] * delta
		pose.basis = Basis.from_euler(_spin[index] * delta) * pose.basis
		_poses[index] = pose
		multimesh.set_instance_transform(index, pose)
		multimesh.set_instance_color(index, Color(0.76, 0.93, 1.0, opacity))


## Return the shard mesh from the current state.
func _shard_mesh() -> ArrayMesh:
	var shape := SurfaceTool.new()
	shape.begin(Mesh.PRIMITIVE_TRIANGLES)
	shape.add_vertex(Vector3(-1.0, -0.5, 0.0))
	shape.add_vertex(Vector3(0.82, -0.92, 0.0))
	shape.add_vertex(Vector3(0.27, 1.0, 0.0))
	var glass := StandardMaterial3D.new()
	glass.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.cull_mode = BaseMaterial3D.CULL_DISABLED
	glass.vertex_color_use_as_albedo = true
	shape.set_material(glass)
	return shape.commit()
