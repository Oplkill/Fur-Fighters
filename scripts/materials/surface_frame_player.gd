extends RefCounted
## Fixed-clock PGMS frame changes on the current scene's own materials.

const FrameSet := preload("res://scripts/materials/surface_frame_set.gd")
const Track := preload("res://scripts/materials/surface_frame_track.gd")
const DEFAULT := "res://generated/%s/surface_frames.tres"

## Binding record owned by the surface frame player.
class Binding:
	var track: Track
	var materials: Array[StandardMaterial3D] = []
	var active_frame := -1

var _bindings: Array[Binding] = []
var _units := 0.0


## Connect the surface frame player to the map key, the supplied root, and the supplied authored.
func bind(key: StringName, root: Node3D, authored: FrameSet = null) -> void:
	var plan := authored
	var path := DEFAULT % key
	if plan == null and ResourceLoader.exists(path, "Resource"):
		plan = load(path) as FrameSet
	if plan == null:
		return
	var by_texture := {}
	for track in plan.tracks:
		if track == null or track.target == null or track.period_ticks <= 0 or track.frames.is_empty() \
				or track.frames.has(null):
			continue
		var binding := Binding.new()
		binding.track = track
		_bindings.append(binding)
		var identifier: Variant = track.target.resource_path if not track.target.resource_path.is_empty() else track.target
		if not by_texture.has(identifier):
			by_texture[identifier] = []
		by_texture[identifier].append(binding)
	var material_instances: Dictionary[StandardMaterial3D, StandardMaterial3D] = {}
	for mesh: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if mesh.mesh == null:
			continue
		for i in mesh.mesh.get_surface_count():
			var material := mesh.get_active_material(i) as StandardMaterial3D
			if material == null or material.albedo_texture == null:
				continue
			var texture := material.albedo_texture
			var identifier: Variant = texture.resource_path if not texture.resource_path.is_empty() else texture
			if not by_texture.has(identifier):
				continue
			var instance := material_instances.get(material) as StandardMaterial3D
			if instance == null:
				instance = material if material.resource_local_to_scene else material.duplicate() as StandardMaterial3D
				instance.resource_local_to_scene = true
				material_instances[material] = instance
				for binding: Binding in by_texture[identifier]:
					binding.materials.append(instance)
			mesh.set_surface_override_material(i, instance)
	_bindings = _bindings.filter(func(binding: Binding) -> bool: return not binding.materials.is_empty())
	advance(0.0)


## Advance the surface frame player for the supplied frame interval.
func advance(delta: float) -> void:
	if _bindings.is_empty():
		return
	_units += delta * 30.0
	for binding in _bindings:
		var track := binding.track
		var frame := floori((_units + 0.0000001) / track.period_ticks) % track.frames.size()
		if frame != binding.active_frame:
			for material in binding.materials:
				material.albedo_texture = track.frames[frame]
			binding.active_frame = frame
