class_name PortWaterArea
extends Node3D
## Scene-owned water area logic for the Godot port.

const Grid := preload("res://scripts/environment/source_water_waves.gd")
const GpuGrid := preload("res://scripts/environment/gpu_water_waves.gd")

## Stable placement ID used to bind authored messages and saved progress.
@export var source_id: StringName
## Stable ID of the authored parent placement.
@export var source_parent_id: StringName
## Footprint used by the water area.
@export var footprint: Vector2
## Water tag used by the water area.
@export var water_tag: int
## Raw flags retained from the source placement. The owning actor defines the bits.
@export var source_flags: int
## World-space lower bound for pools above another playable floor.
@export var bottom_y := -INF
## For irregular waterways, the actual shoreline in the local XZ plane.
@export var shoreline: PackedVector2Array
## Entering this surface immediately freezes and kills the campaign player.
@export var lethal_ice := false

var wave_grid: Grid
var _notifier: VisibleOnScreenNotifier3D
var _wave_image: Image
var _wave_texture: ImageTexture


## Bind the vertex waves. Return whether the request succeeded. Return [code]false[/code] when
## [code]surface == null or not surface.mesh is PlaneMesh[/code].
func bind_vertex_waves(flags: int) -> bool:
	var surface := get_node_or_null("Surface") as MeshInstance3D
	if surface == null or not surface.mesh is PlaneMesh:
		return false
	var original := surface.get_active_material(0) as ShaderMaterial
	if original == null or original.shader.resource_path != "res://scripts/water_surface.gdshader":
		return false
	var grid: Grid = Grid.new() if DisplayServer.get_name() == "headless" else GpuGrid.new()
	if not grid.configure(footprint, flags):
		return false
	var cells := grid.dimensions - Vector2i.ONE
	if cells.x == 0 or cells.y == 0:
		return false
	wave_grid = grid
	var plane := surface.mesh.duplicate() as PlaneMesh
	plane.size = Vector2(cells) * grid.step
	plane.center_offset = Vector3(plane.size.x * 0.5, 0.0, plane.size.y * 0.5)
	plane.subdivide_width = cells.x - 1
	plane.subdivide_depth = cells.y - 1
	surface.mesh = plane

	var material := original.duplicate() as ShaderMaterial
	if grid is GpuGrid:
		material.set_shader_parameter(&"source_wave_heights", grid.bind_surface(self))
		material.set_shader_parameter(&"packed_heights", true)
	else:
		_wave_image = Image.create_from_data(grid.dimensions.x, grid.dimensions.y, false,
			Image.FORMAT_RF, grid.history.to_byte_array())
		_wave_texture = ImageTexture.create_from_image(_wave_image)
		material.set_shader_parameter(&"source_wave_heights", _wave_texture)
	material.set_shader_parameter(&"source_wave_step", grid.step)
	surface.material_override = material
	_notifier = VisibleOnScreenNotifier3D.new()
	_notifier.name = "SourceWaveVisibility"
	_notifier.aabb = AABB(Vector3(0.0, -0.5, 0.0), Vector3(plane.size.x, 1.0, plane.size.y))
	surface.add_child(_notifier)
	return true


## Report whether the impose vertex wave condition is satisfied.
func impose_vertex_wave(world_point: Vector3, amplitude: float, source_time: float) -> bool:
	return wave_grid != null and wave_grid.impulse(to_local(world_point), footprint, amplitude, source_time)


## Advance the vertex waves.
func advance_vertex_waves(units: float, force_rendered := false) -> void:
	if wave_grid == null or units <= 0.0 or (not force_rendered and not _notifier.is_on_screen()):
		return
	wave_grid.advance(units)
	if _wave_texture == null:
		return
	# The original normals use heights from before propagation, now in history.
	_wave_image.set_data(wave_grid.dimensions.x, wave_grid.dimensions.y, false,
		Image.FORMAT_RF, wave_grid.history.to_byte_array())
	_wave_texture.update(_wave_image)



## Test the contains column condition for the supplied state.
func contains_column(point: Vector3) -> bool:
	if point.y < bottom_y:
		return false
	var local := to_local(point)
	if not shoreline.is_empty():
		return Geometry2D.is_point_in_polygon(Vector2(local.x, local.z), shoreline)
	return local.x + 0.1 >= 0.0 and local.x - 0.1 < footprint.x \
		and local.z + 0.1 >= 0.0 and local.z - 0.1 < footprint.y


## Return the depth in for the supplied arguments.
static func depth_in(areas: Array[PortWaterArea], point: Vector3) -> float:
	var depth := -1000000.0
	for water in areas:
		if water.contains_column(point):
			depth = maxf(depth, water.global_position.y - point.y)
	return depth


## Return [code]{}[/code] when [code]is_zero_approx(direction.y)[/code].
static func crossing_in(areas: Array[PortWaterArea], from: Vector3, end: Vector3) -> Dictionary:
	var direction := end - from
	if is_zero_approx(direction.y):
		return {}
	var fraction := 1.0
	var hit: PortWaterArea
	var position := end
	for water in areas:
		var at := (water.global_position.y - from.y) / direction.y
		if at <= 0.0 or at >= fraction:
			continue
		var point := from + direction * at
		if water.contains_column(point):
			fraction = at
			position = point
			hit = water
	if hit == null:
		return {}
	return {"position": position, "normal": Vector3.UP * -signf(direction.y), "tag": hit.water_tag}
