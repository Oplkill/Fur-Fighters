extends RefCounted
## A56C camera-relative snow using authored weather fields or unroofed outdoor air.

const SPRITE := "res://generated/effects/scripted/snow1.png"
const SHADER := preload("res://scripts/materials/particle_additive.gdshader")
const FIELD_SHADER := preload("res://scripts/materials/snow_field.gdshader")
const MAX_FIELDS := 24
const COPY_OFFSETS := [Vector3(3.0, 0.9, 7.2), Vector3(3.6, -2.1, 0.9), Vector3(-4.2, 6.9, -0.6)]
const ROOF_PROBE_HEIGHT := 32.0
const ROOF_CELL_SIZE := 2.0
const TERRAIN_LAYER := 1

var source: PortPlacement
var volume_ids: PackedStringArray
var boxes: Array[AABB] = []
var copies := 0
var _field: ShaderMaterial
var _elapsed := 0.0
var _radii: PackedFloat32Array
var _positions: PackedVector3Array
var _velocities: PackedVector3Array
var _batch: MultiMesh
var _seed := 1
var _drift := 0
var _initialized := false
var _native_visibility := false
var _inclusion: Array[bool] = []
var _roof_host: Node3D
var _covered_cells: Dictionary[Vector3i, bool] = {}


## Connect the positive snow to the scene host, the source placements, and the supplied native
## visibility. Return false when its required bindings cannot be resolved.
func bind(host: Node3D, placements: Dictionary[StringName, PortPlacement],
		native_visibility := false, cover_outdoors := false) -> bool:
	_native_visibility = native_visibility
	_roof_host = host if cover_outdoors else null
	for actor in placements.values():
		if actor.actor_type != 0xa56c:
			continue
		if not native_visibility and (actor.flags != 0 or actor.parent_id.is_empty()):
			continue
		if source != null or actor.parameters.size() != 4 or actor.parameters[2] <= 0 or actor.parameters[3] < 0:
			return false
		source = actor
	if source == null:
		return true
	var next := source.parent_id
	while not next.is_empty():
		var region := placements.get(next) as PortPlacement
		if region == null or region.actor_type != 0xbbb7 or String(next) in volume_ids:
			return false
		if not _native_visibility and region.flags != 0:
			return false
		volume_ids.append(String(next))
		var at := region.global_position
		var extent := Vector3(region.parameters[0], region.parameters[1], region.parameters[2]) / 128.0
		var margin := -5.0 if region.flags & 1 else 5.0
		var low := at - Vector3(margin, margin, margin + extent.z)
		var high := at + Vector3(margin + extent.x, margin + extent.y, margin)
		boxes.append(AABB(low, high - low))
		_inclusion.append(bool(region.flags & 1))
		next = region.parent_id
	var sprite := load(SPRITE) as Texture2D
	if sprite == null:
		return false
	var count := int(source.parameters[2])
	copies = int(source.parameters[3]) + 1
	_positions.resize(count)
	_radii.resize(count)
	var material := ShaderMaterial.new()
	# Ordered exclusion fields and terrain probes still need the CPU path.
	if not native_visibility and not cover_outdoors and boxes.size() <= MAX_FIELDS:
		_field = material
		_field.shader = FIELD_SHADER
		var lows := PackedVector3Array()
		var highs := PackedVector3Array()
		for box in boxes:
			lows.append(box.position)
			highs.append(box.end)
		_field.set_shader_parameter(&"field_count", boxes.size())
		_field.set_shader_parameter(&"field_low", lows)
		_field.set_shader_parameter(&"field_high", highs)
		_field.set_shader_parameter(&"copy_offsets", PackedVector3Array(COPY_OFFSETS))
	else:
		material.shader = SHADER
		_velocities.resize(count)
	material.set_shader_parameter(&"sprite", sprite)
	var quad := QuadMesh.new()
	quad.size = Vector2(0.3, 0.3)
	quad.material = material
	_batch = MultiMesh.new()
	_batch.transform_format = MultiMesh.TRANSFORM_3D
	_batch.use_custom_data = _field != null
	_batch.mesh = quad
	_batch.instance_count = count * copies
	_batch.visible_instance_count = 0
	var draw := MultiMeshInstance3D.new()
	draw.name = "Snow_" + String(source.source_id)
	draw.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	draw.multimesh = _batch
	host.add_child(draw)
	draw.top_level = true
	draw.global_transform = Transform3D.IDENTITY
	return true


