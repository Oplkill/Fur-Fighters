extends RefCounted
## BF19 pursuit states and its original static 20200 trace.

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const MASK := 2048
const SOURCE_PI := 3.1415927410125732
const SOURCE_TAU := 2.0 * SOURCE_PI

## Lifecycle states of the Dustee.
enum State { OFF = 0, PURSUING = 1, TURNING = 2 }

var _root: PortSectionMotion
var _source: PortPlacement
var _player: PortCampaignPlayer
var _excluded: Array[RID] = []
var _state := State.OFF
var _remembered_turn := 0.0


## Connect the Dustee to the authored world, the active player, and the supplied queries. Return
## false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer,
		queries: Node3D) -> bool:
	_source = world._placements.get(&"apos_0292")
	_root = world.placement_node(&"apos_0292") as PortSectionMotion
	if _source == null or _source.actor_type != 0xbf19 or _root == null:
		return false
	_player = player
	_state = State.PURSUING if _source.flags & 1 else State.OFF
	_excluded.assign(queries.get_meta(&"dynamic_query_rids", []))
	return true


## Route an incoming message to the Dustee.
func receive(message: int) -> void:
	if message in [6, 7]:
		_state = State.PURSUING if message == 6 else State.OFF


## Advance the Dustee by the supplied source time interval.
func advance(units: float) -> void:
	if _state == State.OFF or _root._retired or _player.health <= 0 or units <= 0.0:
		return
	var source := _root.global_transform
	var position := source.origin
	var toward := _player.rescue_pose().origin - position
	var yaw := atan2(source.basis.z.x, source.basis.z.z)
	var error := _turn_angle(atan2(toward.x, toward.z) - yaw)
	var p := _source.parameters
	var speed := p[1] / 128.0
	var rate := p[2] * SOURCE_PI / (128.0 * 180.0)
	var turn := clampf(error, -rate * units, rate * units)
	var advance_rate := 0.0
	if Motion.approximate_distance(toward) >= p[3] / 128.0:
		var hit := _trace(position, position + _heading(yaw) * (speed * units))
		if _state == State.PURSUING:
			advance_rate = speed
			if not hit.is_empty():
				_remembered_turn = _wall_turn(toward, hit.normal, yaw, rate)
				turn = 0.0
				_state = State.TURNING
			elif absf(error) >= SOURCE_PI * 0.5:
				advance_rate = 0.0
				_remembered_turn = turn
				_state = State.TURNING
			elif not _trace(position, position + _heading(yaw + turn) * (speed * units)).is_empty():
				turn = 0.0
				_remembered_turn = 0.0
			else:
				_remembered_turn = turn
		elif not hit.is_empty():
			_remembered_turn = _wall_turn(toward, hit.normal, yaw, rate)
			turn = _remembered_turn
		elif absf(error) >= SOURCE_PI * 0.5:
			turn = _remembered_turn
		else:
			_state = State.PURSUING
			turn = 0.0
	yaw += turn
	var next := position + _heading(yaw) * (advance_rate * units)
	var obstruction := _trace(position, next)
	if not obstruction.is_empty():
		next = obstruction.position + obstruction.normal * 0.001
	_root.global_transform = Transform3D(Basis(Vector3.UP, yaw), next)


## Trace the supplied segment against the relevant physics layers. An empty result means the trace
## found no contact.
func _trace(start: Vector3, end: Vector3) -> Dictionary:
	if start.is_equal_approx(end):
		return {}
	var query := PhysicsRayQueryParameters3D.create(start, end, MASK, _excluded)
	query.hit_back_faces = true
	return _root.get_world_3d().direct_space_state.intersect_ray(query)


## Return the wall turn for the supplied arguments.
func _wall_turn(toward: Vector3, normal: Vector3, yaw: float, rate: float) -> float:
	var slide := toward.slide(normal)
	return clampf(_turn_angle(atan2(slide.x, slide.z) - yaw), -rate, rate)


## Wrap or quantize a turn for the source orientation calculation.
func _turn_angle(angle: float) -> float:
	var word := int((angle + SOURCE_PI) * 65536.0 / SOURCE_TAU) & 65535
	return word * SOURCE_TAU / 65536.0 - SOURCE_PI


## Return the heading for the supplied arguments.
func _heading(yaw: float) -> Vector3:
	return Vector3(sin(yaw), 0.0, cos(yaw))
