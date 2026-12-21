extends Node
## Contacts and native complaint lines for visible story actors.

const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const Cast := preload("res://scripts/cinematics/cinematic_actor.gd")
const MEDIA := "res://scenes/cinematics/homew_cs_media.json"
const ENGLISH_BANK := Dialogue.CATALOG_ROOT + "dialogues/%s.en.json"
const SHOT_LAYER := 1 << 20
const MOVEMENT_LAYER := 1
const ACTOR_LINES := {0xe195: 2000, 0x0b30: 2001, 0x0e41: 2002}

## Shot receiver record owned by the friendly shot reactions.
class ShotReceiver extends StaticBody3D:
	var reaction: Callable

	## Apply an incoming damage packet using the friendly shot reactions’s own damage rules.
	func receive_damage(packet: PortDamagePacket) -> void:
		reaction.call(packet)


var _dialogue := Dialogue.new()
var _player: PortCampaignPlayer
var _clock := 0.0


## Connect the friendly shot reactions to the level scene, the active player, and the map key. Return
## false when its required bindings cannot be resolved.
func bind(level: Node3D, player: PortCampaignPlayer, key: StringName) -> bool:
	set_physics_process(false)
	var available := PackedInt32Array()
	for group: Dictionary in Dialogue.read_object(ENGLISH_BANK % key).get("groups", []):
		var id := int(group["id"])
		if id in ACTOR_LINES.values():
			available.append(id)
	var actors: Dictionary[Node3D, int] = {}
	var used := PackedInt32Array()
	for node: Node3D in level.find_children("*", "Node3D", true, false):
		var cast := node as Cast
		var id := 0
		if cast != null and cast.model != null and cast.animation != null:
			id = ACTOR_LINES.get(cast.actor_type, 0)
		elif node.is_in_group(&"prototype_friendly_sarge"):
			id = 2002
		if id == 0 or (id == 2001 and id not in available):
			continue
		actors[node] = id
		if id in available and id not in used:
			used.append(id)
	if actors.is_empty():
		return false
	for actor in actors:
		var bounds := _bounds(actor, actors[actor])
		if bounds.has_volume():
			_bind_receiver(actor, actors[actor], bounds, actors[actor] in available)
	if used.is_empty():
		return true
	var overlay := CanvasLayer.new()
	overlay.layer = 8
	add_child(overlay)
	var caption := Label.new()
	overlay.add_child(caption)
	caption.anchor_left = 0.08
	caption.anchor_top = 0.80
	caption.anchor_right = 0.92
	caption.anchor_bottom = 0.95
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	caption.hide()
	var voice := AudioStreamPlayer.new()
	voice.bus = Dialogue.BUS
	add_child(voice)
	if not _dialogue.configure(TranslationServer.get_locale(), caption, voice, key, MEDIA, used, true, true):
		push_warning(_dialogue.fault)
		return false
	_player = player
	player.combat.friendly_shot_mask = SHOT_LAYER
	return true


## Return the bounds for the supplied arguments.
func _bounds(actor: Node3D, id: int) -> AABB:
	match id:
		2000:
			var cast := actor as Cast
			var bounds: Array = Dialogue.read_object(cast.model_data_path).get("source_bounds", [])
			if bounds.size() != 6:
				return AABB()
			var minimum := Vector3(bounds[0], 0.0, bounds[4])
			return AABB(minimum, Vector3(bounds[1], bounds[3], bounds[5]) - minimum)
		2001:
			# 0B30's fixed volume is relative to the constructor's (0, 2, 1) offset.
			return AABB(Vector3(-1.75, -2.0, -2.75), Vector3(3.5, 4.5, 3.5))
		2002:
			return AABB(Vector3(-0.85, 0.0, -0.85), Vector3(1.7, 4.5, 1.7))
	return AABB()


## Bind the receiver. Update name, collision layer, and collision mask.
func _bind_receiver(actor: Node3D, id: int, bounds: AABB, has_reaction: bool) -> void:
	var body := ShotReceiver.new()
	body.name = "FriendlyShotReceiver"
	# General's 0B30 presentation is a projection. The physical actors share
	# their existing shot bounds with the player only while visible.
	var layers := (0 if id == 2001 else MOVEMENT_LAYER) | (SHOT_LAYER if has_reaction else 0)
	body.collision_layer = layers if actor.is_visible_in_tree() else 0
	body.collision_mask = 0
	body.reaction = _react.bind(actor, id)
	var collider := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = bounds.size
	collider.shape = shape
	collider.position = bounds.get_center()
	body.add_child(collider)
	actor.add_child(body)
	actor.visibility_changed.connect(func() -> void:
		body.set_deferred(&"collision_layer", layers if actor.is_visible_in_tree() else 0))


## Perform the react step for the friendly shot reactions.
func _react(packet: PortDamagePacket, actor: Node3D, id: int) -> void:
	if packet.source_actor != _player or not actor.is_visible_in_tree() or Dialogue.active_for(get_parent()) != null:
		return
	_dialogue.start(id, 10)
	if _dialogue.active:
		_clock = 0.0
		set_physics_process(true)


## Run the friendly shot reactions update on the physics clock.
func _physics_process(delta: float) -> void:
	if Dialogue.active_for(get_parent()) != _dialogue:
		_dialogue.cancel()
	else:
		_dialogue.confirm(_player.dialogue_accept_held())
		_clock += delta * 30.0
		var ticks := floori(_clock)
		_clock -= ticks
		for tick in ticks:
			_dialogue.step()
	if not _dialogue.active:
		set_physics_process(false)


## Release resources and restore state when the friendly shot reactions leaves the scene tree.
func _exit_tree() -> void:
	if _dialogue.active:
		_dialogue.cancel()
