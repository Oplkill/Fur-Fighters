# Multiplayer arena bots

The bot system does not change campaign enemy AI, player movement physics or damage rules. Shared weapon/character presentation is documented separately in [weapon visual notes](weapon_visuals.md).

## Automatic navigation

- `scripts/arena/arena_map.gd` creates `BotNavigation` only when the host spawns its first bot. Clients and rounds without bots do not bake anything.
- `scripts/arena/arena_navigation.gd` is a `NavigationRegion3D` with its own navigation map, isolated from other scenes/sessions.
- Geometry is collected on the main thread from static movement colliders on physics layer 1. Rendering geometry, equipment models, characters, rigid bodies and moving-mechanism subtrees are excluded. Disabled shapes are ignored by Godot's parser.
- The expensive bake runs asynchronously. Bots wait for the mesh **and** the NavigationServer's polygon synchronization; human players can keep playing.
- Imported concave colliders with `backface_collision` enabled contribute both windings, matching the floors the actual player can stand on. Damaging floor materials 5 and 7 are carved out.
- Baking uses 0.25-unit horizontal / 0.2-unit vertical cells, a conservative 1.25-unit radius and 2.6-unit height for all six characters, 1.0-unit steps and a 45-degree slope limit.
- A bounded, in-memory cache fingerprints the collected geometry and hazards. Unchanged geometry is reused across rematches; collision edits invalidate it automatically. Nothing is written into authored arena scenes or `generated/`. The cache is not persisted across game restarts.
- Route queries reject remote projections and partial paths. They cannot silently treat an unrelated floor or disconnected island as a reachable item.

## Behavior

`scripts/arena/arena_bot.gd` owns a `NavigationAgent3D` attached only to its arena avatar. The brain outputs `set_arena_input()` commands and uses the existing inventory/weapon selection methods. It never writes the avatar's position/velocity or applies artificial damage.

States:

| State | Purpose |
| --- | --- |
| `WAITING` | Dead/reset, navigation not ready, or no usable route yet |
| `ROAM` | Explore reachable navmesh polygons, without knowing unseen enemy positions |
| `SEEK` | Collect useful health, weapons or ammunition |
| `ENGAGE` | Fight a visible opponent while choosing reachable positions at weapon-appropriate distances |
| `SEARCH` | Visit the last observed position, with a six-second memory |
| `RECOVER` | Brief safe retreat/jump after insufficient movement over a 1.5-second window |

Vision uses a 60-unit range, a forward hemisphere outside an eight-unit close-awareness radius, and a world-geometry ray. Hidden opponents do not update remembered positions. Reaction delay, turning speed and aim error depend on skill; even the highest skill has a small aim error.

Pickup utilities combine health/ammo/weapon need with actual path length. A current-goal bonus reduces oscillation. At most six pickup candidates receive route queries per decision tick. Decision intervals are staggered per bot; path targets are not reset every physics frame.

Aim/fire can continue independently while seeking equipment. Fire requires actual line of sight, reaction completion and sufficiently aligned aim. Weapon selection checks ownership, actual balanced ammo costs and distance. Ammunition for unowned weapons is not a goal.

Death/respawn, character changes, teleports, bot removal and rematches discard stale bot decisions. Clients receive authoritative actor/inventory/pickup snapshots, not AI state. All peers need arena protocol 20. The host compresses snapshots containing poses, inventory, scores, flag carriers, dropped flag positions, beam reload timers, infection status and wave progress. Bots chase the flag or its carrier in CTF and track opposing players in Predator and zombie rounds. The host creates and removes wave attackers automatically.

Bot markers are filtered for walkability and connectivity before checking occupancy: an occupied reachable start is better than an empty disconnected platform. Survival/Infection prefer the component of living human-controlled survivors, falling back to helper bots only when no such human remains. Goals are checked for a complete route; an unreachable nearer helper is skipped rather than becoming an endless partial-path objective. Objective path queries run on brain decision ticks, not every physics tick.

Starts selected before asynchronous baking are checked once navigation synchronizes. Later, managed zombies with no route for at least eight seconds may be relocated to a known-reachable authored marker, except near an opponent or while frozen. Recovery uses a reliable host event and a new actor life number; HP, inventory, scores and spawn-protection age are retained. Ordinary bots do not get ongoing teleport recovery, and a long but valid walking route alone never triggers it. If no authored marker connects to the current survivors (for example they are airborne or on an unreachable roof), no arbitrary teleport position is invented.

`tools/check_mode_tuning.gd` tests the 2.5-second Instagib boundary and normal Predator damage, plus an actual baked two-island fixture with a closer blue helper, a void spawn, pre-bake spawn repair, occupied safe starts, wave reuse and delayed stranded recovery. A real ENet host/client fixture verifies reliable recovery positions/lives/HP/inventory. Launch with `--audio-driver Dummy` before `--` and `--no-mouse-capture` after it, using an isolated `XDG_DATA_HOME=/tmp/opencode/mode-tuning-user`.

