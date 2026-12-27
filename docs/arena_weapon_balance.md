# Multiplayer weapon balance and Team Fluffmatch

## Where damage comes from

The running port does **not** read the original `settings.txt` or a ZaRR addon.

1. `tools/export_combat.py` reads the original executable/settings through the source exporter and writes **`generated/combat/arsenal.json`**. This is a generated, separately distributed game resource.
2. `scripts/combat/combat_controller.gd` loads that catalog. `weapons[].damage` supplies ranged projectile damage; `characters[].melee.damage` and the character combat ability supply melee damage.
3. `scripts/combat/projectile_rules.gd::_blast()` applies integer distance falloff and self-damage scaling. Shotguns create multiple pellets: their catalog damage is **per pellet**, not per shot.
4. `scripts/campaign_player.gd::receive_damage()` applies spawn protection, character evasion/armor, shields and frozen-state rules. Roofus retains 25% bullet resistance; Chang/Tweek retain their evasion abilities.

`user://settings.cfg` stores preferences and room options, not the original game's weapon table. Editing the original `settings.txt` after resources have already been exported does not change this port's damage.

The catalog currently gives pistol/SMG/machine gun only **3 HP** per bullet, ordinary rockets **25 HP**, and seeking rockets **20 HP**, before defenses/falloff. Those values explain much of the weak PvP damage. Melee does not use the catalog's generic weapon-0 value of 2; it uses each character's 5–6 HP melee profile.

## Optional multiplayer-only tuning

**Weapon rebalance** is checked by default in the network menu. Only the host can change it, in the lobby/results screen; all clients receive the chosen rules. Uncheck it to retain the exported damage. A room-option change resets remote readiness. It never rewrites the catalog, changes campaign damage or loads ZaRR.

The editable table is **`scripts/arena/weapon_balance.gd::DAMAGE`**, indexed by the weapon IDs in `scripts/combat/weapon.gd`.

| Weapon | Exported damage | Rebalance |
| --- | ---: | ---: |
| Melee | 5–6 + character abilities | 30 + character abilities |
| Pistol | 3 | 15 |
| Submachine gun | 3 | 8 |
| Machine gun | 3 | 6 |
| Shotgun | 1 × 12 pellets | 9 × 12 |
| Auto shotgun | 2 × 10 pellets | 6 × 10 |
| Grenade launcher | 80 | 90 |
| Cluster launcher | 80 per grenade, 3 grenades | 65 per grenade, 3 grenades |
| Rocket launcher | 25 | 95 |
| Homing launcher | 20 | 90 |
| Plasma | 9 | 14 |
| Beam | 2 per tick | 4 per tick |
| Neutron | 35 per linked target | 75 per linked target |
| Freeze | 210 simulation units, **not HP** | 7-second freeze below 20 HP; otherwise 70% slow for 2 seconds |
| Flamethrower | 40 | 45 |

This is an initial port-side PvP preset, not a claim of recovered original Fluffmatch balance. Fire rates, spread, ammunition, projectile physics/radii and character abilities remain unchanged. Close-range shotguns and rockets are deliberately threatening; automatic guns gain practical sustained damage. Cluster damage is reduced per grenade because the volley has three overlapping blasts.

The receiver scales only weapon packets between rebalance-enabled arena players, before character defenses/shields. Existing radial falloff/self scaling occurs first, so explosive damage is approximate away from the blast center and retains integer rounding. Melee follow-ups retain their relative character effects. Freeze never deals HP damage: below 20 HP it uses the original full duration; otherwise it applies a non-stacking 70% speed reduction for two seconds after the last hit. The status timer is replicated. Hitting a fully frozen body retains the existing shatter rules. Healing, world hazards, NPCs and ordinary campaign players do not use this preset. Cosmetic replicas still cannot deliver damage.

Changing the runtime table on the host controls actual authoritative health loss. The new room settings are `[arena] rebalance`, `team_mode` and `team` in `settings.cfg`; none are a replacement `settings.txt` weapon parser.

## Team Fluffmatch

- Choose **Team Fluffmatch** in the network lobby's **Game mode** selector.
- Choose **Red**, **Blue**, or **Auto** in **Team** before readying up. Auto prefers the smaller team. Players cannot change teams during an active round; the host can assign/reassign bots through the existing bot editor.
- The selected skin remains underneath a private **40% team-color pass**. Alpha/culling are retained; changing to FFA restores the original material. Weapon models are not recolored. No replacement skin assets are generated.
- Friendly fire, teammate freeze/status damage, teammate bot targets and teammate seeker locks are disabled. Rocket jumping disables self damage and fall damage.
- Enemy kills add one individual frag and one team frag. Suicide/environmental death subtracts one from the victim's team; a direct team-kill credit is penalized rather than awarded. Historical team totals survive disconnects/spectating.
- The frag limit applies to the **team total**, not one participant. The HUD shows team totals and individual scores with team labels.
- At completion, the camera orbits a representative of the winning team and shows **“Team Red/Blue wins”**. The same team result remains in the results lobby. Team ties show a draw. The existing five-second Attack lockout and fifteen-second automatic return are unchanged.
- A host may select the next mode/preset between rounds without changing the previous match's cached result.

All peers need **arena protocol 20**. These changes are runtime code/UI only: the existing models, textures, samples and `arsenal.json` do not require a new resource archive.

## Death camera and released rockets

The host previously stopped advancing an avatar's combat projectiles when that avatar died. A rocket could therefore remain frozen in front of the orbit camera until respawn, especially when gibbing hid the body. Dead owners now keep advancing their already released projectiles without accepting new fire. A visible corpse remains the camera focus; with gibbing, the focus stays at the recorded death position instead of chasing an invisible falling body or a projectile. Death animation priority is retained.

## Focused regression

```bash
godot --headless --audio-driver Dummy --path . \
  --script res://tools/check_team_balance.gd -- --no-mouse-capture
```

Use an isolated `XDG_DATA_HOME`. The fixture covers every ranged damage value, unchanged campaign/freeze damage, friendly/self damage, private tint restoration, dead-owner rocket motion/camera/animation, team scoring/penalties, actual ENet team selection/bot edits, bot/lock-on filtering, shared team frag limit, team victory/lobby text and unchecked FFA rematch. Optional windowed captures: `--capture-team-models=PATH`, `--capture-team-lobby=PATH`, `--capture-team-victory=PATH`. Run windowed checks on the left monitor with the project-required audio/mouse flags.
