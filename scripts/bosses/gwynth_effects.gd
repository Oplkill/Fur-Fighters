extends Node3D
## E6CA breath sprites, 100-tick ballistic effects and source sound events.

const Math := preload("res://scripts/combat/shot_math.gd")
const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")

## Flame record owned by the Gwynth effects.
class Flame:
	var visual: MeshInstance3D
	var material: StandardMaterial3D
	var position: Vector3
	var velocity: Vector3
	var life := 0
	var age := 0
	var spin := 0.0
	var angle := 0.0
	var growth := 0.0
	var damage := false

## Fireball record owned by the Gwynth effects.
class Fireball:
	var visual: Node3D
	var origin: Vector3
	var velocity: Vector3
	var spin: Vector3
	var target: Vector3
	var age := 0

var _player: PortCampaignPlayer
var _boss: Node3D
var _projectile: PackedScene
var _sprite: Texture2D
var _gravity := 0.0
var _sounds: Dictionary
var _ranges: Array
var _random: Math
var _particles: Math
var _flames: Array[Flame] = []
var _fireballs: Array[Fireball] = []
var _audible := false
var _impact: Callable


## Connect the Gwynth effects to the supplied data, the supplied folder, and the active player.
func configure(data: Dictionary, folder: String, player: PortCampaignPlayer, boss: Node3D,
		random: Math, particles: Math, impact: Callable) -> bool:
	_player = player
	_boss = boss
	_impact = impact
	_random = random
	_particles = particles
	_projectile = load(data["fireball_model"]) as PackedScene
	_sprite = load(folder + str(data["flame_texture"])) as Texture2D
	_gravity = data["fireball_gravity"]
	_sounds = data["sounds"]
	_ranges = data["sound_ranges"]
	_audible = DisplayServer.get_name() != "headless"
	return _projectile != null and _sprite != null and _ranges.size() == 4


## Perform the breath step for the Gwynth effects.
func breath(mouth: Transform3D, double_mouth: bool) -> void:
	var impulse := Vector3(_signed(), _signed(), _signed()) * 0.28
	impulse += mouth.basis.z * (0.9 + 0.6 * _unit())
	var red := 200 + _random.draw() % 55
	var point := Vector3(1.5, -4, 5) if double_mouth else Vector3.ZERO
	_make_flame(mouth * point, impulse, red, true)
	if double_mouth:
		_make_flame(mouth * Vector3(-1.5, -4, 5), impulse, red, false)


## Make flame. Update position, damage, and velocity.
func _make_flame(at: Vector3, impulse: Vector3, red: int, damage: bool) -> void:
	var flame := Flame.new()
	flame.position = at + Vector3(_unit(), _unit(), _unit()) - Vector3.ONE * 0.5
	flame.damage = damage
	flame.velocity = impulse.normalized() * (2.0 + _unit()) if damage else impulse
	flame.life = 20 + _random.draw() % (30 if damage else 20)
	flame.angle = float(_random.draw() & 255)
	flame.spin = _signed() * 0.1
	flame.growth = 3.0 if damage else (_unit() + 1.0) * 4.0 * 0.95
	_flames.append(flame)
	if not _audible:
		return
	flame.material = StandardMaterial3D.new()
	flame.material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flame.material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	flame.material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	flame.material.cull_mode = BaseMaterial3D.CULL_DISABLED
	flame.material.albedo_texture = _sprite
	flame.material.albedo_color = Color8(red, 200, 0)
	var sprite_quad := QuadMesh.new()
	sprite_quad.size = Vector2(2, 2)
	flame.visual = MeshInstance3D.new()
	flame.visual.mesh = sprite_quad
	flame.visual.material_override = flame.material
	add_child(flame.visual)
	_draw_flame(flame)


