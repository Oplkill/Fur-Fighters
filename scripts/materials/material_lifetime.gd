extends Node
## Keep renderer dependencies alive when a preview/avatar is replaced before its first draw.

var _materials: Array[Material] = []
var _meshes: Array[Mesh] = []
var _until := 0
var _draws_left := 2
var _retired: Node3D
static var _keeper: Node
var _keeper_mode := false
var _batches: Array[Dictionary] = []


## Prepare before teardown: adding root children from _exit_tree is unsafe while
## a whole scene is being removed. One persistent keeper accepts reference batches.
static func prepare(root: Node) -> void:
	if is_instance_valid(_keeper):
		return
	var keeper := new()
	keeper._keeper_mode = true
	_keeper = keeper
	root.add_child.call_deferred(keeper)


static func hold_on_exit(model: Node3D) -> void:
	if is_instance_valid(_keeper) and model.is_inside_tree():
		var batch := _dependencies(model)
		batch.frames = 2
		_keeper._batches.append(batch)


## Overrides can also be replaced before RenderingServer consumes the old RID.
static func retain(context: Node, materials: Array[Material]) -> void:
	if materials.is_empty() or not context.is_inside_tree():
		return
	var guard := new()
	guard._materials = materials
	guard._until = Engine.get_process_frames() + 2
	context.get_tree().root.add_child(guard)


## Also used on avatar tree exit, for paths which delete a whole parent scene.
static func _dependencies(model: Node3D) -> Dictionary:
	var materials: Array[Material] = []
	var meshes: Array[Mesh] = []
	var geometry := model.find_children("*", "GeometryInstance3D", true, false)
	if model is GeometryInstance3D:
		geometry.push_front(model)
	for instance: GeometryInstance3D in geometry:
		if instance.material_overlay != null:
			materials.append(instance.material_overlay)
		if instance.material_override != null:
			materials.append(instance.material_override)
		if instance is MeshInstance3D or instance is CPUParticles3D:
			var mesh: Mesh = instance.mesh
			if mesh != null:
				meshes.append(mesh)
				for surface in mesh.get_surface_count():
					var material := mesh.surface_get_material(surface)
					if material != null:
						materials.append(material)
					if instance is MeshInstance3D:
						material = instance.get_active_material(surface)
						if material != null:
							materials.append(material)
	return {"materials": materials, "meshes": meshes}


static func protect_tree(model: Node3D):
	if not model.is_inside_tree():
		return null
	var guard := new()
	var dependencies := _dependencies(model)
	guard._materials = dependencies.materials
	guard._meshes = dependencies.meshes
	guard._until = Engine.get_process_frames() + 2
	model.get_tree().root.add_child(guard)
	return guard


static func retire(model: Node3D) -> void:
	if not model.is_inside_tree():
		model.queue_free()
		return
	var guard = protect_tree(model)
	model.hide()
	if DisplayServer.get_name() == "headless":
		model.queue_free()
		return
	model.process_mode = Node.PROCESS_MODE_DISABLED
	var contacts := model.find_children("*", "CollisionObject3D", true, false)
	if model is CollisionObject3D:
		contacts.push_front(model)
	for contact: CollisionObject3D in contacts:
		contact.set_deferred("collision_layer", 0)
		contact.set_deferred("collision_mask", 0)
	guard._retired = model


func _process(_delta: float) -> void:
	if _keeper_mode:
		if DisplayServer.get_name() == "headless":
			_release_batches()
		return
	if DisplayServer.get_name() == "headless" and Engine.get_process_frames() >= _until:
		if is_instance_valid(_retired):
			_retired.queue_free()
		queue_free()


func _exit_tree() -> void:
	if is_instance_valid(_retired) and not _retired.is_queued_for_deletion():
		_retired.queue_free()


func _ready() -> void:
	if DisplayServer.get_name() != "headless":
		RenderingServer.frame_post_draw.connect(_draw_finished)


func _draw_finished() -> void:
	if _keeper_mode:
		_release_batches()
		return
	_draws_left -= 1
	if _draws_left <= 0:
		if is_instance_valid(_retired):
			_retired.queue_free()
			_retired = null
			_draws_left = 2 # Keep mesh/default/override resources after geometry deletion too.
		else:
			queue_free()


func _release_batches() -> void:
	for index in range(_batches.size() - 1, -1, -1):
		_batches[index].frames -= 1
		if _batches[index].frames <= 0:
			_batches.remove_at(index)
