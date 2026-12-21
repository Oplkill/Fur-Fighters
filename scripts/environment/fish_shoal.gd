extends Node3D
## D09C source populations update once after the authored shoal's visual proxy is seen.

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const NEIGHBOR_RADIUS := 2.5
const SEPARATION_RADIUS := 1.4
const EDGE_MARGIN := 0.5
## Clearance for a large fish mesh at any turn angle.
const TANK_CLEARANCE := 0.95

## Fish record owned by the fish shoal.
class Fish:
	var position := Vector3.ZERO
	var velocity := Vector3.BACK
	var size_index := 0
	var cap := 0.1

## Draw part record owned by the fish shoal.
class DrawPart:
	var mesh: MultiMesh
	var local_pose: Transform3D
	var members: PackedInt32Array

## Requests bubble from the owning scene.
signal bubble_requested(point: Vector3)

## Stable placement ID used to bind authored messages and saved progress.
@export var source_id: StringName
## Species scene instantiated by the owning node.
@export var species: Array[PackedScene]
## Optional aquarium water surface that limits this shoal's horizontal swim area.
@export_node_path("Node3D") var enclosure: NodePath
## Inner glass bounds when a water actor gives the wrong enclosure or is absent.
@export var aquarium_bounds := AABB()
## Enable the aquarium bounds local behavior.
@export var aquarium_bounds_local := false
## Swim floor used by the fish shoal.
@export var swim_floor := -INF
## Swim ceiling used by the fish shoal.
@export var swim_ceiling := INF

var _source: PortPlacement
var _player_roots: Callable
var _world_pose := Transform3D.IDENTITY
var _inverse := Transform3D.IDENTITY
var _low := Vector3.ZERO
var _high := Vector3.ZERO
var _ordinary := true
var _tank_pose := Transform3D.IDENTITY
var _tank_inverse := Transform3D.IDENTITY
var _tank := AABB()
var _fish: Array[Fish] = []
var _draw_parts: Array[DrawPart] = []
var _visibility: VisibleOnScreenNotifier3D
var _pending_units := 0.0
var _random: Dictionary[StringName, int]


## Connect the fish shoal to the source actor, the supplied roots, and the supplied random. Return
## false when its required bindings cannot be resolved.
func bind(actor: PortPlacement, roots: Callable, random: Dictionary[StringName, int]) -> bool:
	if actor == null or actor.actor_type != 0xd09c or actor.parameters.size() != 4 			or actor.parameters[0] < 0 or species.size() != 3 or not roots.is_valid():
		return false
	_source = actor
	_player_roots = roots
	_random = random
	_ordinary = not bool(actor.flags & 32)
	_world_pose = actor.global_transform
	_inverse = _world_pose.affine_inverse()
	global_transform = _world_pose
	var p := actor.parameters
	_low = Vector3(-p[1] / 128.0 + 0.5, -0.5, 0.5)
	_high = Vector3(p[2] / 128.0 - 0.5, 0.5, p[3] / 128.0 - 0.5)
	if not enclosure.is_empty():
		var water := get_node_or_null(enclosure) as PortWaterArea
		if water == null:
			return false
		_limit_to_enclosure(water.global_transform, AABB(Vector3.ZERO,
			Vector3(water.footprint.x, 0.0, water.footprint.y)))
	elif aquarium_bounds.has_volume():
		_limit_to_enclosure(_world_pose if aquarium_bounds_local else Transform3D.IDENTITY, aquarium_bounds)
	var min_y := swim_floor
	if aquarium_bounds.has_volume():
		min_y = maxf(min_y, (_tank_pose * aquarium_bounds.position).y + TANK_CLEARANCE)
	var lift := maxf(0.0, min_y - (_world_pose * _low).y)
	_low.y += lift
	_high.y = minf(_high.y + lift, swim_ceiling - _world_pose.origin.y)
	if _low.x >= _high.x or _low.z >= _high.z:
		return false
	var large := int(bool(actor.flags & 1)) + 2 * int(bool(actor.flags & 2)) if _ordinary else 0
	var medium := int(bool(actor.flags & 4)) + 2 * int(bool(actor.flags & 8)) + 4 * int(bool(actor.flags & 16)) if _ordinary else 0
	var counts := [p[0], medium, large]
	for group in [2, 1, 0]:
		var members := PackedInt32Array()
		for i in counts[group]:
			var fish := Fish.new()
			fish.size_index = group
			fish.cap = [0.1, 0.085, 0.06][group]
			fish.position = _world_pose.origin + Vector3(_spawn_offset(16.0), _spawn_offset(256.0), _spawn_offset(16.0))
			# The first rendered frame must obey the same bounds as later updates.
			_keep_inside(fish)
			members.append(_fish.size())
			_fish.append(fish)
		if not members.is_empty() and not _create_species(group, members):
			return false
	_visibility = VisibleOnScreenNotifier3D.new()
	_visibility.name = "SourceViewBounds"
	_visibility.aabb = AABB(_low, _high - _low)
	add_child(_visibility)
	_publish()
	return true


