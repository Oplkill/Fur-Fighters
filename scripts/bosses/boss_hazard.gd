extends RefCounted
## 12E4 source hurt volume, category mapping and update cadence.

const CATEGORIES := [0, 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 21]

var actor: PortPlacement
var armed: bool
var enabled: bool
var _period: int
var _clock: int


## Initialize the boss hazard from the source record.
func _init(source: PortPlacement) -> void:
	actor = source
	_period = ((actor.flags >> 4) & 15) * 4 + 1
	_clock = _period
	armed = bool(actor.flags & 0x200)
	enabled = not bool(actor.flags & 0x400)


## Route an incoming message to the boss hazard.
func receive(message: int) -> void:
	if enabled and message in [6, 7]:
		armed = message == 6
	if message in [17, 18]:
		enabled = message == 17


## Run one simulation update for the boss hazard.
func tick(player: PortCampaignPlayer, bounds: Array, live_pose: Variant = null,
		allow_freeze := true) -> void:
	if advance_tick():
		affect(player, bounds, live_pose, allow_freeze)


## Advance the tick. Return [code]false[/code] when [code]_clock > 0[/code].
func advance_tick() -> bool:
	_clock -= 1
	if _clock > 0:
		return false
	_clock = _period
	return armed


## Update amount, category, and source actor.
func affect(player: PortCampaignPlayer, bounds: Array, live_pose: Variant = null,
		allow_freeze := true) -> void:
	if player.health <= 0 or bounds.size() != 6:
		return
	var parameters := actor.parameters
	if parameters[3] < 0 or parameters[3] >= CATEGORIES.size() or (not allow_freeze and CATEGORIES[parameters[3]] == 0x11):
		return
	var root := player.global_position + Vector3.UP * 0.5
	var frame: Transform3D = live_pose if live_pose is Transform3D else actor.global_transform
	var point := frame.affine_inverse() * root
	var p := parameters
	if (
		point.x + bounds[1] < -p[0] / 128.0 or point.x + bounds[0] > 0.0
		or point.y + bounds[3] < 0.0 or point.y + bounds[2] > p[1] / 128.0
		or point.z + bounds[5] < 0.0 or point.z + bounds[4] > p[2] / 128.0
	):
		return
	var center := frame * (Vector3(-p[0], p[1], p[2]) / 256.0)
	var packet := PortDamagePacket.new()
	packet.amount = (9999 if actor.flags & 0x100 else actor.flags & 15) - (8 if actor.flags & 0x800 else 0)
	packet.category = CATEGORIES[p[3]]
	packet.source_actor = actor
	packet.receiver = player
	packet.position = root
	packet.direction = center - root
	packet.deliver()
