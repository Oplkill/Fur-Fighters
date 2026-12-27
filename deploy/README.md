# Browser and desktop multiplayer

The Web build runs Godot on each player's machine. A player creates a room and
runs the authoritative match, including bots. Both the host and guests make
outbound WebSocket connections to the same relay. The relay forwards packets
and maintains a directory of rooms. Players do not need to open inbound ports.

## Playing together

1. Open **Multiplayer arenas**. The browser selects **Internet** automatically.
   On desktop, select **Internet** and enter the site's WebSocket endpoint, for
   example `wss://play.example.org/relay`.
2. Choose the arena, mode and rules, then select **Host**. All rooms are public.
3. Open **Find rooms**. Double-click a room or select it and press **Enter**
   or **Join**. The list updates automatically every three seconds, even when
   empty. Choose **Ready** after joining. The host starts the round.
4. Click the game view to capture the pointer in the browser. Keep the hosting
   tab in the foreground. Background tabs can be throttled, slowing the match.
   Closing the host ends the room for everyone.

Deploy the Web client, desktop clients and relay together. Directory version 3
uses the same WebSocket to list and join rooms. Selection follows the host across
updates even if two rooms have identical names. If the connection drops, the
list reconnects automatically and clears the previous selection.

The directory shows the host, arena, current game mode, connected players and
ping. The client times the trip from its list request through the relay to the
host's WebSocket and back. The relay returns each measurement separately after
that host answers. A dash indicates a pending or unavailable measurement.
The in-game ping also includes the host's game loop, so it can differ.

Internet rooms use arena protocol 20 and support up to 16 participants. Update/restart the relay to advertise in-lobby map changes in the public directory. The welcome capability flag prevents new clients sending unsupported map-control messages to older relays; gameplay map changes still synchronize within those rooms, but their public map label stays stale until the relay is upgraded.
Hosts can toggle **Allow joining a match in progress** in setup or the pause
menu. The directory hides full rooms, the victory phase and running matches
where the host has disabled joining. Desktop **Direct IP** still
uses ENet over UDP. To include browser players, create an Internet room on the
same relay. An existing Direct IP session cannot be joined via its IP from Web.

## Build

Use Godot 4.8 with matching export templates and the complete local resource
archive unpacked into the project. From the repository root on Linux, run

```bash
engine='/home/oplkill/.steam/debian-installation/steamapps/common/Godot Engine'
./tools/build_port.sh "$engine/godot.x11.opt.tools.64" \
  "$engine/editor_data/export_templates/4.8.stable" all
```

Use `web` instead of `all` for the site only. Alternatively export the **Web**
preset in Godot to `build/web/index.html`. Keep all companion files together.
The single-threaded build targets WebGL 2. The initial download includes the
campaign and arena assets. Allow approximately 585 MiB before HTTP compression.
A static web host alone can serve the client. Internet rooms also need the relay.

## Local preview

Use Python 3.10 or newer. Run the following from the project root. A virtual
environment outside the project keeps dependencies out of Godot's import scan.

```bash
python3 -m venv "$HOME/.venvs/ffge-relay"
source "$HOME/.venvs/ffge-relay/bin/activate"
python3 -m pip install -r deploy/relay/requirements.txt
./tools/serve_web.sh
```

If Python already has the required `websockets` package, just run the last
command. Open [the local game](http://127.0.0.1:9080/). A desktop client on
this machine uses `ws://127.0.0.1:9081/relay`. Both ports bind to loopback.
Stop both processes with Ctrl+C. Opening the HTML directly from disk won't work.

## HTTPS deployment with Docker Compose

The ready-to-transfer `build/fur-fighters-web.tar.gz` archive includes the
site and relay. Extract it on the server with `tar -xzf fur-fighters-web.tar.gz`.
To recreate it after a new Web export, run this in the project root.

```bash
tar -czf build/fur-fighters-web.tar.gz build/web/index.* \
  deploy/{README.md,compose.yaml,Caddyfile} \
  deploy/relay/{Dockerfile,requirements.txt,server.py}
```

Point a DNS hostname at the server and make ports 80 and 443 available to
Caddy. If transferring files manually, preserve these paths.

- `build/web/` with the exported client
- `deploy/compose.yaml` and `deploy/Caddyfile`
- `deploy/relay/` with its Dockerfile, Python source and requirements

Run from the directory containing `deploy/`. Substitute your actual public
hostname without a URL scheme or trailing slash.

```bash
export GAME_DOMAIN=play.example.org
docker compose -f deploy/compose.yaml config --quiet
docker compose -f deploy/compose.yaml up -d --build
docker compose -f deploy/compose.yaml logs --tail=50
```

Open `https://play.example.org/` in a WebGL 2 browser. Desktop players use
`wss://play.example.org/relay`. Caddy serves only the Web export and forwards
`/relay` to the private relay container. Its data volume persists certificates.
For an existing HTTPS server, serve the files at the domain root, serve
`.wasm` as `application/wasm`, proxy WebSocket upgrades on `/relay`, and run
`python3 deploy/relay/server.py --origin https://play.example.org` on the
same machine. Keep port 9081 private.

One relay process owns all rooms in memory. Restarting it disconnects matches.
The relay checks browser origins and accepts native clients without an Origin
header. The operator can read relayed traffic. Anyone with access to the service
can create rooms or join any available room. Anyone who can load the site can
download the game package. Restrict access to the site and relay together if
distribution is limited.
