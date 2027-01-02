extends Node3D
## Bounded, cosmetic-only flashes/trails using the already imported source atlas tiles.

const GLOW := preload("res://generated/combat/atlas_112.png")
const FIRE := preload("res://generated/combat/atlas_105.png")
const SMOKE := preload("res://generated/effects/scripted/atlas_003.png")
const FLUFF_PATH := "res://generated/combat/atlas_005.png"
const HIT_FLASH_PATH := "res://generated/combat/atlas_054.png"
const ICE := preload("res://generated/combat/atlas_086.png")
const NEUTRON := preload("res://generated/models/neutglow/neutglow_neutronglow.png")
const Weapon := preload("res://scripts/combat/weapon.gd")
const MUZZLE_RAY := "res://generated/combat/atlas_010.png"
const MuzzleShader := preload("res://scripts/museum/gatling_flash.gdshader")
const JetShader := preload("res://scripts/combat/muzzle_flash.gdshader")
const ContactShader := preload("res://scripts/combat/bullet_contact.gdshader")
const LIMIT := 64

static var _materials: Dictionary[Texture2D, StandardMaterial3D] = {}
static var _muzzle_material: ShaderMaterial
static var _jet_material: ShaderMaterial
static var _contact_material: ShaderMaterial
static var _fluff: Texture2D
static var _hit_flash: Texture2D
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
	# Keep older resource archives playable.
	if _hit_flash == null:
		_hit_flash = load(HIT_FLASH_PATH) if ResourceLoader.exists(HIT_FLASH_PATH) else FIRE
		_fluff = load(FLUFF_PATH) if ResourceLoader.exists(FLUFF_PATH) else SMOKE
	set_process(false)


static func has_muzzle_ray() -> bool:
	return _muzzle_material != null or ResourceLoader.exists(MUZZLE_RAY)


static func _jet() -> ShaderMaterial:
	if _jet_material == null:
		_jet_material = ShaderMaterial.new()
		_jet_material.shader = JetShader
	return _jet_material


static func configure_automatic_flash(flash: Sprite3D, radius: float) -> void:
	if _muzzle_material == null:
		_muzzle_material = ShaderMaterial.new()
		_muzzle_material.shader = MuzzleShader
		_muzzle_material.set_shader_parameter(&"ray", load(MUZZLE_RAY))
	flash.name = "GatlingFlash"
	flash.material_override = _muzzle_material
	var jet := sprite(GLOW, radius * 0.58, Color(1.0, 0.82, 0.42))
	jet.material_override = _jet()
	flash.add_child(jet)


static func _axis_basis(axis: Vector3) -> Basis:
	var up := Vector3.RIGHT if absf(axis.y) > 0.95 else Vector3.UP
	return Basis.looking_at(axis, up, true)


func muzzle(weapon: int, at: Vector3, direction := Vector3.FORWARD) -> void:
	if weapon in [Weapon.Id.SUBMACHINE_GUN, Weapon.Id.MACHINE_GUN] and has_muzzle_ray():
		var flash := _burst(GLOW, at, 0.65, Color.WHITE, 0.09)
		configure_automatic_flash(flash, 0.65)
		flash.global_basis = _axis_basis(direction.normalized() if not direction.is_zero_approx() else Vector3.FORWARD)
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


func character_contact(at: Vector3, normal: Vector3, direction: Vector3) -> void:
	var outward := -direction if normal.is_zero_approx() else normal.normalized()
	var point := at + outward * 0.09
	_burst(_hit_flash, point, 0.68, Color.WHITE, 0.12)
	# Slot 5 already contains several tufts. Let them separate from the flash.
	_burst(_fluff, point, 0.38, Color(1.0, 1.0, 1.0, 0.85), 0.36,
		null, outward * 1.65 + Vector3.UP * 0.9)


func bullet_contact(at: Vector3, normal: Vector3) -> void:
	if normal.is_zero_approx():
		return
	var axis := normal.normalized()
	var point := at + axis * 0.025
	if _contact_material == null:
		_contact_material = ShaderMaterial.new()
		_contact_material.shader = ContactShader
	var ring := _burst(GLOW, point, 0.48, Color.WHITE, 0.22, _contact_material)
	ring.global_basis = _axis_basis(axis)
	var jet := _burst(GLOW, point, 0.25, Color(1.0, 0.075, 0.008), 0.19, _jet())
	jet.global_basis = ring.global_basis
	_burst(SMOKE, point + axis * 0.12, 0.21, Color(0.85, 0.85, 0.85, 0.65), 0.48,
		null, axis * 0.85 + Vector3.UP * 0.45)


func plasma_trail(at: Vector3) -> void:
	_burst(GLOW, at, 0.28, Color(0.4, 0.6, 1.0, 0.65), 0.13)


func _burst(texture: Texture2D, at: Vector3, radius: float, color: Color, lifetime: float,
		material: Material = null, velocity := Vector3.ZERO) -> Sprite3D:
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
	_bursts.append({"node": node, "age": 0.0, "life": lifetime, "color": color, "velocity": velocity})
	set_process(true)
	return node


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
		burst.node.global_position += burst.velocity * delta
		burst.node.scale = Vector3.ONE * (0.75 + phase * 0.65)
	set_process(not _bursts.is_empty())
