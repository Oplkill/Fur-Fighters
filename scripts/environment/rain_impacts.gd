extends RefCounted
## Bounded projection of the 0044F0BA plane and 0044E82E falling contact sprite.

const TEXTURE := "res://generated/effects/scripted/atlas_%03d.png"
const SLOTS := 48  # The source probes six drops per unit and its longest effect lasts eight units.


## Drop record owned by the rain impacts.
class Drop:
	var ring: MeshInstance3D
	var ring_material: StandardMaterial3D
	var splash: Sprite3D
	var position: Vector3
	var normal: Vector3
	var age := 8.0


var _host: Node3D
var _ring: Texture2D
var _frames: Array[Texture2D] = []
var _pool: Array[Drop] = []
var _next := 0


## Connect the rain impacts to the scene host.
func bind(host: Node3D) -> bool:
	_host = Node3D.new()
	_host.name = "RainImpacts"
	host.add_child(_host)
	_host.top_level = true
	_host.global_transform = Transform3D.IDENTITY
	_ring = load(TEXTURE % 39) as Texture2D
	for slot in range(15, 21):
		_frames.append(load(TEXTURE % slot) as Texture2D)
	return _ring != null and not _frames.has(null)


## Start the rain impacts.
func start(position: Vector3, normal: Vector3) -> void:
	if _pool.size() < SLOTS:
		_pool.append(_new_slot())
	var row := _pool[_next]
	_next = (_next + 1) % SLOTS
	row.position = position
	row.normal = normal
	row.age = 0.0
	var up := Vector3.FORWARD if absf(normal.dot(Vector3.UP)) > 0.99 else Vector3.UP
	var across := up.cross(normal).normalized()
	var basis := Basis(across, normal.cross(across), normal)
	row.ring.transform = Transform3D(basis, position + normal * 0.019999999552965164)
	_present(row)


## Advance the rain impacts by the supplied source time interval.
func advance(units: float) -> void:
	for row in _pool:
		if row.age < 8.0:
			row.age += units
			_present(row)


## Return the new slot from the current state.
func _new_slot() -> Drop:
	var row := Drop.new()
	row.ring = MeshInstance3D.new()
	row.ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mesh := QuadMesh.new()
	mesh.size = Vector2(2.0, 2.0)
	row.ring.mesh = mesh
	row.ring_material = StandardMaterial3D.new()
	row.ring_material.albedo_texture = _ring
	row.ring_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	row.ring_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	row.ring_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	row.ring_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	row.ring.material_override = row.ring_material
	_host.add_child(row.ring)
	row.splash = Sprite3D.new()
	row.splash.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	row.splash.modulate = Color8(255, 255, 255, 128)
	row.splash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_host.add_child(row.splash)
	return row


## Update visible, albedo color, and scale.
func _present(row: Drop) -> void:
	var whole := floori(row.age + 0.0000001)
	row.ring.visible = row.age < 8.0
	row.splash.visible = row.age < 5.0
	if row.ring.visible:
		var encoded := maxi(192 - 27 * whole, 0)
		row.ring_material.albedo_color = Color8(encoded, encoded, encoded, 255)
		var radius := 0.2 + row.age * ((1.2 - 0.2) / 8.0)
		row.ring.scale = Vector3(radius, radius, 1.0)
	if row.splash.visible:
		var frame := _frames[mini(whole, 5)]
		row.splash.texture = frame
		row.splash.pixel_size = 0.48 / frame.get_width()
		row.splash.position = row.position + row.normal * (0.8 * (1.0 - float(whole) / 5.0))
