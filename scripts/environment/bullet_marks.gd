extends RefCounted
## Persistent surface quads for ordinary projectile impacts. A level owns the
## ring, so arena players share the same budget and loading a map clears it.

const CAPACITY := 100
const MARKABLE := 0x800
const SURFACE_OFFSET := 0.021
const CHIP := preload("res://generated/hud/bullet-marks/chip.png")
const SCUFF := preload("res://generated/hud/bullet-marks/scuff.png")
const DENT := preload("res://generated/hud/bullet-marks/dent.png")
const NICK := preload("res://generated/hud/bullet-marks/nick.png")
const GLASS := preload("res://generated/hud/bullet-marks/glass.png")
const DARK_SCUFF := preload("res://generated/hud/bullet-marks/dark-scuff.png")
const INVERSE_BLEND := preload("res://scripts/environment/bullet_mark_dark.gdshader")
## Lighting fallback for scuffs whose source surface colour is unavailable.
const GROUND_TINT := Color(0.25, 0.25, 0.25)

static var _meshes: Dictionary[Texture2D, QuadMesh] = {}
var _marks: Array[MeshInstance3D] = []
var _next := 0
var _size_seed := 1


## Update size seed, name, and cast shadow.
func stamp(surface: Node3D, point: Vector3, normal: Vector3, flags: int) -> void:
	if not flags & MARKABLE or normal.is_zero_approx() or not is_instance_valid(surface):
		return
	var texture: Texture2D
	var half_size: float
	match flags & 15:
		0, 11, 13, 14, 15:
			texture = CHIP
			half_size = 0.1
		1, 9:
			texture = SCUFF
			_size_seed = (_size_seed * 214013 + 2531011) & 0xffffffff
			half_size = 0.2 + ((_size_seed >> 16) & 255) * 0.2 / 256.0
		6:
			texture = DENT
			half_size = 0.08
		7:
			texture = NICK
			half_size = 0.05
		8:
			texture = GLASS
			half_size = 0.35
		12:
			texture = DARK_SCUFF
			half_size = 0.25
		_:
			return
	if _next == _marks.size():
		_marks.append(null)
	var mark := _marks[_next]
	if not is_instance_valid(mark):
		mark = MeshInstance3D.new()
		mark.name = "BulletMark"
		mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		surface.add_child(mark, true)
		_marks[_next] = mark
	elif mark.get_parent() != surface:
		mark.reparent(surface)
	mark.mesh = _mesh(texture)
	var axis := normal.normalized()
	var reference := Vector3.UP if absf(axis.y) < 0.95 else Vector3.RIGHT
	var right := reference.cross(axis).normalized()
	var up := axis.cross(right)
	mark.global_transform = Transform3D(Basis(right * half_size * 2.0, up * half_size * 2.0, axis),
		point + axis * SURFACE_OFFSET)
	_next = (_next + 1) % CAPACITY


## Return the mesh for the supplied arguments.
static func _mesh(texture: Texture2D) -> QuadMesh:
	if _meshes.has(texture):
		return _meshes[texture]
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	if texture == CHIP or texture == DARK_SCUFF:
		var dark := ShaderMaterial.new()
		dark.shader = INVERSE_BLEND
		dark.set_shader_parameter(&"sprite", texture)
		dark.set_shader_parameter(&"tint", Color.WHITE if texture == CHIP else Color(0.22, 0.22, 0.22))
		quad.material = dark
	else:
		var material := StandardMaterial3D.new()
		material.albedo_texture = texture
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		if texture == GLASS:
			material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
			material.albedo_color = Color(0.56, 0.56, 0.56)
		else:
			material.albedo_color = GROUND_TINT
		quad.material = material
	_meshes[texture] = quad
	return quad