## Limit to enclosure. Update tank pose, tank inverse, and tank.
func _limit_to_enclosure(pose: Transform3D, footprint: AABB) -> void:
	_tank_pose = pose
	_tank_inverse = pose.affine_inverse()
	var margin := Vector3(TANK_CLEARANCE, 0.0, TANK_CLEARANCE)
	_tank = AABB(footprint.position + margin, footprint.size - margin * 2.0)
	var bounds := (_inverse * pose) * _tank
	_low.x = maxf(_low.x, bounds.position.x)
	_low.z = maxf(_low.z, bounds.position.z)
	_high.x = minf(_high.x, bounds.end.x)
	_high.z = minf(_high.z, bounds.end.z)


## Create species. Return [code]false[/code] when there is no image.
func _create_species(group: int, members: PackedInt32Array) -> bool:
	if species[group] == null:
		return false
	var image := species[group].instantiate() as Node3D
	if image == null:
		return false
	var before := _draw_parts.size()
	_add_meshes(image, Transform3D.IDENTITY, members)
	image.free()
	return _draw_parts.size() > before


## Add meshes. Update local pose, members, and mesh.
func _add_meshes(node: Node, parent_pose: Transform3D, members: PackedInt32Array) -> void:
	var pose: Transform3D = parent_pose * (node.transform if node is Node3D else Transform3D.IDENTITY)
	if node is MeshInstance3D and node.mesh != null:
		var part := DrawPart.new()
		part.local_pose = pose
		part.members = members
		part.mesh = MultiMesh.new()
		part.mesh.transform_format = MultiMesh.TRANSFORM_3D
		part.mesh.mesh = node.mesh
		part.mesh.instance_count = members.size()
		var draws := MultiMeshInstance3D.new()
		draws.multimesh = part.mesh
		draws.material_override = node.material_override
		add_child(draws)
		_draw_parts.append(part)
	for child in node.get_children():
		_add_meshes(child, pose, members)


## Update the fish shoal once per rendered frame.
func _process(delta: float) -> void:
	if _visibility != null and _visibility.is_on_screen():
		arm_visible_update(delta * 30.0)


## Perform the arm visible update step for the fish shoal.
func arm_visible_update(units: float) -> void:
	_pending_units = units


## Run the fish shoal update on the physics clock.
func _physics_process(_delta: float) -> void:
	if _pending_units <= 0.0 or _fish.is_empty():
		return
	var units := _pending_units
	_pending_units = 0.0
	var targets: Array = _player_roots.call()
	for fish: Fish in _fish:
		_step_fish(fish, targets, units)
	if _next_spawn_random() % 10 == 0:
		bubble_requested.emit(_fish[_next_spawn_random() % _fish.size()].position)
	_publish()


## Step fish. Update velocity and position.
func _step_fish(fish: Fish, targets: Array, units: float) -> void:
	var requested := Vector3(_noise(), _noise(), _noise())
	if fish.size_index == 2:
		requested += _larger_fish_intent(fish)
	else:
		requested += _schoolmates_intent(fish)
	requested += _avoid_larger(fish)
	requested += _player_response(fish, targets)
	var predicted := _inverse * fish.position + _inverse.basis * fish.velocity
	requested += _world_pose.basis * _wall_intent(predicted) * 0.02
	fish.velocity += _limited_approximate(requested, units * 0.02)
	var speed := Motion.approximate_distance(fish.velocity)
	if speed > 0.000001:
		fish.velocity *= clampf(speed, fish.cap * 0.5, fish.cap) / speed
	fish.position += fish.velocity * units
	_keep_inside(fish)


## Return the schoolmates intent for the supplied arguments.
func _schoolmates_intent(fish: Fish) -> Vector3:
	var force := Vector3.ZERO
	var center := Vector3.ZERO
	var velocity_sum := Vector3.ZERO
	var neighbors := 0
	var alignment_weight := 0.0
	for other: Fish in _fish:
		if other == fish or other.size_index != fish.size_index:
			continue
		var offset := fish.position - other.position
		var distance := offset.length()
		if distance >= NEIGHBOR_RADIUS:
			continue
		var heading := offset / distance if distance > 0.000001 else Vector3.ZERO
		if distance < SEPARATION_RADIUS:
			force += heading * 0.3 * (1.0 - distance / SEPARATION_RADIUS)
		center += other.position
		neighbors += 1
		velocity_sum += other.velocity.normalized()
		alignment_weight += 1.0 - distance / NEIGHBOR_RADIUS
	if neighbors > 0:
		force -= (fish.position - center / neighbors).normalized() * 0.001
	if alignment_weight > 0.0:
		force -= _normal_approximate(fish.velocity - velocity_sum / alignment_weight) * 0.02
	return force


