@tool
extends EditorPlugin
## Placement IDs survive Scene dock duplication, moves, saves and reloads.

var _layer: Node
var _crypto := Crypto.new()


## Watch the current scene and listen for additional scenes and newly added nodes.
func _enter_tree() -> void:
	scene_changed.connect(_watch_scene)
	get_tree().node_added.connect(_node_added)
	_watch_scene(EditorInterface.get_edited_scene_root())


## Disconnect the editor’s scene and node observers when the plugin is disabled.
func _exit_tree() -> void:
	scene_changed.disconnect(_watch_scene)
	get_tree().node_added.disconnect(_node_added)
	_layer = null


## Scan the edited scene for placements that need a unique stable ID.
func _watch_scene(root: Node) -> void:
	_layer = root.get_node_or_null("Placements") if root != null else null


## Schedule an ID check after the editor adds or duplicates a placement.
func _node_added(node: Node) -> void:
	if is_instance_valid(_layer) and node.get_parent() == _layer and _is_placement(node):
		_assign_id.call_deferred(node.get_instance_id())


## Generate an ID for a new placement without changing IDs already owned by other placements.
func _assign_id(instance: int) -> void:
	var node := instance_from_id(instance) as Node
	if node == null or not is_instance_valid(_layer) or node.get_parent() != _layer:
		return
	var root := EditorInterface.get_edited_scene_root()
	if root == null or node.owner != root:
		return
	var used: Dictionary[StringName, bool] = {}
	for child in _layer.get_children():
		if child != node and _is_placement(child):
			used[StringName(child.get(&"source_id"))] = true
	var key := StringName(node.get(&"source_id"))
	if not key.is_empty() and not used.has(key):
		return
	while key.is_empty() or used.has(key):
		key = StringName("local_" + _crypto.generate_random_bytes(8).hex_encode())
	node.set(&"source_id", key)
	EditorInterface.mark_scene_as_unsaved()


## Identify the authored placement nodes managed by this editor plugin.
func _is_placement(node: Node) -> bool:
	var script := node.get_script() as Script
	return script != null and script.get_global_name() == &"PortPlacement"
