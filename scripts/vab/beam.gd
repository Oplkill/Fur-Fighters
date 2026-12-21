extends MeshInstance3D
## Authored 7011 optics and endpoint-driven D9AC receiver.

const Crossing := preload("res://scripts/bosses/boss_crossing.gd")
const MASK := 8 | 32

## Strip material used by the beam.
@export var strip_material: ShaderMaterial
## Impact material used by the beam.
@export var impact_material: ShaderMaterial

## Segment record owned by the beam.
class Segment:
	var start: Vector3
	var end: Vector3
	var normal := Vector3.ZERO
	var solid := false

var path: Array[Segment] = []
var _mesh := ImmediateMesh.new()
var _player: PortCampaignPlayer
var _source: PortPlacement
var _pose: Transform3D
var _detector := Crossing.new()
var _submit: Callable
var _tint: Color
var _notify_contact: Callable


## Connect the beam to the supplied beam, the supplied detector, and the active player. Return false
## when its required bindings cannot be resolved.
func bind(beam: PortPlacement, detector: PortPlacement, player: PortCampaignPlayer,
		tracks: Array[PortScriptTrack], submit: Callable) -> bool:
	if beam == null or detector == null or beam.actor_type != 0x7011 or detector.actor_type != 0xd9ac 			or detector.parent_id != beam.source_id:
		return false
	_bind_source(beam, player)
	_submit = submit.bind(detector.source_id)
	return _detector.bind(detector, tracks, _pose.origin)


## Bind the contact.
func bind_contact(beam: PortPlacement, player: PortCampaignPlayer, notify: Callable) -> void:
	_bind_source(beam, player)
	_notify_contact = notify


