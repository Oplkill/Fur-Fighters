extends RefCounted
## One versioned bitfield travels with the room and every round. Low bits retain
## the original equipment, balance and team settings.
enum Mode { FREE, TEAM, INSTAGIB, PREDATOR, CTF, INFECTION, SURVIVAL }
enum Modifier { BLAST = 32, ROCKET = 64, QUAKE = 128, SLOW = 256 }
const MODE_SHIFT := 9
const MODIFIERS := 0x1e0
const TEAM_BIT := 16
const TITLES := ["FREE", "TEAM", "INSTAGIB", "PREDATOR", "CTF", "INFECTION", "SURVIVAL"]

## Accept legacy rooms whose only mode indicator is the team flag.
static func mode(flags: int) -> Mode:
	var index := (flags >> MODE_SHIFT) & 7
	if index == 0 or index >= Mode.size():
		return Mode.TEAM if flags & TEAM_BIT else Mode.FREE
	return index as Mode


## Teams in infection are managed by the host independently of lobby preferences.
static func encode(index: int, flags: int) -> int:
	var teams := TEAM_BIT if index in [Mode.TEAM, Mode.CTF] else 0
	return (flags & (MODIFIERS | 15)) | teams | (index << MODE_SHIFT)


## Project acceleration onto the requested direction. Air strafing can add
## lateral speed without destroying momentum carried through a jump.
static func accelerate(previous: Vector3, desired: Vector3, grounded: bool, delta: float,
		speed: float) -> Vector3:
	var result := previous
	if grounded:
		result = result.move_toward(Vector3.ZERO, maxf(result.length(), speed * 0.35) * 6.0 * delta)
	var direction := desired.normalized()
	var limit := desired.length() if grounded else minf(desired.length(), speed * 0.55)
	var add := clampf(limit - result.dot(direction), 0.0, speed * (10.0 if grounded else 2.0) * delta)
	return (result + direction * add).limit_length(speed * 2.5)
