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

@onready var logic := get_node_or_null("ArenaLogic") as ArenaLogic
var _waters: Array[PortWaterArea] = []
var _footprints: Dictionary[int, WetFootprints] = {}
var _bullet_marks := BulletMarks.new()
var _surface_wave_time := 0.0
var bot_navigation: BotNavigation
var _surface_frames := SurfaceFrames.new()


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
	LevelSky.bind(self, arena_key)
	if logic != null:
		logic.bind(arena_key, $Geometry)
	_surface_frames.bind(arena_key, self)
	var water_layer := get_node_or_null("Water")
	if water_layer != null:
		for water: PortWaterArea in water_layer.get_children():
			_waters.push_front(water)
			water.bind_vertex_waves(water.source_flags)
	set_physics_process(not _waters.is_empty() or not _surface_frames._bindings.is_empty())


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
	if _waters.is_empty():
		return
	player.bind_water(water_depth, Callable())
	if player.combat != null:
		player.combat.set_projectile_water_provider(water_depth, water_crossing)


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
