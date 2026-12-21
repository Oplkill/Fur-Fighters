extends "res://scripts/cinematics/cinematic_actor.gd"
## Authored 66B6 jump, cannon cadence and retirement state machine.

## Reports the authored route chosen by the actor.
## Animation roles in this skeleton’s source clip order.
enum Clip {
	JUMP = 0,
	PREPARE_CANNON = 1,
	FIRE_CANNON = 2,
	DEFEAT = 3,
	HIT_REACTION = 4,
}

signal route_selected(recipient: StringName, selector: int)
## Requests cue from the owning scene.
signal cue_requested(sample: int, position: Vector3, global_bank: bool)
## Requests shell from the owning scene.
signal shell_requested(position: Vector3, velocity: Vector3)

const Motion := preload("res://scripts/cinematics/cinematic_motion.gd")
const Dialogue := preload("res://scripts/cinematics/homew_dialogue.gd")
const RATES := [0.0, 0.3, 0.4, 0.277, 0.277, 0.5, 0.3, 0.35]
const APPROACH_RANGES := [37.0, 30.0, 34.0, 37.0]

## Named operating modes of the Esmerelda boss.
enum Mode { DORMANT = 0, INTRO = 1, CANNON = 2, JUMP_TO_ANCHOR = 3, DODGE = 4, LANDING = 5, HIT = 6, DEFEATED = 7 }

var anchor_id: StringName
var stage := 0
var age := 0
var _player: PortCampaignPlayer
var _anchors: Dictionary[StringName, PortPlacement]
var _bounds: Array
var _muzzle: int
var _origin := Transform3D.IDENTITY
var _origin_yaw := 0.0
var _turn_span := 0.0
var _next_clip := Clip.JUMP


## Connect the Esmerelda boss to the active player, the supplied anchors, and the supplied data.
## Return false when its required bindings cannot be resolved.
func configure(player: PortCampaignPlayer, anchors: Dictionary[StringName, PortPlacement],
		data: Dictionary) -> bool:
	initialise()
	clips = Dialogue.read_object(model_data_path).get("clips", [])
	_muzzle = int(data["shell"]["bone"])
	if skeleton == null or animation == null or skeleton.get_bone_count() <= _muzzle or clips.size() < 5:
		return false
	_player = player
	_anchors = anchors
	_bounds = data["player_bounds"]
	anchor_id = parent_id
	_set_mode(Mode.DORMANT, Clip.JUMP, 20)
	return true


## Route an incoming message to the Esmerelda boss.
func receive(message: int, argument: int) -> void:
	if message != 6:
		return
	if mode == Mode.DORMANT:
		_set_mode(Mode.INTRO, Clip.PREPARE_CANNON, 90)
	elif mode in [Mode.CANNON, Mode.LANDING]:
		if argument != 1:
			_emit_cue(6)
			_set_mode(Mode.HIT, Clip.HIT_REACTION, 60)
			return
		stage += 1
		if stage == 4:
			_emit_cue(9)
			_set_mode(Mode.DEFEATED, Clip.DEFEAT, 120)
		else:
			anchor_id = _anchors[anchor_id].parent_id
			_jump(Mode.JUMP_TO_ANCHOR)
			_emit_cue(5)


## Run one simulation update for the Esmerelda boss.
func tick() -> void:
	if mode == Mode.DORMANT:
		return
	age += 1
	if _next_clip != clip or sample_rate == 0.0:
		switch_clip(int(_next_clip), RATES[mode], 10.0)
	sample_rate = RATES[mode]
	advance_clip()
	match mode:
		Mode.JUMP_TO_ANCHOR, Mode.DODGE: _airborne()
		Mode.CANNON: _cannon()
		Mode.DEFEATED: global_position.y -= 0.4
	if timer < 0:
		return
	timer -= 1
	if timer > 0:
		return
	match mode:
		Mode.INTRO:
			_jump(Mode.JUMP_TO_ANCHOR)
			_emit_cue(10)
		Mode.CANNON: _set_mode(Mode.LANDING, Clip.PREPARE_CANNON, 30)
		Mode.LANDING, Mode.HIT: _set_mode(Mode.CANNON, Clip.FIRE_CANNON, 240)
		Mode.DEFEATED:
			if _player.health > 0:
				_route(0)
				_set_mode(Mode.DORMANT, Clip.JUMP, 0)


## Update origin, origin yaw, and turn span.
func _jump(state: Mode) -> void:
	_origin = global_transform
	age = 0
	var target := _anchors[anchor_id].global_transform
	_origin_yaw = atan2(_origin.basis.z.x, _origin.basis.z.z)
	var target_yaw := atan2(target.basis.z.x, target.basis.z.z)
	var signed_turn := int((target_yaw - _origin_yaw + PI) * 65536.0 / TAU) & 0xffff
	_turn_span = signed_turn * TAU / 65536.0 - PI
	velocity = (target.origin - _origin.origin) / 54.0
	velocity.y += 0.04 * 54.0
	_set_mode(state, Clip.JUMP, -1)


## Perform the airborne step for the Esmerelda boss.
func _airborne() -> void:
	if age > 54:
		var approached := mode == Mode.JUMP_TO_ANCHOR
		_emit_cue(7)
		global_transform = _anchors[anchor_id].global_transform
		_set_mode(Mode.LANDING, Clip.PREPARE_CANNON, 30)
		if approached:
			_route(stage + 1)
	else:
		var elapsed := float(age)
		var basis := Motion.rotation(Vector3(0.0, _origin_yaw + _turn_span * elapsed / 54.0, 0.0))
		var point := _origin.origin + velocity * elapsed - Vector3.UP * (0.04 * elapsed * elapsed)
		global_transform = Transform3D(basis, point)


## Perform the cannon step for the Esmerelda boss.
func _cannon() -> void:
	var player_root := _player.global_position + Vector3.UP * 0.5
	if Motion.approximate_distance(player_root - global_position) < APPROACH_RANGES[stage]:
		_jump(Mode.DODGE)
		_emit_cue(5)
		_route(stage + 5)
	elif (age & 3) == 0:
		var head := skeleton.get_bone_global_pose(_muzzle)
		head.origin *= model.scale.x
		var origin := global_transform * (head * Vector3(0.0, 5.5, 26.0))
		if timer > 20 * (5 - stage):
			var bounds: Array = _bounds[_player.character_index]
			var target := _player.rescue_pose() * (Vector3(bounds[0] + bounds[1], bounds[2] + bounds[3], bounds[4] + bounds[5]) * 0.5)
			cue_requested.emit(3, origin, false)
			shell_requested.emit(origin, origin.direction_to(target) * 5.0)
		else:
			cue_requested.emit(0x3c, origin, true)


## Send the selected route to its authored recipient.
func _route(argument: int) -> void:
	route_selected.emit(StringName("apos_%04d" % parameters[0]), argument)


## Emit a cue.
func _emit_cue(sample: int) -> void:
	cue_requested.emit(sample, global_position, false)


## Enter the requested mode and initialize its timing and presentation state.
func _set_mode(state: Mode, animation_index: Clip, duration: int) -> void:
	mode = state
	_next_clip = animation_index
	timer = duration
	visible = mode != Mode.DORMANT
