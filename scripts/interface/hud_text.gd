extends Control
## Draw the prototype's atlas glyphs with a Unicode fallback for other scripts.

const ATLAS := preload("res://generated/hud/glyphs.png")
const FONTS_PATH := "res://generated/hud/glyphs.json"
static var _fonts: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FONTS_PATH))

## Horizontal alignment for atlas text and its fallback font.
enum Alignment { LEFT = 0, CENTER = 1, RIGHT = 2 }

## Alignment used by the HUD text.
@export var alignment: Alignment = Alignment.LEFT
## Enable the large behavior.
@export var large := false

var text := "":
	set(value):
		if text != value:
			text = value
			queue_redraw()


## Draw the HUD text from its current presentation state.
func _draw() -> void:
	if text.is_empty():
		return
	var style: Dictionary = _fonts["2" if large else "0"]
	var glyphs: Dictionary = style["glyphs"]
	var width := 0.0
	for letter in text:
		if not glyphs.has(letter):
			_draw_unicode()
			return
		width += float(glyphs[letter][0])
	var scale_x := minf(1.0, size.x / maxf(width, 1.0))
	var start := _aligned_x(width * scale_x)
	var shadow := 4.0 if large else 2.0
	_draw_glyphs(glyphs, float(style["height"]), Vector2(start + shadow, shadow), scale_x,
		Color(0, 0, 0, 1.0 if large else 0.247))
	_draw_glyphs(glyphs, float(style["height"]), Vector2(start, 0), scale_x, Color.WHITE)


## Draw the glyphs.
func _draw_glyphs(glyphs: Dictionary, height: float, cursor: Vector2, scale_x: float, tint: Color) -> void:
	for letter in text:
		var glyph: Array = glyphs[letter]
		var width := float(glyph[0])
		if glyph[3]:
			draw_texture_rect_region(ATLAS, Rect2(cursor, Vector2((width + 1) * scale_x, height)),
				Rect2(float(glyph[1]), float(glyph[2]), width + 1, height), tint)
		cursor.x += width * scale_x


## Return the aligned X for the supplied arguments.
func _aligned_x(width: float) -> float:
	if alignment == Alignment.RIGHT:
		return size.x - width
	if alignment == Alignment.CENTER:
		return (size.x - width) * 0.5
	return 0.0


## Draw the unicode.
func _draw_unicode() -> void:
	var font := ThemeDB.fallback_font
	var point_size := 28 if large else 18
	var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, point_size).x
	if width > size.x:
		point_size = maxi(8, floori(point_size * size.x / width))
		width = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, point_size).x
	var origin := Vector2(_aligned_x(width), font.get_ascent(point_size))
	draw_string_outline(font, origin + Vector2(2, 2), text, HORIZONTAL_ALIGNMENT_LEFT,
		-1, point_size, 4, Color(0, 0, 0, 0.74))
	draw_string_outline(font, origin, text, HORIZONTAL_ALIGNMENT_LEFT, -1, point_size, 3, Color("#aa3b14"))
	draw_string(font, origin, text, HORIZONTAL_ALIGNMENT_LEFT, -1, point_size, Color("#ffec38"))
