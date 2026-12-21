class_name PortTokenPickup
extends Node3D
## Normal or spent campaign token, keyed to its authored placement.

## Stable placement ID used to bind authored messages and saved progress.
@export var source_id: StringName
## Serialized source ordinal used to associate progress with this placement.
@export var persistent_id: int

const GOLD := preload("res://scenes/interface/pyramid_gold.tres")
const SPENT := preload("res://scenes/interface/pyramid_spent.tres")
const HALO := preload("res://scenes/interface/pyramid_halo.tres")
const MODEL := preload("res://generated/models/pickups-token/pickups-token.glb")
const PICKUP_BOUNDS := Vector3(4.8, 4.0, 4.8)

## Notifies listeners of the consumed event.
signal consumed(spent_token: bool)

var spent := false:
	set(value):
		spent = value
		if is_node_ready():
			_apply_appearance()
var _taken := false
var _model: Node3D
var _halo: MeshInstance3D
var _pickup: CollisionShape3D


## Initialize the token pickup after its scene children become available.
func _ready() -> void:
	_model = get_node_or_null(^"Model") as Node3D
	if _model == null and get_child_count() > 0:
		_model = get_child(0) as Node3D
	if _model == null:
		_model = MODEL.instantiate() as Node3D
		add_child(_model)
	_halo = get_node_or_null(^"Glow") as MeshInstance3D
	if _halo == null:
		_halo = MeshInstance3D.new()
		_halo.mesh = QuadMesh.new()
		_halo.material_override = HALO
		_halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_halo)
	_pickup = get_node_or_null(^"PickupArea/Shape") as CollisionShape3D
	_apply_appearance()


## Apply the appearance. Update material override and visible.
func _apply_appearance() -> void:
	for mesh: MeshInstance3D in _model.find_children("*", "MeshInstance3D", true, false):
		mesh.material_override = SPENT if spent else GOLD
	_halo.visible = not spent


## Update basis and scale.
func present(rotation_basis: Basis, clock: float) -> void:
	if _taken:
		return
	_model.basis = rotation_basis
	var pulse := 0.5 + 0.5 * sin(clock * 0.2)
	_halo.scale = Vector3.ONE * (3.0 + 2.0 * pulse)


## Return whether the token pickup is uncollected.
func is_uncollected() -> bool:
	return not spent and not _taken


## Collect if touched. Return [code]false[/code] when [code]_taken or player.health <= 0[/code].
func collect_if_touched(player: PortCampaignPlayer) -> bool:
	if _taken or player.health <= 0:
		return false
	# Use the editable shape as the bounds of the same beveled pickup volume.
	var point := player.global_position + Vector3.UP * 0.5
	var delta := to_local(point).abs() / PICKUP_BOUNDS * 2.0
	if _pickup != null and _pickup.shape is BoxShape3D:
		delta = _pickup.to_local(point).abs() / (_pickup.shape as BoxShape3D).size * 2.0
	var largest := maxf(maxf(delta.x, delta.y), delta.z)
	if (delta.x + delta.y + delta.z + largest) * 0.5 >= 1.0:
		return false
	_taken = true
	hide()
	if player.health < 100:
		player.health = mini(100, player.health + 2)
	consumed.emit(spent)
	return not spent
