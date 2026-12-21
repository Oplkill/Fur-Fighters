extends RefCounted
## Build authored-size geometry from welded edges, with separate planes for
## architecture. Native sections still identify every triangle's source.

const EditorGeometry := preload("res://scripts/environment/editable_map_geometry.gd")
## Supported categories used by the map geometry parts.
enum Kind {
	VEHICLE, GLASS, DOOR, RAILING, PIPE, STAIR, CONTAINER, PLANT, FURNITURE, COLUMN, ARCH,
	WATER, TERRAIN, FLOOR, CEILING, WALL, SCENERY,
}

const WELD_GRID := 0.01
const PLANE_ALIGNMENT := 0.99
const TERRAIN := ["jungle", "cliff", "sand", "brownrock", "snow", "hill", "mud", "grass"]
const ARCHITECTURE := [
	"wall", "floor", "ceiling", "roof", "pavement", "paving", "sidewalk", "brick", "asphalt",
	"skyscraper", "tenement", "facade", "road", "snow", "cliff", "sand", "deck", "concrete", "ground",
	"grass", "carpet", "kitchentile", "wood_",
]
const OBJECT_TEXTURES := {
	Kind.VEHICLE: ["chopper", "helicopter", "rotor", "submarine", "truck", "taxi", "tyre", "tire", "windscreen", "tank"],
	Kind.GLASS: ["window", "glass"],
	Kind.DOOR: ["door", "shutter", "hatch", "gate"],
	Kind.RAILING: ["railing", "fence", "baluster"],
	Kind.PIPE: ["pipe", "duct"],
	Kind.STAIR: ["stairs", "stair", "ladder", "ladda", "step"],
	Kind.CONTAINER: ["crate", "barrel", "cardboard", "box", "drum"],
	Kind.PLANT: ["foliage", "leaves", "tree", "bush", "palm", "trunk", "plant-"],
	Kind.FURNITURE: ["bench", "chair", "table", "sofa", "cabinet", "shelf", "shelves", "counter"],
	Kind.COLUMN: ["pillar", "column", "post", "pedestal"],
	Kind.ARCH: ["arch", "niche"],
	Kind.WATER: ["water", "lava"],
}

## One imported mesh surface and the attributes needed to reconstruct its triangles.
class SourceSurface:
	var id: String
	var index: int
	var material: Material
	var texture: String
	var pose: Transform3D
	var arrays: Array

## One transformed triangle, retaining its original indices and source surface.
class Face:
	var surface: SourceSurface
	var indices: Vector3i
	var positions: PackedVector3Array
	var normal: Vector3
	var kind: Kind
	var ordinal: int

var _faces: Array[Face] = []
var _parents := PackedInt32Array()


## Split supported static geometry into editable components linked to their source triangles.
func build(key: String, geometry: Node3D) -> Node3D:
	_faces.clear()
	_parents.clear()
	var sections := PackedStringArray()
	for child in geometry.get_children():
		var instance := child as MeshInstance3D
		if instance == null or not _uses_editor_pieces(key, instance):
			continue
		if _read_instance(instance):
			sections.append(String(instance.name))

	_weld_components()
	_join_vehicle_shells(_components())

	var result := EditorGeometry.new() as Node3D
	result.name = "GeometryParts"
	result.set_meta(&"source_sections", sections)
	var pieces: Array[MeshInstance3D] = []
	for component: Array in _components().values():
		pieces.append(_mesh_piece(component))
	pieces.sort_custom(func(a: MeshInstance3D, b: MeshInstance3D) -> bool: return String(a.name) < String(b.name))
	for node in pieces:
		result.add_child(node)
		node.owner = result
	return result


## Return whether the map geometry parts uses editor pieces.
func _uses_editor_pieces(key: String, instance: MeshInstance3D) -> bool:
	var id := String(instance.name)
	if not id.begins_with("static_") or instance.mesh == null:
		return false
	# The cabinet supplies a live viewport and the bridge meshes are hidden on purpose.
	if key == "dino_l3" and id == "static_0156":
		return false
	return key != "newyk_l2" or id not in ["static_0009", "static_0010"]


