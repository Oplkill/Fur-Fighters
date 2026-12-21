extends SubViewportContainer
## Eight source plinths and the equipped model share one small 3D viewport.

const SMALL := preload("res://generated/models/overlays-small_tobe/overlays-small_tobe.glb")
const LARGE := preload("res://generated/models/overlays-large_tobe/overlays-large_tobe.glb")
const PAW := preload("res://generated/models/overlays-paw/overlays-paw.glb")
const COLORS := [
	Color("#000000"), Color("#e23053"), Color("#eea418"), Color("#f4f133"),
	Color("#8cc248"), Color("#1a70ad"), Color("#7f3091"), Color("#d23c91"),
]
const LOCKED := Color(0.0, 0.0, 0.5, 0.38)

@onready var rig: Node3D = $World/Models

var _bases: Array[Node3D] = []
var _large: Node3D
var _gun_holder := Node3D.new()
var _gun: Node3D
var _pending := -1
var _pending_model: PackedScene
var _shown := -1
var _owned := 0
var _roll := 0.0
var _clock := 0.0
var _pickup := 0.0
var _pickup_weapon := -1
var _arrows := 0
var _pending_arrows := 0
var _materials := {}


## Initialize the HUD weapon selector after its scene children become available.
func _ready() -> void:
	for _index in COLORS.size():
		var platform := SMALL.instantiate() as Node3D
		platform.scale = Vector3.ONE * 19.0
		rig.add_child(platform)
		_bases.append(platform)
	_large = LARGE.instantiate() as Node3D
	rig.add_child(_large)
	rig.add_child(_gun_holder)


## Reset the HUD weapon selector.
func reset() -> void:
	_shown = -1
	_pending = -1
	_roll = 0.0
	_pickup = 0.0
	_pickup_weapon = -1


## Set the weapon. Update pending model, pending, and pending arrows.
func set_weapon(weapon: int, model: PackedScene, owned_slots: int, arrows: int) -> void:
	if weapon == _pending and owned_slots == _owned and arrows == _pending_arrows:
		return
	_pending_model = model
	_pending = weapon
	_pending_arrows = arrows
	var changed := _owned != owned_slots
	_owned = owned_slots
	if _shown < 0:
		_switch_weapon()
	elif _shown != _pending and _roll <= 0.0:
		_roll = 16.0
	elif _shown == _pending:
		_arrows = _pending_arrows
		_layout()
	elif changed:
		_layout()


## Update pickup weapon and pickup.
func cue_acquisition(weapon: int) -> void:
	_pickup_weapon = weapon
	_pickup = 1.0


## Advance the HUD weapon selector by the supplied source time interval. Switch weapon.
func advance(units: float) -> void:
	if _shown < 0:
		return
	_clock += units
	var previous := _roll
	_roll = maxf(0.0, _roll - units)
	if previous >= 8.0 and _roll < 8.0 and _shown != _pending:
		_switch_weapon()
	if _roll == 0.0:
		if _shown != _pending:
			_roll = 16.0
		elif _pickup_weapon == _shown:
			_pickup = maxf(0.0, _pickup - units * 0.05)
	var angle := _roll * PI / 8.0
	_large.basis = Basis(Vector3.RIGHT, angle).scaled(Vector3.ONE * 19.0)
	_gun_holder.rotation.x = angle
	if is_instance_valid(_gun):
		var rise := 1.0 - pow(1.0 - _pickup, 2.0) if _pickup_weapon == _shown else 0.0
		_gun_holder.scale = Vector3.ONE * (1.0 + 1.15 * rise)
		_gun_holder.position.y = -9.0 + 13.0 * rise
		_gun.rotation.x = -0.14 + sin(_clock * 0.05) * 0.05


## Switch weapon. Update shown, arrows, and gun.
func _switch_weapon() -> void:
	_shown = _pending
	_arrows = _pending_arrows
	if is_instance_valid(_gun):
		_gun.hide()
		_gun.queue_free()
	var model := PAW if _pending == 0 else _pending_model
	if model != null:
		_gun = model.instantiate() as Node3D
		_gun_holder.add_child(_gun)
		var edges := AABB()
		for mesh: MeshInstance3D in _gun.find_children("*", "MeshInstance3D", true, false):
			var local := (_gun_holder.global_transform.affine_inverse() * mesh.global_transform) * mesh.get_aabb()
			edges = local if edges.size == Vector3.ZERO else edges.merge(local)
		var ratio := 39.0 / maxf(0.01, edges.get_longest_axis_size())
		_gun.basis = Basis(Vector3.UP, PI * 0.5).scaled(Vector3.ONE * ratio)
		_gun.position = -(_gun.basis * edges.get_center())
	_layout()


## Update position and visible.
func _layout() -> void:
	var selected: int = PortCombatController.ARSENAL_SLOTS[_shown]
	var cursor := -135.0
	for index in _bases.size():
		var chosen := index == selected
		_bases[index].visible = not chosen
		_bases[index].position = Vector3(cursor + 11, -9, 0)
		if not chosen:
			_tint(_bases[index], COLORS[index] if _owned & (1 << index) else LOCKED)
		else:
			_large.position = Vector3(cursor + 25, -9, 0)
			_gun_holder.position = Vector3(cursor + 25, -9, 7)
			_tint(_large, COLORS[index])
		cursor += 60.0 if chosen else 30.0
	var x := -135.0 + selected * 30.0 + size.x * 0.5
	for index in 4:
		var arrow := get_child(index + 1) as TextureRect
		arrow.visible = bool(_arrows & (1 << index))
		arrow.position = Vector2(x, 0) + [Vector2(5, 64), Vector2(27, 64), Vector2(40, 46), Vector2(-10, 46)][index]


## Update albedo color and transparency.
func _tint(model: Node3D, tint: Color) -> void:
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		for surface in mesh.mesh.get_surface_count():
			var original := mesh.mesh.surface_get_material(surface) as StandardMaterial3D
			if original == null:
				continue
			var key := [original, tint]
			var material := _materials.get(key) as StandardMaterial3D
			if material == null:
				material = original.duplicate()
				material.albedo_color *= tint
				if tint.a < 1.0:
					material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				_materials[key] = material
			mesh.set_surface_override_material(surface, material)
