extends RigidBody3D
## 837B motion uses the source radius, impulse and restitution with Godot sphere contacts.

const TICKS_PER_SECOND := 30.0

## Notifies listeners of the ball contact sound event.
signal ball_contact_sound(selector: int, position: Vector3)

## Stable ID of the placement that controls this node.
@export var placement_id: StringName

var _source: PortPlacement
var _initial_position: Vector3
var _contact_sound := -1
var _contact_wait := 0.0
var _reset_requested := false
var _rolling_factor := 0.99
var _water_depth: Callable


## Connect the source ball to the source actor and the supplied water. Return false when its required
## bindings cannot be resolved.
func bind(actor: PortPlacement, water := Callable()) -> bool:
	if actor == null or actor.actor_type != 0x837b or actor.parameters[1] <= 0:
		return false
	_source = actor
	_water_depth = water
	global_transform = actor.global_transform.orthonormalized()
	_initial_position = global_position
	var collision := $Sphere as CollisionShape3D
	collision.shape = SphereShape3D.new()
	(collision.shape as SphereShape3D).radius = actor.parameters[1] / 128.0
	physics_material_override = PhysicsMaterial.new()
	var flags := _source.flags
	physics_material_override.bounce = 0.8 if flags & 0x80 else (0.4 if flags & 0x40 else 0.6)
	physics_material_override.friction = 0.1
	_rolling_factor = 0.9 if flags & 0x20 else (0.9990000128746033 if flags & 0x10 else 0.9900000095367432)
	can_sleep = not bool(flags & 8)
	body_entered.connect(_contact)
	return true


## Fit the Village's football and cue ball to their authored diameters.
## Keep the mesh proportions and the rigid body's orthonormal transform intact.
func fit_model_to_sphere() -> void:
	var model := $Model as Node3D
	var sphere := $Sphere.shape as SphereShape3D
	var bounds := AABB()
	var to_body := global_transform.affine_inverse()
	for part: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		var box := to_body * part.global_transform * part.get_aabb()
		bounds = bounds.merge(box) if bounds.has_surface() else box
	var diameter := bounds.get_longest_axis_size()
	if diameter > 0.0:
		model.scale *= 2.0 * sphere.radius / diameter


## Route an incoming message to the source ball.
func receive(message: int, argument: int) -> void:
	if message == 6:
		_reset_requested = true
		sleeping = false
	elif message == 39:
		_contact_sound = ((argument + 128) & 255) - 128


## Apply an incoming damage packet using the source ball’s own damage rules.
func receive_damage(packet: PortDamagePacket) -> void:
	if _source == null or _source.flags & 2:
		return
	var velocity_change := packet.direction * (0.2 if packet.category == 1 else 1.0)
	apply_central_impulse(velocity_change * TICKS_PER_SECOND * mass)


## Return whether the source ball accepts player push.
func accepts_player_push() -> bool:
	return not freeze


## Handle contact with the player using the source ball’s own contact rules.
func receive_contact(_point: Vector3, _normal: Vector3, impulse: Vector3) -> void:
	if not impulse.is_zero_approx():
		apply_central_impulse(impulse * TICKS_PER_SECOND * mass)


## Update the rigid body inside the physics integration step.
func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if _source == null:
		return
	if _reset_requested:
		var pose := state.transform
		pose.origin = _initial_position
		state.transform = pose
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		_reset_requested = false
	_contact_wait = maxf(0.0, _contact_wait - state.step * TICKS_PER_SECOND)
	if _water_depth.is_valid() and float(_water_depth.call(state.transform.origin)) >= -0.3:
		var damping := pow(0.94, state.step * TICKS_PER_SECOND)
		state.linear_velocity = state.linear_velocity * Vector3(damping, 0, damping) + Vector3.UP * (0.1 * TICKS_PER_SECOND)
		state.angular_velocity *= damping
	else:
		state.linear_velocity += Vector3.DOWN * (0.06 * TICKS_PER_SECOND * TICKS_PER_SECOND * state.step)
	var factor := pow(_rolling_factor, state.step * TICKS_PER_SECOND)
	for index in state.get_contact_count():
		var normal := state.get_contact_local_normal(index)
		if normal.y > 0.6:
			var normal_speed := normal * state.linear_velocity.dot(normal)
			state.linear_velocity = normal_speed + (state.linear_velocity - normal_speed) * factor
			break


## Update contact wait, source actor, and amount.
func _contact(body: Node) -> void:
	if body.get_script() == get_script() and _contact_sound != -1:
		if _contact_wait == 0.0:
			ball_contact_sound.emit(_contact_sound, global_position)
		_contact_wait = 30.0
	elif body is PortCampaignPlayer and _source.flags & 1:
		var packet := PortDamagePacket.new()
		packet.source_actor = self
		packet.amount = 16
		packet.category = 9
		packet.position = body.global_position
		packet.direction = (body.global_position - global_position).normalized()
		body.receive_damage(packet)