## Read the instance.
func _read_instance(instance: MeshInstance3D) -> bool:
	var first := _faces.size()
	var mesh := instance.mesh as ArrayMesh
	if mesh == null:
		return false
	for surface_index in mesh.get_surface_count():
		if mesh.surface_get_primitive_type(surface_index) != Mesh.PRIMITIVE_TRIANGLES:
			continue
		var source := SourceSurface.new()
		source.id = String(instance.name)
		source.index = surface_index
		source.material = instance.get_active_material(surface_index)
		source.texture = source.material.resource_name.get_slice(":", 0).to_lower() if source.material else "surface"
		source.pose = instance.transform
		source.arrays = mesh.surface_get_arrays(surface_index)
		var vertices: PackedVector3Array = source.arrays[Mesh.ARRAY_VERTEX]
		if vertices.is_empty():
			continue
		var indices: PackedInt32Array = source.arrays[Mesh.ARRAY_INDEX] if source.arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		var count := indices.size() if not indices.is_empty() else vertices.size()
		for start in range(0, count, 3):
			var face := Face.new()
			face.surface = source
			face.ordinal = start / 3
			face.indices = Vector3i(start, start + 1, start + 2) if indices.is_empty() else Vector3i(indices[start], indices[start + 1], indices[start + 2])
			face.positions = PackedVector3Array([
				source.pose * vertices[face.indices.x],
				source.pose * vertices[face.indices.y],
				source.pose * vertices[face.indices.z],
			])
			var positions := face.positions
			face.normal = (positions[2] - positions[0]).cross(positions[1] - positions[0]).normalized()
			face.kind = _kind(source.texture, face.normal)
			_faces.append(face)
	return first != _faces.size()


## Classify a face from texture tokens and its normal. Token priority is the authored order.
func _kind(texture: String, normal: Vector3) -> Kind:
	for object_kind: Kind in OBJECT_TEXTURES:
		for token: String in OBJECT_TEXTURES[object_kind]:
			if token in texture:
				return object_kind
	for token: String in TERRAIN:
		if token in texture:
			return Kind.TERRAIN
	for token: String in ARCHITECTURE:
		if token in texture:
			# Snow and earth wrapping around terrain still keep each continuous slope.
			if normal.y > 0.65:
				return Kind.FLOOR
			if normal.y < -0.65:
				return Kind.CEILING
			return Kind.WALL
	return Kind.SCENERY


## Join adjacent compatible faces by quantized edge positions and plane alignment.
func _weld_components() -> void:
	var vertices: Dictionary[Vector3i, int] = {}
	var edges: Dictionary[Vector2i, Array] = {}
	for index in _faces.size():
		_parents.append(index)
		var face := _faces[index]
		var ids := PackedInt32Array()
		for point in face.positions:
			var cell := Vector3i((point / WELD_GRID).round())
			if not vertices.has(cell):
				vertices[cell] = vertices.size()
			ids.append(vertices[cell])
		for corner in 3:
			var a := ids[corner]
			var b := ids[(corner + 1) % 3]
			if a == b:
				continue
			var edge := Vector2i(mini(a, b), maxi(a, b))
			if not edges.has(edge):
				edges[edge] = []
			for neighbor_index: int in edges[edge]:
				var neighbor := _faces[neighbor_index]
				if face.kind != neighbor.kind:
					continue
				if face.kind in [Kind.FLOOR, Kind.CEILING, Kind.WALL] and face.normal.dot(neighbor.normal) < PLANE_ALIGNMENT:
					continue
				_join(index, neighbor_index)
			edges[edge].append(index)


## Return the components from the current state.
func _components() -> Dictionary[int, Array]:
	var groups: Dictionary[int, Array] = {}
	for index in _faces.size():
		var root := _find(index)
		if not groups.has(root):
			groups[root] = []
		groups[root].append(_faces[index])
	return groups


## Join disconnected pieces of the same authored vehicle when their classification allows it.
func _join_vehicle_shells(groups: Dictionary[int, Array]) -> void:
	var shells := {}
	for group in groups:
		var first: Face = groups[group][0]
		if first.kind != Kind.VEHICLE:
			continue
		# Authored vehicles can have disconnected glass, trims and hull panels.
		# Keep close shells of one material family together across PGMS sections.
		var family := first.surface.texture
		for token: String in OBJECT_TEXTURES[Kind.VEHICLE]:
			if token in family:
				family = token
				break
		var bounds := AABB(first.positions[0], Vector3.ZERO)
		for face: Face in groups[group]:
			for point in face.positions:
				bounds = bounds.expand(point)
		if not shells.has(family):
			shells[family] = {}
		for other: int in shells[family]:
			if AABB(shells[family][other]).grow(0.15).intersects(bounds.grow(0.15)):
				_join(group, other)
		shells[family][group] = bounds


