#!/usr/bin/env python3
"""Small WebSocket room switch for Godot. Only the player hosting owns the simulation."""

import argparse
import asyncio
import json
import struct
from dataclasses import dataclass, field

from websockets.exceptions import ConnectionClosed
from websockets.legacy.server import serve

MAX_PEERS = 16
MAX_ROOMS = 256
HEADER = struct.Struct("<iBB")  # destination on submission, authenticated sender on delivery
DIRECTORY_VERSION = 3
MODE_COUNT = 7  # MatchRules.Mode in scripts/arena/match_rules.gd
PROBE_TIMEOUT = 2.0


@dataclass(eq=False)
class Room:
    """Room identity is independent of the host name, arena and current roster."""
    name: str
    arena: str
    version: int
    mode: int
    peers: dict = field(default_factory=dict)
    next_id: int = 2
    locked: bool = False

    def available(self):
        return not self.locked and len(self.peers) < MAX_PEERS


rooms = []


def command(frame):
    """Only JSON control messages are interpreted here. Game packets remain opaque."""
    if not isinstance(frame, str) or len(frame) > 1024:
        raise ValueError
    data = json.loads(frame)
    if not isinstance(data, dict):
        raise ValueError
    return data


async def wait_for_reader(ws):
    """Native WebSocketPeer discards unread frames on close. Let the reader close first."""
    try:
        await asyncio.wait_for(ws.wait_closed(), 5)
    except asyncio.TimeoutError:
        pass


async def reject(ws, reason):
    await ws.send(json.dumps({"op": "error", "reason": reason}))
    await wait_for_reader(ws)
    await ws.close(1008, reason)


def match_mode(data):
    """Use enum values only. Each client translates the name in its own locale."""
    mode = data.get("mode")
    if type(mode) is not int or not 0 <= mode < MODE_COUNT:
        raise ValueError
    return mode


async def forward(room, source, frame):
    """Guests may only address the host. Only the host can broadcast or kick."""
    if isinstance(frame, str):
        request = command(frame)
        if source != 1:
            raise ValueError
        if request.get("op") == "locked":
            room.locked = bool(request.get("value"))
        elif request.get("op") == "mode":
            room.mode = match_mode(request)
        elif request.get("op") == "map":
            arena = request.get("map")
            if not isinstance(arena, str) or not arena.isascii() or not arena.isidentifier() or len(arena) > 32:
                raise ValueError
            room.arena = arena
        elif request.get("op") == "kick":
            peer = request.get("id")
            if type(peer) is int and peer > 1 and peer in room.peers:
                await room.peers[peer].close(1008, "removed")
        else:
            raise ValueError
        return
    if len(frame) <= HEADER.size:
        raise ValueError
    target, channel, mode = HEADER.unpack_from(frame)
    if channel > 2 or mode > 3 or (source != 1 and target != 1):
        raise ValueError
    # Mode 3 measures the round trip to the host. It must never be broadcast.
    if mode == 3 and (target <= 0 or len(frame) != HEADER.size + 8):
        raise ValueError
    data = HEADER.pack(source, channel, mode) + frame[HEADER.size:]
    for peer_id, dest in list(room.peers.items()):
        if peer_id == source or (target > 0 and target != peer_id) or peer_id == -target:
            continue
        # Never let one slow browser accumulate an unbounded queue of old poses.
        pending = dest.transport.get_write_buffer_size()
        if pending > 65536 and mode != 2:
            continue
        if pending > 524288:
            await dest.close(1013, "slow")
            continue
        try:
            await dest.send(data)
        except ConnectionClosed:
            pass


async def probe_host(ws, host, row, sample):
    """Return a sample to its requester only after the host answers a WebSocket ping."""
    try:
        pong = await host.ping()
        await asyncio.wait_for(pong, PROBE_TIMEOUT)
        await ws.send(json.dumps({"op": "pong", "row": row, "sample": sample}))
    except (ConnectionClosed, asyncio.TimeoutError):
        # Keep the room visible even if its host is temporarily unresponsive.
        pass


