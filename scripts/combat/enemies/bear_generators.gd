extends Node3D
## Admitted 0186 bear generators with pending births and distinct lethal notifications.

const Bear := preload("res://scripts/combat/enemies/ordinary_bear.gd")
const Fauna := preload("res://scripts/combat/enemies/source_fauna.gd")
const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const TRACKS := [
	"res://generated/combat/generators/%s.json",
	"res://generated/combat/fox_generators/%s.json",
	"res://generated/combat/viggo_clones/%s.json",
]
const FULL_RECIPIENTS := [0x0186, 0x041d, 0x4bd5, 0x4f9f, 0x9a41, 0xa52e, 0xb679, 0xbc3f, 0xce90]

## Admission state of a producer, independent of queued births.
enum GeneratorState { DISABLED = -1, IDLE = 0, ARMED = 1 }

## Live producer state kept separately from the enemies it creates.
class Generator:
	var actor: PortPlacement
	var profile: Dictionary
	var type: int
	var ray_height: float
	var pose: Transform3D
	var relative: Transform3D
	var parent: Node3D
	var forward_parent: bool
	var death_parent: bool
	var patrol: bool
	var departure: Vector3
	var vehicle_bodies: Array[PhysicsBody3D] = []
	var state := GeneratorState.ARMED
	var saved := GeneratorState.IDLE
	var quota := -1
	var timer := -1

## Spawn request with a position sampled before deferred publication.
class Birth:
	var origin: Generator
	var pose: Transform3D

var _generators: Dictionary[StringName, Generator] = {}
var _ordered: Array[Generator] = []
var _pending: Array[Birth] = []
var _world: PortAuthoredWorld
var _player: PortCampaignPlayer
var _depth: Callable
var _clock := 0.0
var _next_serial := 0
var _paused := false


## Return whether the bear generators has a data.
static func has_data(key: StringName) -> bool:
	for pattern: String in TRACKS:
		if FileAccess.file_exists(pattern % key):
			return true
	return false


## Connect the bear generators to the map key, the authored world, and the active player. Return
## false when its required bindings cannot be resolved.
func bind(key: StringName, world: PortAuthoredWorld, player: PortCampaignPlayer, depth: Callable) -> bool:
	_world = world
	_player = player
	_depth = depth
	for track: String in TRACKS:
		var path: String = track % key
		if not FileAccess.file_exists(path):
			continue
		var data := Bear._read(path)
		if data.get("format") != "prototype.bear_generators.v1" or data.get("key") != String(key):
			return false
		if not _bind_records(data, world):
			return false
	_ordered.sort_custom(func(a: Generator, b: Generator) -> bool: return String(a.actor.source_id) > String(b.actor.source_id))
	world.bind_recipient(receive)
	return not _ordered.is_empty()


## Bind the records. Return whether the request succeeded. Return [code]false[/code] when
## [code]generator.profile.is_empty()[/code].
func _bind_records(data: Dictionary, world: PortAuthoredWorld) -> bool:
	for entry: Dictionary in data["placements"]:
		var source := world.placement_node(StringName(entry.source_id)) as PortPlacement
		if source == null or source.actor_type != 0x0186 or source.parameters.size() != 4 or _generators.has(source.source_id):
			return false
		var generator := Generator.new()
		generator.actor = source
		generator.type = int(entry.type)
		generator.profile = data["profiles"].get(str(generator.type), {})
		if generator.profile.is_empty():
			return false
		generator.ray_height = float(entry.birth_ray_height)
		generator.patrol = bool(entry.get("patrol", false))
		generator.pose = source.global_transform
		generator.pose.origin.y += float(entry.offset_y)
		generator.departure = source.global_transform * Vector3(0.0, 0.0, 20.0)
		var vehicle := StringName(entry.get("departure_vehicle", ""))
		if not vehicle.is_empty():
			generator.vehicle_bodies = _vehicle_bodies(vehicle)
			if generator.vehicle_bodies.is_empty():
				return false
		generator.quota = source.parameters[1] if source.flags & 1 else -1
		if not source.parent_id.is_empty():
			var authored := world._placements.get(source.parent_id) as PortPlacement
			generator.parent = world.placement_node(source.parent_id)
			if is_instance_valid(authored):
				generator.relative = authored.global_transform.affine_inverse() * generator.pose
				var full_recipient := authored.actor_type in FULL_RECIPIENTS
				generator.forward_parent = full_recipient and not bool(source.flags & 0x80)
				generator.death_parent = full_recipient and bool(source.flags & 0x400)
		_generators[source.source_id] = generator
		_ordered.append(generator)
	return true


## Return the vehicle bodies for the supplied arguments.
func _vehicle_bodies(id: StringName) -> Array[PhysicsBody3D]:
	var bodies: Array[PhysicsBody3D] = []
	for section_id: StringName in _world._machinery:
		# The second van's cargo door is APOS266 → hinge 81 → van 76.
		# Resolve the whole authored chain so separate hinge bodies also clear.
		var owner := section_id
		var seen: Dictionary[StringName, bool] = {}
		while owner != id and _world._placements.has(owner) and not seen.has(owner):
			seen[owner] = true
			owner = _world._placements[owner].parent_id
		if owner != id:
			continue
		var section: PortSectionMotion = _world._machinery[section_id]
		bodies.append(section)
		for body: PhysicsBody3D in section.find_children("*", "PhysicsBody3D", true, false):
			if body not in bodies:
				bodies.append(body)
	return bodies


