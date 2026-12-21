extends RefCounted
## SKL aim on the authored BBA8's two arms and heads.

const Math := preload("res://scripts/combat/shot_math.gd")

var _body: Skeleton3D
var _endpoint_data: Dictionary
var _weapon_bones: PackedInt32Array
var _arm_numbers: PackedInt32Array
var _arm_bones: PackedInt32Array
var _head_numbers: PackedInt32Array
var _arm_chains: Array[PackedInt32Array] = []
var _head_chains: Array[PackedInt32Array] = []
var _grip := Transform3D.IDENTITY
var _clip := 0
var _sample := 0.0
var _loop := false
var barrel: Vector3


## Connect the unfluffables aim to the supplied body, the character profile, and the supplied data.
## Return false when its required bindings cannot be resolved.
func bind(body: Skeleton3D, profile: Dictionary, data: Dictionary) -> bool:
	if data.get("format") != "prototype.unfluffables_aim.v1" or data.get("source_id") != "apos_0203":
		return false
	_body = body
	_endpoint_data = data["endpoints"]
	_weapon_bones = _resolve(profile["weapon_bones"])
	_arm_bones = _resolve(profile["arm_pivots"])
	_arm_numbers = PackedInt32Array(profile["arm_pivots"])
	_head_numbers = PackedInt32Array(profile["head_pivots"])
	for chain: Array in profile["arm_chains"]:
		_arm_chains.append(_resolve(chain))
	for chain: Array in profile["head_chains"]:
		_head_chains.append(_resolve(chain))
	_grip.basis = Math.procedural_basis(Math.vector(profile["weapon_angles"]))
	barrel = Math.vector(profile["barrel"])
	return _weapon_bones.size() == 2 and _arm_bones.size() == 2 \
		and _arm_chains.size() == 2 and _head_chains.size() == 2 and _head_numbers.size() == 2 \
		and _arm_chains[0].size() == 8 and _arm_chains[1].size() == 8 \
		and _head_chains[0].size() == 5 and _head_chains[1].size() == 5


## Set the sample. Update clip, sample, and loop.
func set_sample(clip: int, sample: float, loop: bool) -> void:
	_clip = clip
	_sample = sample
	_loop = loop


## Return the gun for the supplied arguments.
func gun(hand: int, adjustment := Transform3D.IDENTITY) -> Transform3D:
	var point := _body.global_transform * adjustment * _body.get_bone_global_pose(_weapon_bones[hand])
	return Transform3D(point.basis.orthonormalized(), point.origin) * _grip


## Return the shot poses for the supplied arguments.
func shot_poses(events: int, target: Vector3) -> Array[Transform3D]:
	var muzzles: Array[Transform3D] = []
	var bend := [Transform3D.IDENTITY, Transform3D.IDENTITY]
	var local := _body.to_local(target)
	# 00416EC4 processes event2 before event1. Each bends the opposite arm.
	for hand: int in [1, 0]:
		if not events & (1 << hand):
			continue
		var arm := 1 - hand
		bend[arm] = Math.aim_offset(_endpoint(_arm_numbers[arm]), local, 1.0)
		muzzles.append(gun(hand, bend[hand]))
	return muzzles


## Perform the pose for render step for the unfluffables aim.
func pose_for_render(target: Vector3, head: Vector3, shooting: bool) -> void:
	var local := _body.to_local(target)
	var head_local := _body.to_local(head)
	for i in 2:
		if shooting:
			# 0041748C renders arm pivots at their start points.
			var shoulder := _body.get_bone_global_pose(_arm_bones[i]).origin
			bend_chain(_body, _arm_chains[i], Math.aim_offset(shoulder, local, 1.0))
		bend_chain(_body, _head_chains[i], Math.aim_offset(_endpoint(_head_numbers[i]), head_local, 1.0))


## Perform the bend chain step for the unfluffables aim.
static func bend_chain(body: Skeleton3D, chain: PackedInt32Array, transform: Transform3D) -> void:
	var poses: Array[Transform3D] = []
	for bone in chain:
		poses.append(transform * body.get_bone_global_pose(bone))
	for i in chain.size():
		body.set_bone_global_pose(chain[i], poses[i])


## Return the endpoint for the supplied arguments.
func _endpoint(number: int) -> Vector3:
	return interpolate_endpoint(_endpoint_data[str(number)][_clip], _sample, _loop)


## Return the interpolate endpoint for the supplied arguments.
static func interpolate_endpoint(endpoints: Array, phase: float, looping: bool) -> Vector3:
	var sample := fposmod(phase, float(endpoints.size())) if looping else minf(phase, endpoints.size() - 1.0)
	var index := floori(sample)
	return Math.vector(endpoints[index]).lerp(Math.vector(endpoints[(index + 1) % endpoints.size()]), sample - index)


## Resolve the source.
func _resolve(source: Array) -> PackedInt32Array:
	var bones := PackedInt32Array()
	for number: int in source:
		var bone := _body.find_bone("joint_%02d" % number)
		if bone < 0:
			return PackedInt32Array()
		bones.append(bone)
	return bones
