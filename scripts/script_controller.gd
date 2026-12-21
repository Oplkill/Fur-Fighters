class_name PortScriptController
extends RefCounted
## Stateful primary and secondary playback from prototype/scene_scripts.hpp.

## Selects the active script track or records that playback is stopped.
enum Playback { STOPPED = 0, PRIMARY = 1, SECONDARY = 2 }

var flags: int
var enabled: bool
var primary: PortScriptTrack
var secondary: PortScriptTrack
var _mode := Playback.STOPPED
var _frame := 0
var _selector := 0
var _counter := 0
var _saved := Vector3i.ZERO


## Resolve primary and secondary tracks, then apply source startup flags.
func _init(source: PortPlacement, tracks: Array[PortScriptTrack]) -> void:
	flags = source.flags
	enabled = not bool(flags & 2)
	primary = _track(tracks, source.parameters[0])
	secondary = _track(tracks, source.parameters[1])
	receive(1, 0)


## Handle authored script controls for track selection, frame jumps, and suspend or resume.
func receive(message: int, argument: int) -> void:
	match message:
		1:
			if enabled and flags & 4:
				_mode = Playback.PRIMARY
				_frame = 0
				_selector = 0
		6, 7:
			if enabled:
				_mode = Playback.PRIMARY if message == 6 else Playback.SECONDARY
				_frame = 0
				_selector = _counter if flags & 8 else argument
		17:
			enabled = true
		18:
			enabled = false
		30, 34:
			if _mode != Playback.STOPPED:
				_frame = argument if message == 30 else 0
		35:
			if flags & 8:
				_counter = argument
		37:
			_saved = Vector3i(_mode, _frame, _selector)
			_mode = Playback.STOPPED
		38:
			_mode = _saved.x as Playback
			_frame = _saved.y + 1
			_selector = _saved.z


## Submit commands for the current frame and selector. Retain looping behavior from the controller
## flags.
func advance(ticks: int, submit: Callable) -> void:
	if not enabled and flags & 32:
		return
	for _tick in ticks:
		if _mode == Playback.STOPPED:
			return
		var track := primary if _mode == Playback.PRIMARY else secondary
		if track == null or (_frame > track.last_frame and not (flags & 1)):
			_mode = Playback.STOPPED
			return
		if _frame > track.last_frame:
			_frame = 0
		else:
			for command in track.commands:
				if command.frame == _frame and (command.selector == -1 or command.selector == _selector):
					submit.call(command)
		_frame += 1


## Resolve a track index, returning null for missing or out-of-range entries.
func _track(tracks: Array[PortScriptTrack], index: int) -> PortScriptTrack:
	return tracks[index] if index >= 0 and index < tracks.size() else null
