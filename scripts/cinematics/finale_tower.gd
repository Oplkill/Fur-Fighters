extends MeshInstance3D
## FF5A two-profile tube geometry emitted by source actor 136.

## Stable placement ID used to bind authored messages and saved progress.
@export var source_id: StringName
## Outside used by this scene, in authored order.
@export var outside: Array[PackedVector3Array]
## Inside used by this scene, in authored order.
@export var inside: Array[PackedVector3Array]
## Profile scale applied to the authored value.
@export var profile_scale: float
## Scroll texture used by the finale tower.
@export var scroll_texture: Texture2D

var age := -1
var _mesh := ImmediateMesh.new()
var _material := StandardMaterial3D.new()


## Initialize the finale tower after its scene children become available.
func _ready() -> void:
	hide()
	mesh = _mesh
	_material.albedo_texture = scroll_texture
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.vertex_color_use_as_albedo = true
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED


## Route an incoming message to the finale tower.
func receive(message: int) -> void:
	if message == 6:
		age = 0
		show()
		_redraw()
	elif message == 7:
		age = -1
		hide()


## Run one simulation update for the finale tower.
func tick() -> void:
	if age >= 0:
		age += 1
		_redraw()


## Perform the redraw step for the finale tower.
func _redraw() -> void:
	_mesh.clear_surfaces()
	_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, _material)
	var phase := sin(minf(1.0, age * 0.005) * PI * 0.5)
	var shift := fmod(-age * 0.01, 1.0)
	_profile(outside, phase, shift)
	_profile(inside, phase, shift)
	_mesh.surface_end()


## Perform the profile step for the finale tower.
func _profile(frames: Array[PackedVector3Array], phase: float, uv_shift: float) -> void:
	var points := PackedVector3Array()
	var directions := PackedVector3Array()
	for i in range(frames[0].size()):
		points.append(frames[0][i].lerp(frames[1][i], phase) * profile_scale)
	var size := points.size()
	for i in range(size):
		var first := points[i] - points[maxi(i - 1, 0)]
		var second := points[mini(i + 1, size - 1)] - points[i]
		var previous := Vector3(-first.y, first.x, 0).normalized()
		var following := Vector3(-second.y, second.x, 0).normalized()
		directions.append((previous + following).normalized())
	var light := Vector3(3.0, 15.0, 1.0).normalized()
	for sector in range(16):
		for i in range(size - 1):
			for which: Vector2i in [Vector2i(0, 0), Vector2i(0, 1), Vector2i(1, 0),
					Vector2i(0, 1), Vector2i(1, 1), Vector2i(1, 0)]:
				var point := i + which.x
				var fraction := (sector + which.y) / 16.0
				var angle := fraction * TAU
				var side := Vector3(sin(angle), 0, cos(angle))
				var normal := side * directions[point].x + Vector3.UP * directions[point].y
				var shade := int(64 + 192 * maxf(0.0, (global_basis * normal).dot(light)))
				var shade_channel := ((shade * 255 >> 8) & 255) / 255.0
				_mesh.surface_set_color(Color(shade_channel, shade_channel, shade_channel))
				_mesh.surface_set_uv(Vector2(5.0 * fraction, uv_shift + 5.0 * point / size))
				_mesh.surface_add_vertex(side * points[point].x + Vector3.UP * points[point].y)