Snapshot sends now target only ENet peers still in `STATE_CONNECTED`. SceneMultiplayer can briefly retain a disconnected peer after its channels have been reset; sending during that interval reproduces the reported channel/peer error. Graphics retirement now fences rendered frames rather than process ticks, retains meshes/default materials as well as overrides, and disables contacts while hidden geometry waits for deletion. A persistent keeper also captures avatar resources during parent-scene deletion, without adding root children from `_exit_tree`. The reported material-error pattern was reproduced during variant/avatar teardown on NVIDIA and disappears in the same fixture after this fix; this is not a claim of a twenty-minute endurance test. Headless checks use their original short process-frame guard.

The later report of a client's camera jumping to a new bot's spawn is separately reproduced and fixed: `player.tscn` sets its camera current for campaign use, so arena replicas must clear that flag **before** entering the tree. Clearing it afterwards has already displaced the client's camera. No scene-wide campaign default is changed; live bot/human spawns now preserve the existing local or spectator camera. The `randomize` local in the bot UI was also renamed to avoid shadowing the built-in function; that warning was not the camera bug.

The host's saved `allow_join_in_progress` setting defaults to true and can be changed in setup or the pause menu. Running matches admit peers only while there is space (including spectator reservations) and the round is not finished. Existing peers receive only the new human actor; the newcomer alone builds the map and applies a current-state bootstrap. It preserves current actor life numbers, health/inventory, score totals, time, objective roles/flags/waves, machinery transforms and silent pickup visibility. Newcomers do not re-seed spawn assignments or replay earlier pickup sounds.

`tools/check_client_fixes.gd` exercises a full 16-participant team roster, repeated model/team rebuilds, removals, stale ENet peer sends, authoritative gib/respawn ordering, spectator rejoin, costume idles and the settings UI. Run its normal suite with an isolated settings directory:

```bash
XDG_DATA_HOME=/tmp/opencode/client-fixes-user godot --headless --path . --audio-driver Dummy --script res://tools/check_client_fixes.gd -- --no-mouse-capture
```

For separate-process ENet/renderer checks, run the same script in two processes with `--peer-host` and `--peer-client` after `--`. They use loopback UDP port 39877; the client may be windowed on the left monitor. Keep `--audio-driver Dummy` before `--` and `--no-mouse-capture` after it. The standalone client observes live bot additions/rebuilds/removals (including NPC/enemy costumes) and a gib/respawn cycle.

Add `--join-running` to the host role to start the match before admitting the standalone client. The client also asserts actual viewport camera ownership throughout bot churn. `tools/check_live_join_melee.gd` checks camera ownership while playing/spectating, host/local-client melee sampling and cosmetic-only authority, enabled/disabled live admission, persistence/live host controls, preserved scores/time/inventory/pickups and late joining in all seven modes. Run it with the same isolated `XDG_DATA_HOME` and launch flags. Windowed `--capture-livejoin` saves setup/pause captures under `/tmp/opencode/`.

In Team Fluffmatch, bots ignore teammates for sight/target memory and seeker locks. Their team can be selected in the host bot editor; Auto prefers the smaller team and stays Auto across repeated Add. Team changes reset stale decisions. Friendly fire/status effects are suppressed at the authoritative player receiver, while self damage remains possible unless rocket jumping is enabled. Team frags determine the frag limit and victory message; individual scores remain available. See [damage sources, tuning and team rules](arena_weapon_balance.md).

Lobby/HUD slots no longer determine spawn points. Each round uses a fresh host-generated seed and a shared initial permutation (no reused markers until all have been drawn). Later respawns, bot additions/model rebuilds and spectator rejoining draw a concrete marker on the host; clients never reroll. Points within three units of another living actor are avoided when alternatives exist. A fully occupied or single-marker arena still permits spawning. Randomness is separate from nickname/skin selection.

Finished rounds enter a separate `VICTORY` phase before `RESULTS`: simulation/input/pickups stop, the winner is shown in third person with a collision-aware orbit camera and nickname, and the final poses are sent reliably. No one can start a rematch or dismiss the scene during the first five seconds. Afterwards any connected participant can press Attack to return the whole room to the results lobby; the host validates the request and round number. With no input the authority returns everyone at fifteen seconds. Ties use a safe map view; spectators reappear in the lobby roster. Winner text is cached so disconnecting does not erase the final nickname.

An empty bot name requests a random nickname and remains empty after adding the bot. The default skin also randomizes the character and outfit. An explicit skin, NPC or enemy selection keeps the chosen model. The host resolves these fields once and clients never reroll them. Names come from `user://bot_names.txt` beside the user config; bundled names only seed a missing file. Edits are read on the next selection and occupied names are excluded while unused names remain. Explicit names preserve manual character/skin choices.

