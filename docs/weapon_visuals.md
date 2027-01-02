# Weapon and character presentation

## Source resources

- Plasma uses the existing imported `generated/combat/atlas_112.png`, not a temporary replacement texture. The former six-unit billboard and extra procedural sphere shell are replaced by smaller additive glow/core sprites and a short fading trail.
- Freeze and flame keep their existing atlas textures; the extra freeze sphere shell is removed. Freeze's outer atlas ring rotates in UV space so camera-facing billboarding does not erase the rotation.
- The source `neutglow` 3D model now rotates in flight. A separate expanding/fading copy appears at neutron contacts with the existing sample `0x34` impact cue. This is presentation only, including on clients.
- **Bullet effects** selects glowing droplets (default) or soft ribbons. **Keep legacy pistol shot effects** restores the former pistol line. The submachine gun, machine gun and museum diamond turrets share four muzzle rays and a forward jet. Bullet hits on scenery produce a ring, a short red jet along the surface normal and drifting smoke. Persistent marks still depend on the surface flags.
- Character bullets keep the short flash and emit spinning tufts from atlas slot 5. PC `0x505458` selects 4 or 12 tufts for categories 0, 1, 6 and 7. The port maps flag `0x10000` to players and currently applies the hit effect to bullets. Each tuft gets 0.35 along the shot plus ±0.04 per axis (`0x502aa5`). The ordinary enemy death call at `0x43476a` emits 50 tufts with ±0.3 per axis (`0x502e13`). The port also uses this burst for player deaths. Both shrink over 100 ticks at 30 Hz, with horizontal drag based on current size (`0x502a58`). The local blood option suppresses fluff.
- Both baked and dynamically created equipment pickups restore the imported source blend modes, including small/large plasma, neutron and freeze/shared flame ammunition. Additive surfaces are unlit, alpha surfaces retain their original transparency, and opaque bodies retain normal lighting. Preparation is idempotent.
- Rocket/grenade explosions retain the light and sparks and gain an expanding, textured 3D fire volume. The central atlas flash is additive, avoiding dark rectangular edges. Explosion radius/damage rules are unchanged.
- Replacing a weapon, avatar, preview or short-lived effect retains its materials for two process frames while hiding/freeing obsolete geometry. This avoids renderer dependency errors on changes before the first draw.

These are presentation improvements using the available exports, not a claim of exact original-engine rendering fidelity.

## Character poses

`scripts/combat/player_weapon_pose.gd` samples the existing armed-arm clip for each character and layers only the armed joints and weapon attachment over locomotion. The exported rigs use absolute sibling joints, not hierarchical arm chains. A post-animation `SkeletonModifier3D` rotates the arm and weapon together using the physics-clock aim rotation; legs retain their movement animation.

Rescue, melee, swimming, climbing, digging, scripted actions, freezing and death retain ownership of their full-body poses. Actual nonlethal health loss selects the character's existing hit clip for nine simulation units (0.3 seconds), without locking movement or changing damage. Respawn and character changes clear this timer. Default, Temple and Spacesuit profiles use the same clip mappings.

The optional first-person weapon copy has its own muzzle-flash position; gameplay still fires from the character's real muzzle.

Weapon sockets honor the retained character `flip_guide` roll convention. Rico and the other flagged rigs normalize the socket by a half turn around its local barrel axis, rather than rolling the entire arm/flipper or changing the first-person model. Rendered attachments, muzzle offsets and physics aim use the same normalized socket, including full-body clips and character variants.

The arm modifier also saves its unmodified input poses. Switching to melee (including forced swimming melee) clears the armed mount request and restores only bone values still equal to its own last writes. This removes stale ready arms from static/omitted animation tracks without overwriting a new melee, hurt or locomotion pose.

Character and bot pickers use private unshaded copies of the final skin materials, not directional gameplay lighting. Bungalow's side-cycle playback uses the same profile correction as its shared run cycle (`0.621` in the shipped profiles), including replicas; movement speed/physics are unchanged.

## Multiplayer

Arena **protocol 20** sends host-approved cosmetic launches: the actual sampled weapon, launch positions/velocities, blast radii and optional target actor, rather than rerolling spread on clients. Replicas cannot deliver damage packets, spend ammunition, publish water contacts or trigger duplicate authoritative explosions. Snapshots include the frozen timer and explosive-death gib flag; reliable gib events are published even when the host disables its own presentation. Initial positions use a host-seeded random permutation with a preference for friendly territory in CTF. later respawn indices are selected by the host and replicated reliably, independently of lobby slots. Health-pickup events include their authoritative position, and match completion sends final actor poses before the timed winner view. Room rules and roster updates also include team assignments and the optional PvP rebalance; snapshots/results include team totals. Explosions and water effects continue through their existing host events. Legacy Zarr loading remains removed; the new port-side preset does not read it.

