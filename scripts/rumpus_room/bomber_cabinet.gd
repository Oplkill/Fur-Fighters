extends Node
## The two authored buttons feed a Godot viewport on the original TV material.

const Display := preload("res://scripts/rumpus_room/bomber_display.gd")
const RECORDS := "user://arcade.cfg"

## Stable ID of the placement that controls this node.
@export var placement_id := &"apos_0551"
## Screen section used by the bomber cabinet.
@export var screen_section := &"static_0156"

@onready var viewport: SubViewport = $Screen
@onready var game: Display = $Screen/Game

var _actor: PortPlacement
var _player: PortCampaignPlayer
var _world_tick := 0
var _facing_last := false
var _enabled := false


## Connect the bomber cabinet to the authored world, the active player, and the editable geometry.
## Return false when its required bindings cannot be resolved.
func bind(world: PortAuthoredWorld, player: PortCampaignPlayer, geometry: Node3D) -> bool:
	_actor = world._placements.get(placement_id)
	_player = player
	if _actor == null or _actor.actor_type != 0x7048:
		return false
	var section := geometry.find_child(String(screen_section), true, false)
	if section == null:
		return false
	var meshes := section.find_children("*", "MeshInstance3D", true, false)
	if section is MeshInstance3D:
		meshes.push_front(section)
	var bound := false
	for surface: MeshInstance3D in meshes:
		for index in surface.mesh.get_surface_count():
			var current := surface.get_active_material(index) as StandardMaterial3D
			if current == null or not current.resource_name.begins_with("prsbgam6"):
				continue
			var material := current.duplicate() as StandardMaterial3D
			material.albedo_texture = viewport.get_texture()
			material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
			surface.set_surface_override_material(index, material)
			bound = true
	if not bound:
		return false
	var records := ConfigFile.new()
	if records.load(RECORDS) == OK:
		game.best = clampi(int(records.get_value("bomber", "score", 100)), 100, 65535)
	game.best_changed.connect(_save_best)
	game.advance(0)
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	world.bind_recipient(receive)
	return true


## Route an incoming message to the bomber cabinet. Return whether this receiver handled it.
func receive(id: StringName, message: int, argument: int) -> bool:
	if id != placement_id:
		return false
	if message == 6:
		game.request(argument)
	_facing_last = false
	return true


## Advance the bomber cabinet by the supplied simulation ticks.
func advance(ticks: int) -> void:
	_enabled = _actor.global_position.distance_squared_to(_player.rescue_pose().origin) < 2500.0 and _facing_last
	var toward := _actor.global_position - _player.view.global_position
	_facing_last = _actor.global_basis.z.dot(toward) < 0.0
	for index in ticks:
		_world_tick += 1
		if _enabled:
			game.advance(_world_tick)
	if _enabled and ticks > 0:
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


## Detach checkpoint. Disconnect scene signals.
func detach_checkpoint() -> Dictionary:
	game.best_changed.disconnect(_save_best)
	viewport.remove_child(game)
	return {"display": game, "tick": _world_tick}


## Restore checkpoint. Update world tick and render target update mode.
func restore_checkpoint(state: Dictionary) -> void:
	viewport.remove_child(game)
	game.queue_free()
	game = state.display
	_world_tick = state.tick
	viewport.add_child(game)
	game.best_changed.connect(_save_best)
	game.queue_redraw()
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


## Save best.
func _save_best(value: int) -> void:
	var records := ConfigFile.new()
	var error := records.load(RECORDS)
	if error != OK and error != ERR_FILE_NOT_FOUND:
		return
	var former := int(records.get_value("bomber", "score", 100))
	if value <= former:
		return
	records.set_value("bomber", "score", value)
	var pending := RECORDS + ".pending"
	if records.save(pending) == OK:
		DirAccess.rename_absolute(ProjectSettings.globalize_path(pending), ProjectSettings.globalize_path(RECORDS))
