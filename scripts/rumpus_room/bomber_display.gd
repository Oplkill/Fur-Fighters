extends Node2D
## The cabinet runs at 30 Hz and draws original sprites into a native 128×128 viewport.

## Reports the updated best to listeners.
signal best_changed(value: int)

## Named operating modes of the bomber display.
enum Mode { PLAY, ATTRACT, READY }
## Execution stages of the bomber display.
enum Stage { FLIGHT, RESET_ROUND, NEW_GAME, WAIT }
## Named wait values used by the bomber display.
enum Wait { START, NEXT_ROUND, CRASH, GAME_OVER, LANDING, LANDED }

## Debris record owned by the bomber display.
class Debris:
	var point: Vector2
	var velocity: Vector2
	var color: Color
	var ticks: int

## Sprites lookup table used by this scene.
@export var sprites: Dictionary[StringName, Texture2D]
## Rounds used by this scene, in authored order.
@export var rounds: Array[PackedInt32Array]

var mode := Mode.ATTRACT
var stage := Stage.NEW_GAME
var wait := Wait.START
var delay := 0
var score := 0
var best := 100
var lives := 3
var round_number := 0
var board := PackedInt32Array()
var plane := Vector2i.ZERO
var bomb := Vector2i.ZERO
var strength := 2
var falling := false
var queued := false
var cooldown := 0
var repeat_cooldown := 12
var _start := false
var _drop := false
var _interactive := false
var _live_clock := false
var _first_impact := false
var _landing := Vector2.ZERO
var _landing_velocity := Vector2.ZERO
var _landing_age := 0
var _wheels := 0
var _debris: Array[Debris] = []
var _images: Dictionary[StringName, Image] = {}
var _seed := 1
var _debris_seed := 1


## Update interactive, start, and drop.
func request(argument: int) -> void:
	if argument == 2 and not _interactive:
		_interactive = true
		_start = true
	elif argument == 3:
		_drop = true


## Advance the bomber display through the current update. Advance debris and advance flight.
func advance(world_tick: int) -> void:
	if _start:
		_start = false
		_live_clock = true
		mode = Mode.PLAY
		stage = Stage.NEW_GAME
	@warning_ignore("integer_division")
	var column := (plane.x + _width(&"plane") / 2) / 8
	var automatic := mode != Mode.PLAY and cooldown == 0 and not falling and column in range(16) \
		and board.size() == 48 and board[column * 3] > 0
	cooldown = maxi(0, cooldown - 1)
	if (_drop and not falling and cooldown == 0 and stage == Stage.FLIGHT) or automatic:
		_drop = false
		queued = true
		@warning_ignore("integer_division")
		bomb = Vector2i(column * 8 + 4 - _width(&"bomb") / 2, plane.y - 2 + _height(&"plane") / 2)
	_advance_debris()
	match stage:
		Stage.FLIGHT:
			_advance_flight(world_tick)
			if falling or queued:
				_advance_bomb()
			if _collided():
				stage = Stage.WAIT
				wait = Wait.CRASH
				delay = 60
				_scatter(plane, &"plane", 120)
		Stage.RESET_ROUND:
			_reset_round()
			stage = Stage.FLIGHT
		Stage.NEW_GAME:
			score = 0
			lives = 3
			round_number = 0
			repeat_cooldown = 12
			_reset_round()
			_wait_for(Wait.START, 60)
		Stage.WAIT:
			if falling:
				_advance_bomb()
			if wait == Wait.LANDING:
				_advance_landing()
			delay -= 1
			if delay < 0:
				_finish_wait()
	if stage == Stage.FLIGHT and (not falling or queued) and cooldown == 0:
		bomb = Vector2i(int(plane.x + _width(&"plane") * 0.5 - _width(&"bomb") * 0.5), plane.y + 12)
	queue_redraw()


## Perform the wait for step for the bomber display.
func _wait_for(next: Wait, ticks: int) -> void:
	stage = Stage.WAIT
	wait = next
	delay = ticks


## Finish wait.
func _finish_wait() -> void:
	match wait:
		Wait.START: stage = Stage.FLIGHT
		Wait.NEXT_ROUND: stage = Stage.RESET_ROUND
		Wait.CRASH:
			lives -= 1
			if lives > 0:
				_wait_for(Wait.NEXT_ROUND, 60)
			else:
				_wait_for(Wait.GAME_OVER, 90)
		Wait.GAME_OVER:
			if mode == Mode.PLAY:
				if score > best:
					best = score
					best_changed.emit(best)
				mode = Mode.READY
			_interactive = false
			stage = Stage.NEW_GAME
		Wait.LANDED:
			round_number += 1
			if round_number % rounds.size() == 0:
				repeat_cooldown = mini(20, repeat_cooldown + 4)
			_wait_for(Wait.NEXT_ROUND, 60)


