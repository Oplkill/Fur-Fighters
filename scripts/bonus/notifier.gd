extends RefCounted
## CAD9 m6 selects a shared bonus. Six native 8F38 children use the late boss predicate.

## Notifies listeners of the discovered event.
signal discovered(key: StringName)

const Unlocks := preload("res://scripts/bonus/unlocks.gd")
const ANNOUNCEMENT := &"LNG_00257"
const BOSS_ID := "final_bs"

var path := Unlocks.PATH
var recording := true
var selectors: Dictionary[StringName, int] = {}


## Connect the notifier to the source placements. Return false when its required bindings cannot be
## resolved.
func bind(placements: Dictionary[StringName, PortPlacement]) -> bool:
	for actor in placements.values():
		if actor.actor_type != 0xcad9:
			continue
		var selector := int(actor.parameters[0])
		if selector < 0 or selector >= Unlocks.SELECTORS.size():
			return false
		selectors[actor.source_id] = selector
	return true


## Initialize completion.
func initialize_completion(placements: Dictionary[StringName, PortPlacement],
		completed: PackedStringArray, receive_message: Callable) -> void:
	if selectors.is_empty() or BOSS_ID not in completed:
		return
	# Source world6/stage4 selects level58. The startup dispatcher walks APOS in reverse.
	var ids := placements.keys()
	ids.reverse()
	for id: StringName in ids:
		var gate := placements[id]
		if gate.actor_type == 0x8f38 and gate.flags == 2 and gate.parameters[0] == 6 \
				and gate.parameters[1] == 4 and selectors.has(gate.parent_id):
			receive_message.call(gate.parent_id, 6, 0)


## Route an incoming message to the notifier. Return whether this receiver handled it.
func receive(target: StringName, message: int, _argument: int) -> bool:
	if not selectors.has(target) or message == 42:
		return false
	if recording and message == 6 and Unlocks.unlock(selectors[target], path):
		discovered.emit(ANNOUNCEMENT)
	return true
