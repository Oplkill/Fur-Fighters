class_name PortArenaMap
extends Node3D
## Editable arena scene with authored spawn markers, water volumes and shared machinery.

const ArenaLogic := preload("res://scripts/arena/arena_logic.gd")
const WetFootprints := preload("res://scripts/environment/wet_footprints.gd")
const BulletMarks := preload("res://scripts/environment/bullet_marks.gd")
const LevelSky := preload("res://scripts/environment/level_sky.gd")
const BotNavigation := preload("res://scripts/arena/arena_navigation.gd")
const SurfaceFrames := preload("res://scripts/materials/surface_frame_player.gd")

## Canonical arena key used by the lobby and multiplayer session.
@export var arena_key: StringName
## Display title for the arena.
@export var arena_title: String
## Spawns used by this scene, in authored order.
@export var spawns: Array[Marker3D]
## Optional explicit bases for addon maps; recovered arenas retain their original selection.
var ctf_bases := PackedVector3Array()

@onready var logic := get_node_or_null("ArenaLogic") as ArenaLogic
var _waters: Array[PortWaterArea] = []
var _launch_volumes: Array[PortCurrentVolume] = []
var _footprints: Dictionary[int, WetFootprints] = {}
var _bullet_marks := BulletMarks.new()
var _surface_wave_time := 0.0
var bot_navigation: BotNavigation
var _surface_frames := SurfaceFrames.new()


## Run after editable geometry has reconciled individual pieces with their
## source collision. An earlier scale looks like an edit to every piece and
## transforms matching triangles twice, leaving holes in the dojo floor.
func _scale_dojo() -> void:
	for path in ["Geometry", "GeometryParts", "Collision", "ArenaLogic", "Water"]:
		var layer := get_node(path) as Node3D
		layer.transform = layer.transform.scaled(Vector3.ONE * 0.5)
	_add_roof_supports($Geometry)
	_add_roof_supports($GeometryParts)
	for spawn in spawns:
		spawn.position *= 0.5
	var items := get_node_or_null("ArenaEquipment/Equipment")
	if items != null:
		for pickup: Node3D in items.get_children():
			pickup.position *= 0.5


## Rocket jumps can reach the upper tiled roofs. These faces have no movement
## collider in the map. Use only the visible batch, leaving scenery and water open.
func _add_roof_supports(layer: Node3D) -> void:
	for piece: MeshInstance3D in layer.find_children("*", "MeshInstance3D", true, false):
		if not piece.visible or piece.mesh == null:
			continue
		var faces := PackedVector3Array()
		for surface in piece.mesh.get_surface_count():
			var material := piece.get_active_material(surface)
			if material == null or material.resource_name.get_slice(":", 0) != "dojo_roof1":
				continue
			var arrays := piece.mesh.surface_get_arrays(surface)
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			var count := vertices.size() if indices.is_empty() else indices.size()
			for i in range(0, count, 3):
				var a := vertices[i if indices.is_empty() else indices[i]]
				var b := vertices[i + 1 if indices.is_empty() else indices[i + 1]]
				var c := vertices[i + 2 if indices.is_empty() else indices[i + 2]]
				if (c - a).cross(b - a).normalized().y < 0.6:
					continue
				# Lower tiles below 80 in source units already have collision.
				var height := (piece.transform * ((a + b + c) / 3.0)).y
				if height < 80.0:
					continue
				faces.append_array(PackedVector3Array([a, b, c]))
		if faces.is_empty():
			continue
		var support := StaticBody3D.new()
		support.name = "DojoSupport"
		support.collision_layer = 1 | 2 | 8
		support.collision_mask = 0
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(faces)
		shape.backface_collision = true
		var collider := CollisionShape3D.new()
		collider.shape = shape
		support.add_child(collider)
		piece.add_child(support)


## Called exclusively by the host when it spawns its first bot, never by campaign or clients.
func ensure_bot_navigation() -> BotNavigation:
	if not is_instance_valid(bot_navigation):
		bot_navigation = BotNavigation.new()
		bot_navigation.name = "BotNavigation"
		add_child(bot_navigation)
		bot_navigation.build(self)
	return bot_navigation


## Initialize the arena map after its scene children become available.
func _ready() -> void:
	if arena_key == &"final_d2":
		_scale_dojo()
	LevelSky.bind(self, arena_key)
	if logic != null:
		if arena_key == &"final_dm":
			_fill_aquariums()
		logic.bind(arena_key, $Geometry)
		_bind_launch_volumes()
	_surface_frames.bind(arena_key, self)
	var water_layer := get_node_or_null("Water")
	if water_layer != null:
		for water: PortWaterArea in water_layer.get_children():
			_waters.push_front(water)
			water.bind_vertex_waves(water.source_flags)
	set_physics_process(not _waters.is_empty() or not _surface_frames._bindings.is_empty())


