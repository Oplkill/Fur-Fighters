@tool
extends PortRescueChild
## The Museum child rides the suspension until its release slider reaches the floor.

const RescueAudio := preload("res://scripts/rescue_audio.gd")
const FriendlyShotReactions := preload("res://scripts/machinery/friendly_shot_reactions.gd")
const GRAVITY := 0.05
const HIT_HOP := 0.5

@onready var _physical_body: CharacterBody3D = $PhysicalBody

var _player: PortCampaignPlayer
var _audio: RescueAudio
var _grounded := false
var _cry_ticks := 0


## Bind the release. Update player, audio, and friendly shot mask.
func bind_release(player: PortCampaignPlayer, audio: RescueAudio) -> void:
	_player = player
	_audio = audio
	if player.combat != null:
		player.combat.friendly_shot_mask |= FriendlyShotReactions.SHOT_LAYER


## Release from carrier. Update parent pose and collision layer.
func release_from_carrier(pose: Transform3D) -> void:
	follows_parent = false
	_parent_pose = null
	var heading := pose.basis.z.slide(Vector3.UP)
	global_transform = Transform3D(Basis.looking_at(heading, Vector3.UP, true), pose.origin)
	_physical_body.collision_layer = FriendlyShotReactions.MOVEMENT_LAYER | FriendlyShotReactions.SHOT_LAYER


## Advance the idle support. Update position, grounded, and support speed.
func advance_idle_support(ticks: int) -> void:
	if follows_parent or retired:
		return
	for tick in ticks:
		var motion := Vector3.UP * (_support_speed - GRAVITY * 0.5)
		var hit := _physical_body.move_and_collide(motion)
		var moved_to := _physical_body.global_position
		_physical_body.position = Vector3.ZERO
		global_position = moved_to
		_grounded = hit != null and hit.get_normal().y > 0.5 and motion.y <= 0.0
		_support_speed = 0.0 if hit != null else _support_speed - GRAVITY
	if not is_instance_valid(_audio) or _player.health <= 0:
		return
	var distance := _player.rescue_pose().origin.distance_to(global_position)
	if distance < _audio.waiting_range():
		_cry_ticks -= ticks
		if _cry_ticks < 0:
			_cry_ticks = _audio.cry_waiting(self, distance)


## Apply an incoming damage packet using the released child’s own damage rules.
func receive_damage(packet: PortDamagePacket) -> void:
	if retired or not _grounded or packet.amount <= 0:
		return
	_grounded = false
	_support_speed += HIT_HOP
	if is_instance_valid(_audio):
		_audio.cry_hit(self)


## Test the inspect contact condition for the supplied state.
func inspect_contact(player: PortCampaignPlayer, ticks: int) -> bool:
	var started := super.inspect_contact(player, ticks)
	if started:
		_physical_body.collision_layer = 0
	return started


## Remove this instance from active updates and release its presentation.
func retire() -> void:
	_physical_body.collision_layer = 0
	super.retire()