async def select_room(ws, version, request):
    """Keep stable rows local to this browser. Never reuse a departed room's row."""
    rows = {}
    next_row = 0
    next_probe = 0.0
    loop = asyncio.get_running_loop()
    while request.get("op") == "list":
        sample = request.get("sample")
        if type(sample) is not int or not 0 < sample < 2**53:
            raise ValueError
        active = {room for room in rooms if room.version == version and room.available()}
        rows = {room: row for room, row in rows.items() if room in active}
        for room in rooms:
            if room in active and room not in rows:
                rows[room] = next_row
                next_row += 1
        entries = [{"row": row, "name": room.name, "map": room.arena, "mode": room.mode,
                    "players": len(room.peers)} for room, row in rows.items()]
        await ws.send(json.dumps({"op": "rooms", "rooms": entries}))
        probes = []
        if rows and loop.time() >= next_probe:
            next_probe = loop.time() + PROBE_TIMEOUT
            probes = [asyncio.create_task(probe_host(ws, room.peers[1], row, sample))
                      for room, row in rows.items() if 1 in room.peers]
        try:
            # A slow host must never delay a join or block the rest of the directory.
            request = command(await asyncio.wait_for(ws.recv(), 30))
        finally:
            for task in probes:
                task.cancel()
            await asyncio.gather(*probes, return_exceptions=True)

    row = request.get("row")
    if request.get("op") != "join" or type(row) is not int:
        raise ValueError
    room = next((room for room, index in rows.items() if index == row), None)
    if room not in rooms:
        return await reject(ws, "not_found")
    if not room.available():
        return await reject(ws, "full")
    return room


async def session(ws):
    """Allocate sequential IDs inside one room. ID 1 is always Godot's authority."""
    if ws.path != "/relay":
        return await reject(ws, "path")
    data = command(await asyncio.wait_for(ws.recv(), 10))
    op, version = data.get("op"), data.get("version")
    if type(version) is not int or not 0 < version < 65536:
        raise ValueError
    if data.get("directory") != DIRECTORY_VERSION:
        return await reject(ws, "version")
    if op == "create":
        if len(rooms) >= MAX_ROOMS:
            return await reject(ws, "full")
        name = " ".join(str(data.get("name", "")).split())[:24]
        arena = str(data.get("map", ""))
        if not arena.isascii() or not arena.isidentifier() or len(arena) > 32:
            raise ValueError
        room = Room(name, arena, version, match_mode(data))
        rooms.append(room)
        peer = 1
    elif op == "list":
        room = await select_room(ws, version, data)
        if room is None:
            return
        peer = room.next_id
        room.next_id += 1
    else:
        raise ValueError
    room.peers[peer] = ws
    try:
        if peer != 1:
            await room.peers[1].send(json.dumps({"op": "add", "id": peer}))
        welcome = {"op": "welcome", "id": peer}
        if peer == 1:
            welcome["map_updates"] = True
        await ws.send(json.dumps(welcome))
        async for frame in ws:
            await forward(room, peer, frame)
    finally:
        room.peers.pop(peer, None)
        if peer == 1:
            rooms.remove(room)
            await asyncio.gather(*(client.close(1001, "host left") for client in room.peers.values()))
        elif 1 in room.peers:
            await room.peers[1].send(json.dumps({"op": "remove", "id": peer}))


async def handle(ws):
    try:
        await session(ws)
    except ConnectionClosed:
        pass
    except (asyncio.TimeoutError, ValueError, RecursionError):
        await ws.close(1008, "invalid request")


async def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bind", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=9081)
    parser.add_argument("--origin", action="append", help="Allowed browser origin, repeatable")
    args = parser.parse_args()
    origins = [None, *args.origin] if args.origin else None
    async with serve(handle, args.bind, args.port, origins=origins, compression=None,
                     max_size=262144, max_queue=16, close_timeout=2, ping_interval=15):
        print(f"Relay listening on {args.bind}:{args.port}/relay", flush=True)
        await asyncio.Future()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
