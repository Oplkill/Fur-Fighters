# Fur Fighters — Godot Port

## How to run
Download **Godot Engine** from Steam or their website. (Steam better because it always auto-updates)

Download and unzip asset resources in project folder.

Press F5 to run the game.

New campaigns open with `homew_cs`. Watching or skipping the opening takes you directly to Fur Fighters Village (`homew_hb`). Undermill (`homew_l1`) remains available from the village.

## Running and Editing

Imported game assets are in `generated/`. To share the assets, run `python3 scripts/pack_game_resources.py`. Rebuild any archives created before the directory structure changed.

The exporter batches compatible surfaces within each mesh of animated characters, cinematics, HUD portraits and power-ups. Keep the supplied `.glb.import` files with the models. They control whether Godot generates lower-detail meshes for distant views.

Use the updated resource archive to get all model and import changes. For older packs that only need the cinematic optimization, close Godot, run the following command from the project root on Linux, then reopen the project. Already optimized models remain unchanged.

```bash
python3 tools/asset_pipeline/compact_enemy_meshes.py generated/skeletons/*/*.glb
```

The `--no-mouse-capture` argument keeps the cursor free in the campaign and arenas. The mouse still controls the game while the window has focus. The argument applies until you exit the game.

```bash
./build/fur-fighters-ge.x86_64 -- --no-mouse-capture
godot --path . -- --no-mouse-capture --level homew_l1
```

In the campaign, **F2** opens the debug menu. It includes invulnerability, unlimited ammo, weapon grants, bypasses for entry requirements, flight, faster dialogue, teleports, and completion of supported challenges. While flying, WASD moves relative to the camera, Space/E ascends, Ctrl/Q descends, and Shift increases speed.

Choose **F2 → Travel to a level… → Film sets · free exploration** to walk around `homew_cs`, `homew_bs`, `newyk_cs`, `dam_cs`, `dino_cs` or `angkr_cs` with normal player controls. The game builds collision from the static meshes on entry and skips the camera tracks, dialogue and scripted actors. These local visits follow the normal F2 save rules. **Cinematics and credits** still plays the sequences.

**F3** shows the map name, frame times, and coordinates during gameplay. Once first enabled, the overlay logs measurements once per second to `user://diagnostics/performance.jsonl`. Process memory usage is available on Linux.

### Multiplayer

**Browser and desktop players can both host and join.** Open **Multiplayer arenas**, choose **Internet** on desktop and enter the site's relay address, for example `wss://play.example.org/relay`. The browser uses the current site automatically. All Internet rooms are public. The directory updates every three seconds and shows the host, arena, game mode, player count and ping to the host through the relay. Select **Host** to create a room. To join, open **Find rooms** and double-click a room, or select it and press **Enter**. Desktop **Direct IP** rooms still use ENet and are separate from Internet rooms.

See the [Web build, local preview and HTTPS deployment guide](deploy/README.md).

Use **arena protocol 20** on every peer. The host chooses the mode and any combination of mutators. Hover over a mode for its rules. Changing the rules or map in the lobby resets client readiness. The host can select the next arena without disconnecting the room; **Return everyone to lobby** in the host's pause menu aborts the current match for all peers without closing their connections.

**Allow joining a match in progress** is enabled by default. The host can change it in room setup or the live pause menu; the choice is saved. Late joiners receive current actor poses, lives, health/inventory, scores, remaining time, pickup availability and objective/machinery state without restarting existing players. Full rooms and the victory scene still reject new arrivals.

| Mode | Objective |
| --- | --- |
| Fluffmatch | Score one point per kill. Suicides cost one point. |
| Team Fluffmatch | Choose Red, Blue or Auto. Team frags decide the winner. Friendly fire is off. |
| Instagib | One hit kills after spawn protection. The beam gun reloads in 2.5 seconds. The HUD counts down to the next shot. There are no pickups. |
| Predator | The red Predator gets 200 HP and 1.5× movement speed. Only the Predator scores; Defeat the Predator to take the role. |
| Capture the flag | Bring the enemy flag back while your flag is at home. A fallen carrier drops the flag for ten seconds; its own team can touch it to return it immediately, with a return cue. Spawns prefer the nearest available markers to the team's home flag. The capture limit decides the match. |
| Zombies · Infection | One participant starts infected. Fallen survivors join the melee-only zombies. Survive until time runs out. A zero timer gives five minutes. Solo play adds an infected bot. |
| Zombies · Survival | Clear the waves before the team falls or time runs out. After three seconds a fallen player gets spectator controls, retaining the actor and score; the next wave restores the avatar and camera. Set the wave count before hosting. Zero selects ten waves. Leave at least one slot free for zombies. |

