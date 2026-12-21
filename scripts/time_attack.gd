extends Node3D
## The authored stopwatch, transient challenge timer, and source three-row ranking.

## Notifies listeners of the expired event.
signal expired

const INITIALS := ["PSM", "EGG", "SAM", "KIP", "MRC", "JEF", "GED", "STU",
	"PHM", "PHL", "MAT", "ALN", "SPP", "GDW", "SDB"]
const CREDIT_SECONDS := 30

## Stable ID of the placement that controls this node.
@export var placement_id: StringName
## Duration ticks in source ticks.
@export var duration_ticks := 2700
## Native level ID used to resolve the authored recipient.
@export var native_level_id := 0
## Ground offset relative to its local origin.
@export var ground_offset := Vector3.ZERO

var ticks := -1
var _available := false
var _clock := 0.0
var _player: PortCampaignPlayer


## Connect the time attack to the source actor, the active player, and the supplied unlocked.
func bind(actor: PortPlacement, player: PortCampaignPlayer, unlocked: bool) -> void:
	_player = player
	_available = unlocked and actor != null and actor.actor_type == 0x4170 and duration_ticks > 0
	visible = _available
	if _available:
		global_position = actor.global_position + ground_offset
		player.time_attack_credit.connect(_kill_credit)


## Restore ticks.
func restore_ticks(saved_ticks: int) -> void:
	if _available and saved_ticks >= 0:
		_available = false
		ticks = saved_ticks
		hide()


## Advance the time attack for the supplied frame interval.
func advance(delta: float) -> void:
	if _player.health <= 0:
		ticks = -1
		return
	if _available:
		$Model.rotate_y(delta * 1.4)
		var gap := (global_position - _player.global_position).abs()
		var largest := maxf(gap.x, maxf(gap.y, gap.z))
		if (gap.x + gap.y + gap.z + largest) * 0.5 < 2.0:
			_available = false
			hide()
			ticks = duration_ticks
		return
	if ticks <= 0:
		return
	_clock += delta * 30.0
	var whole := int(_clock)
	_clock -= whole
	ticks = maxi(0, ticks - whole)
	if ticks == 0:
		expired.emit()


## Perform the kill credit step for the time attack.
func _kill_credit() -> void:
	if ticks > 0:
		ticks += CREDIT_SECONDS * 30


## Return the default records for the supplied arguments.
static func default_records(level: int) -> Array:
	var seed := 12345
	var result := []
	for index in (level + 1) * 3:
		seed = (seed * 0x343fd + 0x269ec3) & 0xffffffff
		if index >= level * 3:
			var row := index % 3
			var random := (seed >> 16) & 0x7fff
			result.append({"ticks": (random % 60 + (4 - row) * 30) * 30,
				"initials": INITIALS[(level + row) % INITIALS.size()]})
	return result


## Return the rank record for the supplied arguments.
static func rank_record(rows: Array, remaining: int) -> int:
	if rows.size() != 3 or remaining <= int(rows[2].ticks):
		return -1
	var rank := 2
	while rank > 0 and remaining > int(rows[rank - 1].ticks):
		rank -= 1
	rows.insert(rank, {"ticks": remaining, "initials": "AAA"})
	rows.pop_back()
	return rank


## Return the time text for the supplied arguments.
static func time_text(remaining: int) -> String:
	@warning_ignore("integer_division")
	var total_seconds: int = remaining / 30
	@warning_ignore("integer_division")
	return "%d:%02d.%02d" % [total_seconds / 60, total_seconds % 60, remaining % 30 * 100 / 30]
