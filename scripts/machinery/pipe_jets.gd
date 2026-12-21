extends RefCounted
## Pipe-face impacts and placed jets share the same source-timed particle and damage cone.

const Particles := preload("res://scripts/machinery/scripted_particles.gd")
const PIPE := 0x7dd7
const PLACED_JET := 0x219b
const JET_LIFETIME := 300
const WORLD_MASK := 8

## Pipe contact record owned by the pipe jets.
class PipeContact extends Node:
	var source: PortPlacement
	var parent_actor: Node3D
	var impact: Callable
	var capacity: int
	var last_hit := 0
	var enabled: bool

	## Return whether a shot approaching with the supplied properties can target the current
	## receiver.
	func is_shot_target(_direction: Vector3, _category: int, surface_flags: int) -> bool:
		return enabled and capacity > 0 and bool(surface_flags & 0x4000)

	## Apply an incoming damage packet using the pipe jets’s own damage rules.
	func receive_damage(packet: PortDamagePacket) -> void:
		if is_shot_target(packet.direction, packet.category, packet.surface_flags) \
				and not packet.surface_normal.is_zero_approx():
			impact.call(self, packet.position, packet.surface_normal.normalized())


## Jet record owned by the pipe jets.
class Jet:
	var source: PortPlacement
	var parent_actor: Node3D
	var pipe: PipeContact
	var pose: Transform3D
	var direction: Vector3
	var flags: int
	var amount: int
	var age := 0
	var active := true
	var lift: float


var _host: Node3D
var _players: Callable
var _particles: Particles
var _pipes: Dictionary[StringName, PipeContact] = {}
var _placed: Dictionary[StringName, Jet] = {}
var _jets: Array[Jet] = []
var _clock := 0.0
var _tick := 0
var _replica_clock := 0.0
var _replica_draw: Array = []


## Connect the pipe jets to the scene host, the authored world, and the active player.
func bind(host: Node3D, world: PortAuthoredWorld, player: PortCampaignPlayer, particles: Particles,
		players := Callable()) -> void:
	_host = host
	_players = players if players.is_valid() else func() -> Array: return [player]
	_particles = particles
	var sections: Dictionary[int, Array] = {}
	for path in ["Collision/UnownedCollision", "Collision/PipeSurfaces"]:
		var container := host.get_node_or_null(path)
		if container == null:
			continue
		for body in container.get_children():
			if body is CollisionObject3D and body.collision_layer & WORLD_MASK:
				var index := String(body.name).get_slice("_", 2).to_int()
				var targets: Array = sections.get(index, [])
				targets.append(body)
				sections[index] = targets
	var capacity := Vector3i.ZERO
	for actor in world._placements.values():
		if actor.actor_type == PIPE:
			var owners: Array = sections.get(actor.parameters[0], [])
			if owners.is_empty():
				push_warning("No authored collision section for pipe %s." % actor.source_id)
				continue
			var pipe := PipeContact.new()
			pipe.source = actor
			pipe.parent_actor = world.placement_node(actor.parent_id)
			pipe.capacity = actor.parameters[2]
			pipe.enabled = not bool(actor.flags & 0x20)
			pipe.impact = _impact
			host.add_child(pipe)
			for body: CollisionObject3D in owners:
				body.set_meta(&"prototype_damage_owner", pipe)
			capacity += _capacity(actor.flags, pipe.capacity)
			_pipes[actor.source_id] = pipe
		elif actor.actor_type == PLACED_JET:
			var parent := world.placement_node(actor.parent_id)
			var jet := _make_jet(actor, parent, actor.global_transform, actor.parameters[0])
			jet.active = not bool(actor.flags & 8)
			_placed[actor.source_id] = jet
			capacity += _capacity(actor.flags, 1)
			_jets.append(jet)
	if not _pipes.is_empty() or not _placed.is_empty():
		_particles.add_jet_batches(host, capacity.x, capacity.y, capacity.z)
		world.bind_recipient(receive)


## Return the capacity for the supplied arguments.
func _capacity(flags: int, count: int) -> Vector3i:
	return Vector3i(int(bool(flags & 1)), int(bool(flags & 2)), int(bool(flags & 4))) * count


## Make jet. Update source, parent actor, and flags.
func _make_jet(source: PortPlacement, parent: Node3D, pose: Transform3D, amount: int) -> Jet:
	var jet := Jet.new()
	jet.source = source
	jet.parent_actor = parent
	jet.flags = source.flags & 7
	jet.amount = amount
	jet.lift = 0.025 if jet.flags & 4 else (0.01 if jet.flags & 1 else 0.003)
	var direction := (pose.basis.z * 10.0 + Vector3.UP * (0.5 * jet.lift * 625.0)).normalized()
	var relative := parent.global_transform.affine_inverse() if parent != null else Transform3D.IDENTITY
	jet.pose = relative * pose
	jet.direction = relative.basis * direction
	return jet


## Update last hit, capacity, and pipe.
func _impact(pipe: PipeContact, position: Vector3, normal: Vector3) -> void:
	if pipe.last_hit + 5 >= _tick:
		return
	pipe.last_hit = _tick
	pipe.capacity -= 1
	var jet := _make_jet(pipe.source, pipe.parent_actor, Transform3D(_frame(normal), position), pipe.source.parameters[3])
	jet.pipe = pipe
	_jets.append(jet)