## Route an incoming message to the bear generators. Return whether this receiver handled it.
func receive(id: StringName, message: int, argument: int) -> bool:
	var generator := _generators.get(id) as Generator
	if generator == null:
		return false
	match message:
		6:
			if generator.state == GeneratorState.ARMED:
				if generator.timer > 1:
					_request_birth(generator)
				generator.timer = generator.actor.parameters[0]
			if generator.forward_parent:
				_world._receive(generator.actor.parent_id, 6, argument)
		7: generator.state = GeneratorState.IDLE
		17: generator.state = generator.saved
		18:
			generator.saved = generator.state
			generator.state = GeneratorState.DISABLED
	return true


## Pause for camera. Update paused and camera paused.
func pause_for_camera(paused: bool) -> void:
	_paused = paused
	for child: Bear in get_children():
		child.camera_paused = paused


## Advance the bear generators for the supplied frame interval. Request birth and publish.
func advance(delta: float) -> void:
	_clock += delta * 30.0
	var ticks := int(_clock)
	_clock -= ticks
	for generator in _ordered:
		if generator.actor.flags & 0x40 and is_instance_valid(generator.parent):
			generator.pose = generator.parent.global_transform * generator.relative
			generator.pose.basis = _upright(generator.pose.basis)
			generator.departure = generator.pose * Vector3(0.0, 0.0, 20.0)
		for tick in ticks:
			if generator.timer == 0:
				_request_birth(generator)
			if generator.timer >= 0:
				generator.timer -= 1
	var ready := _pending
	_pending = []
	for birth in ready:
		_publish(birth)


## Request birth. Update quota, state, and origin.
func _request_birth(generator: Generator) -> void:
	if generator.quota != -1:
		generator.quota -= 1
		if generator.quota == 0:
			generator.state = GeneratorState.IDLE
	var birth := Birth.new()
	birth.origin = generator
	birth.pose = generator.pose
	if generator.actor.flags & 0x100:
		birth.pose.basis = _upright(birth.pose.basis)
		var origin := birth.pose.origin + Vector3.UP * generator.ray_height
		var end := birth.pose.origin - Vector3.UP * 100.0
		var mask := (Fauna.SIGHT_LAYER | Fauna.REACH_LAYER) if generator.type in [0xa957, 0xfc52, 0x96f2, 0xf5ba] else (1 | 2 | 8)
		var query := PhysicsRayQueryParameters3D.create(origin, end, mask)
		var excluded: Array[RID] = []
		for body: PhysicsBody3D in generator.vehicle_bodies:
			if is_instance_valid(body):
				excluded.append(body.get_rid())
		query.exclude = excluded
		query.hit_back_faces = true
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		var floor_point: Vector3 = hit.get("position", end)
		birth.pose.origin.y = floor_point.y + 0.1
	_pending.append(birth)


## Publish the bear generators.
func _publish(birth: Birth) -> void:
	var generator := birth.origin
	var child := PortEnemyPool.make_enemy(generator.type)
	_next_serial += 1
	child.name = "Enemy_%d" % _next_serial
	child.source_id = child.name
	child.set_meta(&"source_generator", generator.actor.source_id)
	child.actor_type = generator.type
	child.profile = generator.profile
	child.authored_patrol = generator.patrol
	if generator.patrol:
		child.parent_id = generator.actor.parent_id
	child.transform = global_transform.affine_inverse() * birth.pose
	var sight_mask := Fauna.SIGHT_LAYER if get_parent().has_node("EnemySurfaces") else 8
	if not PortEnemyPool.build_enemy(self, self, child) \
			or not child.bind_player(_player, _player.combat, sight_mask, _world.placement_node, _depth):
		child.queue_free()
		push_error("Cannot create the authored bear from " + String(generator.actor.source_id))
		return
	child.camera_paused = _paused
	if not generator.actor.flags & 4:
		if not generator.vehicle_bodies.is_empty():
			child.begin_vehicle_departure(generator.departure, generator.vehicle_bodies)
		elif generator.patrol:
			child.timer = 60.0
		else:
			child.begin_departure(generator.departure)
	if int(generator.profile["native_config_flags"]) & 0x100:
		child.killed.connect(_notify_death.bind(generator))


## Notify death.
func _notify_death(type: int, generator: Generator) -> void:
	if generator.death_parent:
		_world._receive(generator.actor.parent_id, 6, type)
	if not generator.actor.flags & 8:
		_world._receive(generator.actor.source_id, 6, type)


## Return the upright for the supplied arguments.
func _upright(basis: Basis) -> Basis:
	return Motion.facing(basis.z, Vector3.UP, basis)
