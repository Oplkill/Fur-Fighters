extends Node3D
## Authoritative APOS/SCPT mechanism runner for FluffMatch levels.

const FishShoals := preload("res://scripts/environment/fish_shoals.gd")
const Butterflies := preload("res://scripts/environment/butterflies.gd")
const PipeJets := preload("res://scripts/machinery/pipe_jets.gd")
const Particles := preload("res://scripts/machinery/scripted_particles.gd")
const DirectionalParticles := preload("res://scripts/environment/directional_particles.gd")
const AttachedSprites := preload("res://scripts/environment/attached_sprites.gd")
const Snow := preload("res://scripts/environment/positive_snow.gd")
const PIPE_STATE := &"_pipe_jets"
const WEATHER_STATE := &"_weather_flashes"

## Authored command tracks routed to placements by stable IDs.
@export var script_tracks: Array[PortScriptTrack] = []

var _world: PortAuthoredWorld
var _sections: Dictionary[StringName, PortSectionMotion] = {}
var _active_players: Array[PortCampaignPlayer] = []
var _butterflies := Butterflies.new()
var _pipe_jets := PipeJets.new()
var _pipe_particles := Particles.new()
var _directional_particles := DirectionalParticles.new()
var _attached_sprites := AttachedSprites.new()
var _snow := Snow.new()


## Connect the arena logic to the supplied arena key and the editable geometry.
func bind(arena_key: StringName, geometry: Node3D) -> void:
	_world = PortAuthoredWorld.new(arena_key, $Placements, script_tracks, geometry, self, [],
		null, PackedInt32Array(), PackedStringArray(), null, null, null, true,
		geometry.get_parent().get_node_or_null("PhysicalObjects"))
	var shoals := get_node_or_null("FishShoals") as FishShoals
	if shoals != null and not shoals.bind(_world, func() -> Array: return _active_players):
		push_error("Invalid %s FluffMatch shoal mapping." % arena_key)
	if not _butterflies.bind(arena_key, self, $Placements.get_children(), geometry.get_parent() as Node3D):
		push_error("Missing authored 592F presentation on %s." % arena_key)
	if not _snow.bind(self, _world._placements, true):
		push_error("Invalid source A56C weather chain on %s." % arena_key)
	_pipe_jets.bind(geometry.get_parent() as Node3D, _world, null, _pipe_particles,
		func() -> Array: return _active_players)
	_pipe_particles.bind_weather(self, _world, func() -> Array: return _active_players)
	if not _directional_particles.bind(arena_key, self, $Placements.get_children(), _world.placement_node):
		push_error("Missing source F401 binding on %s." % arena_key)
	elif not _directional_particles.sources.is_empty():
		_world.bind_recipient(_directional_particles.receive)
	if not _attached_sprites.bind(arena_key, self, $Placements.get_children(), _world.placement_node):
		push_error("Missing source textured-card binding on %s." % arena_key)
	elif not _attached_sprites.sources.is_empty():
		_world.bind_recipient(_attached_sprites.receive)
	for section in _world._machinery.values():
		_sections[section.placement_id] = section


## Advance the arena logic for the supplied frame interval.
func advance(delta: float, players: Dictionary[int, PortCampaignPlayer]) -> void:
	_active_players.clear()
	var roots := PackedVector3Array()
	for player in players.values():
		if player.health > 0:
			_active_players.append(player)
			roots.append(player.rescue_pose().origin)
	_world.advance(Vector3.ZERO, delta, false, 0, 0, roots, _active_players)
	_pipe_jets.advance(delta)


## Update the local presentation of arena machinery independently of authoritative simulation.
func advance_visuals(delta: float, players: Dictionary[int, PortCampaignPlayer], camera: Camera3D,
		replica: bool) -> void:
	if not _butterflies.samples.is_empty():
		var roots := PackedVector3Array()
		for player in players.values():
			if player.health > 0:
				roots.append(player.rescue_pose().origin)
		var origins := roots.duplicate()
		origins.append(camera.global_position)
		_butterflies.advance(delta * 30.0, roots, origins)
	if replica:
		_pipe_jets.advance_replica(delta)
	_pipe_particles.advance(camera.global_position, camera.global_transform, delta)
	_directional_particles.advance(delta * 30.0, camera.global_basis)
	_attached_sprites.advance(camera.global_transform)
	_snow.advance(camera.global_transform, delta * 30.0)


## Collect the current transforms and visibility of authored sections for replication.
func snapshot() -> Dictionary:
	var state: Dictionary = {}
	for id in _sections:
		state[id] = _sections[id].arena_state()
	var pipes := _pipe_jets.presentation_state()
	if not pipes.is_empty():
		state[PIPE_STATE] = pipes
	var flashes := _pipe_particles.weather.presentation_state()
	if not flashes.is_empty():
		state[WEATHER_STATE] = flashes
	return state


## Apply received section transforms and visibility to the local arena scene.
func receive_snapshot(state: Dictionary) -> void:
	var flashes: Variant = state.get(WEATHER_STATE, {})
	if flashes is Dictionary:
		_pipe_particles.weather.restore_presentation(flashes)
	var pipes: Variant = state.get(PIPE_STATE, [])
	if pipes is Array:
		_pipe_jets.set_replica_presentation(pipes)
	for id in state:
		var section := _sections.get(id) as PortSectionMotion
		var pose: Variant = state[id]
		if section != null and pose is Array and pose.size() == 4 and pose[0] is Transform3D and pose[0].is_finite():
			section.apply_arena_state(pose)
