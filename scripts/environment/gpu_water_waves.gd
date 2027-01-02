extends "res://scripts/environment/source_water_waves.gd"
## Keep the two most recent heights in a persistent offscreen render target.

const STEP_SHADER := preload("res://scripts/materials/wave_step.gdshader")
const EMPTY := -10000.0

var _target: SubViewport
var _passes: Array[BackBufferCopy] = []
var _frame := -1
var _queued := 0
var _dirty := false


func bind_surface(host: Node3D) -> ViewportTexture:
	_target = SubViewport.new()
	_target.name = "WaveState"
	_target.size = dimensions
	_target.disable_3d = true
	_target.gui_disable_input = true
	_target.transparent_bg = true
	_target.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
	_target.render_target_update_mode = SubViewport.UPDATE_DISABLED
	host.add_child(_target)
	# The inherited impulse calculation writes only touched cells into this staging grid.
	forward.fill(EMPTY)
	history.clear()
	return _target.get_texture()


func impulse(point: Vector3, footprint: Vector2, amplitude: float, source_time: float) -> bool:
	if not super.impulse(point, footprint, amplitude, source_time):
		return false
	_dirty = true
	return true


func advance(units: float) -> void:
	# Multiple physics ticks can precede a single draw. Each pass reads the
	# previous pass via a fresh screen copy, including across frame boundaries.
	# Bound the queue to a process frame even when a minimized window stops drawing.
	var frame := Engine.get_process_frames()
	if frame != _frame:
		for i in range(1, _queued):
			_passes[i].hide()
		_frame = frame
		_queued = 0
	if _queued == _passes.size():
		_add_pass()
	var snapshot := _passes[_queued]
	snapshot.show()
	var material := snapshot.get_child(0).material as ShaderMaterial
	material.set_shader_parameter(&"first_step", ticks == 0)
	material.set_shader_parameter(&"noise_offset", (ticks * forward.size()) & 0xffff)
	material.set_shader_parameter(&"coefficients", Vector3(pow(0.949999988079071, units),
		units * (0.20000000298023224 / step), units * noise_parameter))
	material.set_shader_parameter(&"has_impulses", _dirty)
	if _dirty:
		var image := Image.create_from_data(dimensions.x, dimensions.y, false,
			Image.FORMAT_RF, forward.to_byte_array())
		var texture := material.get_shader_parameter(&"impulses") as ImageTexture
		if texture == null:
			material.set_shader_parameter(&"impulses", ImageTexture.create_from_image(image))
		else:
			texture.update(image)
		forward.fill(EMPTY)
		_dirty = false
	_target.render_target_update_mode = SubViewport.UPDATE_ONCE
	_queued += 1
	ticks += 1


func _add_pass() -> void:
	var snapshot := BackBufferCopy.new()
	snapshot.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	var rect := ColorRect.new()
	rect.size = Vector2(dimensions)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var material := ShaderMaterial.new()
	material.shader = STEP_SHADER
	rect.material = material
	snapshot.add_child(rect)
	_target.add_child(snapshot)
	_passes.append(snapshot)
