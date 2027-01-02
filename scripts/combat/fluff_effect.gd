extends MultiMeshInstance3D
## PC 0x502aa5 and 0x502e13 share the size-dependent drag callback 0x502a58.

const Settings := preload("res://scripts/game_settings.gd")
const TILE := "res://generated/combat/atlas_005.png"
const LIFE := 100
const RATE := 30.0
const LIMIT := 96
static var _quad: QuadMesh
static var _active := 0

var _positions := PackedVector3Array()
var _velocities := PackedVector3Array()
var _sizes := PackedFloat32Array()
var _angles := PackedFloat32Array()
var _spin := PackedFloat32Array()
var _death := false
var _age := 0.0
var _tick := 0
var _next := PackedVector3Array()


static func hit(parent: Node, at: Vector3, direction: Vector3, player: bool) -> void:
	_emit(parent, at, direction.normalized() * 0.35, 12 if player else 4, false)


static func death(parent: Node, at: Vector3) -> void:
	_emit(parent, at, Vector3.ZERO, 50, true)


static func _emit(parent: Node, at: Vector3, drift: Vector3, count: int, death_burst: bool) -> void:
	if Settings.blood or not is_instance_valid(parent) or (_active >= LIMIT and not death_burst):
		return
	if _quad == null:
		_quad = QuadMesh.new()
		_quad.size = Vector2(2, 2)
		var material := ShaderMaterial.new()
		material.shader = preload("res://scripts/combat/fluff.gdshader")
		var tile := load(TILE) if ResourceLoader.exists(TILE) else preload("res://generated/effects/scripted/atlas_003.png")
		material.set_shader_parameter(&"tile", tile)
		_quad.material = material
	var burst := new()
	burst.name = "DeathFluff" if death_burst else "HitFluff"
	burst.top_level = true
	burst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	burst._death = death_burst
	burst._start(drift, count)
	parent.add_child(burst)
	burst.global_position = at


func _enter_tree() -> void:
	_active += 1


func _exit_tree() -> void:
	_active -= 1


func _start(drift: Vector3, count: int) -> void:
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = _quad
	multimesh.instance_count = count
	var rng := RandomNumberGenerator.new()
	var spread := 0.3 if _death else 0.04
	for i in count:
		_positions.append(Vector3.ZERO)
		var noise := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1))
		_velocities.append(drift + noise * spread)
		_sizes.append(0.1 + 0.1 * (rng.randf() if _death else rng.randi_range(0, 31) / 32.0))
		_angles.append(rng.randf() if _death else float(rng.randi_range(0, 255)))
		_spin.append(rng.randf_range(-0.1, 0.1))
	_next = _positions.duplicate()
	_step()
	_draw_particles()


func _step() -> void:
	for i in _positions.size():
		var drag := 0.5 + 2.5 * _sizes[i] * (1.0 - float(_tick) / LIFE)
		_velocities[i] *= Vector3(drag, 1.0, drag)
		_velocities[i].y -= 0.0005
		_next[i] = _positions[i] + _velocities[i]


func _process(delta: float) -> void:
	_age += delta * RATE
	if _age >= LIFE:
		visible = false
		queue_free()
		return
	while _tick < int(_age):
		var previous := _positions
		_positions = _next
		_next = previous
		_tick += 1
		_step()
	_draw_particles()


func _draw_particles() -> void:
	var remaining := 1.0 - _age / LIFE
	var tint := (200.0 / 255.0) * (1.0 if _death else remaining)
	for i in _positions.size():
		var basis_z := Basis(Vector3.BACK, _angles[i] + _spin[i] * _age)
		var offset := _positions[i].lerp(_next[i], _age - _tick)
		multimesh.set_instance_transform(i, Transform3D(basis_z.scaled(Vector3.ONE * _sizes[i] * remaining), offset))
		multimesh.set_instance_color(i, Color(tint, tint, tint))