**Mutators** include explosion knockback, rocket jumps with immunity to self-damage and fall damage, air strafing with automatic jumps while holding Jump, and half-speed simulation with matching audio playback. Rocket jumps allow ±90° vertical aim and grant a launcher when the mode allows it. Instagib and infected players keep their locked weapons.

The **Modifiers** menu also contains **Ammo ×5**, **Keep weapons/ammo after death** and **5× faster item respawn**, retaining their existing saved settings. **Weapon rebalance** stays a separate checkbox.

In the arena pause menu, select **Camera** to switch between the standard view and a close left or right shoulder view. Each player keeps their own setting between matches. Hold **Shift** to triple free spectator camera speed. **Ctrl** descends and **Space** ascends with the default bindings.

In the character picker, choose a hero for abilities and collision, then select a hero skin, enemy or NPC for appearance. The same models are available in **Esc → Bots**. Unmapped costumes hold a still pose while stationary instead of looping a possible walk clip; mapped enemies retain their proper idle animations. Enemy and NPC costumes skip the underlying hero’s voice lines.

**Live and Let Fluff** (`final_d2`) loads at half scale. The arena scales after individual geometry edits have been applied to collision. Upper tiled roofs have additional support for rocket jumps. Characters, weapons and pickup radii retain their normal size. **You Only Fluff Twice** (`final_dm`) has five aquarium volumes shared by fish movement and water queries. Both changes use the existing map files.

Arena players have one second of spawn protection and numeric HP/ammo indicators. **T** opens chat; the binding is editable in Controls. Messages are limited to 28 characters and 1.5 seconds between sends. The log auto-hides after five idle seconds, auto-scrolls to new messages, supports PageUp/PageDown, and can be resized by its lower-right corner in the ESC menu. Its size is saved in `settings.cfg`. Spectator messages carry a spectator label. Optional typing and backspace sounds are enabled by default in Settings. The mouse wheel adjusts third-person spectator follow distance while preserving camera collision.

Arena start positions are randomly permuted each round instead of being assigned by lobby slot. Respawns, new bots, rebuilt bot models and spectator rejoining use host-selected random markers, preferring unoccupied points; clients receive the same choice.

The host controls **Weapon rebalance**, enabled by default for arena PvP. The team color overlay uses 40% strength. Predator and zombie matches use red for the Predator or infected side and blue for the opposing team. Bots and homing locks ignore teammates. See [multiplayer balance and teams](docs/arena_weapon_balance.md) for the damage sources, comparison table and editable runtime tuning.

Arena bots use host-only `NavigationAgent3D` path following and a small GDScript state machine. Adding the first bot automatically bakes a walking navmesh from the arena's static movement collision in the background; unchanged meshes are reused between rounds during the same game session. No AI plugins or manual baking are required. Bots seek useful equipment, remember recently seen opponents, choose weapons/distances, and recover from blocked movement using ordinary player input. Campaign AI is unchanged. See [arena bot notes](docs/arena_bots.md) for limitations, diagnostics and focused checks.

Bot spawns prefer walkable markers connected to living human players, including wave revivals and starts initially chosen before navigation finished baking. Zombie waves do not follow a closer helper on an unreachable island. Managed zombies stranded without a route for eight seconds can be relocated by the host to a reachable authored marker, preserving HP, ammo and scores; this is replicated, not a local client teleport.

Infected arena bots can climb real vertical walls when normal navigation cannot reach their target or ordinary movement recovery fails, including crossing the top ledge. Movement still uses body collision, pauses when frozen, and cannot fly through ceilings. This does not grant campaign enemies or human players a climbing cheat.

Holding Attack with the pistol repeats approximately once per second; tapping still respects its normal weapon cooldown. In multiplayer **Weapon rebalance**, freeze hits fully freeze only below 20 HP; at 20 HP or above they reduce movement speed by 70% for two seconds, refreshed without stacking by further hits. Campaign and unchecked freeze behavior is unchanged. Rebalanced grenade/rocket/homing blast peaks are 90/95/90 before falloff and defenses; already injured players, frozen-body shattering and overlapping cluster blasts can still be lethal.

