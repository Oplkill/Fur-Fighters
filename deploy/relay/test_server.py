"""Focused relay integration check. Uses a temporary loopback port and no game assets."""

import asyncio
import json
import unittest

from websockets.legacy.client import connect
from websockets.legacy.server import serve

import server


class RoomTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        listener = await serve(server.handle, "127.0.0.1", 0, compression=None)
        self.addAsyncCleanup(listener.wait_closed)
        self.addCleanup(listener.close)
        self.url = f"ws://127.0.0.1:{listener.sockets[0].getsockname()[1]}/relay"

    async def request(self, op, version=16, **fields):
        ws = await connect(self.url, close_timeout=1)
        self.addAsyncCleanup(ws.close)
        await ws.send(json.dumps(dict(op=op, version=version, directory=2, **fields)))
        return ws, json.loads(await asyncio.wait_for(ws.recv(), 2))

    async def select(self, ws, row):
        """Join by activating a row on the same connection that supplied the list."""
        await ws.send(json.dumps({"op": "join", "row": row}))
        return json.loads(await asyncio.wait_for(ws.recv(), 2))

    async def test_duplicate_rooms(self):
        """An earlier host leaving must not redirect a stale selection to a namesake."""
        first, _ = await self.request("create", name="Same", map="final_d2")
        second, _ = await self.request("create", name="Same", map="final_d2")
        stale, directory = await self.request("list")
        self.assertEqual(directory["rooms"], [{"name": "Same", "map": "final_d2", "players": 1}] * 2)
        selected, _ = await self.request("list")
        await first.close()
        await self.request("create", name="Same", map="final_d2")
        self.assertEqual((await self.select(stale, 0))["reason"], "not_found")
        self.assertEqual((await self.select(selected, 1))["id"], 2)
        self.assertEqual(json.loads(await asyncio.wait_for(second.recv(), 2)), {"op": "add", "id": 2})

    async def test_room_lifecycle(self):
        """Check public discovery, sender IDs, match locks and cleanup."""
        host, response = await self.request("create", name="Host", map="final_d2")
        self.assertEqual(response, {"op": "welcome", "id": 1})
        _, incompatible = await self.request("list", version=15)
        self.assertEqual(incompatible["rooms"], [])
        pending, _ = await self.request("list")
        guest, directory = await self.request("list")
        self.assertEqual(directory["rooms"][0]["name"], "Host")
        welcome = await self.select(guest, 0)
        self.assertEqual(welcome["id"], 2)
        self.assertEqual(json.loads(await asyncio.wait_for(host.recv(), 2)), {"op": "add", "id": 2})
        await guest.send(server.HEADER.pack(1, 1, 2) + b"input")
        self.assertEqual(await asyncio.wait_for(host.recv(), 2), server.HEADER.pack(2, 1, 2) + b"input")
        await host.send(json.dumps({"op": "locked", "value": True}))
        # Ordered delivery of the next snapshot confirms the lock has been processed.
        await host.send(server.HEADER.pack(0, 2, 0) + b"snapshot")
        self.assertEqual(await asyncio.wait_for(guest.recv(), 2), server.HEADER.pack(1, 2, 0) + b"snapshot")
        locked = await self.select(pending, 0)
        self.assertEqual(locked["reason"], "full")
        _, directory = await self.request("list")
        self.assertEqual(directory["rooms"], [])
        await host.send(json.dumps({"op": "locked", "value": False}))
        await host.send(server.HEADER.pack(2, 0, 2) + b"results")
        await asyncio.wait_for(guest.recv(), 2)
        _, directory = await self.request("list")
        self.assertEqual(directory["rooms"], [{"name": "Host", "map": "final_d2", "players": 2}])
        await host.close()
        await asyncio.wait_for(guest.wait_closed(), 2)
        self.assertFalse(server.rooms)


if __name__ == "__main__":
    unittest.main()
