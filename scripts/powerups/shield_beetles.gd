extends RefCounted
## The three attached 004BF52C beetles and independent 004C1479 effects.

const Beetle := preload("res://scripts/powerups/powerup_model.gd")
const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const Math := preload("res://scripts/combat/shot_math.gd")
const Scene := preload("res://generated/powerups/b_shield/b_shield.glb")
const DATA := "res://generated/powerups/b_shield/b_shield.json"
const SPIN := Vector3(0.1, 0.15, 0.2)

var _host: Node3D
var _orbit: Array[Beetle] = []
var _fallen: Array[Beetle] = []
var _clips: Array
var _rng := Math.new()
var _light := 0
var _age := 0.0
var _particles: Callable


## Connect the shield beetles to the scene host and the supplied particles.
func bind(host: Node3D, particles: Callable) -> void:
	_host = host
	_particles = particles


## Update light, velocity, and timer.
func absorb(pose: Transform3D, count: int) -> void:
	_light = 8
	for slot in count:
		var beetle := _spawn(pose, "DetachedBeetle")
		if beetle == null:
			return
		var sine := sin(_rng.draw() * 9.58738019107841e-05)
		beetle.velocity = Vector3(sine * 0.2, 0.35, sine * 0.25)
		beetle.timer = 90
		_fallen.append(beetle)


## Advance the shield beetles by the supplied simulation ticks.
func advance(pose: Transform3D, remaining: int, capacity: int, units: float, ticks: int) -> void:
	_age += units
	_light = maxi(0, _light - ticks)
	for index in range(_fallen.size() - 1, -1, -1):
		var beetle := _fallen[index]
		for step in mini(ticks, beetle.timer):
			beetle.global_position += beetle.velocity
			beetle.velocity.y -= 0.01
			beetle.global_basis *= Motion.rotation(SPIN)
			if _particles.is_valid():
				_particles.call(beetle.global_position)
		beetle.timer -= ticks
		if beetle.timer <= 0:
			beetle.queue_free()
			_fallen.remove_at(index)
			continue
		if beetle.timer < 10:
			beetle.fade(beetle.timer / 10.0)
		beetle.sample = _age * 0.30000001192092896
		beetle.pose_model()
	for slot in 3:
		var active := remaining > floori(slot * capacity / 3.0)
		if slot >= _orbit.size():
			if not active:
				break
			var beetle := _spawn(pose, "Beetle%d" % slot)
			if beetle == null:
				break
			_orbit.append(beetle)
		var beetle := _orbit[slot]
		beetle.visible = active
		if active:
			var rotation := Motion.rotation(Vector3(sin(_age * 0.13279999792575836) * 0.5,
				slot * TAU / 3.0 + _age * 0.1412000060081482, 0.0))
			var offset := rotation * (Vector3.BACK * 1.25)
			offset.y *= 0.75
			var along := pose.basis * offset
			beetle.global_transform = Transform3D(Motion.facing(along, Vector3.UP, pose.basis),
				pose.origin + along)
			beetle.sample = _age * 2.0
			beetle.pose_model()
			beetle.flash(mini(255, _light << 5) / 255.0)


## Spawn the shield beetles.
func _spawn(pose: Transform3D, label: String) -> Beetle:
	if _clips.is_empty():
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA))
		if not data is Dictionary:
			return null
		_clips = data.get("clips", [])
		if _clips.is_empty():
			return null
	var beetle := Beetle.new()
	beetle.name = label
	beetle.mount(_host, Scene, _clips, pose)
	return beetle
