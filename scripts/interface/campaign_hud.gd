extends Control
## Displays local health and equipment in both modes, plus campaign objectives.

const HudModel := preload("res://scripts/interface/hud_model.gd")
const HudText := preload("res://scripts/interface/hud_text.gd")
const Selector := preload("res://scripts/interface/hud_weapon_selector.gd")
const PORTRAITS: Array[PackedScene] = [
	preload("res://generated/hud/head_0/head_0.glb"),
	preload("res://generated/hud/head_1/head_1.glb"),
	preload("res://generated/hud/head_2/head_2.glb"),
	preload("res://generated/hud/head_3/head_3.glb"),
	preload("res://generated/hud/head_4/head_4.glb"),
	preload("res://generated/hud/head_5/head_5.glb"),
]
const PORTRAIT_ANGLES: Array[Vector3] = [
	Vector3(9, -18, 9), Vector3(13, -18, 9), Vector3(15, -35, 11),
	Vector3(20, -23, -17), Vector3(20, -25, -22), Vector3(10, -24, -9),
]
const PYRAMID := preload("res://generated/models/pickups-token/pickups-token.glb")
const AMMO: Array[PackedScene] = [
	preload("res://generated/models/pickups-ammo/pickups-ammo.glb"),
	preload("res://generated/models/pickups-cartridge/pickups-cartridge.glb"),
	preload("res://generated/models/pickups-bomb/pickups-bomb.glb"),
	preload("res://generated/models/pickups-rocket/pickups-rocket.glb"),
	preload("res://generated/models/pickups-plasma/pickups-plasma.glb"),
	preload("res://generated/models/pickups-smart/pickups-smart.glb"),
	preload("res://generated/models/pickups-freeze/pickups-freeze.glb"),
]
const DESIGN_HEIGHT := 480.0
const AMMO_CAMERA_HEIGHT := 2.9
const ENERGY_FAMILY := 4
# The source uses scale 95 / 1000 and a 640-pixel focal length for energy cells.
# Convert that scale to the 92-pixel HUD preview at the shared orthographic camera size.
const ENERGY_PREVIEW_SCALE := 0.095 * 640.0 * AMMO_CAMERA_HEIGHT / 92.0

@onready var player_card: Control = $Player
@onready var supplies: Control = $Supplies
@onready var objectives: Control = $Objectives
@onready var portrait: HudModel = $Player/Portrait
@onready var character_name: HudText = $Player/Name
@onready var health_value: HudText = $Player/Health
@onready var ammo_model: HudModel = $Supplies/Ammo
@onready var outgoing_ammo: HudModel = $Supplies/OldAmmo
@onready var family_name: HudText = $Supplies/Family
@onready var rounds_value: HudText = $Supplies/Rounds
@onready var selector: Selector = $Selector
@onready var tokens: Control = $Objectives/Tokens
@onready var rescue_count: HudText = $Objectives/Rescues/Count
@onready var token_count: HudText = $Objectives/Tokens/Count
@onready var token_icon: HudModel = $Objectives/Tokens/Icon
@onready var celebration: Control = $Celebration

var _scale_percent := 100.0
var _desired_character := -1
var _character := -1
var _desired_health := 100
var _health := 100
var _portrait_alpha := 0.0
var _cue_clip := HudModel.PortraitClip.HEALTH
var _cue_time := 0.0
var _family := -2
var _rounds := 0
var _ammo_turn := 127.0
var _ammo_kick := 0.0
var _clock := 0.0


## Initialize the campaign HUD after its scene children become available. Connect scene signals.
func _ready() -> void:
	token_icon.display(PYRAMID, Vector3.ZERO, 0.0, false, PortTokenPickup.GOLD)
	$Celebration/Icon.display(PYRAMID, Vector3.ZERO, 2.4, false, PortTokenPickup.GOLD)
	ammo_model.get_node("Viewport/Camera").size = AMMO_CAMERA_HEIGHT
	outgoing_ammo.get_node("Viewport/Camera").size = AMMO_CAMERA_HEIGHT
	token_icon.get_node("Viewport/Camera").size = 4.4
	$Celebration/Icon/Viewport/Camera.size = 2.2
	resized.connect(_layout_corners)
	_layout_corners()


