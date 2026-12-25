extends RefCounted
## Per-shot state. Native integer age and fractional motion units stay independent.

var source: CollisionObject3D
var hostile := false
var native_shell := false
var weapon_id: int
var category: int
var world_category_override := -1
var amount: int
var maximum_age: int
var position: Vector3
var previous: Vector3
var velocity: Vector3
var age := 0
var impacted := false
## Arena replicas may simulate presentation contacts, but never damage or authoritative explosions.
var visual_only := false
var last_trail_age := -1
var impact_seconds := 0.0
var contact_delay := 0
var sound: AudioStreamPlayer3D
var display: Node3D
var target: Node3D
var blast_radius := 0.0
var angular := Vector3.ZERO
var angles := Vector3.ZERO
var previous_height := 0.0
var turn := 0.0
var last_turn := 0.0
var reflected := false
var beam: Array[Vector3] = []
var links: Array[Node3D] = []


## Advance the projectile by the supplied source time interval.
func advance(units: float) -> Vector3:
	previous = position
	return position + velocity * units


## Return whether the projectile can advance.
func can_advance() -> bool:
	return not impacted and age < maximum_age


## Clear the presentation. Release owned nodes.
func clear_presentation() -> void:
	if is_instance_valid(sound):
		sound.stop()
		sound.stream = null
		sound.queue_free()
		sound = null
	if is_instance_valid(display):
		preload("res://scripts/materials/material_lifetime.gd").retire(display)
		display = null
