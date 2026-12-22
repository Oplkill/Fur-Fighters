class_name PortExplosionEffect
extends Node3D
## Short replicated detonation flash, sparks and point light. Damage stays in projectile rules.

const TEXTURE := "res://generated/combat/atlas_105.png"
const LIFETIME := 0.45

var _age := 0.0
var _radius := 4.0
var _flash: Sprite3D
var _light: OmniLight3D


## Start the effect at the detonation's authoritative blast radius.
func start(radius: float) -> void:
	_radius = clampf(radius * 0.35, 2.5, 6.0)
	var texture := load(TEXTURE) as Texture2D
	_flash = Sprite3D.new()
	_flash.texture = texture
	_flash.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_flash.shaded = false
	_flash.pixel_size = 2.0 * _radius / texture.get_width()
	_flash.modulate = Color(1.0, 0.85, 0.55, 1.0)
	add_child(_flash)
	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 0.42, 0.1)
	_light.light_energy = 3.0
	_light.omni_range = _radius * 3.0
	add_child(_light)
	_spawn_sparks(texture)


## Fade the presentation and release the effect after its short lifetime.
func _process(delta: float) -> void:
	_age += delta
	var left := clampf(1.0 - _age / LIFETIME, 0.0, 1.0)
	_flash.modulate.a = left
	_flash.scale = Vector3.ONE * (0.65 + (1.0 - left) * 0.8)
	_light.light_energy = left * 3.0
	if _age >= LIFETIME:
		queue_free()


## Emit one burst of additive fire fragments.
func _spawn_sparks(texture: Texture2D) -> void:
	var particles := CPUParticles3D.new()
	particles.amount = 24
	particles.lifetime = LIFETIME
	particles.one_shot = true
	particles.explosiveness = 1.0
	particles.direction = Vector3.UP
	particles.spread = 180.0
	particles.initial_velocity_min = 3.0
	particles.initial_velocity_max = 8.0
	particles.gravity = Vector3(0.0, -8.0, 0.0)
	particles.scale_amount_min = 0.25
	particles.scale_amount_max = 0.65
	particles.color_ramp = Gradient.new()
	particles.color_ramp.colors = PackedColorArray([Color.WHITE, Color(1.0, 0.2, 0.0, 0.0)])
	var mesh := QuadMesh.new()
	mesh.size = Vector2.ONE * 0.8
	var material := StandardMaterial3D.new()
	material.albedo_texture = texture
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mesh.material = material
	particles.mesh = mesh
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(particles)
	particles.emitting = true