## Follow one newly spawned local avatar for its lifetime, including host snapshot updates.
func bind_player(player: PortCampaignPlayer) -> void:
	reset_presentation()
	player.health_changed.connect(_on_health_changed.bind(player))
	set_combat_available(player.combat != null)
	if player.combat != null:
		player.combat.ammo_changed.connect(_on_ammo_changed.bind(player.combat))
		player.combat.weapon_acquired.connect(cue_pickup)
	refresh_player(player)


## Populate the initial labels and refresh translated names after a locale change.
func refresh_player(player: PortCampaignPlayer) -> void:
	set_health(player.character_index, player.health)
	var combat := player.combat
	if combat != null:
		var weapon := combat.selected_weapon
		_on_ammo_changed(weapon, combat.rounds_for(weapon), combat)


## Read the current character because campaign changers reuse the same body.
func _on_health_changed(value: int, player: PortCampaignPlayer) -> void:
	set_health(player.character_index, value)


## Keep the weapon selector and ammo family in sync with the equipped weapon.
func _on_ammo_changed(weapon: int, rounds: int, combat: PortCombatController) -> void:
	set_supplies(weapon, combat.weapon_scene(weapon), rounds, combat.ammunition_family(weapon),
		combat.owned_weapon_slots(), combat.hud_weapon_arrows(weapon))


## Reset the presentation. Update character, desired character, and portrait alpha.
func reset_presentation() -> void:
	_character = -1
	_desired_character = -1
	_portrait_alpha = 0.0
	_cue_clip = HudModel.PortraitClip.HEALTH
	_cue_time = 0.0
	_family = -2
	_ammo_turn = 127.0
	_ammo_kick = 0.0
	outgoing_ammo.hide()
	selector.reset()


## Set the HUD size.
func set_hud_size(percent: float) -> void:
	_scale_percent = percent
	_layout_corners()


## Return the result of [code]89.0 * player_card.scale.y[/code].
func bottom_clearance() -> float:
	return 89.0 * player_card.scale.y


## Update scale and position.
func _layout_corners() -> void:
	var base := size.y / DESIGN_HEIGHT
	var factor := maxf(0.1, base * _scale_percent / 100.0)
	var horizontal_limit := maxf(0.1, size.x / 600.0)
	factor = minf(factor, horizontal_limit)
	for group: Control in [player_card, supplies, objectives, selector]:
		group.scale = Vector2.ONE * factor
	player_card.position = Vector2(0, size.y)
	supplies.position = size
	objectives.position = Vector2(size.x, 0)
	selector.position = Vector2((size.x - selector.size.x * factor) * 0.5 + 12.0 * factor,
		size.y - selector.size.y * factor)
	celebration.position = size * 0.5
	celebration.scale = Vector2.ONE * base


## Set the health. Update cue clip, cue time, and desired character.
func set_health(character: int, value: int) -> void:
	if _desired_character == character and value < _desired_health:
		_cue_clip = HudModel.PortraitClip.HURT
		_cue_time = 8.0
	_desired_character = character
	_desired_health = value
	if _character < 0:
		_swap_head()
	elif character == _character:
		_update_portrait_labels()


## Update cue clip and cue time.
func cue_pickup(weapon := -1) -> void:
	_cue_clip = HudModel.PortraitClip.PICKUP
	_cue_time = 16.0
	if weapon >= 0:
		selector.cue_acquisition(weapon)


## Perform the swap head step for the campaign HUD.
func _swap_head() -> void:
	_character = _desired_character
	portrait.display(PORTRAITS[_character], PORTRAIT_ANGLES[_character], 0.0, true)
	_update_portrait_labels()


