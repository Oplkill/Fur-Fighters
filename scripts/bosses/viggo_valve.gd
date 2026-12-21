extends Area3D
## The original valve model and its stable bone1-relative damage recipient.

## Notifies listeners of the depleted event.
signal depleted(ordinal: int)

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")

## Ordinal used by the Viggo valve.
@export var ordinal: int
## Source offset relative to its local origin.
@export var source_offset: Vector3
## Source forward used by the Viggo valve.
@export var source_forward: Vector3

var health := 6
var hit_age := 0
var admits_damage := false

@onready var _on: Node3D = $On
@onready var _off: Node3D = $Off


## Update the from. Update visible and scale.
func update_from(torso: Transform3D, scale: float, selected: bool, is_hittable: bool, active: bool) -> void:
	hit_age += 1
	var forward := torso.basis * source_forward
	var up := torso.basis.y
	var basis := Motion.facing(forward, up, torso.basis)
	global_transform = Transform3D(basis, torso * (source_offset * scale / 3.0))
	var shown := active and health >= 0
	visible = shown
	_on.visible = shown and selected
	_off.visible = shown and not selected
	_on.scale = Vector3.ONE * (0.7 * scale)
	_off.scale = _on.scale
	admits_damage = selected and is_hittable and shown
	collision_layer = 16 if is_hittable and shown else 0


## Return whether a shot approaching with the supplied properties can target the current receiver.
func is_shot_target(_direction: Vector3, _category: int, _surface_flags: int) -> bool:
	return admits_damage


## Apply an incoming damage packet using the Viggo valve’s own damage rules.
func receive_damage(packet: PortDamagePacket) -> void:
	if not admits_damage or hit_age <= 4:
		return
	hit_age = 0
	health -= 3 if packet.category == 5 else (4 if packet.category in [10, 17] else 1)
	if health < 0:
		depleted.emit(ordinal)
