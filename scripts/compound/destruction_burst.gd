extends Node3D
## One source ECB1 burst as Godot particle emitters, fragments, light and view feedback.

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const DEBRIS := preload("res://generated/models/debris/debris.glb")
const ATLAS := "res://generated/effects/scripted/atlas_%03d.png"
const EMITTERS := [
	{"count": 8, "slot": 3, "range": Vector2i(20, 39), "speed": Vector2(1.5, 7.5),
		"lift": 0.0, "spread": 30.0, "size": Vector2(1.25, 2.5), "color": Color(0.25, 0.25, 0.25)},
	{"count": 15, "slot": 2, "range": Vector2i(10, 19), "speed": Vector2(0.0, 6.0),
		"lift": 0.0, "spread": 50.0, "size": Vector2(1.25, 2.5), "color": Color(0.75, 0.36, 0.0)},
	{"count": 30, "slot": 40, "range": Vector2i(10, 29), "speed": Vector2(0.0, 12.0),
		"lift": -4.5, "spread": 80.0, "size": Vector2(0.07, 0.14), "color": Color.WHITE},
]

## Fragment record owned by the destruction burst.
class Fragment:
	var mesh: Node3D
	var motion: Vector3
	var life: int

var _fragments: Array[Fragment] = []
var _flashes: Array[MeshInstance3D] = []
var _light: OmniLight3D
var _age := 0
var _seed := 1


## Start the destruction burst.
func start(origin: Vector3, seed: int) -> void:
	global_position = origin
	_seed = seed
	for profile in EMITTERS:
		_spawn_emitter(profile)
	_spawn_flash(10.0, Color(1.0, 0.5, 0.0))
	_spawn_flash(5.0, Color(1.0, 0.75, 0.5))
	for index in 5:
		var fragment := Fragment.new()
		fragment.mesh = DEBRIS.instantiate() as Node3D
		fragment.motion = Vector3(_noise(), (_noise() + 1.0) * 0.5, _noise()) * 0.4
		fragment.life = 15 + _random() % 20
		fragment.mesh.rotation = Vector3(_noise(), _noise(), _noise())
		fragment.mesh.scale = Vector3.ONE * (0.25 + (_random() & 255) * (0.25 / 256.0))
		add_child(fragment.mesh)
		_fragments.append(fragment)
	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 0.5, 0.125)
	_light.omni_range = 60.0 * Vector3(1.0, 0.5, 0.125).length() / sqrt(3.0)
	add_child(_light)


## Spawn an emitter. Update emitting, one shot, and explosiveness.
func _spawn_emitter(profile: Dictionary) -> void:
	var emitter := CPUParticles3D.new()
	emitter.emitting = false
	emitter.one_shot = true
	emitter.explosiveness = 1.0
	emitter.amount = profile.count
	var lifetime: Vector2i = profile.range
	emitter.lifetime = lifetime.y / 30.0
	emitter.lifetime_randomness = 1.0 - float(lifetime.x) / lifetime.y
	emitter.direction = Vector3.UP
	emitter.spread = profile.spread
	emitter.initial_velocity_min = profile.speed.x
	emitter.initial_velocity_max = profile.speed.y
	emitter.gravity = Vector3.UP * float(profile.lift)
	emitter.color = profile.color
	emitter.color_ramp = Gradient.new()
	emitter.color_ramp.colors = PackedColorArray([Color.WHITE, Color(0.0, 0.0, 0.0, 0.0)])
	var size: Vector2 = profile.size
	emitter.scale_amount_min = size.x
	emitter.scale_amount_max = size.y
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.8, 3.0) if profile.slot == 40 else Vector2(2.0, 2.0)
	mesh.material = _material(profile.slot)
	emitter.mesh = mesh
	emitter.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(emitter)
	emitter.emitting = true


## Spawn a flash. Update size, albedo color, and material.
func _spawn_flash(radius: float, tint: Color) -> void:
	var flash := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * radius * 2.0
	var material := _material(1)
	material.albedo_color = tint
	quad.material = material
	flash.mesh = quad
	flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(flash)
	_flashes.append(flash)


## Return the material for the supplied arguments.
func _material(slot: int) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_texture = load(ATLAS % slot) as Texture2D
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = true
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	return material


## Advance the destruction burst by the supplied simulation ticks.
func advance(ticks: int) -> bool:
	for tick in ticks:
		_age += 1
		for index in range(_fragments.size() - 1, -1, -1):
			var fragment := _fragments[index]
			if _age >= fragment.life:
				fragment.mesh.queue_free()
				_fragments.remove_at(index)
				continue
			fragment.motion.y -= 0.0053
			fragment.mesh.position += fragment.motion
			fragment.mesh.rotation += Vector3(0.1, 0.12532, 0.11231)
		if _age <= 5:
			for flash: MeshInstance3D in _flashes:
				var material := flash.mesh.material as StandardMaterial3D
				material.albedo_color.a = 1.0 - _age / 5.0
				flash.visible = _age < 5
		if _age <= 15:
			var rgb := (Vector3(255, 128, 32) - Vector3(17, 8, 2) * _age).max(Vector3.ZERO) / 255.0
			_light.light_color = Color(rgb.x, rgb.y, rgb.z)
			_light.omni_range = maxf(0.01, 60.0 * rgb.length() / sqrt(3.0))
			_light.visible = _age < 15
	return _age >= 40


## Return the shake for the supplied arguments.
func shake(eye: Vector3) -> Vector3:
	if _age >= 10:
		return Vector3.ZERO
	var distance := Motion.approximate_distance(eye - global_position)
	var fade := 1.0 - _age / 10.0
	return Vector3(_noise(), _noise(), _noise()) * (0.5 * fade * fade * maxf(0.0, 1.0 - distance / 50.0))


## Advance the controller’s random sequence and return the resulting sample.
func _random() -> int:
	_seed = (_seed * 214013 + 2531011) & 0xffffffff
	return (_seed >> 16) & 32767


## Return the result of [code]2.0 * (_random() & 1023) / 1024.0 - 1.0[/code].
func _noise() -> float:
	return 2.0 * (_random() & 1023) / 1024.0 - 1.0
