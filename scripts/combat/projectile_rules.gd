extends RefCounted
## Recovered fixed-tick callbacks for ammunition IDs 6–14.

const Shot := preload("res://scripts/combat/projectile.gd")
const Motion := preload("res://scripts/combat/shot_math.gd")
const Weapon := preload("res://scripts/combat/weapon.gd")
const Effects := preload("res://scripts/combat/weapon_effects.gd")
const SpinningSprite := preload("res://scripts/combat/spinning_sprite.gdshader")
const NeutronBurst := preload("res://scripts/combat/neutron_burst.gd")
const BOUNCING_GRENADES := [Weapon.Id.GRENADE_LAUNCHER, Weapon.Id.CLUSTER_LAUNCHER]
const GUIDED_AND_UNGUIDED_ROCKETS := [Weapon.Id.ROCKET_LAUNCHER, Weapon.Id.HOMING_LAUNCHER]
const GRENADE_AND_ROCKET_WEAPONS := [
	Weapon.Id.GRENADE_LAUNCHER, Weapon.Id.CLUSTER_LAUNCHER, Weapon.Id.ROCKET_LAUNCHER,
	Weapon.Id.HOMING_LAUNCHER,
]
const PROJECTILE_MODEL_INDEX := {
	Weapon.Id.GRENADE_LAUNCHER: 0, Weapon.Id.CLUSTER_LAUNCHER: 0,
	Weapon.Id.ROCKET_LAUNCHER: 1, Weapon.Id.HOMING_LAUNCHER: 2,
	Weapon.Id.FLAMETHROWER: 3, Weapon.Id.NEUTRON_GUN: 4,
}

var host: Node3D
var constants: Dictionary
var _model_paths: Array
var _sounds: Dictionary
var _sprites: Dictionary
var _rotation_rates: Array
var _presentations: Dictionary = {}


## Connect the projectile rules to the supplied controller and the supplied catalog.
func configure(controller: Node3D, catalog: Dictionary) -> void:
	host = controller
	constants = catalog["projectile_constants"]
	_model_paths = catalog["projectile_models"]
	_sounds = catalog["flight_sounds"]
	_sprites = catalog.get("projectile_sprites", {})
	_rotation_rates = catalog.get("projectile_rotations", [])


## Update blast radius and target.
func launch(weapon: Dictionary, origin: Vector3, direction: Vector3, target: Node3D) -> void:
	var id := int(weapon["id"])
	var speed := float(weapon["speed"])
	var shots: Array[Shot] = []
	if id == Weapon.Id.CLUSTER_LAUNCHER:
		var right := Vector3.UP.cross(direction).normalized()
		var up := direction.cross(right).normalized()
		var origins := [origin - up * 0.3, origin - right * 0.4 + up * 0.3, origin + right * 0.4 + up * 0.3]
		var directions := [direction, (direction - right * 0.07).normalized(), (direction + right * 0.07).normalized()]
		for i in range(3):
			shots.append(host._submit(weapon, origins[i], directions[i] * speed))
	else:
		shots.append(host._submit(weapon, origin, direction * speed))
	for shot in shots:
		if id in BOUNCING_GRENADES or id == Weapon.Id.FLAMETHROWER:
			shot.blast_radius = 15.0
		elif id in GUIDED_AND_UNGUIDED_ROCKETS:
			shot.blast_radius = float(weapon["spread"])
		if id == Weapon.Id.HOMING_LAUNCHER:
			shot.target = target
		_prepare_presentation(shot)


## Advance the projectile rules through one update. The tick count is supplied by the caller.
func step(shot: Shot, space: PhysicsDirectSpaceState3D, ticks: int) -> void:
	for i in range(ticks):
		if shot.impacted:
			return
		_tick(shot, space)