Melee snapshots now carry an active flag, attack sequence and authoritative sampled phase. Replicas sample the correct melee clip (including props/effects), advance it between snapshots and give it priority over the ordinary movement clip, for both remote actors and the local client's own host-approved swing. Their combat step no longer cancels that visual merely because local damage/fire authorization is disabled. Replica melee never performs contact tests, spends ammo, increments authoritative shot counts or emits new attack events.

The pistol repeats once per simulation second while Attack is held; individual presses still obey its native tick cooldown. Multiplayer rebalance now treats freeze as a two-second, non-stacking 70% slow at HP ≥20 and full freezing only at HP <20, with the timer in snapshots. Original campaign/unchecked freeze remains unchanged. Grenade/rocket/homing peaks are 90/95/90 before falloff and defenses, not guaranteed single-hit kills at full 100 HP; multiple cluster blasts and frozen-body shattering remain separate effects.

`tools/check_network_followup.gd` covers held pistol timing, freeze thresholds/snapshot status, revised blast peaks, own-flag recovery/nearest home starts, live map selection, room-wide lobby return, three-second retained-actor Survival spectating and next-wave score/camera restoration, physical wall ascent/ledge crossing, and graphics retirement stress. Use an isolated `XDG_DATA_HOME=/tmp/opencode/network-followup-user`, `--audio-driver Dummy` before `--`, and `--no-mouse-capture` afterwards. Optional windowed `--capture-followup` saves `/tmp/opencode/network-followup-lobby.png`; use the left monitor. The weapon visual suite additionally exercises whole-parent avatar cleanup on NVIDIA, not just explicit retirement calls.

Team Fluffmatch, CTF, Predator and both zombie modes add private 40% red/blue next-pass materials over the selected character skin, preserving source textures/alpha/culling and excluding mounted guns. FFA restores the original materials. Team victory uses the same orbit/skip/timeout presentation with a team result in both views. The full weapon table and authority/scoring rules are in [multiplayer balance and teams](arena_weapon_balance.md).

Homing Launcher can automatically acquire living, visible targets within a forward 30-degree cone and 90 units, in campaign and arenas; existing direct-crosshair locks are retained. Acquisition rejects world occlusion and dead/self targets. After the launch delay, locked guidance turns toward the target centre in 3D with bounded motion lead, instead of continuing ground-following underneath the actor. Terminal correction prevents tiny orbits after a grazing approach; collision still decides impacts and walls still obstruct the missile. Ordinary Rocket Launcher remains unguided.

Water crossings are synthetic contacts containing `position`, `normal` and `tag`, not physics colliders. Bouncing grenades/cluster shots no longer query a damage receiver for these contacts; receiver lookup also safely rejects empty or freed-collider records. This fixes the reported Dam Fluffers grenade error before any gibbing or damage dispatch, preserving existing bounce/water authority rules.

## Health voices and winner view

Successful health pickups (effects 1–4) play the supplied standard-character sample: Roofus `0028`, Juliette `0012`, Bungalow `0004`, Tweek `0044`, Rico `0035`, Chang `0019`, from `generated/audio/samples/furfighters/`. Temple/Spacesuit model variants are silent; texture-only addon skins retain the standard voice. Own feedback is centered; other actors' voices attenuate spatially on the Effects bus. Arena clients receive the actual collector and position, not a local reroll, and duplicate consumption cannot replay the cue. Generic equipment audio remains unchanged.

Match completion freezes simulation, hides first-person weapons/reticles, presents the winner's visible idle body with an orbiting third-person camera and shows the localized winner nickname. Final health/score are not changed for this presentation. Attack requests are ignored before five seconds; after that any participant can dismiss the scene for the entire room. The host enforces the delay and round number and automatically ends the scene at fifteen seconds. The results lobby retains the final winner/scores. Ties and a missing/dead winner have safe camera/body fallbacks; rematches start with a fresh timer.

## Frozen bodies, death volumes and sky layers

Weapon/hazard freeze uses the imported `icecube` mesh, small ice chunks and a frost overlay, with no collision or changes to status duration. Main-character ice bounds fit the current skeleton joints rather than animation-wide mesh culling AABBs. Thaw, ordinary damage, respawn and character rebinding clear/restore the overlay. Ordinary bear freeze states use the same presentation without changing their AI rules.

Dead airborne players now continue gravity/collision movement rather than freezing at the point where a hurt volume killed them. Intangible volumes do not become floors; actual solid floors still stop a corpse. The existing floating ice-water death remains a special case.