Weapon effects include selectable full-glow/spark or previous soft bullet tracers, additive plasma/ice glows, rotating freeze and neutron shots, and expanding 3D rocket/grenade and neutron impact effects. Settings can also retain legacy pistol effects and optionally enable larger cosmetic blood droplets and explosive-death gibs; these preferences are local. Gibs use a baked textured head and varied red flesh pieces with beveled triangular/box, rounded and capsule shapes, bounce and a short impact sound. Loose pieces are 25% larger and brighter red. Selecting melee releases the previous armed pose instead of leaving an invisible gun in the hand. Frozen characters have an ice/frost presentation replicated to arena clients, and dead airborne bodies continue falling through intangible hurt volumes. Pickups restore the imported additive and alpha material modes. See [weapon visual notes](docs/weapon_visuals.md) for details and focused checks.

Health cans play the standard character's own pickup voice; Temple/Spacesuit models remain silent. Other players hear the host-approved voice spatially at the pickup position. Ammo and other pickups retain their existing audio. At match end, an orbiting third-person view shows the winner and nickname. Attack returns everyone to the results lobby after a five-second lockout; without input the host returns everyone automatically after fifteen seconds. The lobby retains the final scores and winner text.

### Map behavior and editing

Original `levels.txt` sky layers, fog colors, and rotation settings are loaded for campaign levels and multiplayer arenas. Projectile water contacts display sprites and rings for every weapon class, with a per-player rate limit, and supported wave shaders receive the same impulse on the host and clients. 

Arena textures now play their exported frame tables, including Fluff Resurrection. Sky glows use their native additive tags; camera-independent radial sky fog and distance-stable sky rendering fix Fluffraiser's view/distance artifacts. Shared stair traversal supports sloped/narrow treads, and rotating platforms carry grounded passengers without preventing jumps.

The Campaign Placement IDs plugin assigns a unique `local_…` ID when you add a new `PortPlacement` to `Placements` or duplicate a placement. You can use this ID in a script's `Target Id` field. Existing actors keep their IDs when you rename them or move them in the scene tree.

To create a level, open `scenes/templates/campaign_level.tscn` and save a copy in `scenes/levels/`. Set `Level Key` in the Inspector and use the same key in the filename. Configure `PlayerEntry`, add your nodes under `Geometry`, and set the destination level key in the `Destination` property of `NativeActions/Exit`. The exit uses the standard campaign transition queue and saves progress. The build includes the new scene, its Godot resource dependencies, and the contents of `assets/` for resources that scripts load dynamically.

```bash
godot --headless --path . --script res://tools/new_level.gd -- my_level homew_hb
```

To update `APOS` and `SCPT`, first save the scene in the editor and export a new `scene.json` to a temporary directory. Close the scene in the editor, preview the changes, and then apply the approved changes from the same file.

```bash
godot --headless --path . --script res://tools/sync_level.gd -- preview homew_l1 /tmp/scene.json
godot --headless --path . --script res://tools/sync_level.gd -- apply homew_l1 /tmp/scene.json
godot --headless --path . --script res://tools/sync_level.gd -- undo homew_l1
```

The comparison uses the saved import baseline in `tools/level_baselines/`. It merges independent edits from both sources. If there is a conflict, the tool identifies the level, the APOS or SCPT entry, and the property before writing any changes. To resolve a conflict, pass `--resolutions=/tmp/choices.json` with the exact field path from the report and either `editor` or `source` as the value, for example `{"placements/apos_0000/pose":"editor"}`. The `--structure` flag lets you add or remove entries at the end of the source ID sequence after verifying that the IDs correspond. Renumbering entries and changing their types require a manual check. The `undo` command restores the scene and its baseline to their state before the last apply operation and protects subsequent editor changes. Geometry, collision, LPTS, and mechanism subscenes each use their own importers. The `record LEVEL` command records the first import of a level from source data.

Audio, display, controls, and language settings are available from the main and pause menus. Settings are saved in `user://settings.cfg`. UI strings are in `localization/en.po` and `localization/ru.po`. Map dialogue catalogs are in `localization/imported/dialogues/`, and voice recordings are in `generated/audio/`.

Controls has its own **Apply** button, using the same save/apply path as the main settings page. **Back** continues to leave changes in the settings draft without saving.

