extends RefCounted
## Original source placements own two-wing visuals. Flight collision has its own mask.

const Flight := preload("res://scripts/environment/butterfly_flight.gd")
const Math := preload("res://scripts/combat/shot_math.gd")
const ATLAS := "res://generated/effects/scripted/atlas_052.png"
const SURFACES := "res://scenes/butterfly_surfaces/%s.scn"
const DEGREES_TO_RADIANS := 0.0055555556900799274
const SOURCE_PI := 3.1415927410125732

var samples: Array[Flight] = []
var attached_sections := 0
var _anchor: Node3D
var _clock := 0.0
var _random := 1
var _math := Math.new()
var _material: StandardMaterial3D
var _phases: Dictionary[int, ArrayMesh] = {}


## Connect the butterflies to the map key, the supplied anchor, and the source placements. Return
## false when its required bindings cannot be resolved.
func bind(key: StringName, anchor: Node3D, placements: Array, geometry_root: Node3D) -> bool:
	for node in placements:
		var actor := node as PortPlacement
		if actor != null and actor.actor_type == 0x592f:
			var flight := Flight.new()
			flight.bind(actor)
			samples.append(flight)
	if samples.is_empty():
		return true
	_anchor = anchor
	var source := load(SURFACES % key) as PackedScene
	var sprite := load(ATLAS) as Texture2D
	if source == null or sprite == null:
		samples.clear()
		return false
	var flight_surfaces := source.instantiate() as Node3D
	anchor.add_child(flight_surfaces)
	for child in flight_surfaces.get_children():
		if not child.has_meta(&"source_dynamic_section"):
			continue
		var body := child as AnimatableBody3D
		var section := geometry_root.find_child(String(body.get_meta(&"source_dynamic_section")), true, false) as Node3D
		if section == null:
			continue
		# The collision and visible mesh made from this section share native local vertices.
		body.reparent(section, false)
		body.transform = Transform3D.IDENTITY
		attached_sections += 1
	_material = StandardMaterial3D.new()
	_material.albedo_texture = sprite
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	_material.alpha_scissor_threshold = 128.0 / 255.0
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return true


## Advance the butterflies by the supplied source time interval.
func advance(units: float, players: PackedVector3Array, origins: PackedVector3Array) -> void:
	if samples.is_empty():
		return
	_clock += units
	var ticks := floori(_clock + 0.0000001)
	_clock -= ticks
	if ticks == 0:
		return
	var space := _anchor.get_world_3d().direct_space_state
	for step in ticks:
		for index in range(samples.size() - 1, -1, -1):
			var flight := samples[index]
			flight.step(space, players, origins, _math, _draw_random)
			if flight.draw.visible:
				flight.draw.mesh = _mesh_for_phase(flight.phase)


## Return the mesh for phase for the supplied arguments.
func _mesh_for_phase(phase: int) -> ArrayMesh:
	phase = posmod(phase, 360)
	if _phases.has(phase):
		return _phases[phase]
	var amount := absf(sin(phase * SOURCE_PI * DEGREES_TO_RADIANS)) * 100.0
	var angle := (amount + 188.4955596923828) * DEGREES_TO_RADIANS
	var sine := sin(angle) * 0.4000000059604645
	var cosine := cos(angle) * 0.4000000059604645
	var vertices := PackedVector3Array()
	var uv := PackedVector2Array()
	var indices := PackedInt32Array()
	# 0042464C uses the basis [X, -Z, -Y] and 00424310 emits two separate quads.
	for wing in 2:
		var sign_value := -1.0 if wing else 1.0
		var center := Vector3(sign_value * sine, 0.0, -cosine)
		var side := Vector3(-sign_value * sine, 0.0, cosine)
		var along := Vector3(0.0, -0.6000000238418579, 0.0)
		for corner in 4:
			vertices.append(center + (side if corner & 1 else -side) + (along if corner & 2 else -along))
			uv.append(Vector2(float(corner & 1), float((corner >> 1) & 1)))
		var base := wing * 4
		indices.append_array(PackedInt32Array([base, base + 1, base + 2, base + 2, base + 1, base + 3]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = indices
	var result := ArrayMesh.new()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	result.surface_set_material(0, _material)
	_phases[phase] = result
	return result


## Draw the random.
func _draw_random() -> int:
	_random = (_random * 214013 + 2531011) & 0xffffffff
	return (_random >> 16) & 32767
