extends RefCounted
## Typed 721C contributions to live moving-section material offsets.

const FAMILY := 0x721c

## Controller record owned by the source UV motion.
class Controller:
	var section: PortSectionMotion
	var rate: Vector3
	var scale: int
	var force_unit: bool
	var reset_on_stop: bool
	var offset := Vector3.ZERO

var _controllers: Dictionary[StringName, Controller] = {}


## Connect the source UV motion to the map key, the supplied actors, and the supplied sections.
func bind(key: StringName, actors: Dictionary[StringName, PortPlacement],
		sections: Dictionary[StringName, PortSectionMotion], arena: bool) -> void:
	# These scopes already have their own source UV controllers for the same sections.
	if arena or key in [&"dino_l1", &"dino_l2"]:
		return
	var local_materials := {}
	for actor in actors.values():
		if actor.actor_type != FAMILY or not sections.has(actor.parent_id):
			continue
		var section := sections[actor.parent_id]
		if not local_materials.has(section):
			section.bind_texture_motion()
			local_materials[section] = true
		var control := Controller.new()
		control.section = section
		control.rate = Vector3(actor.parameters[0], actor.parameters[1], 0.0) / 256.0
		control.scale = int(bool(actor.flags & 1))
		control.force_unit = bool(actor.flags & 2) and key not in [&"dam_l2", &"dam_l3"]
		control.reset_on_stop = bool(actor.flags & 4) and key == &"angkr_l2"
		_controllers[actor.source_id] = control


## Route an incoming message to the source UV motion. Return whether this receiver handled it.
func receive(id: StringName, message: int, argument: int) -> bool:
	var control := _controllers.get(id) as Controller
	if control == null:
		return false
	if message == 6:
		control.scale = 1 if control.force_unit else argument
	elif message == 7:
		control.scale = 0
		if control.reset_on_stop:
			control.section.advance_texture_offset(-control.offset)
			control.offset = Vector3.ZERO
	return true


## Advance the source UV motion for the supplied frame interval.
func advance(delta: float) -> void:
	var units := delta * 30.0
	for control: Controller in _controllers.values():
		if control.scale == 0 or control.section._retired:
			continue
		var shift := control.rate * (control.scale * units)
		control.offset = (control.offset + shift).posmod(1.0)
		control.section.advance_texture_offset(shift)
