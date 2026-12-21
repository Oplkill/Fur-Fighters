extends "res://scripts/cinematics/cinematic_actor.gd"
## C749-created fish with independent skeletal motion and native launch/retirement.

## Live swimming and retirement poses for the spawned fish.
enum Clip { SWIM = 0, RETIRE = 1 }

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const Math := preload("res://scripts/combat/shot_math.gd")

var _random: Math
var _surface := false
var _retries := 3
var _body: Area3D


## Connect the Juanita fish to the supplied metadata, the supplied random generator, and the supplied
## speed. Return false when its required bindings cannot be resolved.
func configure(metadata: Array, rng: Math, speed: Vector3, initial_sample: float, surface: bool) -> bool:
	initialise()
	clips = metadata
	if clips.size() != 2 or skeleton == null or skeleton.get_bone_count() != 6:
		return false
	_random = rng
	_surface = surface
	velocity = speed
	_body = $Receiver
	timer = 20
	sample_rate = 0.4
	sample = initial_sample
	pose_model()
	return true


## Run one simulation update for the Juanita fish.
func tick(player: PortCampaignPlayer, center: Vector3, depth: Callable) -> void:
	var point := global_position
	var to := point + velocity
	if mode != 1:
		velocity.y -= 0.05
	if mode == 1:
		velocity = velocity * 0.85 + (center - point).normalized() * 0.25
	elif mode == 2:
		velocity = velocity * 0.95 + Vector3(_noise(), _noise(), _noise())
	var query := PhysicsRayQueryParameters3D.create(point, to, 8)
	query.hit_back_faces = true
	var world := get_world_3d().direct_space_state.intersect_ray(query)
	if not world.is_empty():
		if mode != 2:
			_retire()
		var normal: Vector3 = world.normal
		velocity = velocity.bounce(normal) * 0.7
		to = Vector3(world.position) + normal * 0.01
	if mode != 2 and player.health > 0:
		var local := global_basis.inverse() * (center - to)
		var reach := float(player.get_node("MovementSphere").shape.radius)
		if absf(local.x) <= 1 + reach and absf(local.y) <= 0.5 + reach and absf(local.z) <= 1 + reach:
			var packet := PortDamagePacket.new()
			packet.source_actor = self
			packet.enemy_attack = true
			packet.receiver = player
			packet.amount = 4
			packet.category = 7
			packet.position = to
			packet.direction = velocity
			packet.deliver()
			velocity *= -0.5
			_retire()
	var forward := Vector3(global_basis.z.x, 0, global_basis.z.z) if mode == 2 else velocity
	global_basis = Motion.facing(forward, Vector3.UP, global_basis)
	global_position = to
	if timer >= 0:
		var expired := timer == 0
		timer -= 1
		if expired and (mode == 0 or _surface):
			mode = 1
			if _surface and float(depth.call(player.global_position + Vector3.UP * 0.5)) < 0.0:
				_retries -= 1
				if _retries == 0:
					_surface = false
				else:
					timer = 30
	var next := int(Clip.RETIRE if mode == 2 else Clip.SWIM)
	if next != clip:
		switch_clip(next, 0.4, 10.0)
		sample = _random.draw() / 65536.0
	advance_clip()
	if mode == 2 and timer < 0:
		queue_free()


## Apply an incoming damage packet using the Juanita fish’s own damage rules.
func receive_damage(packet: PortDamagePacket) -> void:
	if mode != 2:
		velocity = packet.direction * 0.5
		_retire()


## Remove this instance from active updates and release its presentation.
func _retire() -> void:
	mode = 2
	timer = 60
	_surface = false
	_body.collision_layer = 0


## Return the result of [code](_random.draw() / 32768.0 - 1.0) * 0.003[/code].
func _noise() -> float:
	return (_random.draw() / 32768.0 - 1.0) * 0.003
