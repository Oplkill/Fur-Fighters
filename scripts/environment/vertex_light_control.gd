extends RefCounted
## D9FC descriptor writes are independent of the render material provider.

## Reports the descriptor index and its new vertex-light intensity.
signal descriptor_changed(index: int, intensity: int)

const DATA := "res://scenes/light_descriptors/%s.tres"
const Math := preload("res://scripts/combat/shot_math.gd")

## Working values associated with one imported vertex-light descriptor.
class DescriptorState:
	var intensity: int
	var mode := 0
	var auxiliary: int
	var phase := 0

## Authored link from a placement to its target descriptor.
class Switch:
	var target: int
	var on_value: int
	var off_value: int
	var captured: int

var bank: PortVertexLightBank
var states: Array[DescriptorState] = []
var _switches: Dictionary[StringName, Switch] = {}


## Connect the vertex light control to the map key and the source placements. Return false when its
## required bindings cannot be resolved.
func bind(key: StringName, placements: Array) -> bool:
	var sources: Array[PortPlacement] = []
	for node in placements:
		var actor := node as PortPlacement
		if actor != null and actor.actor_type == 0xd9fc:
			sources.append(actor)
	if sources.is_empty():
		return true
	bank = load(DATA % key) as PortVertexLightBank
	if bank == null or bank.level_key != key:
		return false
	for descriptor in bank.descriptors:
		var state := DescriptorState.new()
		state.intensity = descriptor.initial_byte
		state.auxiliary = descriptor.auxiliary_byte
		states.append(state)
	var math := Math.new()
	for actor in sources:
		if actor.parameters.size() != 4 or actor.parameters[0] not in range(states.size()):
			return false
		var control := Switch.new()
		control.target = actor.parameters[0]
		control.on_value = int(math.single(actor.parameters[1])) if actor.flags & 1 else 1
		control.off_value = int(math.single(actor.parameters[2])) if actor.flags & 1 else 0
		control.captured = states[control.target].intensity
		_switches[actor.source_id] = control
	return true


## Route an incoming message to the vertex light control. Return whether this receiver handled it.
func receive(id: StringName, message: int, _argument: int) -> bool:
	var control := _switches.get(id) as Switch
	if control == null or message == 42:
		return false
	match message:
		1:
			control.captured = states[control.target].intensity
		4:
			_write(control.target, control.captured)
		6:
			_write(control.target, control.on_value)
		7:
			_write(control.target, control.off_value)
	return true


## Write the supplied index to its destination.
func _write(index: int, intensity: int) -> void:
	var state := states[index]
	state.intensity = intensity & 255
	state.mode = 0
	state.auxiliary = 0
	state.phase = 0
	descriptor_changed.emit(index, state.intensity)
