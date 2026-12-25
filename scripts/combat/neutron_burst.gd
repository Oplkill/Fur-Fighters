extends Node3D
## Expanding source 3D neutron glow, independent of damage and projectile lifetime.

const MODEL := preload("res://generated/models/neutglow/neutglow.glb")
const Effects := preload("res://scripts/combat/weapon_effects.gd")
var _age := 0.0
var _model: Node3D
var _materials: Array[StandardMaterial3D] = []
static var _active := 0
const LIMIT := 24


static func present(parent: Node3D, at: Vector3) -> void:
	if _active >= LIMIT:
		return
	var effect := new()
	parent.add_child(effect)
	effect.global_position = at
	effect._start()


func _start() -> void:
	_active += 1
	_model = MODEL.instantiate() as Node3D
	add_child(_model)
	PortNativeMaterials.apply(_model)
	for mesh: MeshInstance3D in _model.find_children("*", "MeshInstance3D", true, false):
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for surface in mesh.mesh.get_surface_count():
			var material := mesh.get_active_material(surface) as StandardMaterial3D
			if material != null:
				_materials.append(material)
	var glow := Effects.sprite(Effects.NEUTRON, 0.85)
	add_child(glow)
	_model.scale = Vector3.ONE * 0.2


func _process(delta: float) -> void:
	_age += delta
	var phase := clampf(_age / 0.45, 0.0, 1.0)
	_model.scale = Vector3.ONE * lerpf(0.2, 2.5, phase)
	_model.rotation = Vector3(phase * 2.0, phase * 4.0, phase)
	for material in _materials:
		material.albedo_color = Color(1.0, 1.0, 1.0, 1.0 - phase)
	if _age >= 0.45:
		preload("res://scripts/materials/material_lifetime.gd").retire(self)


func _exit_tree() -> void:
	_active -= 1