## Update origin, target, and Y.
func fireball(mouth: Transform3D, target: Vector3) -> void:
	var shot := Fireball.new()
	shot.origin = mouth.origin
	shot.target = target
	var travel := target - shot.origin
	travel.y -= 0.5 * _gravity * 100.0 * 100.0
	shot.velocity = travel * 0.01
	shot.spin = Vector3(_unit(), _unit(), _unit()) - Vector3.ONE * 0.5
	_fireballs.append(shot)
	if _audible:
		shot.visual = _projectile.instantiate() as Node3D
		add_child(shot.visual)
		shot.visual.global_position = shot.origin
		shot.visual.scale = Vector3.ONE * 2.0


## Run one simulation update for the Gwynth effects.
func tick() -> void:
	for i in range(_flames.size() - 1, -1, -1):
		var flame := _flames[i]
		flame.age += 1
		flame.velocity.y += -0.05 if flame.damage else 0.005
		flame.position += flame.velocity
		flame.angle += flame.spin
		if flame.damage and flame.age % 5 == 0 and _player.health > 0:
			var aim := _player.global_position + Vector3.UP * 0.5 - flame.position
			if aim.length() < 4.0 + 3.0 * flame.age / flame.life:
				hurt_player(1, flame.position, aim.normalized())
		if flame.age >= flame.life:
			if flame.visual != null:
				flame.visual.queue_free()
			_flames.remove_at(i)
		elif flame.visual != null:
			_draw_flame(flame)
	for i in range(_fireballs.size() - 1, -1, -1):
		var shot := _fireballs[i]
		shot.age += 1
		if shot.age == 100:
			sound(&"impact", shot.target, false)
			_impact.call(38)
			if shot.visual != null:
				shot.visual.queue_free()
			_fireballs.remove_at(i)
		elif shot.visual != null:
			var at := shot.origin + shot.velocity * shot.age + Vector3.UP * (0.5 * _gravity * shot.age * shot.age)
			shot.visual.global_transform = Transform3D(Motion.rotation(shot.spin * shot.age).scaled(Vector3.ONE * 2.0), at)


## Draw the flame. Update global transform and a.
func _draw_flame(flame: Flame) -> void:
	var camera := _player.view
	var to_camera := camera.global_position - flame.position
	var facing := Motion.facing(to_camera, Vector3.UP, camera.global_basis)
	var rotated := facing * Basis(Vector3.BACK, flame.angle)
	var progress := float(flame.age) / flame.life
	var size := (3.0 if flame.damage else 0.4) + flame.growth * progress
	flame.visual.global_transform = Transform3D(rotated.scaled(Vector3.ONE * size), flame.position)
	flame.material.albedo_color.a = 1.0 - progress


## Update source actor, enemy attack, and receiver.
func hurt_player(amount: int, at: Vector3, direction: Vector3) -> void:
	var packet := PortDamagePacket.new()
	packet.source_actor = _boss
	packet.enemy_attack = true
	packet.receiver = _player
	packet.amount = amount
	packet.category = 10
	packet.direction = direction
	packet.position = at
	packet.deliver()


## Play or forward an effect sound through the scene’s audio path.
func sound(cue: StringName, at: Vector3, final_defeat: bool) -> void:
	_play(str(_sounds.get(String(cue), "")), at, 2 if final_defeat else 0)


## Perform the cue index step for the Gwynth effects.
func cue_index(sample: int, at: Vector3) -> void:
	_play("res://generated/audio/samples/newyk_bs/sample_%04d.wav" % sample, at, 0)


## Start the requested animation clip using this actor’s playback rate.
func _play(asset: String, at: Vector3, index: int) -> void:
	if not _audible or _player.view.global_position.distance_to(at) >= 500.0:
		return
	if not ResourceLoader.exists(asset, "AudioStreamWAV"):
		return
	var player := AudioStreamPlayer3D.new()
	player.stream = load(asset) as AudioStreamWAV
	player.unit_size = _ranges[index]
	player.max_distance = _ranges[index + 1]
	add_child(player)
	player.global_position = at
	player.finished.connect(player.queue_free)
	player.play()


## Return the result of [code]_particles.draw() / 65536.0[/code].
func _unit() -> float:
	return _particles.draw() / 65536.0


## Delegate the request to [code]_unit()[/code] and return its result.
func _signed() -> float:
	return _unit() * 2.0 - 1.0
