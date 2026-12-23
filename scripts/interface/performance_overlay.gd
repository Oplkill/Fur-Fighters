extends CanvasLayer
## F3 frame timing display shared by campaign and arena sessions.

const REPORT_US := 1000000
const MAX_SAMPLES := 4096
const LOG_PATH := "user://diagnostics/performance.jsonl"
const NAVIGATION := "res://generated/navigation.json"
const PROCESS_STAGE := &"PORT_PERF_PROCESS"
const PHYSICS_STAGE := &"PORT_PERF_PHYSICS"

@onready var panel: PanelContainer = $Panel
@onready var lines: Label = $Panel/Lines

var read_context: Callable
var _samples := PackedFloat64Array()
var _start := 0
var _previous := 0
var _elapsed := 0.0
var _frames := 0
var _frame_sum := 0.0
var _worst := 0.0
var _stages := {PROCESS_STAGE: 0.0, PHYSICS_STAGE: 0.0}
var _report: Dictionary = {}
var _level: String
var _title: String
var _titles: Dictionary[String, String] = {}


## Initialize the performance overlay after its scene children become available.
func _ready() -> void:
	set_process(false)


## Handle input events used by the performance overlay. Consume handled input and update visibility.
func _input(event: InputEvent) -> void:
	if not event is InputEventKey or event.physical_keycode != KEY_F3 or not event.pressed or event.echo:
		return
	if not read_context.is_valid():
		return
	var context: Dictionary = read_context.call()
	if context.is_empty():
		return
	get_viewport().set_input_as_handled()
	_update_level(context, Time.get_ticks_usec())
	panel.visible = not panel.visible
	if not is_processing():
		set_process(true)
	if panel.visible:
		_render()


## Update the performance overlay once per rendered frame. Update visibility.
func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	if _start == 0:
		_previous = now
		_reset_window(now)
		return
	var frame_ms := (now - _previous) / 1000.0
	_previous = now
	var context: Dictionary = read_context.call()
	if context.is_empty():
		panel.hide()
		_reset_window(now)
		return
	if _update_level(context, now):
		return
	_frames += 1
	_frame_sum += frame_ms
	_worst = maxf(_worst, frame_ms)
	if _samples.size() < MAX_SAMPLES:
		_samples.append(frame_ms)
	_sample_stage(PROCESS_STAGE, Performance.TIME_PROCESS, frame_ms)
	_sample_stage(PHYSICS_STAGE, Performance.TIME_PHYSICS_PROCESS, frame_ms)
	if now - _start < REPORT_US:
		return
	var seconds := (now - _start) / float(REPORT_US)
	_elapsed += seconds
	_samples.sort()
	var slowest := PHYSICS_STAGE if _stages[PHYSICS_STAGE] > _stages[PROCESS_STAGE] else PROCESS_STAGE
	var position: Vector3 = context.get("position", Vector3.ZERO)
	_report = {
		"elapsed_s": _elapsed,
		"level": _level,
		"level_title": _title,
		"position": [position.x, position.y, position.z],
		"fps": _frames / seconds,
		"mean_ms": _frame_sum / _frames,
		"p95_ms": _samples[ceili(_samples.size() * 0.95) - 1],
		"worst_ms": _worst,
		"frames": _frames,
		"slowest_stage": slowest,
		"slowest_ms": _stages[slowest],
		"process_ms": _stages[PROCESS_STAGE],
		"physics_ms": _stages[PHYSICS_STAGE],
		"rss_mb": _resident_memory_mb(),
		"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"draw_calls": int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
	}
	if context.get("ping_ms", -1.0) >= 0.0:
		_report["ping_ms"] = context.ping_ms
	_report["log_failed"] = not _write_report()
	if panel.visible:
		_render()
	_reset_window(now)


## Sample the stage.
func _sample_stage(stage: StringName, monitor: Performance.Monitor, frame_ms: float) -> void:
	var duration := Performance.get_monitor(monitor) * 1000.0
	# Engine counters can still hold the peak from before collection began.
	if duration <= frame_ms:
		_stages[stage] = maxf(_stages[stage], duration)


## Update the level. Return [code]false[/code] when [code]key == _level[/code].
func _update_level(context: Dictionary, now: int) -> bool:
	var key := String(context["level"])
	if key == _level:
		return false
	if _titles.is_empty():
		# Campaign settings and the F2 map list use the same exported titles.
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(NAVIGATION))
		if data is Dictionary:
			for entry: String in data.get("levels", {}):
				_titles[entry] = str(data.levels[entry].settings.get("title", entry))
	_level = key
	_title = tr(&"PORT_DEBUG_CREDITS") if key == "credits" else _titles.get(key, key)
	_report.clear()
	_previous = now
	_reset_window(now)
	if panel.visible:
		_render()
	return true


## Reset the window. Update start, frames, and frame sum.
func _reset_window(now: int) -> void:
	_start = now
	_frames = 0
	_frame_sum = 0.0
	_worst = 0.0
	_samples.clear()
	_stages[PROCESS_STAGE] = 0.0
	_stages[PHYSICS_STAGE] = 0.0


## Perform the render step for the performance overlay.
func _render() -> void:
	var map := tr(&"PORT_PERF_LEVEL").format({"title": _title, "key": _level})
	if _report.is_empty():
		lines.text = map + "\n" + tr(&"PORT_PERF_COLLECTING")
		return
	var rss: Variant = _report.rss_mb
	var coordinates: Array = _report.position
	var output := PackedStringArray([
		map,
		tr(&"PORT_PERF_FRAME") % [_report.fps, _report.mean_ms, _report.p95_ms],
		tr(&"PORT_PERF_SLOWEST") % [tr(_report.slowest_stage), _report.slowest_ms],
		tr(&"PORT_PERF_WORST") % [_report.worst_ms, "%.1f MB" % rss if rss != null else "—"],
	])
	if _report.has("ping_ms"):
		output.append(tr(&"PORT_PERF_PING") % _report.ping_ms)
	output.append(tr(&"PORT_PERF_LOG_ERROR" if _report.log_failed else &"PORT_PERF_LOG"))
	output.append("X: %.2f  Y: %.2f  Z: %.2f" % coordinates)
	lines.text = "\n".join(output)


## Write the report. Return [code]false[/code] when
## [code]DirAccess.make_dir_recursive_absolute(folder) != OK[/code].
func _write_report() -> bool:
	var folder := ProjectSettings.globalize_path(LOG_PATH.get_base_dir())
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		return false
	var mode := FileAccess.READ_WRITE if FileAccess.file_exists(LOG_PATH) else FileAccess.WRITE
	var file := FileAccess.open(LOG_PATH, mode)
	if file == null:
		return false
	file.seek_end()
	return file.store_line(JSON.stringify(_report))


## Return the resident memory mb from the current state.
func _resident_memory_mb() -> Variant:
	if OS.get_name() == "Linux":
		var status := FileAccess.open("/proc/self/status", FileAccess.READ)
		if status != null:
			while not status.eof_reached():
				var line := status.get_line()
				if line.begins_with("VmRSS:"):
					return line.trim_prefix("VmRSS:").strip_edges().get_slice(" ", 0).to_float() / 1024.0
	return null
