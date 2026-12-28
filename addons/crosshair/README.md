# Fixed crosshair

Enable **Settings → Fixed screen-centred crosshair (no raycasting)**.
The option is local, saved, and works in both campaign and multiplayer,
independently of HUD style. Disabled by default: the original depth-tested
raycast reticle remains unchanged.

The fixed crosshair uses the same default image as the original world reticle.
It stays centred, is not occluded by walls and does not change colour on targets.
It does not change weapon aiming, hit detection or projectile behaviour. In
third person, shots can still hit cover between the weapon and the screen centre.
The normal reticle visibility rules (including melee, menus and spectators) apply.

## Replace the PNG

Replace `crosshair.png` in this directory with a transparent PNG, then restart.
Square images are recommended (the supplied image is 32×32); maximum size is
512×512 and maximum file size is 1 MiB. The image is fitted into a centred square
whose display size scales with viewport height, not its PNG resolution.

Override locations, in priority order:

1. `user://addons/crosshair/crosshair.png` in Godot's application data directory.
2. `addons/crosshair/crosshair.png` beside the desktop executable.
3. This project's bundled `addons/crosshair/crosshair.png`.

Web builds use application storage or the bundled copy. Missing/unusable files
fall back to the original texture. Only the optional fixed crosshair uses this
override; the original raycast reticle and its target texture are unchanged.

For exported desktop builds, distribute this directory beside the executable
to let players edit the PNG without rebuilding the game.
