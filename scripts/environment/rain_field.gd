extends RefCounted
## 8803 camera rain and ordered BBB7 region overrides, from 004706A5/00471136.

## Notifies listeners of the impact event.
signal impact(position: Vector3, normal: Vector3, water_tag: int)

const SURFACE_FOLDER := "res://scenes/rain_surfaces/"
const SURFACE_LAYER := 1 << 17
const SHADER := preload("res://scripts/materials/rain_streak.gdshader")
const Impacts := preload("res://scripts/environment/rain_impacts.gd")
const ATLAS := "res://generated/effects/scripted/atlas_137.png"
const COPIES := [
	Vector3.ZERO,
	Vector3(2.4786229133605957, 3.1231439113616943, 1.4124120473861694),
	Vector3(-4.478622913360596, 1.1231440305709839, -3.41241192817688),
]
const DEFAULT_WIND := Vector3(0.20000000298023224, -1.0, 0.10000000149011612)

var source: PortPlacement
var regions: Array[PortPlacement] = []
var attached_sections := 0
var visible_drops := 0
var sample_count := 0
var _boxes: Array[AABB] = []
var _positions: PackedVector3Array
var _velocities: PackedVector3Array
var _radii: PackedFloat32Array
var _visible: PackedByteArray
var _host: Node3D
var _batch: MultiMesh
var _water_crossing: Callable
var _moving_surfaces: Array[AnimatableBody3D] = []
var _clock := 0.0
var _seed := 1
var _game_random := 0
var _initialized := false
var _impacts := Impacts.new()


## Connect the rain field to the map key, the scene host, and the source placements. Return false
## when its required bindings cannot be resolved.
func bind(key: StringName, host: Node3D, placements: Dictionary[StringName, PortPlacement],
		water_crossing: Callable) -> bool:
	for actor in placements.values():
		if actor.actor_type != 0x8803:
			continue
		if source != null or actor.parameters.size() != 4 or actor.parameters[0] <= 0:
			return false
		source = actor
	if source == null:
		return true
	var next := source.parent_id
	_boxes.clear()
	while not next.is_empty():
		var region := placements.get(next) as PortPlacement
		if region == null or region.actor_type != 0xbbb7 or regions.has(region):
			return false
		regions.append(region)
		_boxes.append(region_bounds(region))
		next = region.parent_id
	var sprite := load(ATLAS) as Texture2D
	var packed := load(SURFACE_FOLDER + String(key) + ".scn") as PackedScene
	if sprite == null or packed == null or not _impacts.bind(host):
		return false
	_host = host
	_water_crossing = water_crossing
	_bind_surfaces(packed)
	var count := int(source.parameters[0])
	_positions.resize(count)
	_velocities.resize(count)
	_radii.resize(count)
	_visible.resize(count)
	var material := ShaderMaterial.new()
	material.shader = SHADER
	material.set_shader_parameter(&"sprite", sprite)
	var quad := QuadMesh.new()
	quad.material = material
	_batch = MultiMesh.new()
	_batch.transform_format = MultiMesh.TRANSFORM_3D
	_batch.mesh = quad
	_batch.instance_count = count * COPIES.size()
	_batch.visible_instance_count = 0
	var draw := MultiMeshInstance3D.new()
	draw.name = "Rain_" + String(source.source_id)
	draw.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	draw.multimesh = _batch
	host.add_child(draw)
	draw.top_level = true
	draw.global_transform = Transform3D.IDENTITY
	return true


## Bind the surfaces.
func _bind_surfaces(packed: PackedScene) -> void:
	var surfaces := packed.instantiate() as Node3D
	_host.add_child(surfaces)
	for child in surfaces.get_children():
		if not child.has_meta(&"source_dynamic_section"):
			continue
		var body := child as AnimatableBody3D
		var section_name := String(body.get_meta(&"source_dynamic_section"))
		var section := _host.find_child(section_name, true, false) as Node3D
		if section == null:
			continue
		body.reparent(section, false)
		body.transform = Transform3D.IDENTITY
		_moving_surfaces.append(body)
		attached_sections += 1


