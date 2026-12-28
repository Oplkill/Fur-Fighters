extends CanvasLayer
## Screen-space aiming aid only: never traces geometry or changes the firing direction.

const DEFAULT := preload("res://generated/pickup_presentation/reticle-world.png")
const FILENAME := "addons/crosshair/crosshair.png"
static var _texture: Texture2D
var _icon := TextureRect.new()


func _ready() -> void:
	# Below ordinary HUD/menu canvas layers, above the 3D world.
	layer = 0
	_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_icon.texture = texture()
	add_child(_icon)
	get_viewport().size_changed.connect(_layout)
	var owner_3d := get_parent() as Node3D
	owner_3d.visibility_changed.connect(func() -> void:
		if not owner_3d.is_visible_in_tree():
			hide())
	_layout()
	hide()


func _layout() -> void:
	var viewport_size := get_viewport().get_visible_rect().size
	var side := 32.0 * viewport_size.y / 480.0
	_icon.size = Vector2.ONE * side
	_icon.position = (viewport_size - _icon.size) * 0.5


## Raw PNGs work beside an exported executable without Godot's import pipeline.
## Resolve once per run; replacing a PNG takes effect after restarting the game.
static func texture() -> Texture2D:
	if _texture != null:
		return _texture
	var paths := PackedStringArray(["user://" + FILENAME])
	if not OS.has_feature("web"):
		paths.append(OS.get_executable_path().get_base_dir().path_join(FILENAME))
	paths.append("res://" + FILENAME)
	for path in paths:
		var file := FileAccess.open(path, FileAccess.READ) if FileAccess.file_exists(path) else null
		if file != null and file.get_length() <= 1024 * 1024:
			var image := Image.new()
			if image.load_png_from_buffer(file.get_buffer(file.get_length())) == OK \
					and image.get_width() <= 512 and image.get_height() <= 512:
				_texture = ImageTexture.create_from_image(image)
				return _texture
		# Bundled textures may be imported/remapped rather than stored as raw PNGs.
		if path.begins_with("res://") and ResourceLoader.exists(path, "Texture2D"):
			var imported := load(path) as Texture2D
			if imported != null and imported.get_width() <= 512 and imported.get_height() <= 512:
				_texture = imported
				return _texture
	_texture = DEFAULT
	return _texture
