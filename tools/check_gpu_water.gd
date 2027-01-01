extends SceneTree
## Compare the actual Compatibility render target with the CPU reference.
## Run windowed with --audio-driver Dummy --script tools/check_gpu_water.gd -- --no-mouse-capture.
const Reference := preload("res://scripts/environment/source_water_waves.gd")
const GpuGrid := preload("res://scripts/environment/gpu_water_waves.gd")


func _initialize() -> void:
	call_deferred("_check")


func _check() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("Water comparison needs a rendering window.")
		quit(1)
		return
	var host := Node3D.new()
	root.add_child(host)
	var cpu := Reference.new()
	var gpu := GpuGrid.new()
	var footprint := Vector2(60, 112)
	cpu.configure(footprint, 288)
	gpu.configure(footprint, 288)
	var texture := gpu.bind_surface(host)
	var worst := 0.0
	# Include idle draws, successive hits, edges, catch-up steps and noise wraparound.
	for frame in 80:
		await process_frame
		var steps: int = [1, 1, 3, 1, 0, 2, 5, 1][frame % 8]
		for step in steps:
			if step == 1 or frame == 0:
				for grid in [cpu, gpu]:
					grid.impulse(Vector3(4, 0, 6), footprint, 0.3, 0.5)
					grid.impulse(Vector3(4, 0, 6), footprint, 1.0, 0.5)
					grid.impulse(Vector3.ZERO, footprint, 0.1, 0.5)
			var units := 1.0 if frame % 7 == 0 else 0.5
			cpu.advance(units)
			gpu.advance(units)
		await RenderingServer.frame_post_draw
		var pixels := texture.get_image().get_data()
		for i in cpu.forward.size():
			worst = maxf(worst, absf(cpu.history[i] - _height(pixels, i * 4)))
			worst = maxf(worst, absf(cpu.forward[i] - _height(pixels, i * 4 + 2)))
		if worst > 0.01:
			push_error("Water diverged at tick %d by %f" % [cpu.ticks, worst])
			quit(1)
			return
	print("Water ticks %d, peak height error %f" % [cpu.ticks, worst])
	quit()


func _height(pixels: PackedByteArray, index: int) -> float:
	var raw := pixels[index] * 256 + pixels[index + 1]
	return (raw - 65536 if raw >= 32768 else raw) / 32767.0
