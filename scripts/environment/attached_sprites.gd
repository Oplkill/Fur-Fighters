extends RefCounted
## Parent-bound 4375 extended cards and 964C camera-facing point cards.

const Textures := "res://generated/effects/scripted/attached/%s/texs_%04d.png"
## Material variants for parent-bound and camera-facing sprites.
enum Blend { OPAQUE = 0, ALPHA = 1, ADDITIVE = 2, MULTIPLY = 3 }

const MODES := [
	preload("res://scripts/materials/particle_opaque.gdshader"),
	preload("res://scripts/materials/particle_alpha.gdshader"),
	preload("res://scripts/materials/particle_additive.gdshader"),
	preload("res://scripts/materials/particle_multiply.gdshader"),
]

## Parent-bound sprite geometry and its material, pose and visibility state.
class Card:
	var actor: PortPlacement
	var parent: Node3D
	var relative: Transform3D
	var instance: MeshInstance3D
	var mesh := ImmediateMesh.new()
	var material: ShaderMaterial
	var color: Color
	var stretched: bool
	var width: float
	var height: float
	var mode: Blend
	var enabled: bool
	var active: bool

var sources: Dictionary[StringName, Card] = {}
var _materials: Dictionary[Vector2i, ShaderMaterial] = {}


## Connect the attached sprites to the map key, the scene host, and the source placements. Return
## false when its required bindings cannot be resolved.
func bind(key: StringName, host: Node3D, placements: Array, resolve: Callable) -> bool:
	for node in placements:
		var actor := node as PortPlacement
		if actor == null or actor.actor_type not in [0x4375, 0x964c]:
			continue
		var card := Card.new()
		card.actor = actor
		card.stretched = actor.actor_type == 0x4375
		card.enabled = not bool(actor.flags & (0x10 if card.stretched else 0x40))
		card.active = not bool(actor.flags & (0x20 if card.stretched else 0x80))
		card.width = actor.parameters[0] / 256.0
		card.height = actor.parameters[1] / 128.0 if card.stretched else 0.0
		var color := int(actor.parameters[2 if card.stretched else 1])
		card.color = Color8(color & 255, (color >> 8) & 255, (color >> 16) & 255, 128)
		card.mode = _mode(actor.flags)
		var texture_index := int(actor.parameters[3 if card.stretched else 2])
		card.material = _material(key, texture_index, card.mode)
		if card.material == null:
			return false
		if not actor.parent_id.is_empty():
			card.parent = resolve.call(actor.parent_id) as Node3D
			if card.parent == null:
				return false
		_capture(card)
		card.instance = MeshInstance3D.new()
		card.instance.name = "Sprite_" + String(actor.source_id)
		card.instance.mesh = card.mesh
		card.instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		card.instance.visible = card.active
		host.add_child(card.instance)
		card.instance.top_level = true
		card.instance.global_transform = Transform3D.IDENTITY
		sources[actor.source_id] = card
	return true


## Route an incoming message to the attached sprites. Return whether this receiver handled it.
func receive(id: StringName, message: int, _argument: int) -> bool:
	var card := sources.get(id) as Card
	if card == null or message == 42:
		return false
	match message:
		1:
			_capture(card)
		2:
			_follow(card)
		6, 7:
			if card.enabled:
				card.active = message == 6
				card.instance.visible = card.active
		17, 18:
			card.enabled = message == 17
	return true


## Advance the attached sprites through the current update. Follow.
func advance(camera: Transform3D) -> void:
	for card in sources.values():
		_follow(card)
		if not card.active:
			continue
		var vertices := corners(card, camera)
		card.mesh.clear_surfaces()
		card.mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP, card.material)
		for i in vertices.size():
			card.mesh.surface_set_color(card.color)
			card.mesh.surface_set_uv(Vector2(float(i & 1), float(i >> 1)) * (255.0 / 256.0))
			card.mesh.surface_add_vertex(vertices[i])
		card.mesh.surface_end()


## Return the corners for the supplied arguments.
static func corners(card: Card, camera: Transform3D) -> PackedVector3Array:
	var position := card.actor.global_position
	var top: Vector3
	var bottom: Vector3
	var width_top: Vector3
	var width_bottom: Vector3
	if card.stretched:
		# 0046CEF6 feeds top = origin + local-up*height, along = -local-up*height.
		top = position + card.actor.global_basis.y * card.height
		bottom = position
		var along := bottom - top
		width_top = (camera.origin - top).cross(along).normalized() * -card.width
		width_bottom = (camera.origin - bottom).cross(along).normalized() * -card.width
	else:
		var offset := camera.basis.y * card.width
		top = position + offset
		bottom = position - offset
		width_top = -camera.basis.x * card.width
		width_bottom = width_top
	return PackedVector3Array([top + width_top, top - width_top, bottom + width_bottom, bottom - width_bottom])


## Update relative and basis.
static func _capture(card: Card) -> void:
	if is_instance_valid(card.parent):
		card.relative = card.parent.global_transform.affine_inverse() * card.actor.global_transform
		card.relative.basis = card.relative.basis.orthonormalized()


## Update this instance from its target or live parent transform.
static func _follow(card: Card) -> void:
	if is_instance_valid(card.parent):
		card.actor.global_transform = card.parent.global_transform * card.relative


## Select the first authored blend bit in priority order and translate it to the shader index.
static func _mode(flags: int) -> Blend:
	for index in 4:
		if flags & (1 << index):
			return [Blend.OPAQUE, Blend.ADDITIVE, Blend.ALPHA, Blend.MULTIPLY][index]
	return Blend.OPAQUE


## Reuse or build a material for the requested texture and blend mode.
func _material(key: StringName, texture_index: int, mode: Blend) -> ShaderMaterial:
	var id := Vector2i(texture_index, mode)
	if _materials.has(id):
		return _materials[id]
	var texture := load(Textures % [key, texture_index]) as Texture2D
	if texture == null:
		return null
	var material := ShaderMaterial.new()
	material.shader = MODES[mode]
	material.set_shader_parameter(&"sprite", texture)
	_materials[id] = material
	return material
