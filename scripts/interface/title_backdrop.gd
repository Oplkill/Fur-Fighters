extends Node3D
## Source title geometry and SCPT shots behind the Godot catalog.

const DirectionalParticles := preload("res://scripts/environment/directional_particles.gd")
const Snow := preload("res://scripts/environment/positive_snow.gd")

## Authored command tracks routed to placements by stable IDs.
@export var script_tracks: Array[PortScriptTrack]

@onready var camera: Camera3D = $Camera

var _world: PortAuthoredWorld
var _directional_particles := DirectionalParticles.new()
var _snow := Snow.new()
var _shot: PortPlacement
var _relative: Transform3D
var _age := 0.0
var _end := 0.0


## Initialize the title backdrop after its scene children become available.
func _ready() -> void:
	var exits: Array[PortCampaignExit] = []
	_world = PortAuthoredWorld.new(&"front", $Placements, script_tracks, $Geometry, null,
		exits, null, PackedInt32Array(), PackedStringArray(), null, $Machinery)
	_world.bind_recipient(_receive)
	if not _snow.bind(self, _world._placements, true):
		push_error("Missing source A56C binding on the title stage.")
	if _directional_particles.bind(&"front", self, $Placements.get_children(), _world.placement_node):
		_world.bind_recipient(_directional_particles.receive)
	else:
		push_error("Missing source F401 binding on the title stage.")
	advance(1.0 / 30.0)


## Update the title backdrop once per rendered frame.
func _process(delta: float) -> void:
	advance(delta)


## Advance the title backdrop for the supplied frame interval. Advance camera.
func advance(delta: float) -> void:
	_world.advance(Vector3.ZERO, delta, false)
	_directional_particles.advance(delta * 30.0, camera.global_basis)
	if _shot != null:
		_advance_camera(delta)
	_snow.advance(camera.global_transform, delta * 30.0)


## Advance the camera. Update age, origin, and shot.
func _advance_camera(delta: float) -> void:
	_age += delta * 30.0
	var target := _world.placement_node(_shot.parent_id)
	var pose := target.global_transform * _relative if target != null and _shot.flags & 2 else _shot.global_transform
	var duration := maxf(1.0, _shot.parameters[0])
	pose.origin -= pose.basis.x * (_shot.parameters[1] / 128.0) * minf(1.0, _age / duration)
	var direction := target.global_position - pose.origin if target != null and _shot.flags & 1 else pose.basis.z
	if direction.length_squared() > 0.0001:
		var up := Vector3.BACK if absf(direction.normalized().dot(Vector3.UP)) > 0.98 else Vector3.UP
		camera.look_at_from_position(pose.origin, pose.origin + direction, up)
	if _end > 0.0 and _age >= _end:
		_shot = null


## Route an incoming message to the title backdrop. Return whether this receiver handled it.
func _receive(id: StringName, message: int, _argument: int) -> bool:
	var actor: PortPlacement = _world._placements.get(id)
	if actor == null or actor.actor_type != 0x6de3:
		return false
	if message == 6:
		_shot = actor
		_age = 0.0
		_end = 0.0 if actor.flags & 64 else maxf(1.0, actor.parameters[0])
		var parent := _world.placement_node(actor.parent_id)
		if parent != null:
			_relative = parent.global_transform.affine_inverse() * actor.global_transform
	elif message == 7 and _shot == actor:
		_shot = null
	return true