## Advance the positive snow by the supplied source time interval.
func advance(camera: Transform3D, units: float) -> void:
	if _batch == null:
		return
	var center := camera.origin - camera.basis.z * 35.0
	if not _initialized:
		_seed_pool(center)
	if units <= 0.0:
		return
	_batch.custom_aabb = AABB(center - Vector3(100.0, 40.0, 100.0), Vector3(200.0, 80.0, 200.0))
	if _field != null:
		# One cycle is 16 vertical wraps. Use simulation time so pausing freezes snow.
		_elapsed = fmod(_elapsed + units, 10000.0)
		_field.set_shader_parameter(&"elapsed_units", _elapsed)
		_field.set_shader_parameter(&"field_center", center)
		return
	var damping := pow(0.85, units)
	if _covered_cells.size() > 8192:
		_covered_cells.clear()
	var displayed := 0
	for index in _positions.size():
		# Advance the three wind samples in source order, even for hidden flakes.
		var x := (_drift * 0x41c64e6d + 0x3039) & 0xffff
		var y := (x * 0x41c64e6d + 0x3039) & 0xffff
		_drift = (y * 0x41c64e6d + 0x3039) & 0xffff
		var wind := Vector3((x / 32768.0 - 1.0) * 0.04, (y / 32768.0 - 1.0) * 0.04 - 0.015,
			(_drift / 32768.0 - 1.0) * 0.04)
		var velocity := _velocities[index] * damping + wind * units
		var point := _positions[index] + velocity * units
		var radius := float(_radii[index])
		# Most flakes stay in the camera volume. Wrap only axes that crossed an edge.
		if absf(point.x - center.x) > radius:
			point.x = _wrapped(point.x, center.x, radius)
		if absf(point.y - center.y) > 30.0:
			point.y = _wrapped(point.y, center.y, 30.0)
		if absf(point.z - center.z) > radius:
			point.z = _wrapped(point.z, center.z, radius)
		_velocities[index] = velocity
		_positions[index] = point
		if _roof_host == null and not covers(point):
			continue
		for draw in copies:
			var location: Vector3 = point + COPY_OFFSETS[mini(draw, 2)]
			var hidden := _under_roof(location) if _roof_host != null else not covers(location)
			if hidden:
				continue
			_batch.set_instance_transform(displayed, Transform3D(camera.basis, location))
			displayed += 1
	_batch.visible_instance_count = displayed


## Return whether the positive snow covers the supplied position.
func covers(point: Vector3) -> bool:
	# World Quack Centre uses open sky beyond its original weather boxes.
	# Apply the roof filter to each final flake position, after copy offsets.
	if _roof_host != null:
		return true
	# Native BBB7 uses reversed links and the first matching region. The positive C++ fields
	# use union semantics, so their iteration order is independent of precedence.
	for index in range(boxes.size() - 1, -1, -1):
		var box := boxes[index]
		if not box.has_point(point):
			continue
		# AABB includes its lower faces. Source regions exclude both faces.
		var low := box.position
		if low.x < point.x and low.y < point.y and low.z < point.z:
			return _inclusion[index] if _native_visibility else true
	return _native_visibility and source != null and not bool(source.flags & 1)


## Test the under roof condition for the supplied state.
func _under_roof(point: Vector3) -> bool:
	if _roof_host == null:
		return false
	# Reuse terrain probes across the camera-relative particle pool. Include
	# height in the key because the open roof and rooms below share X/Z.
	var cell := Vector3i((point / ROOF_CELL_SIZE).floor())
	if not _covered_cells.has(cell):
		var sample := (Vector3(cell) + Vector3.ONE * 0.5) * ROOF_CELL_SIZE
		var query := PhysicsRayQueryParameters3D.create(
			sample, sample + Vector3.UP * ROOF_PROBE_HEIGHT, TERRAIN_LAYER)
		_covered_cells[cell] = not _roof_host.get_world_3d().direct_space_state.intersect_ray(query).is_empty()
	return _covered_cells[cell]


## Perform the seed pool step for the positive snow.
func _seed_pool(center: Vector3) -> void:
	for index in _positions.size():
		_crt()
		_crt()
		var radius := 90.0 * pow(0.15000000596046448, (_crt() & 255) / 256.0)
		_radii[index] = radius
		_positions[index] = center + Vector3(_scatter() * radius, _scatter() * 30.0, _scatter() * radius)
		if _field != null:
			for draw in copies:
				var instance := index * copies + draw
				_batch.set_instance_transform(instance, Transform3D(Basis.IDENTITY, _positions[index]))
				# Compatibility packs custom data as half floats. Keep offsets in uniforms.
				_batch.set_instance_custom_data(instance, Color(mini(draw, 2), radius, 0.0, 0.0))
	if _field != null:
		_batch.visible_instance_count = _batch.instance_count
	_initialized = true


## Return the CRT from the current state.
func _crt() -> int:
	_seed = (_seed * 214013 + 2531011) & 0xffffffff
	return (_seed >> 16) & 32767


## Return a randomized offset within the effect’s configured range.
func _scatter() -> float:
	return (_crt() & 511) / 256.0 - 1.0


## Return the wrapped for the supplied arguments.
static func _wrapped(value: float, center: float, radius: float) -> float:
	var span := radius * 2.0
	if value < center - radius:
		return value + ceilf((center - radius - value) / span) * span
	if value > center + radius:
		return value - ceilf((value - center - radius) / span) * span
	return value
