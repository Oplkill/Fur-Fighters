extends RefCounted
## ECB1 uses source clocks, trajectory and tiles. Godot batches each draw mode.

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const WeatherFlashes := preload("res://scripts/environment/weather_flashes.gd")
## Named source values used by the scripted particles.
enum { HOT_JET = 7, HOT_SMOKE, COLD_JET, STEAM_JET }
const SHADERS := {
	1: preload("res://scripts/materials/particle_additive.gdshader"),
	2: preload("res://scripts/materials/particle_alpha.gdshader"),
	3: preload("res://scripts/materials/particle_additive.gdshader"),
	6: preload("res://scripts/materials/particle_multiply.gdshader"),
	HOT_JET: preload("res://scripts/materials/particle_additive.gdshader"),
	HOT_SMOKE: preload("res://scripts/materials/particle_multiply.gdshader"),
	COLD_JET: preload("res://scripts/materials/particle_additive.gdshader"),
	STEAM_JET: preload("res://scripts/materials/particle_additive.gdshader"),
}
const SLOTS := {1: 3, 2: 65, 3: 2, 6: 3, HOT_JET: 2, HOT_SMOKE: 3, COLD_JET: 3, STEAM_JET: 3}
const ATLAS := "res://generated/effects/scripted/atlas_%03d.png"

## Emitter record owned by the scripted particles.
class Emitter:
	var actor: PortPlacement
	var parent: Node3D
	var local_pose: Transform3D
	var effect: int
	var scale: float
	var timer := -1
	var active: bool
	var hysteresis := 0
	var births := 0

## Particle record owned by the scripted particles.
class Particle:
	var at: Vector3
	var velocity: Vector3
	var acceleration := 0.0
	var effect: int
	var color: Vector4i
	var fade: Vector4i
	var life: int
	var size: float
	var shrink: float
	var angle: float
	var spin: float

var _emitters: Dictionary[StringName, Emitter] = {}
var _batches: Dictionary[int, MultiMesh] = {}
var _particles: Array[Particle] = []
var _clock := 0.0
var _color_seed := 1
var _motion_seed := 1
var weather := WeatherFlashes.new()


## Connect the scripted particles to the scene host and the authored world.
func bind(host: Node3D, world: PortAuthoredWorld) -> void:
	var ids := world._placements.keys()
	ids.sort()
	ids.reverse()
	var counts: Dictionary[int, int] = {}
	for id: StringName in ids:
		var actor := world._placements[id]
		if actor.actor_type != 0xecb1 or actor.parameters[0] not in [1, 2, 3, 6]:
			continue
		var emitter := Emitter.new()
		emitter.actor = actor
		emitter.effect = actor.parameters[0]
		emitter.scale = actor.parameters[2] / 128.0
		emitter.active = bool(actor.flags & 2)
		if actor.flags & 1:
			emitter.parent = world.placement_node(actor.parent_id)
			if emitter.parent != null:
				emitter.local_pose = emitter.parent.global_transform.affine_inverse() * actor.global_transform
		_emitters[id] = emitter
		counts[emitter.effect] = counts.get(emitter.effect, 0) + 1
	for effect in counts:
		_make_batch(host, effect, counts[effect] * 40)
	if not _emitters.is_empty():
		world.bind_recipient(receive)


## Bind the weather.
func bind_weather(host: Node3D, world: PortAuthoredWorld, players: Callable,
		exposure := Callable()) -> void:
	weather.bind(host, world._placements.values(), players, exposure)
	if not weather.flashes.is_empty():
		world.bind_recipient(weather.receive)


## Make batch. Update shader, size, and material.
func _make_batch(host: Node3D, effect: int, capacity: int) -> void:
	var texture := load(ATLAS % SLOTS[effect]) as Texture2D
	if texture == null:
		return
	var material := ShaderMaterial.new()
	material.shader = SHADERS[effect]
	material.set_shader_parameter(&"sprite", texture)
	var quad := QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	quad.material = material
	var batch := MultiMesh.new()
	batch.mesh = quad
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_colors = true
	batch.instance_count = capacity
	batch.visible_instance_count = 0
	var display := MultiMeshInstance3D.new()
	display.name = "ScriptedParticles%d" % effect
	display.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	host.add_child(display)
	display.top_level = true
	display.global_transform = Transform3D.IDENTITY
	display.multimesh = batch
	_batches[effect] = batch


