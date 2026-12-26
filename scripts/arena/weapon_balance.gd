extends RefCounted
## Optional host-selected PvP tuning. Never modifies the imported campaign catalog.
## Damage per projectile/pellet, before character defenses and radial falloff.
const DAMAGE := [30, 15, 8, 6, 9, 6, 100, 65, 110, 90, 14, 4, 75, 210, 45]


static func damage(packet: PortDamagePacket, source: PortCampaignPlayer) -> int:
	if packet.amount <= 0 or packet.category == 17 or source.combat == null:
		return packet.amount
	var id := packet.weapon_id
	if id < 0 or id >= DAMAGE.size():
		return packet.amount
	# Authored world hazards are not weapon hits, even if they have an actor owner.
	if packet.kind == PortDamagePacket.Kind.AUTHORED:
		if id == 0 and packet.category not in [6, 10]:
			return packet.amount
		if id > 0 and packet.category != int(source.combat._definitions[id].category):
			return packet.amount
	var original := int(source.combat._melee_definition.damage) if id == 0 \
		else int(source.combat._definitions[id].damage)
	return maxi(1, roundi(float(packet.amount) * DAMAGE[id] / original)) if original > 0 else packet.amount
