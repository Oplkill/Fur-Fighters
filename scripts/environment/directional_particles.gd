extends RefCounted
## F401 accumulators, source-pose attachment and the scoped priority-1 particle pool.

const ShotMath := preload("res://scripts/combat/shot_math.gd")
const ADD := preload("res://scripts/materials/particle_additive.gdshader")
const ALPHA := preload("res://scripts/materials/particle_alpha.gdshader")
const TEXTURES := "res://generated/effects/scripted/directional/%s/texs_%04d.png"
const CAPACITY := 1000

## Emitter record owned by the directional particles.
class Emitter:
	var actor: PortPlacement
	var parent: Node3D
	var pose: Transform3D
	var local: Transform3D
	var batch: Vector2i
	var accumulator := 0
	var spawned := 0
	var enabled := true
	var active := false

## Particle record owned by the directional particles.
class Particle:
	var batch: Vector2i
	var at: Vector3
	var velocity: Vector3
	var size: float
	var growth: float
	var drag: float
	var jitter: float
	var gravity: float
	var angle: float
	var spin: float
	var rotate: bool
	var life: int
	var color: Vector4i
	var fade: Vector4i

var sources: Dictionary[StringName, Emitter] = {}
var live: Array[Particle] = []
var _batches: Dictionary[Vector2i, MultiMesh] = {}
var _clock := 0.0
var _crt := 1
var _noise := ShotMath.new()


## Connect the directional particles to the map key, the scene host, and the source placements.
## Return false when its required bindings cannot be resolved.
func bind(key: StringName, host: Node3D, placements: Array, resolve: Callable) -> bool:
	_noise.seed = 1
	for index in range(placements.size() - 1, -1, -1):
		var actor := placements[index] as PortPlacement
		if actor == null or actor.actor_type != 0xf401:
			continue
		if actor.parameters.size() != 4:
			return false
		var emitter := Emitter.new()
		emitter.actor = actor
		emitter.pose = actor.global_transform
		emitter.local = emitter.pose
		if not actor.parent_id.is_empty():
			emitter.parent = resolve.call(actor.parent_id) as Node3D
			if emitter.parent == null:
				return false
			emitter.local = emitter.parent.global_transform.affine_inverse() * emitter.pose
		emitter.local.basis = emitter.local.basis.orthonormalized()
		emitter.active = bool(actor.flags & 4)
		emitter.batch = Vector2i(actor.parameters[0], int(bool(actor.flags & 1)))
		if not _batches.has(emitter.batch) and not _make_batch(key, host, emitter.batch):
			return false
		sources[actor.source_id] = emitter
	if key == &"angkr_l2" and DisplayServer.get_name() != "headless" \
			and RenderingServer.get_current_rendering_method() == &"gl_compatibility":
		_prepare_translucent_batch(host)
	return true


## The Temple's translucent west-side emitters can first enter view during combat.
## Draw one instance in a separate viewport so GL links the shader alongside level loading.
func _prepare_translucent_batch(host: Node3D) -> void:
	var batch: MultiMesh = _batches.get(Vector2i(101, 0))
	if batch == null:
		return
	var viewport := SubViewport.new()
	viewport.name = "TempleParticleWarmup"
	viewport.size = Vector2i(16, 16)
	viewport.own_world_3d = true
	host.add_child(viewport)
	var camera := Camera3D.new()
	camera.position.z = 2.0
	viewport.add_child(camera)
	var light := DirectionalLight3D.new()
	light.light_energy = 0.0
	viewport.add_child(light)
	var sample := MultiMesh.new()
	sample.mesh = batch.mesh
	sample.transform_format = MultiMesh.TRANSFORM_3D
	sample.use_colors = true
	sample.instance_count = 1
	sample.set_instance_transform(0, Transform3D.IDENTITY)
	sample.set_instance_color(0, Color.WHITE)
	var preview := MultiMeshInstance3D.new()
	preview.multimesh = sample
	preview.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	viewport.add_child(preview)
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	RenderingServer.frame_post_draw.connect(viewport.queue_free, Object.CONNECT_ONE_SHOT)


## Route an incoming message to the directional particles. Return whether this receiver handled it.
func receive(id: StringName, message: int, _argument: int) -> bool:
	var emitter := sources.get(id) as Emitter
	if emitter == null or message == 42:
		return false
	if message in [17, 18]:
		emitter.enabled = message == 17
	if emitter.enabled and message in [6, 7]:
		emitter.active = message == 6
	return true


## Advance the directional particles by the supplied source time interval. Step emitter and step
## particle.
func advance(units: float, camera: Basis) -> void:
	if sources.is_empty():
		return
	_clock += units
	var ticks := floori(_clock + 0.0000001)
	_clock -= ticks
	for tick in ticks:
		for emitter: Emitter in sources.values():
			_step_emitter(emitter)
		for index in range(live.size() - 1, -1, -1):
			var particle := live[index]
			_step_particle(particle)
			if particle.life <= 0:
				live.remove_at(index)
	_draw(camera)