Dead actors also continue advancing their already released projectiles, without allowing new fire. A previously frozen owned rocket can no longer linger beside the orbit camera until respawn. The camera targets the visible corpse or recorded gib-death position, not a projectile or an invisible falling body; death clips keep priority.

Level skies identify the rotating primary `sky` field by its actual inserted index, not a hardcoded index that shifts when `sky2` is missing. **Fluffraiser (`angkr_d3`) explicitly specifies `sky rotation=0.002,0.004,0` in `levels.txt`**: its authored tilt is preserved, not silently clamped to horizontal motion. The primary `hellsky2` layer rotates; `hellsky3` no longer rotates by mistake.

Sky materials now restore additive blending from `native_material` / `native_additive`, not a `damsky6` name exception. This removes rectangular fire backgrounds in Fluffraiser and restores the other tagged sky glows. Vertex colors are retained. Radial fog uses a camera-independent sky vector, not view-space Z or a vector to the untranslated CPU origin. Two-sided sky rendering, high LOD bias, unrestricted visibility range and the existing large AABB keep the camera-centred sky visible as the viewer travels.

Arena maps bind and advance the same exported surface-frame tables as campaign maps. Fluff Resurrection (`space_d2`) has one multiframe sequence plus nineteen static bindings. The shared stair solver accepts walkable sloped or successive narrow treads while preserving maximum rise, ceiling clearance and hazard restrictions. Hinged/rotating supports now carry grounded passengers; split collision layers resolve to their owning section and are temporarily excluded only during carry displacement. Jumping still detaches normally.

## Frame limit and cameras

The numeric FPS limit is persisted under `[video] fps_limit`, minimum 5, default 144, with no UI upper bound. Apply commits even text that has not been submitted with Enter. The physics step budget accommodates low render caps so five FPS does not reduce simulation speed merely because of Godot's default eight-step limit.

`death_orbit` defaults to true and can be disabled. The existing collision-aware defeat camera now runs for campaign players and local arena replicas; the replica's death clock advances independently of movement snapshots. Spectator free/first-person views use the viewer's `first_person_fov`, and third-person follow uses `fov`, including after changing settings.

## Optional blood

**Blood hit effects** is off by default and affects only local presentation. Real player/enemy health loss can emit short red droplets; invulnerability, shields that absorb the hit, healing and freezing without health loss do not. These are small 3D particles, not recovered sprites; their radius increased from 0.06 to 0.135 and lifetime from 0.6 to 0.85 seconds. Multiplayer hosts publish real damage events independently of their own preference; each client chooses whether to render them. Blood does not alter damage or AI and is bounded to 24 active bursts, without persistent decals.

**Explosive deaths: textured head and debris** is a separate, default-off `gibbing` option. It replaces the visible body of an explosively killed player/ordinary bear with an upper-head crop baked from the current skinned pose and twelve small dark-red flesh pieces. Four procedural silhouettes mix beveled triangular prisms, chamfered boxes, rounded lumps and capsules with varied dimensions and red shades. The actual head keeps its original skin; flesh materials are private and do not recolor the character. CPU skinning supports flat sibling rigs, named binds, addon skins, headless servers and same-frame spawns. Local debris spins, ray-bounces from world geometry and shrinks away after three seconds; at most eight bursts coexist. It includes a blood burst and a short existing sample (`furfighters/sample_0130.wav`) reused as an impact cue, not a claimed recovered original blood sound. No physical debris bodies, extra damage, inventory changes or gameplay RNG are introduced. Respawn restores the normal body; frozen-bear shattering and special ice-water deaths retain their existing paths. Bosses/other bespoke actors are not dismembered.

Head baking excludes mounted weapons, top-level attachments and hidden costume groups. The reliable arena death event carries the authoritative death pose, a shared debris seed and compressed skin matrices/model-relative mesh frames, so a client does not bake its older interpolated body position. Respawns, costume rebuilds and spectator rejoining advance the actor's life number: delayed previous-life snapshots are ignored. A late alive snapshot cannot unhide a gibbed body. Initial debris geometry/velocities/spins agree across peers; subsequent ray-bounces remain cosmetic local simulation against each peer's replicated world collision, not per-tick networked rigid bodies.

Loose flesh pieces are now scaled up by 25% and use brighter red materials (red channel 0.45–0.62); the original head, collision/velocity rules and effect limits remain unchanged.

The local PC executable contains the literal `BLOOD CHEAT <`, but an active PC key sequence was not verified. The documented *Viggo's Revenge* (PS2) unlock is shooting all rabbits in Fur Fighter Village; that does not establish a PC activation sequence. This port exposes an optional cosmetic implementation rather than claiming recovery of the original hidden code.