## Bind the source. Update player, source, and pose.
func _bind_source(beam: PortPlacement, player: PortCampaignPlayer) -> void:
	_player = player
	_source = beam
	_pose = beam.global_transform
	var rgb := beam.parameters[2]
	_tint = Color8((rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255)
	mesh = _mesh


## Route an incoming message to the beam.
func receive(message: int) -> void:
	_detector.receive(message)


## Advance the beam by the supplied simulation ticks.
func advance(ticks: int, character: bool) -> void:
	path.clear()
	var start := _pose.origin
	var ray := _pose.basis.z * (_source.parameters[0] / 128.0)
	var finish := start + ray
	var space := get_world_3d().direct_space_state
	for bounces in 10:
		var surface := _surface(space, start, finish)
		var solid := not surface.is_empty()
		var contact := Vector3(surface["position"]) if solid else finish
		var receiver := _receiver(space, start, contact, character)
		var part := Segment.new()
		part.start = start
		part.end = contact
		part.solid = solid and receiver.is_empty()
		if part.solid:
			part.normal = surface["normal"]
			if part.normal.dot(ray) >= 0.0:
				part.normal = -part.normal
			part.end += part.normal * 0.001
		elif not receiver.is_empty():
			part.end = receiver["position"]
			if ticks > 0:
				if _notify_contact.is_valid():
					_notify_contact.call()
				else:
					_hurt(receiver, ray)
		path.append(part)
		finish = part.end
		if not part.solid or not int(surface["flags"]) & 0x1000:
			break
		ray = (ray - (finish - start)).bounce(part.normal)
		start = finish
		finish += ray
	var endpoint := path.back() as Segment
	_source.global_position = endpoint.end
	if _submit.is_valid():
		_detector.advance(endpoint.end, ticks, _submit)
	if DisplayServer.get_name() != "headless":
		_draw_beam()


## Return [code]{}[/code] when [code]start.is_equal_approx(finish)[/code].
func _surface(space: PhysicsDirectSpaceState3D, start: Vector3, finish: Vector3) -> Dictionary:
	if start.is_equal_approx(finish):
		return {}
	var query := PhysicsRayQueryParameters3D.create(start, finish, MASK)
	query.hit_back_faces = true
	var result := space.intersect_ray(query)
	if not result.is_empty():
		var body := result["collider"] as CollisionObject3D
		var face := int(result["face_index"])
		var values: PackedInt32Array = body.get_meta(&"prototype_face_flags", PackedInt32Array())
		var fallback := 0x1000 if body.collision_layer & 32 else 0x400
		result["flags"] = values[face] if face in range(values.size()) else fallback
	return result


## Resolve the damage or message receiver for the current actor.
func _receiver(space: PhysicsDirectSpaceState3D, start: Vector3, finish: Vector3, character: bool) -> Dictionary:
	if _player.combat == null or start.is_equal_approx(finish):
		return {}
	var mask := 0 if _notify_contact.is_valid() else _player.combat.receiver_collision_mask
	if character and _player.health > 0:
		mask |= _player.collision_layer
	var excluded: Array[RID] = []
	if not character or _player.health <= 0:
		excluded.append(_player.get_rid())
	if mask == 0:
		return {}
	var query := PhysicsRayQueryParameters3D.create(start, finish, mask, excluded)
	query.collide_with_areas = true
	query.hit_from_inside = true
	return space.intersect_ray(query)


## Update source actor, receiver, and amount.
func _hurt(hit: Dictionary, aim: Vector3) -> void:
	var packet := PortDamagePacket.new()
	packet.source_actor = _source
	packet.receiver = _player.combat._hit_receiver(hit, false)
	packet.amount = 4
	packet.category = 9
	packet.position = hit["position"]
	packet.direction = aim.normalized()
	packet.surface_normal = hit["normal"]
	packet.deliver()


## Draw the beam.
func _draw_beam() -> void:
	var eye := _player.view.global_transform
	var width := _source.parameters[1] / 128.0
	_mesh.clear_surfaces()
	_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, strip_material)
	for part in path:
		var travel := part.end - part.start
		var side_a := (eye.origin - part.start).cross(travel).normalized()
		var side_b := (eye.origin - part.end).cross(travel).normalized()
		if side_a.is_zero_approx():
			side_a = eye.basis.x
		if side_b.is_zero_approx():
			side_b = eye.basis.x
		_strip(part, side_a, side_b, width * 0.2, 255)
		_strip(part, side_a, side_b, width * 0.6, 48)
	_mesh.surface_end()
	_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, impact_material)
	for part in path:
		var right := eye.basis.x
		var up := eye.basis.y
		if part.solid:
			var guide := Vector3.RIGHT if absf(part.normal.y) >= maxf(absf(part.normal.x), absf(part.normal.z)) else Vector3.UP
			right = guide.cross(part.normal).normalized()
			up = right.cross(part.normal).normalized()
		_endpoint(part.end, right, up, width * (1.0 if part.solid else 1.5), 255)
		_endpoint(part.end, right, up, width * (2.0 if part.solid else 2.5), 96 if part.solid else 48)
	_mesh.surface_end()


## Perform the strip step for the beam.
func _strip(part: Segment, a: Vector3, b: Vector3, width: float, intensity: int) -> void:
	_quad([part.start + a * width, part.start - a * width, part.end + b * width, part.end - b * width], intensity)


## Perform the endpoint step for the beam.
func _endpoint(point: Vector3, right: Vector3, up: Vector3, width: float, intensity: int) -> void:
	var a := right * width
	var b := up * width
	_quad([point - a - b, point + a - b, point - a + b, point + a + b], intensity)


## Perform the quad step for the beam.
func _quad(corners: Array[Vector3], intensity: int) -> void:
	var tint := _tint * (intensity / 255.0)
	tint.a = 1.0
	for corner in [0, 1, 2, 2, 1, 3]:
		_mesh.surface_set_color(tint)
		_mesh.surface_set_uv(Vector2(corner & 1, corner >> 1))
		_mesh.surface_add_vertex(corners[corner])
