extends RefCounted
## A 005145A5 creation batch with owner-attributed, independent held-fire updates.

const Helper := preload("res://scripts/powerups/helper_meerkat.gd")
const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const Combat := preload("res://scripts/combat/combat_controller.gd")
const Scene := preload("res://generated/powerups/meercat/meercat.glb")
const CLIPS := "res://generated/powerups/meercat/meercat.json"
const AIM := "res://generated/powerups/helper_aim.json"
const FORMATION := [Vector3(3, 0, -1), Vector3(-3, 0, -1), Vector3(2, 0, 2), Vector3(-2, 0, 2)]
const VARIANTS := [0, 1, 0, 0]
const MUZZLE := Vector3(0.2, 1.0, 1.3)

var _live: Array[Helper] = []
var _aim: Dictionary


## Spawn the helper squad.
func spawn(host: Node3D, pose: Transform3D) -> bool:
	var rig: Variant = JSON.parse_string(FileAccess.get_file_as_string(CLIPS))
	var aim: Variant = JSON.parse_string(FileAccess.get_file_as_string(AIM))
	if not rig is Dictionary or not aim is Dictionary or rig.get("clips", []).size() != 2:
		return false
	_aim = aim
	for i in FORMATION.size():
		var helper := Helper.new()
		helper.name = "MeerkatHelper%d" % i
		helper.begin(host, Scene, rig.clips, pose, FORMATION[i], VARIANTS[i])
		_live.append(helper)
	return true


## Advance the helper squad through one update.
func step(pose: Transform3D, owner: CharacterBody3D, combat: Combat, ticks_left: int,
		held: bool, aim_pitch: float, search_allowed: bool) -> bool:
	if _live.is_empty():
		return false
	var fired := false
	var target: Node3D
	if held and search_allowed and is_instance_valid(combat):
		target = combat.helper_aim_target(pose, _aim.weapon_yaw_windows, float(_aim.range))
	for i in range(_live.size() - 1, -1, -1):
		var helper := _live[i]
		if not is_instance_valid(helper) or helper.is_queued_for_deletion():
			_live.remove_at(i)
			continue
		var mask := owner.collision_mask | 2 | 8 | 512
		if helper.step(pose, owner.get_rid(), mask, ticks_left) and held and is_instance_valid(combat):
			var origin := helper.global_transform * MUZZLE
			var direction := _aim_direction(helper.global_basis, origin, target, aim_pitch)
			combat.submit_helper_shot(origin, direction)
			helper.cooldown = 4
			fired = true
	return fired


## Return the aim direction for the supplied arguments.
func _aim_direction(basis: Basis, origin: Vector3, target: Node3D, aim_pitch: float) -> Vector3:
	var pitch := aim_pitch
	var yaw := 0.0
	if is_instance_valid(target):
		var body := target as CharacterBody3D
		var target_velocity := body.velocity / 30.0 if body != null else Vector3.ZERO
		var center := Combat.helper_contact_center(target)
		var radial := (center - origin).normalized()
		var tangent := target_velocity.cross(radial).cross(radial).normalized()
		var along := tangent.dot(target_velocity)
		var leading := radial * 8.0
		if absf(along) <= 8.0:
			leading = tangent * along + radial * sqrt(64.0 - along * along)
		var local := basis.inverse() * leading
		pitch = clampf(atan2(local.y, Vector2(local.x, local.z).length()), -0.75, 0.75)
		yaw = clampf(atan2(-local.x, local.z), -0.75, 0.75)
	return basis * Motion.rotation(Vector3(pitch, yaw, 0.0)).z