## Reset the round.
func _reset_round() -> void:
	plane = Vector2i(-_width(&"plane"), 12)
	board = rounds[round_number % rounds.size()].duplicate()
	strength = 2 + (_random() & 1)
	falling = false
	queued = false


## Advance the flight. Update X, Y, and landing.
func _advance_flight(world_tick: int) -> void:
	if world_tick % 2 == 0:
		plane.x += 1
	if plane.x <= _width(&"plane") + 127:
		return
	plane.x = -_width(&"plane")
	for column in 16:
		if board[column * 3] > 0:
			plane.y += 8
			return
	_wait_for(Wait.LANDING, 99999)
	_landing = Vector2(plane.x, 120 - 2 * _height(&"plane") - _height(&"wheels"))
	_landing_velocity = Vector2(1.0, _height(&"plane") / 64.0)
	_landing_age = -15
	_wheels = 0


## Test the collided condition for the supplied state.
func _collided() -> bool:
	@warning_ignore("integer_division")
	var column := (plane.x + _width(&"plane")) / 8
	return column in range(16) and 120 - board[column * 3] * 8 <= plane.y + _height(&"plane")


## Advance the landing. Update Y, wheels, and landing.
func _advance_landing() -> void:
	_landing.y = minf(_landing.y, 121.0 - _height(&"plane") - _height(&"wheels"))
	if _landing_velocity.x < 0.0002:
		_wait_for(Wait.LANDED, 60)
	if _landing_age > 0 and _landing_age % 6 == 0:
		_wheels = mini(_height(&"wheels") - 1, _wheels + 1)
	_landing += _landing_velocity
	_landing_velocity.x -= 0.005
	_landing_age += 1


## Advance the bomb. Update first impact and Y.
func _advance_bomb() -> void:
	if bomb.x < 1 or bomb.x > 127 or bomb.y < 1 or bomb.y > 127:
		falling = false
		queued = false
		return
	@warning_ignore("integer_division")
	if queued and bomb.x <= plane.x + _width(&"plane") / 2 - _width(&"bomb") / 2:
		falling = true
		queued = false
		_first_impact = true
		if _live_clock:
			_random()
	if not falling:
		return
	bomb.y += 4
	@warning_ignore("integer_division")
	var column := bomb.x / 8
	var height := board[column * 3]
	if bomb.y + _height(&"bomb") >= 120:
		for pixel in 32:
			var x := column * 8 + _random() % 8
			var y := 120 - _random() % 8
			_debris_pixel(Vector2i(x, y), Color(0.19, 0.52, 0.18), 60)
		cooldown = repeat_cooldown
		falling = false
	elif height > 0 and 120 - height * 8 <= bomb.y + _height(&"bomb"):
		var kind := board[column * 3 + 1]
		var tile := StringName("build%d%s" % [kind, "br" if board[column * 3 + 2] else ""])
		_scatter(Vector2i(column * 8, 120 - height * 8), tile, 60)
		score = (score + 1) & 0xffff
		board[column * 3] = height - 1
		board[column * 3 + 2] = int(height > 1)
		if _first_impact and _live_clock:
			_random()
		_first_impact = false
		strength -= 1
		if strength == 0:
			cooldown = repeat_cooldown
			falling = false
			var value := _random() % 100
			strength = 3 if value > 59 else (2 if value > 15 else 1)


## Advance the debris. Update ticks, point, and Y.
func _advance_debris() -> void:
	for index in range(_debris.size() - 1, -1, -1):
		var item := _debris[index]
		item.ticks -= 1
		item.point += item.velocity
		item.velocity.y += 0.2
		if item.ticks == 0 or item.point.x < 0.0 or item.point.x >= 128.0 or item.point.y < 8.0 or item.point.y > 120.0:
			_debris.remove_at(index)


## Return a randomized offset within the effect’s configured range.
func _scatter(origin: Vector2i, sprite: StringName, lifetime: int) -> void:
	var image := _images.get(sprite) as Image
	if image == null:
		image = sprites[sprite].get_image()
		if image == null:
			return
		_images[sprite] = image
	for y in image.get_height():
		for x in image.get_width():
			var color := image.get_pixel(x, y)
			if color.a > 0.0 and color.v > 0.0:
				_debris_pixel(origin + Vector2i(x, y), color, lifetime)