The FPS limit is a directly editable integer, minimum **5**, default **144** (VSync can impose a lower effective limit). Death-camera orbit is optional and **on by default**. Spectator free/first-person cameras use your first-person FOV; third-person follow uses your third-person FOV.

To translate a line, add its `translation_key` from the JSON to the PO catalog for the target language. Register new PO catalogs in Godot's translation list. For each line, the game checks the regional catalog first, then the base language, then the English entry. For multi-page dialogue, separate the translated pages with blank lines. The original codes, voice cue order, and timing remain in the FPP files. Older map text that current scripts do not display is stored under its original numeric IDs in `localization/legacy_text/`.

## Runtime addons

Data-only addons are loaded by `scripts/addons/runtime_addons.gd`. They are separate from Godot editor plugins such as `addons/placement_ids`, which are enabled in Project Settings.

Character skins are available in the arena's 3D character picker. The list includes the default model, authored Temple and Spacesuit profiles, and textures from `addons/skins/`. Flat PNG filenames use these character prefixes:

| Character | Prefixes |
| --- | --- |
| Roofus | `roofus_` |
| Juliette | `cat_`, `juliette_` |
| Bungalow | `bungalow_` |
| Tweek | `tweak_`, `tweek_` |
| Rico | `rico_`, `rico1_` |
| Chang | `chang_` |

For example, `roofus_ninja.png` adds a Roofus skin named Ninja. `roofus_ninja_hands.png` is an independent skin with its own list entry. Custom textures replace the standard model's materials while retaining its rig and animations. Skin choices are saved per character in `settings.cfg`, restored by standard character changers, and replicated by their stable IDs in multiplayer. The host's **ESC → Bots** menu provides the same character, skin, and 3D-preview choices for each bot. Players need the same addon files locally; an unavailable skin falls back to the default model on that peer.

Leave a bot's name empty to generate a nickname. With the default skin selected, the host also randomizes the character and outfit. Select a specific skin, enemy or NPC to keep that model with a random nickname. Random Add keeps the input empty for the next random bot; explicitly selecting a row loads its name for editing. Nicknames are read from **`user://bot_names.txt` beside `settings.cfg`**, with one name per line and `#` comments ignored. The bundled `assets/bot_names.txt` only seeds a missing user file; existing edits are never overwritten and changes are read on the next random selection. **Settings → Open config folder** reveals the folder and creates the initial names file if needed. The host chooses once and replicates the concrete identity to clients. Character/bot pickers use unshaded preview-only material copies so rotating a model does not darken its sides.

## Settings file

The port stores its audio, video, controls, interface, and arena settings in `user://settings.cfg`. This is a plain-text Godot `ConfigFile` that can be edited with a text editor while the game is closed. In the game, open **Settings → Open config folder** to reveal the actual location; the button tooltip also shows the full file path.

This project enables Godot's custom user directory with the name `fur-fighters-ge`. Typical file locations are:

| Platform | Location |
| --- | --- |
| Linux | `~/.local/share/fur-fighters-ge/settings.cfg` |
| Linux with `XDG_DATA_HOME` set | `$XDG_DATA_HOME/fur-fighters-ge/settings.cfg` |
| Windows | `%APPDATA%\fur-fighters-ge\settings.cfg` |
| macOS | `~/Library/Application Support/fur-fighters-ge/settings.cfg` |
| Android | `user://settings.cfg` inside the app's private files directory, typically under `/data/user/0/<package>/files/` |

Android's exact path depends on the exported package and OS version. Its private storage normally cannot be opened by other apps or a regular file manager. Desktop paths can also differ for sandboxed or specially packaged builds, so the in-game **Open config folder** button is the most reliable way to find the file.

The original game's `settings.txt` is a separate legacy configuration and is not read or modified by this port.

## Builds

Run from the project root.

```bash
./tools/build_port.sh \
  '/home/oplkill/.steam/debian-installation/steamapps/common/Godot Engine/godot.x11.opt.tools.64' \
  '/home/oplkill/.steam/debian-installation/steamapps/common/Godot Engine/editor_data/export_templates/4.8.stable'
```

The script produces `build/fur-fighters-ge.x86_64` and `build/fur-fighters-ge.exe`. Pass a third argument of `web` for `build/web/index.html` and its companion files, or `all` for all three platforms. It exports from a clean temporary copy of the project and uses isolated settings directories.
