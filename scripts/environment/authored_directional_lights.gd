extends RefCounted
## Attached 3FD1 lights take direction from the source actor's world translation.

## Source record owned by the authored directional lights.
class Source:
	var actor: PortPlacement
	var parent: Node3D
	var relative: Transform3D
	var light: DirectionalLight3D

var sources: Dictionary[StringName, Source] = {}


## Connect the authored directional lights to the scene host and the authored world. Return false
## when its required bindings cannot be resolved.
func bind(host: Node3D, world: PortAuthoredWorld) -> bool:
	for actor: PortPlacement in world._placements.values():
		if actor.actor_type != 0x3fd1:
			continue
		var source := Source.new()
		source.actor = actor
		source.parent = world.placement_node(actor.parent_id)
		if not actor.parent_id.is_empty() and source.parent == null:
			return false
		var rgb := int(actor.parameters[0])
		var light := DirectionalLight3D.new()
		light.name = "DirectionalLight_" + String(actor.source_id)
		light.light_color = Color8(rgb & 255, (rgb >> 8) & 255, (rgb >> 16) & 255)
		light.light_energy = 2.0
		light.light_specular = 0.0
		light.light_bake_mode = Light3D.BAKE_DISABLED
		host.add_child(light)
		source.light = light
		sources[actor.source_id] = source
		_capture(source)
		_upload(source)
	if not sources.is_empty():
		world.bind_recipient(receive)
	return true


## Route an incoming message to the authored directional lights. Return whether this receiver handled
## it.
func receive(id: StringName, message: int, _argument: int) -> bool:
	var source := sources.get(id) as Source
	if source == null or message == 42:
		return false
	match message:
		1:
			_capture(source)
		2:
			_follow(source)
		4:
			if is_instance_valid(source.light):
				source.light.hide()
				source.light.queue_free()
				source.light = null
	return true


## Advance the authored directional lights through the current update. Follow.
func advance() -> void:
	for source in sources.values():
		_follow(source)


## Update relative and basis.
func _capture(source: Source) -> void:
	var inverse := source.parent.global_transform.affine_inverse() if is_instance_valid(source.parent) else Transform3D.IDENTITY
	source.relative = inverse * source.actor.global_transform
	source.relative.basis = source.relative.basis.orthonormalized()


## Update this instance from its target or live parent transform.
func _follow(source: Source) -> void:
	var parent := source.parent.global_transform if is_instance_valid(source.parent) else Transform3D.IDENTITY
	source.actor.global_transform = parent * source.relative
	_upload(source)


## Update visible and global transform.
func _upload(source: Source) -> void:
	if not is_instance_valid(source.light):
		return
	var position := source.actor.global_position
	var direction := -position.normalized()
	source.light.visible = not direction.is_zero_approx()
	if source.light.visible:
		var up := Vector3.FORWARD if absf(direction.dot(Vector3.UP)) >= 0.99 else Vector3.UP
		source.light.global_transform = Transform3D(Basis.looking_at(direction, up), position)
