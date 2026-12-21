extends RefCounted
## Campaign debug preferences stored separately from campaign progress.

const PATH := "user://campaign-debug.cfg"

## Campaign debug flight settings. These numbers are stored in the debug preferences file.
enum FlightMode { OFF = 0, COLLISION = 1, NOCLIP = 2 }

var invulnerable := false
var infinite_ammo := false
var ignore_requirements := false
var flight := FlightMode.OFF
var fast_dialogs := false
var token_guide := false


## Read the debug options data.
func read() -> void:
	var config := ConfigFile.new()
	if config.load(PATH) != OK:
		return
	invulnerable = bool(config.get_value("campaign", "invulnerable", false))
	infinite_ammo = bool(config.get_value("campaign", "infinite_ammo", false))
	ignore_requirements = bool(config.get_value("campaign", "ignore_requirements", false))
	flight = clampi(int(config.get_value("campaign", "flight", FlightMode.OFF)),
		FlightMode.OFF, FlightMode.NOCLIP) as FlightMode
	fast_dialogs = bool(config.get_value("campaign", "fast_dialogs", false))
	token_guide = bool(config.get_value("campaign", "token_guide", false))


## Perform the save step for the debug options.
func save() -> void:
	var config := ConfigFile.new()
	config.set_value("campaign", "invulnerable", invulnerable)
	config.set_value("campaign", "infinite_ammo", infinite_ammo)
	config.set_value("campaign", "ignore_requirements", ignore_requirements)
	config.set_value("campaign", "flight", flight)
	config.set_value("campaign", "fast_dialogs", fast_dialogs)
	config.set_value("campaign", "token_guide", token_guide)
	config.save(PATH)
