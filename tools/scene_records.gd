extends RefCounted
## Author APOS marker nodes and SCPT resources shared by campaign and arena imports.

## Return the placements for the supplied arguments.
static func placements(root_node: Node3D, records: Array) -> Node3D:
	var layer := Node3D.new()
	layer.name = "Placements"
	root_node.add_child(layer)
	layer.owner = root_node
	for record: Dictionary in records:
		var actor := PortPlacement.new()
		actor.name = "Placement_%s" % str(record.id).validate_node_name()
		actor.source_id = StringName(record.id)
		actor.actor_type = int(record.actor_type)
		actor.parent_id = StringName(record.parent_key) if record.parent_key != null else &""
		actor.parameters = PackedInt32Array(record.get("parameters", []))
		actor.parameter_bytes = PackedByteArray(record.get("parameter_bytes", []))
		actor.flags = int(record.flags)
		var m: Array = record.matrix
		actor.transform = Transform3D(Vector3(m[0], m[1], m[2]), Vector3(m[4], m[5], m[6]),
			Vector3(m[8], m[9], m[10]), Vector3(m[12], m[13], m[14]))
		layer.add_child(actor)
		actor.owner = root_node
	return layer


## Return the tracks for the supplied arguments.
static func tracks(records: Array, source_placements: Array) -> Array[PortScriptTrack]:
	var result: Array[PortScriptTrack] = []
	for record: Dictionary in records:
		var track := PortScriptTrack.new()
		track.source_id = StringName(record.id)
		track.last_frame = int(record.last_frame)
		for raw: Array in record.commands:
			var command := PortScriptCommand.new()
			command.frame = int(raw[0])
			command.message = int(raw[1])
			command.argument = int(raw[2])
			command.target_index = int(raw[3])
			command.selector = int(raw[4])
			if command.target_index in range(source_placements.size()):
				command.target_id = StringName(source_placements[command.target_index].id)
			track.commands.append(command)
		result.append(track)
	return result