## Add jet batches.
func add_jet_batches(host: Node3D, hot: int, cold: int, steam: int) -> void:
	for entry in [[HOT_JET, hot], [HOT_SMOKE, hot], [COLD_JET, cold], [STEAM_JET, steam]]:
		if entry[1] > 0:
			_make_batch(host, entry[0], entry[1] * 40)


## Emit a shield detachment.
func emit_shield_detachment(host: Node3D, origin: Vector3) -> void:
	# 004C1377 uses the same atlas slot and inverse-source-color mode as ECB1/6.
	if not _batches.has(6):
		_make_batch(host, 6, 120)
	var grey := 128 + (_random() & 127)
	_spawn_particle(6, origin, 0.30000001192092896, Vector4i(grey, grey, grey, 255))


## Emit a jet.
func emit_jet(pose: Transform3D, flags: int, lift: float) -> void:
	var spin_noise := Vector3(_jet_noise(), _jet_noise(), _jet_noise())
	var speed := 0.3 + (_random() & 255) / 256.0 * 0.2
	var velocity := pose.basis * spin_noise + pose.basis.z * speed
	if flags & 1:
		var red := 64 + (_random() & 31)
		_new_jet_particle(HOT_JET, pose.origin, velocity, lift, Vector4i(red, red / 2, 0, 255))
		if _random() & 3 == 0:
			var grey := 128 + (_random() & 63)
			_new_jet_particle(HOT_SMOKE, pose.origin, velocity, lift, Vector4i(grey, grey, grey, 255))
	if flags & 2:
		var blue := 96 + _random() % 48
		_new_jet_particle(COLD_JET, pose.origin, velocity, lift, Vector4i(blue * 150 / 256, blue * 200 / 256, blue, 255))
	if flags & 4:
		var grey := 64 + (_random() & 31)
		_new_jet_particle(STEAM_JET, pose.origin, velocity, lift, Vector4i(grey, grey, grey, 255))


## Return the result of [code]((_random() & 255) - 128) / 128.0 * 0.05[/code].
func _jet_noise() -> float:
	return ((_random() & 255) - 128) / 128.0 * 0.05


## Update effect, at, and velocity.
func _new_jet_particle(effect: int, origin: Vector3, velocity: Vector3, lift: float, color: Vector4i) -> void:
	var particle := Particle.new()
	particle.effect = effect
	particle.at = origin
	particle.velocity = velocity
	particle.acceleration = lift
	particle.color = color
	particle.life = 20 + _random() % 20
	particle.size = 1.0
	particle.shrink = 1.25 * (_noise() + 1.0) / particle.life
	particle.angle = (_random() & 255) * TAU / 256.0
	particle.spin = (_noise() * 2.0 - 1.0) * 0.1
	for channel in 4:
		particle.fade[channel] = int(-float(color[channel]) / particle.life)
	_particles.append(particle)


## Route an incoming message to the scripted particles. Return whether this receiver handled it.
func receive(id: StringName, message: int, _argument: int) -> bool:
	var emitter := _emitters.get(id) as Emitter
	if emitter == null:
		return false
	if message == 6:
		_follow(emitter)
		emitter.active = true
		if emitter.actor.flags & 4:
			emitter.timer = emitter.actor.parameters[1]
	elif message in [3, 4, 7]:
		emitter.active = false
	return true


## Advance the scripted particles for the supplied frame interval. Step emitter and update batches.
func advance(player: Vector3, camera: Transform3D, delta: float) -> void:
	weather.advance(delta * 30.0)
	if _emitters.is_empty() and _batches.is_empty():
		return
	_clock += delta * 30.0
	var ticks := floori(_clock)
	_clock -= ticks
	for tick in ticks:
		for emitter: Emitter in _emitters.values():
			_step_emitter(emitter, player, camera.origin)
		for index in range(_particles.size() - 1, -1, -1):
			var particle := _particles[index]
			particle.life -= 1
			if particle.life == 0:
				_particles.remove_at(index)
				continue
			particle.velocity.y += particle.acceleration
			particle.at += particle.velocity
			particle.size += particle.shrink
			particle.angle += particle.spin
			particle.color = (particle.color + particle.fade).clamp(Vector4i.ZERO, Vector4i(255, 255, 255, 255))
	_update_batches(camera.basis)