## Step emitter. Update pose, global transform, and accumulator.
func _step_emitter(emitter: Emitter) -> void:
	emitter.pose = emitter.parent.global_transform * emitter.local if is_instance_valid(emitter.parent) else emitter.local
	emitter.actor.global_transform = emitter.pose
	if not emitter.active:
		return
	var previous := emitter.accumulator
	emitter.accumulator = ((previous + emitter.actor.parameters[1] + 0x80000000) & 0xffffffff) - 0x80000000
	var difference := int(emitter.accumulator / 128.0) - int(previous / 128.0)
	for index in difference:
		_emit(emitter)


## Publish the requested effect or event through the active scene owner.
func _emit(emitter: Emitter) -> void:
	var actor := emitter.actor
	var flags := actor.flags
	var p := Particle.new()
	p.batch = emitter.batch
	p.at = emitter.pose.origin
	p.rotate = bool(flags & 2)
	var heading := _noise.normalized(Vector3(_signed_noise(), _signed_noise(), _signed_noise()))
	var forward := actor.parameters[2] / 128.0
	var spread := forward * 0.5 if flags & 0x1000 else (forward if flags & 0x2000 else 0.0)
	var amplitude := (_noise.draw() / 65536.0 + 3.0) * 0.25
	p.velocity = (emitter.pose.basis.z * forward + heading * spread) * amplitude
	p.size = actor.parameters[3] / 128.0
	p.drag = 0.949999988079071 if flags & 0x10 else (0.8999999761581421 if flags & 0x20 else 1.0)
	p.gravity = -0.05 if flags & 0x100 else (-0.025 if flags & 0x200 else (0.025 if flags & 0x400 else (0.05 if flags & 0x800 else 0.0)))
	p.jitter = 0.03 if flags & 0x40 else (0.05 if flags & 0x80 else 0.0)
	p.life = 20 + _draw_crt() % 30
	p.growth = 2.0 * p.size / p.life if flags & 0x4000 else (-p.size / p.life if flags & 0x8000 else 0.0)
	p.angle = _noise.draw() * 9.58738019107841e-05
	p.spin = _signed_noise() * 0.1
	p.color = Vector4i(255, 255, 255, 255 if flags & 1 else 128)
	if flags & 8:
		if flags & 1:
			var fade := int(-255.0 / p.life)
			p.fade = Vector4i(fade, fade, fade, 0)
		else:
			p.fade.w = int(-128.0 / p.life)
	emitter.spawned += 1
	if live.size() < CAPACITY:
		live.append(p)


## Step particle. Update at, velocity, and Y.
func _step_particle(p: Particle) -> void:
	p.at += p.velocity
	p.velocity += Vector3(_signed_noise(), _signed_noise(), _signed_noise()) * p.jitter
	p.velocity.y += p.gravity
	p.velocity *= p.drag
	p.color = (p.color + p.fade).clamp(Vector4i.ZERO, Vector4i(255, 255, 255, 255))
	p.size += p.growth
	p.angle += p.spin
	p.life -= 1


## Make batch. Return [code]false[/code] when there is no texture.
func _make_batch(key: StringName, host: Node3D, id: Vector2i) -> bool:
	var texture := load(TEXTURES % [key, id.x]) as Texture2D
	if texture == null:
		return false
	var material := ShaderMaterial.new()
	material.shader = ADD if id.y == 1 else ALPHA
	material.set_shader_parameter(&"sprite", texture)
	var quad := QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	quad.material = material
	var batch := MultiMesh.new()
	batch.mesh = quad
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_colors = true
	batch.instance_count = CAPACITY
	batch.visible_instance_count = 0
	var output := MultiMeshInstance3D.new()
	output.name = "F401Texture%dMode%d" % [id.x, id.y]
	output.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	output.multimesh = batch
	host.add_child(output)
	output.top_level = true
	output.global_transform = Transform3D.IDENTITY
	_batches[id] = batch
	return true


## Draw the directional particles from its current presentation state.
func _draw(camera: Basis) -> void:
	var counts: Dictionary[Vector2i, int] = {}
	for particle in live:
		var index := int(counts.get(particle.batch, 0))
		var batch := _batches[particle.batch]
		var angle := particle.angle if particle.rotate else 0.0
		var sine := sin(angle)
		var cosine := cos(angle)
		var side := camera.y * cosine - camera.x * sine
		var along := camera.x * cosine + camera.y * sine
		var axes := Basis(side, -along, camera.z).scaled(Vector3.ONE * particle.size)
		batch.set_instance_transform(index, Transform3D(axes, particle.at))
		var c := particle.color
		batch.set_instance_color(index, Color8(c.x, c.y, c.z, c.w))
		counts[particle.batch] = index + 1
	for id in _batches:
		_batches[id].visible_instance_count = int(counts.get(id, 0))


## Return the result of [code]_noise.draw() / 32768.0 - 1.0[/code].
func _signed_noise() -> float:
	return _noise.draw() / 32768.0 - 1.0


## Draw the CRT.
func _draw_crt() -> int:
	_crt = (_crt * 214013 + 2531011) & 0xffffffff
	return (_crt >> 16) & 32767
