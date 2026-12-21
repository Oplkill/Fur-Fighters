extends RefCounted
## Authored ADD5 portals preserve the relative pose and momentum through a finite aperture.

const ACTOR_TYPE := 0xadd5

## Portal record owned by the plane transfers.
class Portal:
	var source: PortPlacement
	var destination: PortPlacement

	## Test the crossed condition for the supplied state.
	func crossed(previous: Vector3, current: Vector3) -> bool:
		var normal := source.global_basis.z.normalized()
		var before := normal.dot(previous - source.global_position)
		var after := normal.dot(current - source.global_position)
		if before * after >= 0.0:
			return false
		# This weight follows the source callback's sample for the aperture test.
		var candidate := source.to_local(previous.lerp(current, -after / (before - after)))
		return candidate.x < 0.0 and candidate.x > -source.parameters[0] / 128.0 \
			and candidate.y > 0.0 and candidate.y < source.parameters[1] / 128.0


var _portals: Array[Portal] = []


## Connect the plane transfers to the source placements.
func bind(placements: Dictionary[StringName, PortPlacement]) -> bool:
	for source in placements.values():
		if source.actor_type != ACTOR_TYPE:
			continue
		var destination: PortPlacement = placements.get(source.parent_id)
		if destination == null or source.parameters[0] <= 0 or source.parameters[1] <= 0:
			push_warning("Invalid plane transfer %s" % source.source_id)
			continue
		var portal := Portal.new()
		portal.source = source
		portal.destination = destination
		_portals.append(portal)
	_portals.reverse()
	return not _portals.is_empty()


## Return the crossing for the supplied arguments.
func crossing(previous: Vector3, current: Vector3) -> Transform3D:
	for portal in _portals:
		if portal.crossed(previous, current):
			return portal.destination.global_transform * portal.source.global_transform.affine_inverse()
	return Transform3D.IDENTITY
