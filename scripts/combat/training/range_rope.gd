extends MeshInstance3D
## Authored 966A camera-facing textured ribbon between moving endpoints.

## Stable placement ID used to bind authored messages and saved progress.
@export var source_id: StringName
## Top ID used to resolve the authored recipient.
@export var top_id: StringName
## Bag ID used to resolve the authored recipient.
@export var bag_id: StringName
## Width used by the range rope.
@export var width := 0.0
## Tint used by the range rope.
@export var tint := Color.WHITE
## Texture used by the range rope.
@export var texture: Texture2D

var endpoint: Node3D
var _ribbon := ImmediateMesh.new()
var _material := StandardMaterial3D.new()


## Initialize the range rope after its scene children become available.
func _ready() -> void:
	mesh = _ribbon
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_material.albedo_color = tint
	_material.albedo_texture = texture
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED


## Update the range rope once per rendered frame.
func _process(_delta: float) -> void:
	if not is_visible_in_tree():
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null or not is_instance_valid(endpoint):
		return
	var top := global_position
	var bottom := endpoint.global_position
	var line := top - bottom
	var eye := camera.global_position
	var top_side := (eye - top).cross(line).normalized() * width
	var bottom_side := (eye - bottom).cross(line).normalized() * width
	var length_values: Array[float] = [absf(line.x), absf(line.y), absf(line.z)]
	length_values.sort()
	var span := (length_values[2] + (length_values[0] + length_values[1]) * 0.5) * 0.5
	var points := [bottom + bottom_side, top + top_side, bottom - bottom_side, top - top_side]
	_ribbon.clear_surfaces()
	_ribbon.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP, _material)
	for i in range(4):
		_ribbon.surface_set_uv(Vector2(span if i % 2 == 0 else 0.0, 1.0 if i < 2 else 0.0))
		_ribbon.surface_add_vertex(to_local(points[i]))
	_ribbon.surface_end()
