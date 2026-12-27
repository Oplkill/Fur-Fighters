extends Node3D
## Bounded, cosmetic-only flashes/trails using the already imported source atlas tiles.

const GLOW := preload("res://generated/combat/atlas_112.png")
const FIRE := preload("res://generated/combat/atlas_105.png")
const ICE := preload("res://generated/combat/atlas_086.png")
const NEUTRON := preload("res://generated/models/neutglow/neutglow_neutronglow.png")
const Weapon := preload("res://scripts/combat/weapon.gd")
const Settings := preload("res://scripts/game_settings.gd")
const MuzzleShader := preload("res://scripts/combat/muzzle_flash.gdshader")
const LIMIT := 64

static var _materials: Dictionary[Texture2D, StandardMaterial3D] = {}
static var _muzzle_material: ShaderMaterial
var _bursts: Array[Dictionary] = []


## Atlas glow tiles were authored for additive drawing, not opaque/alpha-blended billboards.
static func sprite(texture: Texture2D, half_size: float, color := Color.WHITE) -> Sprite3D:
	var result := Sprite3D.new()
	result.texture = texture
	result.pixel_size = half_size * 2.0 / texture.get_width()
	result.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	result.shaded = false
	result.modulate = color
	result.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if not _materials.has(texture):
		var material := StandardMaterial3D.new()
		material.albedo_texture = texture
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		material.vertex_color_use_as_albedo = true
		_materials[texture] = material
	result.material_override = _materials[texture]
	return result


func _ready() -> void:
	set_process(false)


func muzzle(weapon: int, at: Vector3) -> void:
	if weapon in range(Weapon.Id.PISTOL, Weapon.Id.GRENADE_LAUNCHER) \
			and not (weapon == Weapon.Id.PISTOL and Settings.legacy_pistol_effects):
		if _muzzle_material == null:
			_muzzle_material = ShaderMaterial.new()
			_muzzle_material.shader = MuzzleShader
		_burst(GLOW, at, 0.42, Color.WHITE, 0.07, _muzzle_material)
		return
	var texture: Texture2D = FIRE
	var color := Color(1.0, 0.8, 0.45)
	var radius := 0.42
	if weapon in [Weapon.Id.PLASMA_GUN, Weapon.Id.BEAM_GUN]:
		texture = GLOW
		color = Color(0.65, 0.8, 1.0)
		radius = 0.5
	elif weapon == Weapon.Id.FREEZE_GUN:
		texture = ICE
		color = Color(0.6, 0.9, 1.0)
	elif weapon == Weapon.Id.NEUTRON_GUN:
		texture = NEUTRON
		color = Color(0.6, 1.0, 0.6)
	elif weapon in [Weapon.Id.SHOTGUN, Weapon.Id.AUTO_SHOTGUN]:
		radius = 0.65
	if weapon != Weapon.Id.MELEE:
		_burst(texture, at, radius, color, 0.07)


func impact(weapon: int, at: Vector3, normal: Vector3) -> void:
	if weapon in [Weapon.Id.GRENADE_LAUNCHER, Weapon.Id.CLUSTER_LAUNCHER,
			Weapon.Id.ROCKET_LAUNCHER, Weapon.Id.HOMING_LAUNCHER, Weapon.Id.FLAMETHROWER]:
		return # Existing authoritative explosions own these impacts.
	var energy := weapon in [Weapon.Id.PLASMA_GUN, Weapon.Id.BEAM_GUN]
	var texture: Texture2D = GLOW if energy else FIRE
	var color := Color(0.55, 0.7, 1.0) if energy else Color(1.0, 0.75, 0.4)
	if weapon == Weapon.Id.FREEZE_GUN:
		texture = ICE
		color = Color(0.6, 0.9, 1.0)
	elif weapon == Weapon.Id.NEUTRON_GUN:
		texture = NEUTRON
		color = Color(0.5, 1.0, 0.5)
	_burst(texture, at + normal * 0.06, 0.85 if energy else 0.35, color, 0.18)


func plasma_trail(at: Vector3) -> void:
	_burst(GLOW, at, 0.28, Color(0.4, 0.6, 1.0, 0.65), 0.13)


func _burst(texture: Texture2D, at: Vector3, radius: float, color: Color, lifetime: float,
		material: Material = null) -> void:
	if _bursts.size() >= LIMIT:
		var oldest: Dictionary = _bursts.pop_front()
		if is_instance_valid(oldest.node):
			preload("res://scripts/materials/material_lifetime.gd").retire(oldest.node)
	var node := sprite(texture, radius, color)
	if material != null:
		node.material_override = material
	add_child(node)
	node.top_level = true
	node.global_position = at
	_bursts.append({"node": node, "age": 0.0, "life": lifetime, "color": color})
	set_process(true)


func _process(delta: float) -> void:
	for index in range(_bursts.size() - 1, -1, -1):
		var burst := _bursts[index]
		burst.age += delta
		if not is_instance_valid(burst.node) or burst.age >= burst.life:
			if is_instance_valid(burst.node):
				preload("res://scripts/materials/material_lifetime.gd").retire(burst.node)
			_bursts.remove_at(index)
			continue
		var phase: float = burst.age / burst.life
		var color: Color = burst.color
		color.a *= (1.0 - phase) * (1.0 - phase)
		burst.node.modulate = color
		burst.node.scale = Vector3.ONE * (0.75 + phase * 0.65)
	set_process(not _bursts.is_empty())
