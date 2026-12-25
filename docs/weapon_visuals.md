# Weapon and character presentation

## Source resources

- Plasma uses the existing imported `generated/combat/atlas_112.png`, not a temporary replacement texture. The former six-unit billboard and extra procedural sphere shell are replaced by smaller additive glow/core sprites and a short fading trail.
- Freeze and flame keep their existing atlas textures; the extra freeze sphere shell is removed. Freeze's outer atlas ring rotates in UV space so camera-facing billboarding does not erase the rotation.
- The source `neutglow` 3D model now rotates in flight. A separate expanding/fading copy appears at neutron contacts with the existing sample `0x34` impact cue. This is presentation only, including on clients.
- Bullet tracers use short soft additive ribbons instead of single-pixel lines, with a separate muzzle-flash shader. **Keep legacy pistol shot effects** restores the former pistol line/flash only; machine guns retain the new effects.
- Rocket/grenade explosions retain the light and sparks and gain an expanding, textured 3D fire volume. The central atlas flash is additive, avoiding dark rectangular edges. Explosion radius/damage rules are unchanged.
- Replacing a weapon, avatar, preview or short-lived effect retains its materials for two process frames while hiding/freeing obsolete geometry. This avoids renderer dependency errors on changes before the first draw.

These are presentation improvements using the available exports, not a claim of exact original-engine rendering fidelity.

## Character poses

`scripts/combat/player_weapon_pose.gd` samples the existing armed-arm clip for each character and layers only the armed joints and weapon attachment over locomotion. The exported rigs use absolute sibling joints, not hierarchical arm chains. A post-animation `SkeletonModifier3D` rotates the arm and weapon together using the physics-clock aim rotation; legs retain their movement animation.

Rescue, melee, swimming, climbing, digging, scripted actions, freezing and death retain ownership of their full-body poses. Actual nonlethal health loss selects the character's existing hit clip for nine simulation units (0.3 seconds), without locking movement or changing damage. Respawn and character changes clear this timer. Default, Temple and Spacesuit profiles use the same clip mappings.

The optional first-person weapon copy has its own muzzle-flash position; gameplay still fires from the character's real muzzle.

Character and bot pickers use private unshaded copies of the final skin materials, not directional gameplay lighting. Bungalow's side-cycle playback uses the same profile correction as its shared run cycle (`0.621` in the shipped profiles), including replicas; movement speed/physics are unchanged.

## Multiplayer

Arena **protocol 9** sends host-approved cosmetic launches: the actual sampled weapon, launch positions/velocities, blast radii and optional target actor, rather than rerolling spread on clients. Replicas use the existing projectile presentation/contact code but cannot deliver damage packets, spend ammunition, publish water contacts or trigger duplicate authoritative explosions. Explosions and water effects continue through their existing host events. Remote arm aiming uses replicated yaw/pitch rather than an inactive camera. Legacy Zarr loading and its network/menu option are removed; the base arsenal is used on every peer.

Homing Launcher can automatically acquire living, visible targets within a forward 30-degree cone and 90 units, in campaign and arenas; existing direct-crosshair locks are retained. Automatic acquisition prefers alignment/distance and rejects world occlusion and dead/self targets. The existing delayed steering then follows the acquired target. Ordinary Rocket Launcher remains unguided.

## Optional blood

**Blood hit effects** is off by default and affects only local presentation. Real player/enemy health loss can emit short red droplets; invulnerability, shields that absorb the hit, healing and freezing without health loss do not. Multiplayer hosts publish real damage events independently of their own preference; each client chooses whether to render them. Blood does not alter damage or AI and is bounded to 24 active bursts, without persistent decals.

The local PC executable contains the literal `BLOOD CHEAT <`, but an active PC key sequence was not verified. The documented *Viggo's Revenge* (PS2) unlock is shooting all rabbits in Fur Fighter Village; that does not establish a PC activation sequence. This port exposes an optional cosmetic implementation rather than claiming recovery of the original hidden code.

Source-reference checks used the local debug symbols/functions `RenderBullet`, `FreezeRender`, `NeutronRenderGlow` and `SpawnNeutronWallEffect`. The new fire volume and blood particles are port-side approximations; they are not extracted original renderer code.

## Focused checks

From the project root, replacing `godot` with your binary path:

```bash
godot --headless --audio-driver Dummy --path . \
  --script res://tools/check_weapon_visuals.gd -- --no-mouse-capture

# Windowed GL check on the left monitor, with an optional showcase capture:
godot --display-driver x11 --rendering-method gl_compatibility \
  --audio-driver Dummy --path . --position 20,20 --resolution 1400x900 \
  --script res://tools/check_weapon_visuals.gd -- --no-mouse-capture \
  --capture=/tmp/opencode/weapon-visuals.png
```

Use an isolated `XDG_DATA_HOME` on Linux to avoid changing your player settings. The suite covers all six characters in three profile sets, armed-arm/leg/muzzle invariants, full-body hit/death priority and reset, first-person orientation/flash attachment, additive plasma without a sphere shell, cosmetic damage/ammo/explosion safety, authoritative damage and actual ENet shot/hurt presentation.

It also checks all ranged cosmetic handlers, new/legacy pistol selection, rotating freeze/neutron and expanding explosion geometry, off-crosshair homing/occlusion/dead-target rejection in both actor families, unguided rockets, Roo replica rate, random addon skins/nickname uniqueness and actual ENet bot identity/blood events. `--capture-picker=PATH`, `--capture-options=PATH` and `--capture-effects=PATH` optionally save separate windowed inspection images.

The arena bot and merge-resolution suites are regression checks; commands are in [arena bot notes](arena_bots.md). Some runs still report audio-resource/ObjectDB cleanup diagnostics at shutdown; a full 16-participant arena snapshot also exceeds ENet's MTU. These are not treated as passing assertions or silently suppressed.
