extends Node3D
## A presentation-only rig. The selected hero still owns hit detection, abilities,
## weapon sockets and first-person hands on both the host and remote clients.

const Catalog := preload("res://scripts/arena/cast_catalog.gd")
enum Action { REST, MOVE, STRIKE, DOWN }
## Clip indices follow the imported enemy controllers. NPCs with only one
## recorded pose keep it while moving and use a procedural tilt on defeat.
const CLIPS := {
	"bear": [9, 2, 18, 23], "croc": [3, 0, 5, -1], "dfox": [0, 1, 4, -1],
	"pcock": [4, 6, 9, -1], "arma": [4, 0, 7, -1], "cham": [7, 0, 1, -1],
	"gronda": [0, 1, 2, 3], "shrimp": [2, 0, 5, -1],
}
var _actor: CharacterBody3D
var _animation: AnimationPlayer
var _clips := [0, 0, 0, -1]
var _action := -1
var _has_idle := false


## Attach after combat has resolved its original bones and animation player.
func bind(hero: CharacterBody3D, model: Node3D, weapon: Node3D, entry: Dictionary) -> void:
	_actor = hero
	var scene := load(entry.path) as PackedScene
	if scene == null:
		return
	var visual := scene.instantiate() as Node3D
	for part: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if weapon != null and (part == weapon or weapon.is_ancestor_of(part)):
			continue
		part.hide()
	# Pose records use model-relative paths on independently instantiated peers.
	name = "ArenaCostume"
	model.add_child(self)
	add_child(visual)
	PortNativeMaterials.apply(visual)
	Catalog.show_group(visual, entry.group)
	var bounds := AABB()
	var inverse := global_transform.affine_inverse()
	for part: MeshInstance3D in visual.find_children("*", "MeshInstance3D", true, false):
		if part.visible:
			var box := inverse * part.global_transform * part.get_aabb()
			bounds = bounds.merge(box) if bounds.has_surface() else box
	var factor := 3.25 / maxf(maxf(bounds.size.y, bounds.get_longest_axis_size() * 0.55), 0.01)
	visual.scale *= factor
	visual.position.y -= bounds.position.y * factor
	_animation = visual.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if entry.category == 1:
		for family in CLIPS:
			if String(entry.key).contains(family):
				_clips = CLIPS[family]
				_has_idle = _clips[Action.REST] != _clips[Action.MOVE]
				break


## Derive animation from replicated movement and combat, with no extra network stream.
func _process(delta: float) -> void:
	if not is_instance_valid(_actor) or _animation == null:
		return
	var action := Action.REST
	if _actor.health <= 0:
		action = Action.DOWN
	elif _actor.combat.owns_melee_animation():
		action = Action.STRIKE
	elif _actor.velocity.slide(Vector3.UP).length_squared() > 0.5 \
			or (_actor.arena_infected and absf(_actor.velocity.y) > 2.0):
		action = Action.MOVE
	var clip := int(_clips[action])
	var name_id := StringName("clip_%02d" % clip)
	var available := clip >= 0 and _animation.has_animation(name_id)
	var tilt := PI * 0.48 if action == Action.DOWN and not available else 0.0
	rotation.x = move_toward(rotation.x, tilt, delta * 4.5)
	# Unmapped costumes often have a walk loop as clip_00, not an idle.
	# Sample a still pose without advancing it; preserve real enemy idle clips.
	if action == Action.REST and not _has_idle:
		if _action != action and _animation.has_animation(name_id):
			_animation.play(name_id)
			_animation.seek(0.0, true)
		_animation.pause()
		_action = action
		return
	if action == _action and (_animation.is_playing() or action == Action.DOWN):
		return
	_action = action
	if not available:
		name_id = &"clip_00"
	if _animation.has_animation(name_id):
		_animation.play(name_id, 0.1)