## Step native shell. Update position and age.
func step_native_shell(shot: Shot, space: PhysicsDirectSpaceState3D, units: float, ticks: int) -> void:
	if shot.age >= shot.maximum_age:
		_finish(space, shot, true, 0.1)
		return
	var previous := shot.position
	var end := shot.advance(units)
	var hit: Dictionary = host._trace(space, previous, end, host.world_collision_mask, false, false, shot.source)
	var world_hit := not hit.is_empty()
	if not world_hit:
		var mask: int = host.receiver_collision_mask | host._shooter.collision_layer
		hit = host._trace(space, previous, end, mask, true, false, shot.source)
	if hit.is_empty():
		shot.position = end
	else:
		shot.position = hit.position
		if world_hit:
			host._dispatch_hit(shot, hit, true, shot.amount, shot.category)
		_finish(space, shot, true, 0.25 if world_hit else 0.1)
	shot.age += ticks
	if not shot.impacted:
		_update_presentation(shot)


## Run one simulation update for the projectile rules.
func _tick(shot: Shot, space: PhysicsDirectSpaceState3D) -> void:
	var id := shot.weapon_id
	shot.previous = shot.position
	shot.contact_delay = maxi(0, shot.contact_delay - 1)
	if shot.age >= shot.maximum_age:
		_finish(space, shot, _explodes(id), 0.1)
		return
	var wet: bool = host.projectile_water_depth(shot.position) > 0.5
	if id == Weapon.Id.FLAMETHROWER and wet:
		_finish(space, shot, false, 0.0)
		return
	if id in BOUNCING_GRENADES:
		shot.velocity *= 0.9998999834060669
		shot.velocity.y += float(constants["grenade_gravity"])
		if wet:
			shot.velocity *= 0.8999999761581421
	if id == Weapon.Id.HOMING_LAUNCHER:
		_steer(shot, space)
	if id == Weapon.Id.NEUTRON_GUN and shot.links.size() < 5:
		_attach_neutron(shot, space)
	var contacted := _segments(shot, space)
	if id in BOUNCING_GRENADES:
		if contacted != 0 and not shot.impacted:
			if shot.contact_delay == 0:
				_sound(0x3d, shot.position)
			shot.contact_delay = 10
		shot.angles += shot.angular
	if id == Weapon.Id.BEAM_GUN and not shot.impacted:
		_finish(space, shot, false, 0.0)
	shot.age += 1
	if not shot.impacted:
		_update_presentation(shot)


