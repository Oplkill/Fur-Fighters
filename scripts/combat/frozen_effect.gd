extends Node3D
## Source icecube geometry plus a frost pass. Presentation only: no collision or status timing.

const ICE := preload("res://generated/models/icecube/icecube.glb")
const TEXTURE := preload("res://generated/models/icecube/icecube_awater.png")
const Frost := preload("res://scripts/combat/frozen_surface.gdshader")
var _overlays: Array[Dictionary] = []
static var _surface: ShaderMaterial
static var _shell: ShaderMaterial


static func attach(host: Node3D, model: Node3D, bounds: AABB) -> Node3D:
	var effect := new()
	effect.name = "FrozenPresentation"
	host.add_child(effect)
	effect._start(model, bounds)
	return effect


func _start(model: Node3D, bounds: AABB) -> void:
	if _surface == null:
		_surface = ShaderMaterial.new()
		_surface.shader = Frost
		_surface.set_shader_parameter(&"ice_texture", TEXTURE)
		_shell = _surface.duplicate() as ShaderMaterial
		_shell.set_shader_parameter(&"opacity", 0.65)
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		_overlays.append({"mesh": mesh, "material": mesh.material_overlay})
		mesh.material_overlay = _surface
	# The exported source block is 2 x 1.5 x 2 units, centred on its root.
	var envelope := ICE.instantiate() as Node3D
	add_child(envelope)
	envelope.position = bounds.get_center()
	envelope.scale = bounds.size / Vector3(2.0, 1.5, 2.0)
	_material(envelope, _surface)
	for index in 8:
		var block := ICE.instantiate() as Node3D
		add_child(block)
		var side := Vector3(-1 if index & 1 else 1, -1 if index & 2 else 1, -1 if index & 4 else 1)
		block.position = bounds.get_center() + side * bounds.size * Vector3(0.42, 0.35, 0.36)
		block.scale = Vector3(0.13, 0.3, 0.15)
		block.rotation = Vector3(index * 0.3, index * 0.7, index * 0.15)
		_material(block, _shell)


func _material(model: Node3D, material: ShaderMaterial) -> void:
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		mesh.material_override = material
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func release() -> void:
	for record in _overlays:
		if is_instance_valid(record.mesh) and record.mesh.material_overlay == _surface:
			record.mesh.material_overlay = record.material
	_overlays.clear()
	preload("res://scripts/materials/material_lifetime.gd").retire(self)