Source-reference checks used the local debug symbols/functions `RenderBullet`, `FreezeRender`, `NeutronRenderGlow` and `SpawnNeutronWallEffect`. The new fire volume and blood particles are port-side approximations; they are not extracted original renderer code.

## Focused checks

From the project root, replacing `godot` with your binary path:

```bash
godot --headless --audio-driver Dummy --path . \
  --script res://tools/check_weapon_visuals.gd -- --no-mouse-capture

godot --headless --audio-driver Dummy --path . --fixed-fps 60 \
  --script res://tools/check_followup_fixes.gd -- --no-mouse-capture

godot --headless --audio-driver Dummy --path . \
  --script res://tools/check_environment_fixes.gd -- --no-mouse-capture

godot --headless --audio-driver Dummy --path . \
  --script res://tools/check_material_blends.gd -- --no-mouse-capture

godot --headless --audio-driver Dummy --path . \
  --script res://tools/check_health_victory_water.gd -- --no-mouse-capture

# Windowed GL check on the left monitor, with an optional showcase capture:
godot --display-driver x11 --rendering-method gl_compatibility \
  --audio-driver Dummy --path . --position 20,20 --resolution 1400x900 \
  --script res://tools/check_weapon_visuals.gd -- --no-mouse-capture \
  --capture=/tmp/opencode/weapon-visuals.png
```

Use an isolated `XDG_DATA_HOME` on Linux to avoid changing your player settings. The suite covers all six characters in three profile sets, armed-arm/leg/muzzle invariants, full-body hit/death priority and reset, first-person orientation/flash attachment, additive plasma without a sphere shell, cosmetic damage/ammo/explosion safety, authoritative damage and actual ENet shot/hurt presentation.

It also checks all ranged cosmetic handlers, new/legacy pistol selection, rotating freeze/neutron and expanding explosion geometry, off-crosshair homing/occlusion/dead-target rejection in both actor families, unguided rockets, Roo replica rate, random addon skins/nickname uniqueness and actual ENet bot identity/blood events. `--capture-picker=PATH`, `--capture-options=PATH` and `--capture-effects=PATH` optionally save separate windowed inspection images.

`check_followup_fixes.gd` inspects all 35 pickup models, freeze/thaw/respawn geometry, actual terminal missile impacts against stationary/elevated/moving actors, a falling corpse traversing an Area3D hurt volume and landing on a real floor, editable user names, repeated random Add through the actual menu, and Fluffraiser's optional-layer binding. Its windowed `--capture=PATH` saves a pickup/ice inspection image. The main visual suite also verifies ENet freeze/thaw snapshots and effect-style persistence.

`check_environment_fixes.gd` covers typed FPS persistence/minimum, orbit on/off and replica timing, all three spectator FOV modes, actual Dam stairs traversal and Gangsta platform carry/jump at the reported locations, texture frame advancement, all six character heads, real blood damage and ordinary-bear death bookkeeping. Windowed mode compares isolated Fluffraiser sky images at roots over 14,000 units apart; `--capture-sky=PREFIX` saves the pair and `--capture=PATH` saves the gore fixture. `check_material_blends.gd` audits all 53 imported maps (5,464 native-tagged material instances) and all 23 sky models. The weapon suite additionally tests real ENet gib events, independent host/client preferences and visible respawn.

The weapon checks cover initial spawn permutations over 128 seeds, all first-player markers, crowded-marker fallback and twelve actual ENet respawn choices/placements. All eighteen character/variant combinations also assert upright pistol sockets and shared muzzle/aim transforms. The gore fixture asserts four distinct flesh meshes with private dark-red materials.

`check_health_victory_water.gd` checks all six voice samples across four health effects, variant silence, no HP voice for ammunition, actual Dam water contacts for both bouncing weapons and cosmetic/authoritative paths, and real ENet pickup/camera/results transitions. It verifies both centered collector and distant spatial voices in windowed mode, duplicate suppression, the five-second authority gate, an Attack skip from a client, fifteen-second automatic return, rematch and tie handling. `--capture-victory=PATH` saves the winner view. The weapon suite checks actual bone restoration on melee selection; `--capture-melee=PATH` can save the relaxed-body gallery.

The arena bot and merge-resolution suites are regression checks; commands are in [arena bot notes](arena_bots.md). Some runs still report audio-resource/ObjectDB cleanup diagnostics at shutdown; a full 16-participant arena snapshot also exceeds ENet's MTU. These are not treated as passing assertions or silently suppressed.
