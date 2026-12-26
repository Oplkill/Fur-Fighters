extends Node3D
## Optional, local-only hit particles. No collision, persistent stains or gameplay changes.

const Settings := preload("res://scripts/game_settings.gd")
const LIMIT := 24
static var _active := 0
var _age := 0.0
var _drops: Array[Dictionary] = []


static func present(parent: Node, at: Vector3, direction: Vector3, amount: int, force := false) -> Node3D:
	if (not Settings.blood and not force) or amount <= 0 or _active >= LIMIT or not is_instance_valid(parent):
		return null
	var effect := new()
	parent.add_child(effect)
	effect.top_level = true
	effect.global_position = at
	effect._start(direction, amount)
	return effect


func _start(direction: Vector3, amount: int) -> void:
	_active += 1
	var random := RandomNumberGenerator.new()
	var mesh := SphereMesh.new()
	mesh.radius = 0.135
	mesh.height = 0.27
	mesh.radial_segments = 6
	mesh.rings = 3
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color(0.8, 0.015, 0.025)
	mesh.material = material
	for index in clampi(6 + amount / 3, 6, 20):
		var drop := MeshInstance3D.new()
		drop.mesh = mesh
		drop.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(drop)
		var scatter := Vector3(random.randf_range(-1, 1), random.randf_range(0.2, 1.5), random.randf_range(-1, 1))
		_drops.append({"node": drop, "velocity": scatter * 2.5 + direction.normalized() * 1.5})


func _process(delta: float) -> void:
	_age += delta
	for drop in _drops:
		drop.velocity += Vector3.DOWN * 8.0 * delta
		drop.node.position += drop.velocity * delta
		drop.node.scale = Vector3.ONE * maxf(0.0, 1.0 - _age / 0.85)
	if _age >= 0.85:
		preload("res://scripts/materials/material_lifetime.gd").retire(self)


func _exit_tree() -> void:
	_active -= 1
