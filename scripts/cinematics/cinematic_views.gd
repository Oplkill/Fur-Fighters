extends RefCounted
## NewYk_CS uses the authored virtual 640-pixel split-screen layout.

const WIDTHS := [
	[Vector2(0, 640)],
	[Vector2(0, 320), Vector2(320, 640)],
	[Vector2(0, 223), Vector2(224, 418), Vector2(420, 640)],
]

var _canvas: CanvasLayer
var _backdrop: ColorRect
var _containers: Array[SubViewportContainer] = []
var _screens: Array[SubViewport] = []
var _cameras: Array[Camera3D] = []
var _source: Array[Camera3D] = [null, null, null]
var _layout := 0


## Connect the cinematic views to the supplied owner.
func bind(owner: Node3D) -> void:
	_canvas = CanvasLayer.new()
	_canvas.layer = 0
	owner.add_child(_canvas)
	_backdrop = ColorRect.new()
	_backdrop.color = Color.BLACK
	_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_canvas.add_child(_backdrop)
	for i in range(3):
		var container := SubViewportContainer.new()
		container.stretch = true
		container.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_canvas.add_child(container)
		_containers.append(container)
		var view := SubViewport.new()
		view.world_3d = owner.get_world_3d()
		view.gui_disable_input = true
		container.add_child(view)
		_screens.append(view)
		var camera := Camera3D.new()
		camera.current = true
		view.add_child(camera)
		_cameras.append(camera)
	set_layout(0)


## Rebuild the presentation from the supplied layout values.
func set_layout(layout: int) -> void:
	_layout = clampi(layout, 0, WIDTHS.size() - 1)
	_canvas.visible = _layout > 0
	var bounds: Array = WIDTHS[_layout]
	for i in range(_containers.size()):
		var panel := _containers[i]
		var show_panel := _layout > 0 and i < bounds.size() and is_instance_valid(_source[i])
		panel.visible = show_panel
		_screens[i].render_target_update_mode = SubViewport.UPDATE_ALWAYS if show_panel else SubViewport.UPDATE_DISABLED
		if i >= bounds.size():
			continue
		var span: Vector2 = bounds[i]
		panel.anchor_left = span.x / 640.0
		panel.anchor_right = span.y / 640.0
		panel.anchor_top = 0.0
		panel.anchor_bottom = 1.0


## Perform the select step for the cinematic views.
func select(slot: int, camera: Camera3D) -> void:
	_source[slot] = camera
	set_layout(_layout)


## Update global transform, fov, and near.
func update() -> void:
	if _layout == 0:
		return
	for i in range(_cameras.size()):
		var source := _source[i]
		if not is_instance_valid(source):
			continue
		var camera := _cameras[i]
		camera.global_transform = source.global_transform
		camera.fov = source.fov
		camera.near = source.near
		camera.far = source.far
