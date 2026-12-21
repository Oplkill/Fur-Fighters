extends Node3D
## A391 spawn, impact deadline, fragmentation and result callback.

const Rock := preload("res://scripts/meer/asteroid.gd")
const Pose := preload("res://scripts/cinematics/cinematic_motion.gd")
const WORLD_MASK := 1 | 2 | 8 | 64

## Asteroid models scene instantiated by the owning node.
@export var asteroid_models: Array[PackedScene]

var active := false
var remaining := 0
var outstanding := 0
var next_spawn := -1
var settle_at := -1
var rocks: Dictionary[int, Rock] = {}
var _source: PortPlacement
var _width := 0.0
var _height := 0.0
var _field: Transform3D
var _inverse: Transform3D
var _random_seed := 1
var _large_seed := 0
var _timeline := 0
var _next_id := 0
var _send: Callable
var _player: PortCampaignPlayer


## Connect the asteroids to the source record, the active player, and the supplied send. Return false
## when its required bindings cannot be resolved.
func bind(source: PortPlacement, player: PortCampaignPlayer, send: Callable) -> bool:
	if source == null or source.actor_type != 0xa391 or source.flags != 5 or asteroid_models.size() != 2:
		return false
	_source = source
	_player = player
	_send = send
	_width = source.parameters[3] / 128.0
	_height = source.parameters[2] / 128.0
	_field = source.global_transform.translated_local(Vector3(-_width * 0.5, 0.0, 0.0))
	_inverse = _field.affine_inverse()
	return true


## Route an incoming message to the asteroids.
func receive(message: int) -> void:
	if message == 6 and not active:
		remaining = _source.parameters[1]
		outstanding = 0
		next_spawn = 1
		settle_at = -1
		active = true
	elif message == 7 and active:
		_finish(7)


## Advance the asteroids by the supplied simulation ticks.
func advance(ticks: int) -> void:
	for tick in ticks:
		_timeline += 1
		if active:
			_tick()


## Run one simulation update for the asteroids.
func _tick() -> void:
	remaining -= 1
	_check_settle()
	if settle_at >= 0 and _timeline >= settle_at:
		_finish(6)
		return
	var previous := rocks.keys()
	if next_spawn == 0:
		if remaining > 0 and outstanding < _source.parameters[0]:
			_spawn()
		next_spawn = 10 + _random() % 50
	next_spawn -= 1
	for id: int in previous:
		var rock := rocks.get(id) as Rock
		if rock == null:
			continue
		var collision := _overlapping(rock)
		if collision >= 0:
			_hit(id)
			_hit(collision)
			continue
		rock.global_transform = rock.global_transform * Transform3D(Pose.rotation(rock.spin), Vector3.ZERO)
		rock.global_position += rock.velocity
		rock.age += 1
		rock.update_fade()
		var age := rock.lifetime
		rock.lifetime -= 1
		if age == 0:
			_finish(7)
			return


## Return the overlapping for the supplied arguments.
func _overlapping(rock: Rock) -> int:
	for body: Rock in rocks.values():
		if body == rock:
			continue
		var delta := rock.global_position - body.global_position
		var distance := rock.radius() + body.radius()
		if absf(delta.y) < distance and Vector2(delta.x, delta.z).length_squared() < distance * distance:
			return body.index
	return -1


## Spawn the asteroids.
func _spawn() -> void:
	var horizontal := _width * (_random_byte() - 0.5)
	var vertical := _height * _random_byte()
	var speed := (3000 + _random() % 4000) * 0.00005
	_large_seed = (_large_seed * 0x41c64e6d + 0x3039) & 0xffff
	var large := _large_seed / 65536.0 < 0.3
	var origin := _field * Vector3(horizontal, vertical, 0.0)
	var goal := _field * Vector3(horizontal, vertical, 150.0)
	_launch(origin, goal, speed, large, false, _spin())
	outstanding += 1


## Update hit back faces, index, and next ID.
func _launch(origin: Vector3, goal: Vector3, speed: float,
		large: bool, fragment: bool, spin: Vector3) -> void:
	var query := PhysicsRayQueryParameters3D.create(origin, goal, WORLD_MASK, [_player.get_rid()])
	query.hit_back_faces = true
	var collision := get_world_3d().direct_space_state.intersect_ray(query)
	var wall := not collision.is_empty()
	if wall:
		goal = collision["position"]
	var rock := Rock.new()
	rock.index = _next_id
	_next_id += 1
	rock.large = large
	rock.fragment = fragment
	rock.spin = spin
	rock.speed = speed
	rock.velocity = (goal - origin).normalized() * speed
	var approach := rock.velocity.dot(_field.basis.z)
	if approach > 0.0:
		var distance := (_inverse * goal).z - (_inverse * origin).z
		rock.lifetime = int(distance / approach)
		if wall:
			rock.lifetime -= int(rock.radius() / approach)
			if rock.lifetime < 0:
				rock.lifetime = 1
	add_child(rock)
	rock.global_position = origin + rock.velocity if fragment else origin
	rock.on_hit = _hit
	var shot_layer := _player.combat.receiver_collision_mask if _player.combat != null else 16
	rock.configure(asteroid_models[int(large)], shot_layer)
	rocks[rock.index] = rock


## Update collision layer and Z.
func _hit(id: int) -> void:
	var rock := rocks.get(id) as Rock
	if not active or rock == null:
		return
	rocks.erase(id)
	rock.collision_layer = 0
	rock.hide()
	rock.queue_free()
	outstanding += 2 if rock.large else -1
	next_spawn = 10 + _random() % 50
	remaining -= 1
	_check_settle()
	if not rock.large:
		return
	var origin := rock.global_position
	for i in 3:
		var spin := _spin()
		var offset := Vector3(1.5, 1.5 if i == 0 else -1.5, -1.5 if i == 1 else 1.5)
		if i == 0:
			offset.z -= 1.5 / 256.0
		var x := _width * (_random_byte() - 0.5) if i == 0 else _width * 0.5 * _random_byte() * (1 if i == 1 else -1)
		var y := _height * 0.5 * (_random_byte() + (1.0 if i == 0 else 0.0))
		var speed := minf(rock.speed, (1000 + _random() % 1800) * 0.0001)
		_launch(origin + offset, _field * Vector3(x, y, 150.0), speed, false, true, spin)


## Check settle.
func _check_settle() -> void:
	if remaining < 0 and outstanding == 0 and settle_at < 0:
		settle_at = _timeline + 90


## Finish the asteroids.
func _finish(message: int) -> void:
	active = false
	for rock: Rock in rocks.values():
		rock.collision_layer = 0
		rock.hide()
		rock.queue_free()
	rocks.clear()
	_send.call(_source.parent_id, message, 0)


## Return whether the active challenge can accept a debug completion request.
func can_debug_win() -> bool:
	return active and settle_at < 0


## Request challenge completion through the debug action when the challenge can accept it.
func debug_win() -> void:
	if can_debug_win():
		_finish(6)


## Advance the controller’s random sequence and return the resulting sample.
func _random() -> int:
	_random_seed = (_random_seed * 214013 + 2531011) & 0xffffffff
	return (_random_seed >> 16) & 32767


## Return the result of [code](_random() & 255) / 256.0[/code].
func _random_byte() -> float:
	return (_random() & 255) / 256.0


## Return the spin from the current state.
func _spin() -> Vector3:
	var axes := Vector3.ZERO
	for axis in 3:
		axes[axis] = ((_random() % 150) - (_random() % 150)) * 0.001
	return axes
