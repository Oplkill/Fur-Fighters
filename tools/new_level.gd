extends SceneTree
## Create a standalone native campaign scene from the Godot starter template.

const TEMPLATE := preload("res://scenes/templates/campaign_level.tscn")
const PREFIX := "res://scenes/levels/"


## Start the new level command.
func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or args.size() > 2 or not args[0].is_valid_identifier() \
			or (args.size() == 2 and not args[1].is_valid_identifier()):
		push_error("Usage: --script res://tools/new_level.gd -- LEVEL [DESTINATION]")
		quit(2)
		return
	var level_key := StringName(args[0])
	var path := PREFIX + String(level_key) + ".tscn"
	if FileAccess.file_exists(path):
		push_error("Existing level preserved: " + path)
		quit(1)
		return
	var level := TEMPLATE.instantiate() as PortLevelEntry
	level.name = level_key
	level.level_key = level_key
	if args.size() == 2:
		level.get_node("NativeActions/Exit").destination = StringName(args[1])
	var packed := PackedScene.new()
	var result := packed.pack(level)
	level.free()
	if result == OK:
		result = ResourceSaver.save(packed, path)
	if result != OK:
		push_error(error_string(result))
	else:
		print(path)
	quit(0 if result == OK else 1)
