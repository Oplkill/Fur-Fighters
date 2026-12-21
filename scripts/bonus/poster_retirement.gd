extends RefCounted
## World Quack SCPT84 retires the APOS816 callback through its A026 child.

const POSTER := &"apos_0816"
const RETIREMENT := &"apos_0818"

var retired := false
var _poster: PortSectionMotion
var _cue: Callable


## Connect the poster retirement to the authored world and the supplied global cue. Return false when
## its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, global_cue: Callable) -> bool:
	var source := world._placements.get(RETIREMENT) as PortPlacement
	_poster = world.placement_node(POSTER) as PortSectionMotion
	if source == null or source.actor_type != 0xa026 or source.parent_id != POSTER or _poster == null:
		return false
	_cue = global_cue
	world.bind_recipient(receive)
	return true


## Route an incoming message to the poster retirement. Return whether this receiver handled it.
func receive(target: StringName, message: int, _argument: int) -> bool:
	if target != RETIREMENT or message not in [6, 7]:
		return false
	if not retired:
		retired = true
		_poster.retire()
		if message == 6:
			_cue.call(120, _poster.global_position, 3)
	return true