## Return the segments for the supplied arguments.
func _segments(shot: Shot, space: PhysicsDirectSpaceState3D) -> int:
	var id := shot.weapon_id
	var start := shot.position
	var finish := start + shot.velocity
	var retries := 6 if id == Weapon.Id.BEAM_GUN else (5 if id in BOUNCING_GRENADES else 1)
	var flags := 0
	var epsilon := float(constants["collision_epsilon"])
	for part in range(retries):
		var hit := _nearest(shot, space, start, finish)
		var at := finish if hit.is_empty() else Vector3(hit["position"])
		var water: Dictionary = host.projectile_water_crossing(start, at)
		var is_water := not water.is_empty()
		if is_water:
			if not shot.visual_only:
				host.present_water_impact(water.position, water.normal, int(water.get("tag", -1)))
			hit = water
			at = hit["position"]
		if id == Weapon.Id.BEAM_GUN:
			shot.beam.append(start)
			shot.beam.append(at)
		shot.position = at
		if hit.is_empty():
			break
		var world := bool(hit.get("world", false))
		var normal: Vector3 = hit["normal"]
		flags = int(hit.get("flags", 0))
		if id in [Weapon.Id.FREEZE_GUN, Weapon.Id.NEUTRON_GUN] and not is_water:
			_sound(0x44 if id == Weapon.Id.FREEZE_GUN else 0x34, at)
			if id == Weapon.Id.NEUTRON_GUN:
				NeutronBurst.present(host, at)
		if not world and not is_water:
			if _explodes(id):
				if hit["collider"].collision_layer & host.friendly_shot_mask:
					host._dispatch_hit(shot, hit, false, shot.amount, shot.category)
				_finish(space, shot, true, 0.1)
			else:
				var amount := shot.amount
				if shot.reflected and hit["collider"] == host._shooter:
					amount >>= 1
				host._dispatch_hit(shot, hit, false, amount, shot.category)
				_finish(space, shot, false, 0.0)
			break
		if id in BOUNCING_GRENADES:
			if not is_water and host._hit_receiver(hit, true) != null:
				host._dispatch_hit(shot, hit, true, shot.amount, 5)
				shot.position += normal * epsilon
				_finish(space, shot, true, 0.25)
				break
			var tangent := shot.velocity - normal * shot.velocity.dot(normal)
			shot.angular = tangent.cross(normal)
			shot.velocity = (_reflect(shot.velocity, normal) + normal * epsilon) * float(constants["bounce"])
			start = shot.previous
			finish = start + shot.velocity
			if id == Weapon.Id.CLUSTER_LAUNCHER:
				shot.age = maxi(shot.age, 70)
			if part + 1 == retries:
				_finish(space, shot, true, 0.25)
		elif id in [Weapon.Id.PLASMA_GUN, Weapon.Id.BEAM_GUN] and (flags & 0x1000 or is_water):
			host._weapon_effects.impact(id, at, normal)
			if id == Weapon.Id.PLASMA_GUN:
				_sound(0x65, at)
			var remaining := finish - at
			if is_water:
				var component := normal * remaining.dot(normal)
				remaining = (remaining - component) * (0.7 if remaining.y <= 0.0 else 1.428) + component
				start = at - normal * epsilon
			else:
				remaining = _reflect(remaining, normal)
				start = at + normal * epsilon
			shot.velocity = _reflect(shot.velocity, normal)
			shot.reflected = true
			shot.position = shot.previous if id == Weapon.Id.PLASMA_GUN else start
			finish = start + remaining
		else:
			if not is_water:
				var amount := 80 if id == Weapon.Id.FLAMETHROWER else shot.amount
				var category := 0 if id == Weapon.Id.FLAMETHROWER else (2 if id == Weapon.Id.NEUTRON_GUN else shot.category)
				if shot.world_category_override >= 0:
					category = shot.world_category_override
				host._dispatch_hit(shot, hit, true, amount, category)
			shot.position += normal * epsilon
			_finish(space, shot, id in GUIDED_AND_UNGUIDED_ROCKETS or id == Weapon.Id.FLAMETHROWER, 0.25)
			break
	return flags


## Find the nearest eligible candidate to the supplied reference position.
func _nearest(shot: Shot, space: PhysicsDirectSpaceState3D, start: Vector3, finish: Vector3) -> Dictionary:
	var world_mask: int = host.world_collision_mask
	if shot.weapon_id == Weapon.Id.BEAM_GUN:
		world_mask |= int(host.mirror_collision_mask)
	var world: Dictionary = host._trace(space, start, finish, world_mask, false)
	var limit := finish if world.is_empty() else Vector3(world["position"])
	var mask: int = host.receiver_collision_mask
	if shot.reflected or shot.hostile:
		mask |= int(host._shooter.collision_layer)
	if not shot.hostile:
		mask |= int(host.friendly_shot_mask)
	var actor: Dictionary = host._trace(space, start, limit, mask, true, shot.reflected, shot.source)
	if not actor.is_empty() and start.distance_squared_to(actor["position"]) < start.distance_squared_to(limit):
		return actor
	if not world.is_empty():
		world["world"] = true
		world["flags"] = host._surface_flags(world["collider"], int(world.get("face_index", -1)))
	return world


