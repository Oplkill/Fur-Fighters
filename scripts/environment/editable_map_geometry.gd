@tool
extends Node3D
## Displays the native editor pieces. The shipped render batches remain in use
## until a piece receives an authored transform or visibility override.

const Batch := preload("res://scripts/environment/static_render_batch.gd")
const ColliderEdits := preload("res://scripts/environment/geometry_piece_colliders.gd")

## Keep individual meshes for unbatched sections with runtime destructible parts.
## The owning level supplies replacement collision for the listed pieces.
var detached_pieces: Dictionary[StringName, StringName] = {}


## Initialize the editable map geometry after its scene children become available. Release owned
## nodes and update visibility.
func _ready() -> void:
	var level := get_parent() as Node3D
	if level == null:
		return
	var source := level.get_node_or_null(^"Geometry") as Node3D
	if source == null:
		return
	var pieces: Array[MeshInstance3D] = []
	var changes: Dictionary[StringName, Transform3D] = {}
	var hidden: Array[StringName] = []
	for child in get_children():
		var piece := child as MeshInstance3D
		if piece == null or not piece.has_meta(&"base_transform"):
			continue
		pieces.append(piece)
		if detached_pieces.has(piece.name):
			# The level removes the original faces once all query layers exist.
			continue
		var baseline: Transform3D = piece.get_meta(&"base_transform")
		if not piece.visible:
			hidden.append(piece.name)
		else:
			var edited_pose := transform * piece.transform
			if not edited_pose.is_equal_approx(baseline):
				changes[piece.name] = edited_pose * baseline.affine_inverse()

	if Engine.is_editor_hint():
		_prepare_editor_view.call_deferred(level, source)
		return
	if changes.is_empty() and hidden.is_empty():
		# Preserve the other surfaces sharing a detached piece's source section.
		var sections := detached_pieces.values()
		for section in sections:
			source.get_node(NodePath(section)).hide()
		# Custom authored children under this node remain available at runtime.
		for piece in pieces:
			if not sections.is_empty() and _shares_section(piece, sections):
				continue
			piece.hide()
			piece.queue_free()
		return

	ColliderEdits.apply(level, pieces, changes, hidden)
	_hide_original(source)
	var occluder := source.get_node_or_null(^"AftHangarOccluder") as OccluderInstance3D
	if occluder != null:
		occluder.hide()
	Batch.bake(self, PackedStringArray())


## Keep siblings of a destructible piece visible when replacing its source mesh.
func _shares_section(piece: MeshInstance3D, sections: Array) -> bool:
	for section in piece.get_meta(&"source_sections", PackedStringArray()):
		if StringName(section) in sections:
			return true
	return false


## Prepare editor view. Update visibility.
func _prepare_editor_view(level: Node3D, source: Node3D) -> void:
	if not is_instance_valid(level) or not is_instance_valid(source):
		return
	_hide_original(source)
	# The generated triangle shapes are queried at run time. Their gizmos
	# would display the source outline even while the editable mesh moves.
	for path in [^"Collision", ^"ProjectileSurfaces", ^"EnemySurfaces",
			^"WaterContactSurfaces", ^"RainSurfaces", ^"ButterflySurfaces"]:
		var layer := level.get_node_or_null(path)
		if layer == null:
			continue
		for shape: CollisionShape3D in layer.find_children("*", "CollisionShape3D", true, false):
			if shape.shape is ConcavePolygonShape3D and "_static_" in String(shape.get_parent().name):
				shape.hide()
				_hide_gizmos(shape)


## Hide the original. Update visibility.
func _hide_original(source: Node3D) -> void:
	var covered: PackedStringArray = get_meta(&"source_sections", PackedStringArray())
	for child in source.get_children():
		if child is MeshInstance3D and (String(child.name).begins_with("StaticRender_") or String(child.name) in covered):
			child.hide()
			if Engine.is_editor_hint():
				_hide_gizmos(child)


## Hide the gizmos.
func _hide_gizmos(node: Node3D) -> void:
	for gizmo in node.get_gizmos():
		if gizmo.has_method(&"set_hidden"):
			gizmo.set_hidden(true)
