extends RefCounted
## Additive flame sprites shared by Tweek's hand trail and a burning target.

const FIRE_TEXTURE := preload("res://generated/models/flame/flame_flame.png")
const FIRE_MATERIAL := preload("res://scripts/combat/melee_flame.gdshader")
static var _draw_mesh: QuadMesh


## Return the attach for the supplied arguments.
static func attach(parent: Node3D, effect_name: String, radius: float, density: int) -> CPUParticles3D:
	if _draw_mesh == null:
		var material := ShaderMaterial.new()
		material.shader = FIRE_MATERIAL
		material.set_shader_parameter(&"flame_texture", FIRE_TEXTURE)
		_draw_mesh = QuadMesh.new()
		_draw_mesh.size = Vector2(0.8, 1.05)
		_draw_mesh.material = material
	var flame := CPUParticles3D.new()
	flame.name = effect_name
	flame.emitting = false
	flame.amount = density
	flame.lifetime = 0.42
	flame.direction = Vector3.UP
	flame.spread = 35.0
	flame.gravity = Vector3.UP * 0.75
	flame.initial_velocity_min = 0.65
	flame.initial_velocity_max = 2.1
	flame.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	flame.emission_sphere_radius = radius
	flame.scale_amount_min = 0.55
	flame.scale_amount_max = 1.15
	var taper := Curve.new()
	taper.add_point(Vector2(0.0, 0.65))
	taper.add_point(Vector2(0.3, 1.0))
	taper.add_point(Vector2(1.0, 0.0))
	flame.scale_amount_curve = taper
	flame.mesh = _draw_mesh
	flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(flame)
	return flame