## Update point, velocity, and color.
func _debris_pixel(point: Vector2i, color: Color, lifetime: int) -> void:
	if _debris.size() >= 1024 or not Rect2i(0, 0, 128, 128).has_point(point):
		return
	var item := Debris.new()
	item.point = point
	item.velocity = Vector2(_debris_noise(), _debris_noise())
	while item.velocity.length_squared() > 0.25:
		item.velocity = Vector2(_debris_noise(), _debris_noise())
	item.color = color
	item.ticks = lifetime
	_debris.append(item)


## Draw the bomber display from its current presentation state.
func _draw() -> void:
	draw_rect(Rect2(0.0, 0.0, 128.0, 128.0), Color.BLACK)
	_sprite(&"sky", Vector2(0, 8))
	_sprite(&"grass", Vector2(0, 120))
	if stage == Stage.FLIGHT and (falling or cooldown == 0):
		_sprite([&"bomb", &"bomb3", &"bomb2"][strength - 1], bomb)
	for column in 16:
		if board.size() != 48:
			break
		var height := board[column * 3]
		var kind := board[column * 3 + 1]
		if height == 0 or kind == 0:
			continue
		var name := StringName("build%d" % kind)
		var x := column * 8
		if board[column * 3 + 2]:
			_sprite(StringName(String(name) + "br"), Vector2(x, 112 - height * 8))
		for tile in height:
			_sprite(name, Vector2(x, 120 - (height - tile) * 8))
	for item in _debris:
		draw_rect(Rect2(item.point.floor(), Vector2.ONE), item.color)
	if stage == Stage.WAIT and wait in [Wait.LANDING, Wait.LANDED]:
		_sprite(&"wheels", Vector2(_landing.x, _landing.y + _height(&"plane") - _height(&"wheels") + _wheels).floor())
		_sprite(&"plane", _landing.floor())
	elif stage == Stage.FLIGHT:
		_sprite(&"plane", plane)
	var digits := str((score if mode == Mode.PLAY else best) * 100)
	_digits(digits, 0 if mode == Mode.PLAY else 64 - digits.length() * _width(&"digi0") * 0.5, 0)
	if mode == Mode.PLAY:
		for index in maxi(0, lives - 1):
			_sprite(&"life", Vector2(119 - index * _width(&"life"), 0))
	if mode == Mode.READY:
		_centered("press", 64, &"PORT_CABINET_READY")
	elif stage == Stage.WAIT and wait in [Wait.START, Wait.NEXT_ROUND]:
		var line := _centered("round", 75, &"PORT_CABINET_ROUND")
		var number := str(round_number + 1)
		_digits(number, 64 - number.length() * _width(&"digi0") * 0.5, line)
	elif stage == Stage.WAIT and wait == Wait.GAME_OVER:
		_centered("over", 64, &"PORT_CABINET_OVER")


## Return the centered for the supplied arguments.
func _centered(name: String, y: float, translation: StringName) -> float:
	var locale := TranslationServer.get_locale().get_slice("_", 0)
	var locale_code: String = {"de": "ge", "es": "sp"}.get(locale, locale)
	var key := StringName(name + "_" + locale_code)
	if sprites.has(key):
		_sprite(key, Vector2(64 - _width(key) * 0.5, y - _height(key)))
	else:
		var font := ThemeDB.fallback_font
		var title := tr(translation)
		var width := font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
		draw_string(font, Vector2(64.0 - width * 0.5, y - 2.0), title, HORIZONTAL_ALIGNMENT_LEFT, -1, 12)
	return y


## Perform the digits step for the bomber display.
func _digits(value: String, x: float, y: float) -> void:
	for index in value.length():
		_sprite(StringName("digi" + value[index]), Vector2(x + index * _width(&"digi0"), y))


## Perform the sprite step for the bomber display.
func _sprite(id: StringName, point: Vector2) -> void:
	draw_texture(sprites[id], point)


## Return the width for the supplied arguments.
func _width(id: StringName) -> int:
	return sprites[id].get_width()


## Return the height for the supplied arguments.
func _height(id: StringName) -> int:
	return sprites[id].get_height()


## Advance the controller’s random sequence and return the resulting sample.
func _random() -> int:
	_seed = (_seed * 214013 + 2531011) & 0xffffffff
	return (_seed >> 16) & 32767


## Return the debris noise from the current state.
func _debris_noise() -> float:
	_debris_seed = (_debris_seed * 0x41c64e6d + 0x3039) & 65535
	return (_debris_seed / 32768.0 - 1.0) * 0.5
