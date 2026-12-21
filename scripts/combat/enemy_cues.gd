extends RefCounted
## Source combat sound handles resolve to the shared PCM bank.

## Named source values used by the enemy cues.
enum { ALERT, HURT, DEATH, MELEE_HIT, MELEE_MISS, TAUNT }

const CATALOG := "res://generated/combat/enemy_audio.json"

static var _data: Dictionary = {}
static var _catalog_loaded := false


## Return the path for the supplied arguments.
static func path(actor_type: int, cue: int) -> String:
	_load_catalog()
	var cues: Array = _data.get("cues", {}).get(str(actor_type), [])
	return String(cues[cue]) if cue in range(cues.size()) else ""


## Return the idle for the supplied arguments.
static func idle(actor_type: int) -> Array:
	_load_catalog()
	return _data.get("idle", {}).get(str(actor_type), [])


## Load catalog. Update catalog loaded and data.
static func _load_catalog() -> void:
	if not _catalog_loaded:
		_catalog_loaded = true
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(CATALOG))
		if data is Dictionary and data.get("format") == "prototype.enemy_audio.v1":
			_data = data