## Update the heading or velocity toward the active movement target.
func _steer(shot: Shot, space: PhysicsDirectSpaceState3D) -> void:
	var c := constants
	var source := shot.position
	var speed := float(host._definitions[Weapon.Id.HOMING_LAUNCHER]["speed"])
	if shot.age >= 11 and is_instance_valid(shot.target) and host.can_lock_on(shot.target):
		# Ground-following only makes sense before lock. Keeping it during terminal
		# guidance sends the missile underneath an actor and makes it orbit the target.
		var center: Vector3 = shot.target.arena_aim_point() if shot.target is PortCampaignPlayer \
			else _receiver_center(shot.target)
		var offset := center - source
		var body := shot.target as CharacterBody3D
		var target_velocity := body.velocity / 30.0 if body != null else Vector3.ZERO
		var lead := clampf(offset.length() / speed, 0.0, 6.0) if offset.length() > speed * 2.0 else 0.0
		var desired := (offset + target_velocity * lead).normalized()
		if desired.is_zero_approx():
			return
		var current := shot.velocity.normalized()
		var angle := current.angle_to(desired)
		var limit := deg_to_rad(float(c["seeker_turn"]))
		# A final centre-directed segment avoids endless tiny circles after a grazing approach.
		if offset.length() <= speed * 2.0:
			limit = PI
		var fraction := minf(1.0, limit / maxf(angle, 0.00001))
		shot.velocity = current.slerp(desired, fraction).normalized() * speed
		return
	var depth := float(c["seeker_ground_probe"])
	var stop := source + Vector3.DOWN * depth
	var floor_hit: Dictionary = host._trace(space, source, stop, host.ground_collision_mask, false)
	var water_hit: Dictionary = host.projectile_water_crossing(source, stop)
	var sample := 0.0
	if not floor_hit.is_empty() or not water_hit.is_empty():
		var floor_y := -INF if floor_hit.is_empty() else Vector3(floor_hit["position"]).y
		var water_y := -INF if water_hit.is_empty() else Vector3(water_hit["position"]).y
		sample = source.y - maxf(floor_y, water_y) - depth
	shot.velocity.y += float(c["grenade_gravity"]) + (shot.previous_height - sample) * float(c["seeker_damping"]) - sample * float(c["seeker_height"])
	shot.previous_height = sample
	var angle := atan2(shot.velocity.x, shot.velocity.z)
	var difference := 0.0
	var multiplier := 1.0
	if shot.age == 0:
		shot.last_turn = shot.turn
	shot.turn = (difference - shot.turn) * float(c["seeker_response"]) * multiplier + _wrap(shot.turn - shot.last_turn) * float(c["seeker_smoothing"])
	shot.last_turn = shot.turn
	shot.velocity.x = sin(angle + shot.turn) * speed
	shot.velocity.z = cos(angle + shot.turn) * speed


## Return the near for the supplied arguments.
func _near(space: PhysicsDirectSpaceState3D, at: Vector3, radius: float, own: bool) -> Array[Node3D]:
	var shape := SphereShape3D.new()
	shape.radius = radius
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.transform = Transform3D(Basis.IDENTITY, at)
	query.collide_with_bodies = true
	query.collide_with_areas = true
	query.collision_mask = int(host.receiver_collision_mask) | (int(host._shooter.collision_layer) if own else 0)
	var nodes: Array[Node3D] = []
	for result in space.intersect_shape(query, 1024):
		var receiver: Node3D = host._receiver(result["collider"])
		if receiver != null and not nodes.has(receiver):
			nodes.append(receiver)
	return nodes


## Attach neutron.
func _attach_neutron(shot: Shot, space: PhysicsDirectSpaceState3D) -> void:
	var radius := float(constants["neutron_radius"])
	for node in _near(space, shot.position, radius, false):
		if not host.can_lock_on(node) or shot.links.has(node):
			continue
		var delta := node.global_position - shot.position
		var extents := [absf(delta.x), absf(delta.y), absf(delta.z)]
		extents.sort()
		if extents[2] + (extents[0] + extents[1]) * 0.5 >= radius:
			continue
		if host._trace(space, shot.position, _receiver_center(node), host.world_collision_mask, false).is_empty():
			shot.links.append(node)