## Return the larger fish intent for the supplied arguments.
func _larger_fish_intent(fish: Fish) -> Vector3:
	var nearest := 7.0
	var goal := Vector3.ZERO
	var same_size_separation := Vector3.ZERO
	for other: Fish in _fish:
		if other == fish:
			continue
		if other.size_index < fish.size_index:
			var toward := other.position - fish.position
			var distance := Motion.approximate_distance(toward)
			if distance < nearest:
				nearest = distance
				goal = _normal_approximate(toward)
		else:
			var away := fish.position - other.position
			if away.length() < SEPARATION_RADIUS:
				same_size_separation += away.normalized() * 0.3
	return same_size_separation + goal * 0.02


## Return the avoid larger for the supplied arguments.
func _avoid_larger(fish: Fish) -> Vector3:
	var center := Vector3.ZERO
	var neighbors := 0
	var response_range := 6.0 if _ordinary else 10.0
	for other: Fish in _fish:
		if other.size_index > fish.size_index and Motion.approximate_distance(other.position - fish.position) < response_range:
			center += other.position
			neighbors += 1
	return (fish.position - center / neighbors).normalized() * 0.03 if neighbors > 0 else Vector3.ZERO


## Return the player response for the supplied arguments.
func _player_response(fish: Fish, targets: Array) -> Vector3:
	var result := Vector3.ZERO
	var response_range := 6.0 if _ordinary else 10.0
	for player in targets:
		if not is_instance_valid(player) or not player is PortCampaignPlayer:
			continue
		var to_player: Vector3 = player.rescue_pose().origin - fish.position
		var distance := Motion.approximate_distance(to_player)
		if distance >= response_range:
			continue
		result += _normal_approximate(to_player) * (-0.08 if _ordinary else 0.1)
		if not _ordinary and distance < 1.0:
			var packet := PortDamagePacket.new()
			packet.source_actor = self
			packet.enemy_attack = true
			packet.amount = 1
			packet.category = 7
			packet.position = fish.position
			packet.direction = to_player
			player.receive_damage(packet)
	return result


## Return the wall intent for the supplied arguments.
func _wall_intent(predicted: Vector3) -> Vector3:
	var low_push := (_low - predicted + Vector3.ONE * EDGE_MARGIN).max(Vector3.ZERO)
	var high_push := (predicted - _high + Vector3.ONE * EDGE_MARGIN).max(Vector3.ZERO)
	return (low_push - high_push) / EDGE_MARGIN


## Update position, Y, and velocity.
func _keep_inside(fish: Fish) -> void:
	var local_point := _inverse * fish.position
	var local_speed := _inverse.basis * fish.velocity
	for axis in 3:
		if local_point[axis] > _high[axis]:
			local_point[axis] = _high[axis]
			local_speed[axis] = -0.01
		elif local_point[axis] < _low[axis]:
			local_point[axis] = _low[axis]
			local_speed[axis] = 0.01
	fish.position = _world_pose * local_point
	var velocity := _world_pose.basis * local_speed
	if _tank.size.x > 0.0:
		# The source shoal can be rotated relative to its tank. Its projected
		# AABB is used for steering, while the real walls constrain the mesh.
		var tank_point := _tank_inverse * fish.position
		var tank_speed := _tank_inverse.basis * velocity
		for axis in [0, 2]:
			var limited := clampf(tank_point[axis], _tank.position[axis], _tank.end[axis])
			if not is_equal_approx(limited, tank_point[axis]):
				tank_speed[axis] = 0.01 * signf(limited - tank_point[axis])
				tank_point[axis] = limited
		fish.position = _tank_pose * tank_point
		velocity = _tank_pose.basis * tank_speed
	var speed := velocity.length()
	if speed > 0.000001:
		velocity /= speed
		velocity.y = clampf(velocity.y, -0.5, 0.5)
	fish.velocity = velocity * speed


## Publish the fish shoal.
func _publish() -> void:
	for part: DrawPart in _draw_parts:
		for i in part.members.size():
			var fish := _fish[part.members[i]]
			var basis := Motion.facing(fish.velocity, Vector3.UP, Basis.IDENTITY)
			part.mesh.set_instance_transform(i, _inverse * Transform3D(basis, fish.position) * part.local_pose)


## Spawn an offset.
func _spawn_offset(scale_factor: float) -> float:
	return ((_next_spawn_random() & 255) - 128) / scale_factor


## Return the next spawn random from the current state.
func _next_spawn_random() -> int:
	_random[&"spawn"] = (214013 * _random[&"spawn"] + 2531011) & 0xffffffff
	return (_random[&"spawn"] >> 16) & 32767


## Return the noise from the current state.
func _noise() -> float:
	_random[&"motion"] = (_random[&"motion"] * 0x41c64e6d + 0x3039) & 0xffff
	return (_random[&"motion"] * (1.0 / 32768.0) - 1.0) * 0.001


## Return the normal approximate for the supplied arguments.
func _normal_approximate(direction: Vector3) -> Vector3:
	var distance := Motion.approximate_distance(direction)
	return direction / distance if distance > 0.000001 else Vector3.ZERO


## Return the limited approximate for the supplied arguments.
func _limited_approximate(direction: Vector3, maximum: float) -> Vector3:
	var distance := Motion.approximate_distance(direction)
	return direction * (minf(distance, maximum) / distance) if distance > 0.000001 else Vector3.ZERO