## Perform the join step for the map geometry parts.
func _join(a: int, b: int) -> void:
	var left := _find(a)
	var right := _find(b)
	_parents[maxi(left, right)] = mini(left, right)


## Find the index.
func _find(index: int) -> int:
	while _parents[index] != index:
		_parents[index] = _parents[_parents[index]]
		index = _parents[index]
	return index


## Reconstruct a component around its bounds center and preserve its stable scene node name.
func _mesh_piece(component: Array) -> MeshInstance3D:
	var first: Face = component[0]
	var bounds := AABB(first.positions[0], Vector3.ZERO)
	var sections := PackedStringArray()
	var materials := {}
	for face: Face in component:
		if not sections.has(face.surface.id):
			sections.append(face.surface.id)
		for point in face.positions:
			bounds = bounds.expand(point)
		var source := face.surface
		var format := 0
		for index in [Mesh.ARRAY_NORMAL, Mesh.ARRAY_TANGENT, Mesh.ARRAY_COLOR, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2]:
			if source.arrays[index] != null:
				format |= 1 << index
		var group := [source.material, format]
		if not materials.has(group):
			materials[group] = []
		materials[group].append(face)

	var center := bounds.get_center()
	var mesh := ArrayMesh.new()
	for group: Array in materials:
		_append_surface(mesh, materials[group], group[0], group[1], center)
	var piece := MeshInstance3D.new()
	var section := first.surface.id.trim_prefix("static_")
	piece.name = ("%s_%s_%s_%d_%04d" % [
		String(Kind.find_key(first.kind)).capitalize(), first.surface.texture, section, first.surface.index, first.ordinal,
	]).validate_node_name()
	piece.mesh = mesh
	piece.position = center
	piece.set_meta(&"base_transform", piece.transform)
	piece.set_meta(&"source_sections", sections)
	piece.set_meta(&"extras", {"section_id": first.surface.id, "dynamic": false})
	return piece


## Perform the append surface step for the map geometry parts.
func _append_surface(mesh: ArrayMesh, faces: Array, material: Material, format: int, center: Vector3) -> void:
	var builder := SurfaceTool.new()
	builder.begin(Mesh.PRIMITIVE_TRIANGLES)
	builder.set_material(material)
	var ids := {}
	for face: Face in faces:
		var source := face.surface
		for corner in 3:
			var index := face.indices[corner]
			var key := [source, index]
			if not ids.has(key):
				ids[key] = ids.size()
				_append_vertex(builder, source, index, format, face.positions[corner] - center)
			builder.add_index(ids[key])
	builder.commit(mesh)


## Perform the append vertex step for the map geometry parts.
func _append_vertex(builder: SurfaceTool, source: SourceSurface, index: int, format: int, position: Vector3) -> void:
	var arrays := source.arrays
	if format & (1 << Mesh.ARRAY_NORMAL):
		builder.set_normal((source.pose.basis.inverse().transposed() * Vector3(arrays[Mesh.ARRAY_NORMAL][index])).normalized())
	if format & (1 << Mesh.ARRAY_TANGENT):
		var offset := index * 4
		var tangent: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
		var axis := (source.pose.basis * Vector3(tangent[offset], tangent[offset + 1], tangent[offset + 2])).normalized()
		builder.set_tangent(Plane(axis, tangent[offset + 3] * signf(source.pose.basis.determinant())))
	if format & (1 << Mesh.ARRAY_COLOR):
		builder.set_color(arrays[Mesh.ARRAY_COLOR][index])
	if format & (1 << Mesh.ARRAY_TEX_UV):
		builder.set_uv(arrays[Mesh.ARRAY_TEX_UV][index])
	if format & (1 << Mesh.ARRAY_TEX_UV2):
		builder.set_uv2(arrays[Mesh.ARRAY_TEX_UV2][index])
	builder.add_vertex(position)
