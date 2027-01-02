extends RefCounted
## 8789 projectile emitters use the previous live muzzle pose.

var source: PortPlacement
var parent: Node3D
var owner: CollisionObject3D
var local: Transform3D
var previous: Transform3D
var active := false
var enabled := true
var frozen := false
var interval := 0
var cooldown := 0.0
var fired: Callable
var muzzle_flash: Sprite3D
var shell_model: PackedScene


## Connect the native bullet emitter to the source actor, the supplied muzzle parent, and the
## supplied projectile owner. Return false when its required bindings cannot be resolved.
func configure(actor: PortPlacement, muzzle_parent: Node3D, projectile_owner: CollisionObject3D = null) -> bool:
	if actor == null or actor.actor_type != 0x8789 or actor.parameters[0] not in [0, 1, 8] or muzzle_parent == null:
		return false
	if actor.parameters[0] == 8 and shell_model == null:
		return false
	source = actor
	parent = muzzle_parent
	owner = projectile_owner if projectile_owner != null else muzzle_parent as CollisionObject3D
	if owner == null:
		return false
	previous = source.global_transform
	local = parent.global_transform.affine_inverse() * previous
	return true


## Route an incoming message to the native bullet emitter.
func receive(message: int) -> void:
	match message:
		6:
			if enabled and (source.flags & 1 or interval == 0):
				interval = source.parameters[1]
				active = true
		7:
			if source.flags & 1:
				active = false
		17: enabled = true
		18: enabled = false
		19: frozen = true
		20: frozen = false


## Advance the native bullet emitter by the supplied simulation ticks.
func advance(combat: PortCombatController, units: float, ticks: int) -> void:
	if muzzle_flash != null:
		muzzle_flash.modulate.a = maxf(0.0, muzzle_flash.modulate.a - units / 2.0)
		muzzle_flash.visible = muzzle_flash.modulate.a > 0.0
	if not frozen or source.flags & 4:
		var ready := cooldown <= 0.0
		cooldown = maxf(0.0, cooldown - units)
		interval = maxi(0, interval - ticks)
		if enabled and active and ready:
			if interval == 0:
				if combat != null:
					match source.parameters[0]:
						0:
							var shot := combat.submit_enemy_shot(owner, previous.origin, previous.basis.z,
								10.0, 5, 0, 0, 21, muzzle_flash == null)
							if shot != null and muzzle_flash != null:
								muzzle_flash.modulate.a = 1.0
								muzzle_flash.show()
						1: combat.submit_native_grenade(owner, previous.origin, previous.basis.z)
						8: combat.submit_native_shell(owner, previous.origin, previous.basis.z, shell_model)
					if fired.is_valid():
						fired.call(previous.origin)
				cooldown = 3.0 if source.parameters[0] == 0 else 16.0
				if source.flags & 1:
					interval = source.parameters[1]
				else:
					active = false
			elif source.flags & 8:
				cooldown = 3.0
	previous = parent.global_transform * local
