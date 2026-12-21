extends Control
## Campaign section 6/1, with a 640 × 480 text layout and a 30 Hz clock.

## Emitted when the active operation completes.
signal finished
## Notifies listeners of the skipped event.
signal skipped
## Reports why the sequence cannot continue.
signal playback_fault(detail: String)

const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const DIRECTORY := "res://generated/credits/"
const DESIGN_SIZE := Vector2(640.0, 480.0)
const TICKS_PER_ROW := 50

## Lifecycle states of the credits sequence.
enum State { IDLE, PREPARED, PLAYING, DONE }

var _state := State.IDLE
var _rows: Array
var _fonts: Array
var _pages: Array[Texture2D]
var _ticks := 0
var _clock := 0.0
var _escape_armed := false

@onready var _music: AudioStreamPlayer = $Music


## Initialize the credits sequence after its scene children become available. Connect scene signals.
func _ready() -> void:
	set_physics_process(false)
	resized.connect(queue_redraw)


## Connect the credits sequence to the supplied character.
func configure(_locale: String, character: int) -> Error:
	if _state != State.IDLE or not is_node_ready() or character not in range(6):
		return ERR_INVALID_PARAMETER
	var data := Dialogue.read_object(DIRECTORY + "manifest.json")
	_rows = data.get("rows", [])
	_fonts = data.get("fonts", [])
	if data.get("format", "") != "prototype.credits.v1" or int(data.get("terminator", -1)) != 3:
		return _fail("The credits table or its terminator is unavailable.")
	if _rows.is_empty() or _fonts.size() != 2:
		return _fail("The credits rows or font lookups are unavailable.")
	_pages.clear()
	for filename: String in data.get("pages", []):
		var path := DIRECTORY + filename
		if not ResourceLoader.exists(path, "Texture2D"):
			return _fail("Missing credits glyph page " + path)
		var page := load(path) as Texture2D
		_pages.append(page)
	if not _validate_rows():
		return _fail("A credits row or its glyphs are invalid.")
	var music := Dialogue.ROOT + str(data.get("music", ""))
	if not ResourceLoader.exists(music, "AudioStreamOggVorbis"):
		return _fail("Missing credits track " + music)
	var source := load(music) as AudioStreamOggVorbis
	var looping := source.duplicate() as AudioStreamOggVorbis
	looping.loop = true
	_music.stream = looping
	_state = State.PREPARED
	return OK


## Begin the credits sequence.
func begin() -> void:
	if _state != State.PREPARED:
		return
	_state = State.PLAYING
	_music.play()
	set_physics_process(true)
	queue_redraw()


## Run the credits sequence update on the physics clock.
func _physics_process(delta: float) -> void:
	_clock += delta * 30.0
	while _state == State.PLAYING and _clock + 0.0000001 >= 1.0:
		_clock -= 1.0
		_advance_tick(Input.is_physical_key_pressed(KEY_ESCAPE))
	queue_redraw()


## Advance the tick. Update ticks and escape armed.
func _advance_tick(escape_pressed: bool) -> void:
	_ticks += 1
	if not escape_pressed:
		_escape_armed = true
	if escape_pressed and _escape_armed:
		_finish(true)
	elif _ticks / TICKS_PER_ROW == _rows.size():
		_finish(false)


## Finish the credits sequence.
func _finish(was_skipped: bool) -> void:
	_state = State.DONE
	set_physics_process(false)
	_music.stop()
	if was_skipped:
		skipped.emit()
	else:
		finished.emit()


## Report the error and stop the current operation.
func _fail(detail: String) -> Error:
	playback_fault.emit(detail)
	return ERR_FILE_CORRUPT


## Draw the credits sequence from its current presentation state.
func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color.BLACK)
	if _state != State.PLAYING:
		return
	draw_set_transform(Vector2.ZERO, 0.0, size / DESIGN_SIZE)
	var index := _ticks / TICKS_PER_ROW
	var y := int(DESIGN_SIZE.y) - _ticks % TICKS_PER_ROW
	while index >= 0 and y > -TICKS_PER_ROW:
		var row: Dictionary = _rows[index]
		if int(row["kind"]) == 0:
			_draw_credit(310, y, row["left"], _fonts[1], 1)
			_draw_credit(330, y, row["right"], _fonts[1], -1)
		else:
			_draw_credit(320, y, row["left"], _fonts[0], 0)
		index -= 1
		y -= TICKS_PER_ROW


## Draw the credit.
func _draw_credit(x: int, y: int, text: String, font: Dictionary, alignment: int) -> void:
	var glyphs: Dictionary = font["glyphs"]
	var height := int(font["height"])
	if alignment >= 0:
		var width := 0
		for char: String in text:
			width += int(glyphs[char][0])
		x -= width if alignment == 1 else width / 2
	var start := x
	for char: String in text:
		if char == "\n":
			x = start
			y += height
			continue
		var glyph: Array = glyphs[char]
		var advance := int(glyph[0])
		var bounds := Vector2(advance + 1, height)
		if int(glyph[1]) != 255:
			draw_texture_rect_region(_pages[int(glyph[1])], Rect2(Vector2(x, y), bounds),
				Rect2(Vector2(glyph[2], glyph[3]), bounds), Color.WHITE, false, false)
		x += advance


## Validate the rows.
func _validate_rows() -> bool:
	for row: Dictionary in _rows:
		var kind := int(row.get("kind", -1))
		if kind not in [0, 1, 2]:
			return false
		if kind == 0:
			if not _validate_text(str(row.get("left", "")), _fonts[1]) or not _validate_text(str(row.get("right", "")), _fonts[1]):
				return false
		elif not _validate_text(str(row.get("left", "")), _fonts[0]):
			return false
	return true


## Validate the text. Return [code]false[/code] when [code]height <= 0[/code].
func _validate_text(text: String, font: Dictionary) -> bool:
	var glyphs: Dictionary = font.get("glyphs", {})
	var height := int(font.get("height", 0))
	if height <= 0:
		return false
	for char: String in text:
		var glyph: Array = glyphs.get(char, [])
		if glyph.size() != 4:
			return false
		var page := int(glyph[1])
		if page != 255 and (page not in range(_pages.size()) or glyph[2] + glyph[0] + 1 > 256 or glyph[3] + height > 256):
			return false
	return true
