extends Node3D
## Presents authored story actors that have no map-specific presentation owner.

const StoryActor := preload("res://scripts/machinery/story_actor.gd")
const SecurityActor := preload("res://scripts/world_quack/security_actor.gd")
const ProjectedActor := preload("res://scripts/bosses/gwynth_cast.gd")
const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const PROJECTION_MEDIA := "res://generated/bosses/newyk_bs/manifest.json"
const VILLAGE_SPEAKER := 0x800

var _world: PortAuthoredWorld
var _actors: Array[StoryActor] = []
var _projections: Array[ProjectedActor] = []
var _tick_credit := 0.0
var _settle_villagers := false


## Bind editable actors to their source messages after the level's specialized owners are ready.
func bind(world: PortAuthoredWorld) -> void:
	_world = world
	_settle_villagers = world._level_key == &"homew_hb"
	var projection_rates: Array = []
	for node in get_children():
		if node is StoryActor:
			if node.bind(world) and world.bind_live_placement(node.placement_id, node):
				_actors.append(node)
			else:
				_report_unbound(node)
		elif node is ProjectedActor:
			var marker := world._placements.get(node.source_id) as PortPlacement
			if projection_rates.is_empty():
				projection_rates = Dialogue.read_object(PROJECTION_MEDIA).get("general_rates", [])
			if marker == null or marker.actor_type != ProjectedActor.GENERAL or projection_rates.size() != 4:
				_report_unbound(node)
				continue
			node.actor_type = marker.actor_type
			node.flags = marker.flags
			node.parameters = marker.parameters
			if node.configure(projection_rates, Transform3D.IDENTITY) and world.bind_live_placement(node.source_id, node):
				_projections.append(node)
			else:
				_report_unbound(node)


## Resolve standing villagers once the map collision is present in the physics space.
## Sleeping, attached and scripted actors keep their authored origins.
func _ground_villagers() -> void:
	for actor in _actors:
		if actor.actor_type != 0xe195 or not actor.visible or not (actor.flags & VILLAGE_SPEAKER) \
				or actor.mode != StoryActor.Mode.IDLE or actor._live_parent != null:
			continue
		var origin := actor.global_position
		var query := PhysicsRayQueryParameters3D.create(origin + Vector3.UP * 0.1,
			origin + Vector3.DOWN * 5.0, 1)
		# A villager's own shot receiver also blocks player movement.
		var excluded: Array[RID] = []
		for body: CollisionObject3D in actor.find_children("*", "CollisionObject3D", true, false):
			excluded.append(body.get_rid())
		query.exclude = excluded
		var hit := actor.get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty() and hit.collider is StaticBody3D and hit.normal.y >= 0.7:
			actor.global_position.y = hit.position.y


## Advance the source animation clock and retain message-driven visibility.
func advance(delta: float) -> void:
	if _settle_villagers:
		_settle_villagers = false
		_ground_villagers()
	_tick_credit += delta * 30.0
	var ticks := floori(_tick_credit)
	_tick_credit -= ticks
	if ticks == 0:
		return
	for actor in _actors:
		if actor is SecurityActor:
			actor.step_security(ticks, _world, 0)
		else:
			actor.step(ticks, _world)
	for projection in _projections:
		for tick in ticks:
			projection.tick(Transform3D.IDENTITY, _world._receive)


## Hide an invalid binding so an unposed model cannot interfere with the level.
func _report_unbound(actor: Node3D) -> void:
	actor.hide()
	push_error("Could not bind story NPC at %s." % actor.get_path())
