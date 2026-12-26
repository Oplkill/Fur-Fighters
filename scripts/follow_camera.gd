class_name PortFollowCamera
extends Camera3D
## Follow update from prototype/player_controls.hpp, in the exported world units.

const CAMERA_MASK := 2
const ARM_LENGTH := 13.0
const SNAP_DISTANCE := 16.0
const CLIP_CLEARANCE := 0.25
const DEFEAT_RADIUS := 8.5
const DEFEAT_HEIGHT := 2.8

var _active := false
var _view := Vector3.FORWARD
var _up := Vector3.UP
var debug_noclip := false
var extra_arm_length := 0.0
## Zero keeps the standard chase camera. Multiplayer can select either shoulder.
var shoulder := 0:
	set(side):
		if shoulder != side:
			shoulder = clampi(side, -1, 1)
			reset_follow()


## Reset the follow.
func reset_follow() -> void:
	_active = false


## Update view and up.
func rebase_follow(old_root: Vector3, new_root: Vector3, rotation: Basis) -> void:
	var migrated := rotation * global_transform.basis
	global_transform = Transform3D(migrated, new_root + rotation * (global_position - old_root))
	_view = rotation * _view
	_up = rotation * _up


## Update the view. Update active, view, and up.
func update_view(root: Vector3, direction: Vector3, body_velocity: Vector3,
		units: float, first_person: bool, eye_height: float, yaw := 0.0, full_pitch := false) -> void:
	# Yaw supplies a stable right axis at both poles where world up is parallel to aim.
	var right := Vector3.RIGHT.rotated(Vector3.UP, yaw)
	var up := right.cross(direction).normalized() if full_pitch else Vector3.UP
	if first_person:
		_active = false
		var eye := _clip(root + Vector3.UP * eye_height * 0.5, root + Vector3.UP * eye_height)
		global_transform = Transform3D(Basis.looking_at(direction, up), eye)
		return

	var focus := _clip(root + Vector3.UP, root + Vector3.UP * 2.5)
	var arm := ARM_LENGTH + extra_arm_length
	if shoulder != 0:
		arm = 5.25
		var offset := right * shoulder * 1.45 * sqrt(maxf(0.0, 1.0 - direction.y * direction.y))
		focus = _clip(focus, focus + offset)
	var goal := _clip(focus, focus - direction * arm)
	var eye := global_position
	if not _active or eye.distance_to(goal) >= SNAP_DISTANCE:
		eye = goal
		_view = direction
		_up = Vector3.UP
		_active = true
	else:
		var blend := 1.0 - pow(0.7, units)
		# Interpolating between valid endpoints can still drag the arm through a floor.
		eye = _clip(focus, eye.lerp(goal, blend))
		_view = _view.lerp(direction, blend).normalized()

	var up_goal := Vector3(body_velocity.x * 0.035, 1.0, body_velocity.z * 0.035)
	_up = _up.lerp(up_goal, 1.0 - pow(0.6, units))
	if full_pitch:
		_view = direction
		global_transform = Transform3D(Basis.looking_at(direction, up), eye)
	else:
		look_at_from_position(eye, eye + _view, _up)


## Orbit the fallen actor while respecting the same obstructions as the chase camera.
func orbit_defeat(focus: Vector3, heading: float) -> void:
	var offset := Vector3(sin(heading) * DEFEAT_RADIUS, DEFEAT_HEIGHT, cos(heading) * DEFEAT_RADIUS)
	var eye := _clip(focus, focus + offset)
	look_at_from_position(eye if not eye.is_equal_approx(focus) else focus + offset.normalized() * near,
		focus, Vector3.UP)


## Return the clip for the supplied arguments.
func _clip(start: Vector3, end: Vector3) -> Vector3:
	if debug_noclip:
		return end
	var span := end - start
	if span.length_squared() < 0.0000001:
		return end
	var query := PhysicsRayQueryParameters3D.create(start, end, CAMERA_MASK)
	query.hit_back_faces = true
	var result := get_world_3d().direct_space_state.intersect_ray(query)
	if result.is_empty():
		return end
	var contact: Vector3 = result.position
	return start + span.normalized() * maxf(0.0, start.distance_to(contact) - CLIP_CLEARANCE)
