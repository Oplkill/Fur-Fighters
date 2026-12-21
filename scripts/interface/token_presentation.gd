extends RefCounted
## Campaign token display follows the source 30 Hz event without modifying progress.

const COMPLETION_COUNT := 100
const CUE_DURATION := 128

var displayed := 0
var live := 0
var angle := 0.0
var _clock := 0.0
var _phase := 0
var _remaining := CUE_DURATION
var _slide := 0.0
var _spin := 0.0
var _celebrating := false


## Reset the token presentation.
func reset(count: int) -> void:
	displayed = count
	live = count
	_remaining = CUE_DURATION
	_slide = 0.0
	_spin = 0.0
	angle = 0.0
	_celebrating = false


## Collect the supplied count for the token presentation.
func collect(count: int) -> void:
	if count == COMPLETION_COUNT and live == COMPLETION_COUNT - 1:
		_celebrating = true
	live = count


## Advance the token presentation for the supplied frame interval.
func advance(delta: float) -> void:
	_clock += delta * 30.0
	var ticks := int(_clock)
	_clock -= ticks
	for _index in ticks:
		_phase ^= 1
		if live != displayed and _remaining < 112:
			if _remaining < 33:
				_remaining = CUE_DURATION
				angle = 0.0
				_spin = 0.0
			else:
				_remaining = 112
		if _remaining == 112 and live > displayed:
			displayed += _phase
			_remaining = 113
		if _remaining == 0:
			continue
		if _remaining < 33:
			_slide *= 0.875
		elif _remaining > 112:
			_slide = lerpf(_slide, 256.0, 0.25)
		if _remaining < 80:
			_spin = 0.0
		elif _remaining < 96:
			_spin -= 0.03
		elif _remaining < 112:
			_spin += 0.03
		angle += _spin
		_remaining -= 1
	displayed = mini(displayed, live)


## Return the horizontal shift from the current state.
func horizontal_shift() -> float:
	return 0.0 if live == COMPLETION_COUNT else int((255.0 - _slide) * 0.5)


## Report whether the celebrating condition is satisfied.
func celebrating() -> bool:
	return _celebrating and _remaining > 0