## Step emitter. Update hysteresis, active, and timer.
func _step_emitter(emitter: Emitter, player: Vector3, camera: Vector3) -> void:
	var origin := emitter.actor.global_position
	var near := minf(Motion.approximate_distance(player - origin), Motion.approximate_distance(camera - origin)) < 117.320508
	emitter.hysteresis = clampi(emitter.hysteresis + (1 if near else -1), 0, 16)
	if not near and emitter.hysteresis == 0 and emitter.parent == null:
		return
	_follow(emitter)
	if emitter.active:
		_emit(emitter, origin)
	if emitter.timer == 0:
		emitter.active = false
	if emitter.timer >= 0:
		emitter.timer -= 1


## Update this instance from its target or live parent transform.
func _follow(emitter: Emitter) -> void:
	if emitter.parent != null:
		emitter.actor.global_transform = emitter.parent.global_transform * emitter.local_pose


## Publish the requested effect or event through the active scene owner.
func _emit(emitter: Emitter, origin: Vector3) -> void:
	_spawn_particle(emitter.effect, origin, emitter.scale, _color(emitter.effect, _random()))
	emitter.births += 1


## Spawn a particle. Update at, effect, and color.
func _spawn_particle(effect: int, origin: Vector3, scale: float, color: Vector4i) -> void:
	var particle := Particle.new()
	particle.at = origin
	particle.effect = effect
	particle.color = color
	particle.life = 20 + _random() % 20
	particle.velocity = Vector3((_noise() * 2.0 - 1.0) * 0.05,
		_noise() * 0.2 + 0.05, (_noise() * 2.0 - 1.0) * 0.05) * scale
	particle.size = scale * 1.25 * (_noise() + 1.0)
	particle.shrink = -particle.size / particle.life
	particle.angle = _noise() * TAU
	for channel in 4:
		particle.fade[channel] = int(-float(particle.color[channel]) / particle.life)
	particle.spin = (_noise() * 2.0 - 1.0) * 0.1
	_particles.append(particle)


## Return the color for the supplied arguments.
func _color(effect: int, random: int) -> Vector4i:
	if effect in [1, 6]:
		var grey := 24 + random % 24 if effect == 1 else 128 + (random & 127)
		return Vector4i(grey, grey, grey, 255)
	if effect == 2:
		var red := 128 + (random & 63)
		return Vector4i(red, (red * 3) >> 2, 0, 32)
	var red := 64 + (random & 31)
	return Vector4i(red, red >> 1, 0, 255)


## Update the batches.
func _update_batches(camera: Basis) -> void:
	var offsets: Dictionary[int, int] = {}
	for particle in _particles:
		var batch := _batches.get(particle.effect) as MultiMesh
		if batch == null:
			continue
		var index := int(offsets.get(particle.effect, 0))
		if index == batch.instance_count:
			continue
		var pose := camera * Basis(Vector3.BACK, particle.angle)
		batch.set_instance_transform(index, Transform3D(pose.scaled(Vector3.ONE * particle.size), particle.at))
		var color := particle.color
		batch.set_instance_color(index, Color8(color.x, color.y, color.z, color.w))
		offsets[particle.effect] = index + 1
	for effect in _batches:
		_batches[effect].visible_instance_count = offsets.get(effect, 0)


## Advance the controller’s random sequence and return the resulting sample.
func _random() -> int:
	_color_seed = (_color_seed * 214013 + 2531011) & 0xffffffff
	return (_color_seed >> 16) & 32767


## Return the noise from the current state.
func _noise() -> float:
	_motion_seed = (_motion_seed * 0x41c64e6d + 0x3039) & 0xffff
	return _motion_seed / 65536.0
