@tool
extends EditorScenePostImport
## Keep the source animation loop flags on the imported Godot clips.


## Adjust the imported scene before Godot stores it as an editor resource.
func _post_import(scene: Node) -> Object:
	var metadata_path := get_source_file().get_basename() + ".json"
	var metadata: Variant = JSON.parse_string(FileAccess.get_file_as_string(metadata_path))
	if not metadata is Dictionary or not metadata.has("clips"):
		push_error("Missing player animation metadata: " + metadata_path)
		return scene
	for animator: AnimationPlayer in scene.find_children("*", "AnimationPlayer", true, false):
		for clip: Dictionary in metadata.clips:
			for name: String in clip.animation_names:
				if animator.has_animation(name):
					var animation := animator.get_animation(name)
					animation.loop_mode = Animation.LOOP_LINEAR if clip.loop else Animation.LOOP_NONE
	return scene
