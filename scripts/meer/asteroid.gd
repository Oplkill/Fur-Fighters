extends Area3D
## Oriented hit volume and editable visual instance for one A391 rock.

var index: int
var large := false
var fragment := false
var velocity := Vector3.ZERO
var spin := Vector3.ZERO
var speed := 0.0
var lifetime := 0
var age := 0
var on_hit: Callable
var _meshes: Array[MeshInstance3D] = []


## Return the radius from the current state.
func radius() -> float:
	return 2.0 if large else 1.5


## Connect the asteroid to the model instance and the supplied shot layer.
func configure(model: PackedScene, shot_layer: int) -> void:
	collision_layer = shot_layer
	collision_mask = 0
	monitoring = false
	var visual := model.instantiate() as Node3D
	visual.scale = Vector3.ONE * (0.5 if large else 6.0)
	add_child(visual)
	for mesh in visual.find_children("*", "MeshInstance3D", true, false):
		_meshes.append(mesh as MeshInstance3D)
	var shape := CollisionShape3D.new()
	var bounds := BoxShape3D.new()
	bounds.size = Vector3.ONE * (radius() * 2.0)
	shape.shape = bounds
	add_child(shape)
	update_fade()


## Update the fade.
func update_fade() -> void:
	var alpha := 1.0 if fragment else int(127.0 + mini(age, 60) * 128.0 / 60.0) / 255.0
	for mesh in _meshes:
		mesh.transparency = 1.0 - alpha


## Apply an incoming damage packet using the asteroid’s own damage rules.
func receive_damage(packet: PortDamagePacket) -> void:
	if packet.weapon_id == 10 and packet.category == 2 and on_hit.is_valid():
		on_hit.call(index)
