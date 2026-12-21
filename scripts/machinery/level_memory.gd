extends RefCounted
## 4BD5 stores its constructor-allocated PID and replays its own SCPT with selector 10.

## Lifecycle states of the level memory.
enum State { DISABLED = 0, ARMED = 1, REPLAYING = 2, COMPLETE = 3 }

## One persistent script placement with its saved bit and playback cursor.
class Memory:
	var source: PortPlacement
	var pid: int
	var track: PortScriptTrack
	var stored := false
	var state := State.ARMED
	var frame := 0

## Reports the persistent ID recorded for an authored event.
signal written(pid: int)

var _records: Dictionary[StringName, Memory] = {}


## Connect the level memory to the supplied IDs, the supplied actors, and the authored script tracks.
## Return false when its required bindings cannot be resolved.
func configure(ids: Dictionary[StringName, int], actors: Dictionary[StringName, PortPlacement],
		tracks: Array[PortScriptTrack], saved: PackedInt32Array) -> bool:
	for id in ids:
		var actor: PortPlacement = actors.get(id)
		if actor == null or actor.actor_type != 0x4bd5 or actor.parameters[0] not in range(tracks.size()):
			return false
		var memory := Memory.new()
		memory.source = actor
		memory.track = tracks[actor.parameters[0]]
		memory.pid = ids[id]
		memory.stored = memory.pid in saved
		memory.state = State.REPLAYING if memory.stored else State.ARMED
		_records[id] = memory
	return true


## Route an incoming message to the level memory. Return whether this receiver handled it.
func receive(id: StringName, message: int) -> bool:
	var memory := _records.get(id) as Memory
	if memory == null:
		return false
	match message:
		6:
			if memory.state == State.ARMED and not memory.stored:
				memory.stored = true
				written.emit(memory.pid)
		17: memory.state = State.ARMED
		18: memory.state = State.DISABLED
	return true


## Advance the level memory by the supplied simulation ticks.
func advance(ticks: int, submit: Callable) -> void:
	var ordered := _records.keys()
	ordered.reverse()
	for id: StringName in ordered:
		var memory := _records[id]
		for tick in ticks:
			if memory.state != State.REPLAYING:
				break
			if memory.frame > memory.track.last_frame:
				memory.state = State.COMPLETE
				break
			for command in memory.track.commands:
				if command.frame == memory.frame and command.selector in [-1, 10]:
					submit.call(command, id)
			memory.frame += 1