## Update the portrait labels. Update health and text.
func _update_portrait_labels() -> void:
	_health = _desired_health
	character_name.text = tr(StringName("PORT_CHAR_%d" % _character)).to_upper()
	health_value.text = str(maxi(_health, 0))


## Change whether gameplay input can drive the combat controller.
func set_combat_available(available: bool) -> void:
	supplies.visible = available
	selector.visible = available


## Set the supplies. Update ammo turn, family, and visible.
func set_supplies(weapon: int, model: PackedScene, rounds: int, family: int, owned_slots: int, arrows: int) -> void:
	if family != _family:
		if _family >= 0:
			_display_ammunition(outgoing_ammo, _family)
			outgoing_ammo.show()
		else:
			outgoing_ammo.hide()
		_ammo_turn = 127.0 if _family == -2 else 0.0
		_family = family
		if family >= 0:
			_display_ammunition(ammo_model, family)
		ammo_model.visible = family >= 0
	elif rounds < _rounds:
		_ammo_kick = 64.0
	_rounds = rounds
	family_name.text = tr(StringName("PORT_HUD_AMMO_%d" % (family + 1))).to_upper()
	rounds_value.text = str(rounds) if family >= 0 else ""
	selector.set_weapon(weapon, model, owned_slots, arrows)


## Perform the display ammunition step for the campaign HUD.
func _display_ammunition(preview: HudModel, family: int) -> void:
	if family == ENERGY_FAMILY:
		preview.display(AMMO[family], Vector3.ZERO, 0.0, false, null, ENERGY_PREVIEW_SCALE)
	else:
		preview.display(AMMO[family])


## Set the tokens. Update X, text, and Y.
func set_tokens(count: int, shift: float, angle: float) -> void:
	tokens.position.x = shift
	token_count.text = str(count)
	token_icon.turntable.rotation.y = angle


## Set the rescues. Update visible and text.
func set_rescues(count: int, total: int) -> void:
	$Objectives/Rescues.visible = total > 0
	rescue_count.text = "%d/%d" % [count, total]
	$Objectives/Rescues/Name.text = tr(&"PORT_HUD_BABIES").to_upper()


## Show the celebration. Update visible and text.
func show_celebration(active: bool) -> void:
	celebration.visible = active
	if active:
		$Celebration/Message.text = tr(&"PORT_ALL_TOKENS")


## Advance the campaign HUD for the supplied frame interval.
func advance(delta: float) -> void:
	var units := delta * 30.0
	_clock += units
	if _character >= 0:
		if _character != _desired_character:
			_portrait_alpha = move_toward(_portrait_alpha, 0.0, units * 32.0 / 255.0)
			if _portrait_alpha == 0.0:
				_swap_head()
		else:
			_portrait_alpha = move_toward(_portrait_alpha, 1.0, units * 32.0 / 255.0)
		for piece: Control in [portrait, character_name, health_value]:
			piece.modulate.a = _portrait_alpha
		_cue_time = maxf(0.0, _cue_time - units)
		if _cue_time > 0.0:
			portrait.sample_portrait(_cue_clip, _cue_time / (8.0 if _cue_clip == HudModel.PortraitClip.HURT else 16.0))
		else:
			portrait.set_expression(_health)
	var decay := pow(0.875, units)
	_ammo_turn = lerpf(128.0, _ammo_turn, decay)
	_ammo_kick *= decay
	outgoing_ammo.visible = outgoing_ammo.visible and _ammo_turn < 127.0
	ammo_model.turntable.rotation = Vector3(sin(_clock * 0.05) * 0.05, (_ammo_turn + _ammo_kick) * 0.01, 0)
	ammo_model.modulate.a = clampf(_ammo_turn / 128.0, 0.0, 1.0)
	outgoing_ammo.turntable.rotation.y = (128.0 - _ammo_turn) * 0.01
	outgoing_ammo.modulate.a = clampf(1.0 - _ammo_turn / 128.0, 0.0, 1.0)
	selector.advance(units)