## Finish the projectile rules.
func _finish(space: PhysicsDirectSpaceState3D, shot: Shot, blast: bool, self_scale: float) -> void:
	if shot.visual_only:
		shot.impacted = true
		shot.impact_seconds = 0.15
		shot.clear_presentation()
		return
	if blast:
		if shot.weapon_id in BOUNCING_GRENADES:
			self_scale = 0.25
		elif shot.weapon_id == Weapon.Id.FLAMETHROWER:
			self_scale = 0.15
		_blast(space, shot, self_scale)
		host.projectile_detonated.emit(shot, shot.position, shot.blast_radius)
		_sound(0x38 if shot.weapon_id == Weapon.Id.FLAMETHROWER else 0x78, shot.position)
	if shot.weapon_id == Weapon.Id.NEUTRON_GUN:
		for node in shot.links:
			if not is_instance_valid(node) or int(node.get("health")) <= 0:
				continue
			_sound(0x34, node.global_position)
			host._packet(shot, node, shot.amount, 3, node.global_position,
				Vector3.UP if int(node.get("health")) <= shot.amount else Vector3.ZERO, Vector3.ZERO, 0)
	shot.impacted = true
	shot.impact_seconds = 0.15
	shot.clear_presentation()


## Perform the blast step for the projectile rules.
func _blast(space: PhysicsDirectSpaceState3D, shot: Shot, self_scale: float) -> void:
	var radius := shot.blast_radius
	if radius <= 0.0:
		return
	for node in _near(space, shot.position, radius, true):
		if node.has_method(&"allows_radial_damage") and not node.call(&"allows_radial_damage"):
			continue
		var player := node as PortCampaignPlayer
		var origin: Vector3 = player.rescue_pose().origin if shot.native_shell and player != null else node.global_position
		var delta := origin - shot.position
		var distance := delta.length()
		if distance >= radius:
			continue
		var amount := int((radius - distance) * shot.amount / radius)
		if node == shot.source:
			amount = int(amount * self_scale)
		var center := _receiver_center(node)
		if amount <= 0 or not host._trace(space, shot.position, center, host.world_collision_mask, false).is_empty():
			continue
		host._packet(shot, node, amount, shot.category, center, delta.normalized(), Vector3.ZERO, 0)


## Return the receiver center for the supplied arguments.
func _receiver_center(node: Node3D) -> Vector3:
	var shape := node.find_child("SourceBounds", true, false) as CollisionShape3D
	return shape.global_position if shape != null else node.global_position + Vector3.UP * 0.5


## Play or forward an effect sound through the scene’s audio path.
func _sound(id: int, location: Vector3) -> void:
	host._play_sound(str(_sounds.get(str(id), "")), location, 1.0)


## Prepare presentation. Update display, top level, and transform.
func _prepare_presentation(shot: Shot, model: PackedScene = null) -> void:
	var id := shot.weapon_id
	var model_index: int = PROJECTILE_MODEL_INDEX.get(id, -1)
	if model == null and model_index >= 0:
		var file := str(_model_paths[model_index])
		if ResourceLoader.exists(file, "PackedScene"):
			if not _presentations.has(file):
				_presentations[file] = load(file) as PackedScene
			model = _presentations[file] as PackedScene
	if model != null:
		shot.display = model.instantiate() as Node3D
		PortNativeMaterials.apply(shot.display)
		host.add_child(shot.display)
		shot.display.top_level = true
	if id in [Weapon.Id.PLASMA_GUN, Weapon.Id.FREEZE_GUN, Weapon.Id.FLAMETHROWER]:
		var overlay := Node3D.new()
		host.add_child(overlay)
		overlay.top_level = true
		if shot.display != null:
			shot.display.reparent(overlay)
			shot.display.top_level = false
			shot.display.transform = Transform3D.IDENTITY
		shot.display = overlay
		var slots: Array = [112] if id == Weapon.Id.PLASMA_GUN else ([88, 86] if id == Weapon.Id.FREEZE_GUN else [105])
		for slot in slots:
			var path := str(_sprites.get(str(slot), ""))
			if path.is_empty() or not ResourceLoader.exists(path, "Texture2D"):
				continue
			var color := Color(1.0, 0.5, 0.0) if slot == 105 else Color.WHITE
			var half := float({112: 0.65, 88: 0.85, 86: 0.35, 105: 0.6}[slot])
			var sprite := Effects.sprite(load(path) as Texture2D, half, color)
			if id == Weapon.Id.FREEZE_GUN and slot == 88:
				var spinning := ShaderMaterial.new()
				spinning.shader = SpinningSprite
				spinning.set_shader_parameter(&"atlas_texture", sprite.texture)
				sprite.material_override = spinning
				sprite.name = "SpinningIceRing"
			overlay.add_child(sprite)
			if slot == 112:
				var core := Effects.sprite(load(path) as Texture2D, 0.2)
				overlay.add_child(core)
	if id in GRENADE_AND_ROCKET_WEAPONS:
		var targeted_rocket := id == Weapon.Id.HOMING_LAUNCHER and shot.target != null
		var cue := 0x47 if id in BOUNCING_GRENADES else (0x4a if targeted_rocket else 0x6a)
		shot.sound = host._start_flight(str(_sounds.get(str(cue), "")), shot.position)
	_update_presentation(shot)