## The gallery has two end tanks, two high wings and a deep central window.
## Share each tank's inner glass bounds between swimming, fish and presentation.
func _fill_aquariums() -> void:
	var extra := {
		&"apos_0048": AABB(Vector3(45.65, 36.05, -30.8), Vector3(11.28, 23.7, 30.6)),
		&"apos_0049": AABB(Vector3(45.65, 52.0, -69.95), Vector3(10.9, 7.75, 39.15)),
		&"apos_0050": AABB(Vector3(45.65, 52.0, -0.2), Vector3(10.4, 7.75, 39.25)),
	}
	var tint := StandardMaterial3D.new()
	tint.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	tint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tint.albedo_color = Color(0.08, 0.65, 0.8, 0.25)
	tint.cull_mode = BaseMaterial3D.CULL_DISABLED
	for shoal in logic.get_node("FishShoals").get_children():
		if extra.has(shoal.source_id):
			shoal.aquarium_bounds = extra[shoal.source_id]
		var bounds: AABB = shoal.aquarium_bounds
		if not bounds.has_volume():
			continue
		var water := PortWaterArea.new()
		water.source_id = shoal.source_id
		water.position = bounds.position + Vector3.UP * bounds.size.y
		water.footprint = Vector2(bounds.size.x, bounds.size.z)
		water.bottom_y = bounds.position.y
		add_child(water)
		_waters.append(water)
		var volume := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = bounds.size
		volume.mesh = box
		volume.material_override = tint
		volume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		volume.position = bounds.get_center() - water.position
		water.add_child(volume)


## Resolve the requested spawn index to an authored transform.
func spawn_pose(slot: int) -> Transform3D:
	return spawns[posmod(slot, spawns.size())].global_transform


## Bind wet footprints and world impact marks. Supply the arena water queries when the map has water
## volumes.
func bind_player_water(player: PortCampaignPlayer) -> void:
	if logic != null:
		player.bind_lift_supports(logic._world._machinery.values())
	player.space_character_voice = false
	var footprints := WetFootprints.new()
	footprints.bind(player, water_depth)
	_footprints[player.get_instance_id()] = footprints
	set_physics_process(true)
	if player.combat != null:
		player.combat.set_surface_marks(_bullet_marks)
	if not _launch_volumes.is_empty():
		player.bind_water(water_depth, _launch_acceleration, true)
	elif not _waters.is_empty():
		player.bind_water(water_depth, Callable())
	if _waters.is_empty():
		return
	if player.combat != null:
		player.combat.set_projectile_water_provider(water_depth, water_crossing)


## The five fan jets in final_dm use oriented force boxes, independent of water.
## Keep the box under its marker so editor changes also move the launch zone.
func _bind_launch_volumes() -> void:
	for marker: PortPlacement in logic._world._placements.values():
		if marker.actor_type != 0x8a97 or marker.flags != 5:
			continue
		var jet := PortCurrentVolume.new()
		var params := marker.parameters
		jet.source_id = marker.source_id
		jet.footprint = Vector3(params[0], params[1], params[2]) / 128.0
		jet.strength = params[3] / 128.0 * 0.06
		marker.add_child(jet)
		_launch_volumes.append(jet)


## Apply the fan force to each avatar only while its bounds overlap a jet.
func _launch_acceleration(point: Vector3, bounds_height: float) -> Vector3:
	var acceleration := Vector3.ZERO
	for jet in _launch_volumes:
		acceleration += jet.acceleration_at(point, bounds_height)
	return acceleration


## Return the largest positive depth reported by the arena water volumes at the point.
func water_depth(point: Vector3) -> float:
	return PortWaterArea.depth_in(_waters, point)


## Resolve a crossing with the arena water surfaces along the supplied segment.
func water_crossing(from: Vector3, end: Vector3) -> Dictionary:
	return PortWaterArea.crossing_in(_waters, from, end)


## Apply a projectile contact to all wave-enabled water volumes.
func impose_water_impulse(point: Vector3, amplitude: float) -> void:
	for water in _waters:
		water.impose_vertex_wave(point, amplitude, _surface_wave_time)


## Run the arena map update on the physics clock.
func _physics_process(delta: float) -> void:
	_surface_frames.advance(delta)
	_surface_wave_time += delta * 30.0
	for water in _waters:
		water.advance_vertex_waves(delta * 30.0)
	for id in _footprints.keys():
		if is_instance_id_valid(id):
			_footprints[id].advance(delta * 30.0)
		else:
			_footprints.erase(id)
