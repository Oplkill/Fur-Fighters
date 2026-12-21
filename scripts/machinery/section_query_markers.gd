extends RefCounted
## 83A3 marks only its actual parent section on the first update.

const FAMILY := 0x83a3
const SUPPRESS_SPECIAL := 0x800

var _pending: Dictionary[StringName, StringName] = {}
var _section_flags: Dictionary[StringName, int] = {}


## Connect the section query markers to the source placements.
func bind(placements: Dictionary[StringName, PortPlacement]) -> void:
	for marker: PortPlacement in placements.values():
		if marker.actor_type == FAMILY and placements.has(marker.parent_id):
			_pending[marker.source_id] = marker.parent_id


## Advance the section query markers through the current update.
func advance() -> void:
	for owner: StringName in _pending.values():
		_section_flags[owner] = _section_flags.get(owner, 0) | SUPPRESS_SPECIAL
	_pending.clear()


## Return whether the section query markers allows.
func allows(owner: StringName, special: bool) -> bool:
	return not special or not bool(int(_section_flags.get(owner, 0)) & SUPPRESS_SPECIAL)
