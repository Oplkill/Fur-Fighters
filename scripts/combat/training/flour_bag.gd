class_name PortFlourBag
extends AnimatableBody3D
## HomeW_L1 3BE8 source bounds, message5 damage and message10 torque.

## Notifies listeners of the burst event.
signal burst(source_id: StringName, recipient_id: StringName)
## Notifies listeners of the cue event.
signal cue(source_id: StringName, position: Vector3, is_burst: bool)

const Packet := preload("res://scripts/combat/damage_packet.gd")
const Motion := preload("res://scripts/combat/shot_math.gd")

## Limit the speed at the bottom of the three-unit sack, including repeated contacts.
const MAX_SPIN := 0.045
const CONTACT_RESPONSE := 0.12

## Stable placement ID used to bind authored messages and saved progress.
@export var source_id: StringName
## Stable ID of the authored parent or recipient, as defined by this actor family.
@export var parent_id: StringName
## Lower travel used by the flour bag.
@export var lower_travel := 0.0

var health := 4
var spin := Vector3.ZERO
var _anchor := Vector3.ZERO
var _clock := 0.0


## Initialize the flour bag after its scene children become available.
func _ready() -> void:
	_anchor = position


## Apply an incoming damage packet using the flour bag’s own damage rules.
func receive_damage(packet: Packet) -> void:
	health -= packet.amount
	var popped := health < 0
	if popped:
		position = _anchor
		burst.emit(source_id, parent_id)
		health = 16
	var world_lever := global_position - packet.position
	var torque := world_lever.cross(packet.direction.normalized())
	spin = (spin + global_basis.inverse() * torque * 0.01 * packet.amount).limit_length(MAX_SPIN)
	cue.emit(source_id, global_position, popped)


## Handle contact with the player using the flour bag’s own contact rules.
func receive_contact(point: Vector3, normal: Vector3, removed_velocity: Vector3) -> void:
	# Procedural angles have the opposite sign to Godot's positive rotation.
	# Convert the closing speed to a target angular speed at the point of contact.
	var lever := global_position - point
	var normal_component := normal * removed_velocity.dot(normal)
	var target := global_basis.inverse() * lever.cross(normal_component) / maxf(1.0, lever.length_squared())
	spin = spin.lerp(target, CONTACT_RESPONSE).limit_length(MAX_SPIN)


## Run the flour bag update on the physics clock.
func _physics_process(delta: float) -> void:
	_clock += delta * 30.0
	var ticks := floori(_clock + 0.0000001)
	_clock -= ticks
	advance_ticks(ticks)


## Advance the ticks.
func advance_ticks(ticks: int) -> void:
	for i in range(ticks):
		position = position.move_toward(_anchor + Vector3.UP * lower_travel, 0.05)
		basis = (basis * Motion.procedural_basis(spin)).orthonormalized()
		var gravity := basis.y.cross(Vector3.DOWN * 0.1)
		spin = ((spin + basis.inverse() * gravity) * 0.9).limit_length(MAX_SPIN)