## Update the presentation. Update global position and global transform.
func _update_presentation(shot: Shot) -> void:
	if shot.weapon_id == Weapon.Id.PLASMA_GUN and shot.age > 0.0 and shot.last_trail_age != shot.age:
		host._weapon_effects.plasma_trail(shot.previous)
		shot.last_trail_age = shot.age
	if is_instance_valid(shot.sound):
		shot.sound.global_position = shot.position
	if is_instance_valid(shot.display):
		var basis := Basis.IDENTITY
		if shot.weapon_id in BOUNCING_GRENADES:
			basis = Motion.procedural_basis(shot.angles)
		elif shot.weapon_id != Weapon.Id.BEAM_GUN and not shot.velocity.is_zero_approx():
			var direction := shot.velocity.normalized()
			if absf(direction.dot(Vector3.UP)) < 0.9999:
				basis = Basis.looking_at(direction, Vector3.UP, true)
		if shot.native_shell:
			basis *= Motion.procedural_basis(Vector3(0.0, 0.0, shot.age * 0.1))
		elif _rotation_rates.size() == 4:
			if shot.weapon_id == Weapon.Id.ROCKET_LAUNCHER:
				basis *= Motion.procedural_basis(Vector3(0, 0, shot.age * float(_rotation_rates[0])))
			elif shot.weapon_id == Weapon.Id.FLAMETHROWER:
				basis *= Motion.procedural_basis(Vector3(_rotation_rates[1], _rotation_rates[2], _rotation_rates[3]) * shot.age)
		if shot.weapon_id == Weapon.Id.NEUTRON_GUN:
			basis *= Motion.procedural_basis(Vector3(0.1, 0.2, 0.07) * shot.age)
		shot.display.global_transform = Transform3D(basis, shot.position)
		var ring := shot.display.get_node_or_null("SpinningIceRing") as Sprite3D
		if ring != null:
			(ring.material_override as ShaderMaterial).set_shader_parameter(&"angle", shot.age * 0.1)


## Return the result of [code]velocity - normal * (2.0 * velocity.dot(normal))[/code].
static func _reflect(velocity: Vector3, normal: Vector3) -> Vector3:
	return velocity - normal * (2.0 * velocity.dot(normal))


## Report whether the explodes condition is satisfied.
static func _explodes(id: int) -> bool:
	return id in GRENADE_AND_ROCKET_WEAPONS or id == Weapon.Id.FLAMETHROWER


## Return the wrap for the supplied arguments.
static func _wrap(angle: float) -> float:
	var source_tau := 6.2831854820251465
	var code := int((angle + source_tau * 0.5) * 65536.0 / source_tau) & 0xffff
	return code * source_tau / 65536.0 - source_tau * 0.5