At body-contact distance bots can switch to normal melee input, rather than aiming a barrel beyond an opponent or refusing to fire explosives. Melee range/alignment uses the horizontal body/swing geometry rather than eye-to-centre distance. Shorter retreat/side-step route candidates provide spacing when a long backpedal is unreachable. The navigation agent's height offset follows the current feet at decision ticks, preventing a bot standing on another body from waiting at a path's first point on the floor below. This does not bypass collision, damage, evasion or legitimate stun effects.

## First-version limits

This is **static walking navigation**, not a complete traversal system:

- It does not generate jump-across-gap, climbing, swimming, teleport or moving-platform links.

Infected arena bots now have a separate collision-driven wall ascent when a target is unreachable by walking or normal recovery is blocked. Near-vertical wall probes are required, ledge crossing has a bounded crest interval, and ceiling stalls back off rather than allowing noclip. This is not a generated navmesh climbing link. Position, velocity and animation use the existing host snapshots; ordinary actors/campaign AI do not gain this ability.
- Moving doors, lifts and other mechanisms retain their live collision but do not continuously rebake the mesh. A closed dynamic passage can cause recovery and temporary goal rejection; bots do not understand how to activate it.
- Physics still decides whether any requested movement/jump succeeds. Pathfinding is not a replacement for collision.
- Not all authored spawn pairs are connected by a static walking route, particularly on vertical/platform-heavy arenas. No direct-chase-through-walls fallback is used.
- There is no hearing model, advanced cover/EQS system or RVO steering in this version. Player collision still prevents bodies passing through each other.

## Diagnostics and checks

Add `--bot-debug` after `--` to log state/goal changes and enable agent path debug data. Godot's `--debug-navigation` enables navigation visualization in a debug build. `diagnostics()` returns the state, goal key/position, remembered opponent and current path for inspection.

Run focused checks from the project root (replace `godot` with your binary path):

```bash
godot --headless --audio-driver Dummy --path . \
  --script res://tools/check_arena_navigation.gd -- --no-mouse-capture

godot --headless --audio-driver Dummy --path . --fixed-fps 60 \
  --script res://tools/check_arena_bots.gd -- --no-mouse-capture

godot --headless --audio-driver Dummy --path . --fixed-fps 60 \
  --script res://tools/check_arena_bots.gd -- --no-mouse-capture --arenas-only

godot --headless --audio-driver Dummy --path . \
  --script res://tools/check_merge_resolution.gd -- --no-mouse-capture
```

The navigation fixture covers transformed arenas, static wall detours, reversed-winding two-sided floors, disconnected islands, wrong-floor projections, damaging floors, cache reuse/invalidation and leaving a round during an in-flight bake. The AI fixtures cover physical traversal to a pickup behind a wall, useful ammo, acquisition/reaction, ordinary fire, occlusion, memory expiry, stuck recovery/reset and actual close melee pressure with counterattacks and physical spacing. The ENet check covers host-only AI, client replication, character/skill changes, respawn, a full 16-participant round, bot removal and rematch/cache reuse. `--arenas-only` checks baking and grounded spawn connectivity on all 13 arenas; add `--arena=homew_dm` to select one.

### Merge resolution and validation

Commit `79a7c3a` contained five unresolved merge-conflict sections in `scripts/campaign_player.gd`, `scripts/arena/arena_lobby.gd` and `scenes/arena_lobby.tscn`. Initial AI/ENet checks required a temporary copy. These conflicts are now resolved in the actual project: the arena retains the new minimal numeric HUD and chat, underwater filters retain the slot-lookup fix, campaign entry protection keeps its original 64-unit duration, and arena spawn protection uses the new 30-unit (one-second) duration.

After resolution, editor loading, normal frontend startup, the AI/ENet suite and `tools/check_merge_resolution.gd` were checked directly in the actual project. The latter exercises lobby scene initialization, numeric HP/ammo updates, chat binding, spectator/rejoin/disconnect, both protection durations, underwater filter slot shifts and cleanup. Use an isolated `XDG_DATA_HOME` for these checks on Linux to keep any test settings separate from your player profile.

Earlier headless runs emitted Dummy-renderer null-material diagnostics; the weapon-presentation update retains replaced weapon materials briefly and those errors were absent in the focused rechecks. Audio-resource/ObjectDB cleanup warnings can still occur at shutdown, and a full 16-participant round still emits the snapshot-above-MTU warning. Passing AI/path assertions does not imply these remaining diagnostics have been fixed.

The same AI/ENet checks also passed in a bounded windowed GL Compatibility run. That run had no script/path errors or Dummy-renderer/audio-cleanup diagnostics; the existing full-round MTU warning remained.
