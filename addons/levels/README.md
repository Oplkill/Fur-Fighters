# Map addons

Only addon maps use this layout. Original arenas retain their entry scenes and
existing geometry, collision and gameplay resources.

## Install

Copy a map's whole directory (for example `toy_factory/`) into one of:

- `addons/levels/` beside the exported desktop executable;
- `user://addons/levels/` in Godot's application data directory;
- `addons/levels/` in the project for bundled maps.

Reopen the arena lobby after installing. Discovery priority is user data, beside
the executable, then bundled content; the first valid copy of an ID wins.
Web builds use bundled maps or the application's `user://` storage, not a local
directory beside the browser. There is no in-game download/install UI.

Select **Toy Factory · Block Five · Addon** (or its Russian title) in the arena
map list. It contains an assembly hall, mezzanine, playable roof, yard, skybridge
and a five-storey building with four rooms per floor, internal stairs and an
external escape route. There are 20 starts, 26 pickups and two ground-level CTF
bases. Recommended population: 8–12.

All players need the same three JSON files, byte for byte. The lobby prevents
readiness for a missing/different addon, and new joins are rejected with an
installation message. This includes live joins. Protocol 21 requires matching
game builds; maps are not sent over the network.

## Format v1

Each map is self-contained in three UTF-8 JSON files (at most 2 MiB each):

- `level.json`: `format: "fur.level.v1"`, ASCII identifier `id` starting with
  `addon_` (at most 32 characters), `title`, optional `title_ru`, `author`,
  `version` and descriptive metadata.
- `geometry.json`: `format: "fur.geometry.v1"`, a `palette` of named HTML
  colours and a `parts` array.
- `gameplay.json`: `format: "fur.gameplay.v1"`, `spawns`, `pickups`, two
  `bases` and optional `kill_y` (default -32).

Coordinates use Godot units, Y up. Vectors are `[x,y,z]`. Parts have `kind`,
`at`, `material` (palette key), optional Euler `rotation` in degrees and:

| Kind | Fields |
| --- | --- |
| `box` | Positive `size: [width,height,depth]` |
| `cylinder` | `size`; X is diameter, Y height |
| `sphere` | `size`; X is diameter, height is at least X |
| `stairs` | `size: [width,rise,length]`; starts at `at`, rises toward local +Z |
| `label` | `text`, at most 80 characters |
| `light` | Optional `range` (default 12, maximum 64), `energy` (default 1, maximum 4) |

Primitives collide unless `collision: false`; cylinders and spheres currently
use bounding-box collision. Stairs have visible treads and a smooth collision
ramp. Lights and labels do not collide. Materials, simple surface patterns,
daylight and the kill plane are supplied by the port.

Starts: `{"at":[0,1,0],"yaw":90}`. Pickups:
`{"at":[0,0.75,0],"type":6}`. Pickup IDs reuse the port's existing equipment
definitions; addons cannot supply model/script paths. Bases are two vectors.
The host builds bot navigation from collision at runtime.

Bounds: coordinates/dimensions within ±4096, positive dimensions, 64 palette
colours, 3500 parts (6000 after stair expansion), 16 lights, 2–128 starts and
256 pickups. Invalid files are skipped. This version does **not** load addon
scripts, scenes, imported meshes, textures, music or custom game rules.

## Rebuild and check

`python3 tools/build_toy_factory.py` regenerates only the three Toy Factory JSON
files. They are tracked source data; no new binary resource archive is needed.
Linux, Windows and Web export presets include bundled addon JSON and the
existing pickup definitions used by the builder.

Focused check (substitute your Godot executable):

```sh
godot --path . --headless --audio-driver Dummy \
  --script res://tools/check_addon_levels.gd -- --no-mouse-capture
```

Checks cover navigation, spawn clearance, reachable pickups, physical internal
stair ascent with the largest hero, all seven modes, CTF bases, network map
selection, live joins and missing-addon rejection. For a windowed capture on the
left monitor, omit `--headless`, add `--position 0,40 --resolution 1280x720`
before `--`, and add `--capture-addon` after it.