## Return the frame for the supplied arguments.
func _frame(forward: Vector3) -> Basis:
	var reference := Vector3.RIGHT if absf(forward.y) > maxf(absf(forward.x), absf(forward.z)) else Vector3.UP
	var right := reference.cross(forward).cross(forward).normalized()
	return Basis(right, forward.cross(right), forward)


## Route an incoming message to the pipe jets. Return whether this receiver handled it.
func receive(id: StringName, message: int, _argument: int) -> bool:
	var pipe := _pipes.get(id) as PipeContact
	if pipe != null:
		match message:
			17: pipe.enabled = true
			18: pipe.enabled = false
			11: pipe.capacity += 1
		return true
	var jet := _placed.get(id) as Jet
	if jet == null:
		return false
	match message:
		6: jet.active = true
		7: jet.active = false
		3:
			_jets.erase(jet)
			_placed.erase(id)
	return true


## Advance the pipe jets for the supplied frame interval. Advance jet.
func advance(delta: float) -> void:
	if _pipes.is_empty() and _placed.is_empty():
		return
	_clock += delta * 30.0
	var ticks := int(_clock)
	_clock -= ticks
	var players: Array = _players.call()
	for tick in ticks:
		_tick += 1
		if _jets.is_empty():
			continue
		var enemies := _host.get_tree().get_nodes_in_group(&"prototype_enemy")
		for index in range(_jets.size() - 1, -1, -1):
			var jet := _jets[index]
			if not jet.active:
				continue
			_advance_jet(jet, players, enemies)
			if jet.pipe != null and jet.age >= JET_LIFETIME:
				jet.pipe.capacity += 1
				_jets.remove_at(index)
			jet.age += 1


## Advance the jet.
func _advance_jet(jet: Jet, players: Array, enemies: Array[Node]) -> void:
	var parent_pose := jet.parent_actor.global_transform if is_instance_valid(jet.parent_actor) else Transform3D.IDENTITY
	var pose := parent_pose * jet.pose
	_particles.emit_jet(pose, jet.flags, jet.lift)
	var direction := (parent_pose.basis * jet.direction).normalized()
	var inverse := Transform3D(_frame(direction), pose.origin).inverse()
	var damage := Vector2i(jet.amount, 17 if jet.flags & 2 else 10)
	if jet.flags & 2 and _tick % 100 == 0:
		damage = Vector2i(1, 0)
	for player: PortCampaignPlayer in players:
		if is_instance_valid(player) and player.health > 0 and player.authored_damage_bounds.size() == 6:
			_apply_cone(player, player.rescue_pose(), player.authored_damage_bounds, inverse, pose, direction, damage)
	for enemy: Node in enemies:
		if enemy is PortOrdinaryBear and enemy.health > 0 and _host.is_ancestor_of(enemy):
			_apply_cone(enemy, enemy.global_transform, PackedFloat32Array(enemy.profile["bounds"]),
				inverse, pose, direction, damage)


## Capture the transient presentation state for restoration or replication.
func presentation_state() -> Array:
	var result: Array = []
	for jet in _jets:
		if not jet.active:
			continue
		var pose := jet.parent_actor.global_transform * jet.pose if is_instance_valid(jet.parent_actor) else jet.pose
		result.append([pose, jet.flags, jet.lift])
	return result


## Apply presentation state received from the owning simulation.
func set_replica_presentation(rows: Array) -> void:
	_replica_draw.clear()
	for row in rows:
		if row is Array and row.size() == 3 and row[0] is Transform3D and row[0].is_finite() \
				and row[1] is int and row[1] in range(1, 8) and row[2] is float and is_finite(row[2]):
			_replica_draw.append(row)


## Advance the replica.
func advance_replica(delta: float) -> void:
	_replica_clock += delta * 30.0
	var ticks := int(_replica_clock)
	_replica_clock -= ticks
	for tick in ticks:
		for row in _replica_draw:
			_particles.emit_jet(row[0], row[1], row[2])


## Apply the cone. Update hit back faces, receiver, and amount.
func _apply_cone(receiver: Node, target: Transform3D, bounds: PackedFloat32Array,
		inverse: Transform3D, source_pose: Transform3D, direction: Vector3, damage: Vector2i) -> void:
	var local := inverse * target.origin
	if local.z < 0.0 or local.z > 12.0:
		return
	var lower := Vector3(bounds[0], bounds[2], bounds[4])
	var upper := Vector3(bounds[1], bounds[3], bounds[5])
	var radius := lower.abs().max(upper.abs()).length()
	if maxf(0.0, Vector2(local.x, local.y).length() - radius) * 4.0 > local.z:
		return
	var origin := source_pose.origin
	var center := target * ((lower + upper) * 0.5)
	var query := PhysicsRayQueryParameters3D.create(origin + source_pose.basis.z * 0.025, center, WORLD_MASK)
	query.hit_back_faces = true
	if not _host.get_world_3d().direct_space_state.intersect_ray(query).is_empty():
		return
	var packet := PortDamagePacket.new()
	packet.receiver = receiver
	packet.amount = damage.x
	packet.category = damage.y
	packet.position = origin
	packet.direction = direction
	packet.deliver()