## Advance the rain field by the supplied source time interval.
func advance(camera: Transform3D, units: float) -> void:
	if _batch == null or units <= 0.0:
		return
	_sync_moving_surfaces()
	_impacts.advance(units)
	var center := camera.origin - camera.basis.z * 35.0
	if not _initialized:
		_seed_pool(center)
	for index in regions.size():
		_boxes[index] = region_bounds(regions[index])
	var displayed := 0
	visible_drops = 0
	for index in _positions.size():
		var point := _positions[index] + _velocities[index] * units
		var radius := float(_radii[index])
		point = Vector3(_wrap(point.x, center.x, radius), _wrap(point.y, center.y, 30.0),
			_wrap(point.z, center.z, radius))
		_positions[index] = point
		var active := covers(point)
		_visible[index] = int(active)
		if not active:
			continue
		visible_drops += 1
		var basis := Basis(Vector3.RIGHT, _velocities[index] * 1.5, Vector3.BACK)
		for offset: Vector3 in COPIES:
			_batch.set_instance_transform(displayed, Transform3D(basis, point + offset))
			displayed += 1
	_batch.visible_instance_count = displayed
	_batch.custom_aabb = AABB(center - Vector3(112.0, 46.0, 112.0), Vector3(224.0, 92.0, 224.0))
	_clock += units
	var ticks := floori(_clock + 0.0000001)
	_clock -= ticks
	for step in ticks * 6:
		var index := _crt() % _positions.size()
		sample_count += 1
		if _visible[index]:
			_sample_impact(_positions[index], _velocities[index] * 30.0)


## Sync the moving surfaces.
func _sync_moving_surfaces() -> void:
	for body in _moving_surfaces:
		if not is_instance_valid(body):
			continue
		var geometry := body.get_parent() as Node3D
		var owner := geometry.get_parent() as PortSectionMotion
		var enabled := owner._collision_enabled if owner != null else geometry.is_visible_in_tree()
		var layer := SURFACE_LAYER if enabled else 0
		if body.collision_layer != layer:
			body.collision_layer = layer


## Sample the impact.
func _sample_impact(from: Vector3, span: Vector3) -> void:
	var contact := query_contact(from, from + span)
	if contact.is_empty() or contact.normal.y <= 0.8659999966621399:
		return
	var normal: Vector3 = contact.normal
	var position: Vector3 = contact.position + normal * 0.009999999776482582
	_impacts.start(position, normal)
	impact.emit(position, normal, int(contact.get("tag", -1)))


## Return the query contact for the supplied arguments.
func query_contact(from: Vector3, to: Vector3) -> Dictionary:
	var space := _host.get_world_3d().direct_space_state
	var ray := PhysicsRayQueryParameters3D.create(from, to, SURFACE_LAYER)
	var contact := space.intersect_ray(ray)
	var end: Vector3 = contact.get("position", to)
	if _water_crossing.is_valid():
		var water: Dictionary = _water_crossing.call(from, end)
		if not water.is_empty():
			return water
	return contact


## Return whether the rain field covers the supplied position.
func covers(point: Vector3) -> bool:
	var active := not bool(source.flags & 1)
	for index in regions.size():
		var low := _boxes[index].position
		var high := _boxes[index].end
		if low.x < point.x and point.x < high.x and low.y < point.y and point.y < high.y \
				and low.z < point.z and point.z < high.z:
			active = bool(regions[index].flags & 1)
	return active


## Report whether the player exposed condition is satisfied.
func player_exposed(point: Vector3) -> bool:
	return source != null and covers(point)

## Return the region bounds for the supplied arguments.
static func region_bounds(region: PortPlacement) -> AABB:
	var margin := -5.0 if region.flags & 1 else 5.0
	var extent := Vector3(region.parameters[0], region.parameters[1], region.parameters[2]) / 128.0
	var low := region.global_position - Vector3(margin, margin, margin + extent.z)
	var high := region.global_position + Vector3(margin + extent.x, margin + extent.y, margin)
	return AABB(low, high - low)


## Perform the seed pool step for the rain field.
func _seed_pool(center: Vector3) -> void:
	var wind := DEFAULT_WIND.normalized()
	for index in _positions.size():
		_crt()
		_crt()
		var velocity := wind + Vector3(_jitter() * 0.029999999329447746, 0.0, _jitter() * 0.029999999329447746)
		_velocities[index] = velocity * (2.0 + _next_game_random() / 32768.0)
		var radius := 100.0 * pow(0.15000000596046448, (_crt() & 255) / 256.0)
		_radii[index] = radius
		_positions[index] = center + Vector3(_scatter() * radius, _scatter() * 30.0, _scatter() * radius)
	_initialized = true


## Return the CRT from the current state.
func _crt() -> int:
	_seed = (_seed * 214013 + 2531011) & 0xffffffff
	return (_seed >> 16) & 32767


## Return a randomized offset within the effect’s configured range.
func _scatter() -> float:
	return (_crt() & 511) / 256.0 - 1.0


## Sample a random offset for the current effect.
func _jitter() -> float:
	return _next_game_random() / 32768.0 - 1.0


## Return the next game random from the current state.
func _next_game_random() -> int:
	_game_random = (_game_random * 0x41c64e6d + 0x3039) & 0xffff
	return _game_random


## Return the wrap for the supplied arguments.
static func _wrap(value: float, center: float, radius: float) -> float:
	if value < center - radius:
		return value + radius * 2.0
	if value > center + radius:
		return value - radius * 2.0
	return value
