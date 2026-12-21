extends Area3D
## Oddfelt's independently hittable, returning owned object.

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const RECEIVERS := 16
const QUERY_MASK := 1 | 2 | 8 | 64
## Named flight values used by the Oddfelt hat.
enum Flight { OUTBOUND, RETURNING, CAPTURE }

var _owner_body: Node3D
var _player: PortCampaignPlayer
var _visual: Node3D
var _goal := Vector3.ZERO
var _smooth := Vector3.ZERO
var _velocity := Vector3.ZERO
var _state := Flight.OUTBOUND
var _age := 0
var _delay := 20
var _clock := 0.0


## Connect the Oddfelt hat to the supplied body, the active player, and the supplied hand. Return
## false when its required bindings cannot be resolved.
func bind(body: Node3D, player: PortCampaignPlayer, hand: Transform3D) -> bool:
	var head := body.get_node_or_null("Hat") as Node3D
	if head == null or player == null:
		return false
	_owner_body = body
	_player = player
	top_level = true
	global_transform = hand * Transform3D(Motion.rotation(Vector3(0, -1, 2)), Vector3(0.6, 0.6, 0.4))
	_goal = _player.rescue_pose().origin
	_smooth = _goal
	_visual = head.duplicate() as Node3D
	_visual.top_level = false
	add_child(_visual)
	_visual.transform = Transform3D(Basis(Vector3.RIGHT, -1.5 * PI), Vector3.ZERO)
	_visual.show()
	var shape := BoxShape3D.new()
	shape.size = Vector3(1.5, 0.5, 1.5)
	var hitbox := CollisionShape3D.new()
	hitbox.shape = shape
	hitbox.position = Vector3(-0.25, 0.75, -0.25)
	add_child(hitbox)
	collision_mask = 0
	collision_layer = RECEIVERS
	set_meta(&"prototype_receiver", self)
	return true


## Run the Oddfelt hat update on the physics clock.
func _physics_process(delta: float) -> void:
	_clock += delta * 30.0
	var ticks := floori(_clock)
	_clock -= ticks
	for tick in ticks:
		_tick()


## Run one simulation update for the Oddfelt hat.
func _tick() -> void:
	if _state == Flight.CAPTURE:
		global_position = global_position.lerp(Vector3(_owner_body.call(&"hat_hand")), 0.25)
		return
	var previous := global_position
	var player_root := _player.rescue_pose().origin
	var distance := Motion.approximate_distance(player_root - previous)
	_smooth = _smooth.lerp(_goal, 0.1)
	var heading := _smooth - previous
	if heading.x * heading.x + heading.z * heading.z > 0.001:
		global_basis = Motion.facing(heading, Vector3.UP, global_basis)
	_velocity = _velocity * 0.9 + global_basis.z * 0.2
	var end := previous + _velocity
	var query := PhysicsRayQueryParameters3D.create(previous, end, QUERY_MASK)
	query.hit_back_faces = true
	var impact := get_world_3d().direct_space_state.intersect_ray(query)
	if not impact.is_empty():
		end += Vector3(impact.normal) * 2.0
		_state = Flight.RETURNING
	global_position = end
	if _state == Flight.OUTBOUND and distance < 2.0:
		var packet := PortDamagePacket.new()
		packet.source_actor = _owner_body
		packet.enemy_attack = true
		packet.amount = 10
		packet.category = 15
		packet.position = end
		packet.direction = global_basis.z
		_player.receive_damage(packet)
		_state = Flight.RETURNING
		_goal = _owner_body.global_position
	elif _state == Flight.OUTBOUND and _age > 60:
		_state = Flight.RETURNING
		_goal = _owner_body.global_position
	elif _state == Flight.RETURNING and impact.is_empty() and Motion.approximate_distance(_goal - end) < 8:
		if bool(_owner_body.call(&"start_hat_catch")):
			_state = Flight.CAPTURE
			collision_layer = 0
	if _delay == 0:
		if _state == Flight.OUTBOUND:
			_goal = player_root + Vector3.UP * 0.5
		elif _state == Flight.RETURNING:
			_goal = _owner_body.global_position + Vector3.UP * 2.0 - _owner_body.global_basis.x
		_delay = 10
	_delay -= 1
	_age += 1


## Apply an incoming damage packet using the Oddfelt hat’s own damage rules.
func receive_damage(_packet: PortDamagePacket) -> void:
	if _state == Flight.OUTBOUND:
		_state = Flight.RETURNING
