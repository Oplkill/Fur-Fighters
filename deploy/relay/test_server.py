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

    async def request(self, op, version=20, **fields):
        ws = await connect(self.url, close_timeout=1)
        self.addAsyncCleanup(ws.close)
        if op == "create":
            fields.setdefault("mode", 0)
        elif op == "list":
            fields.setdefault("sample", 1)
        await ws.send(json.dumps(dict(op=op, version=version, directory=3, **fields)))
        return ws, json.loads(await asyncio.wait_for(ws.recv(), 2))

    async def select(self, ws, row):
        """Join by activating a row on the same connection that supplied the list."""
        await ws.send(json.dumps({"op": "join", "row": row}))
        return await self.read_update(ws)

    async def read_update(self, ws):
        """A probe may have completed between the directory snapshot and a selection."""
        while True:
            response = json.loads(await asyncio.wait_for(ws.recv(), 2))
            if response["op"] != "pong":
                return response

    async def refresh(self, ws, sample):
        await ws.send(json.dumps({"op": "list", "sample": sample}))
        return (await self.read_update(ws))["rooms"]

    async def test_live_directory(self):
        """A single socket can track an empty list, host latency, a mode change and departure."""
        browser, empty = await self.request("list")
        self.assertEqual(empty["rooms"], [])
        host, _ = await self.request("create", name="Host", map="final_d2", mode=4)
        rooms = await self.refresh(browser, 2)
        self.assertEqual(rooms[0]["mode"], 4)
        self.assertEqual(json.loads(await asyncio.wait_for(browser.recv(), 2)),
                         {"op": "pong", "row": 0, "sample": 2})
        await host.send(json.dumps({"op": "mode", "mode": 6}))
        # The mode update and directory requests travel over independent sockets.
        for sample in range(3, 8):
            updated = await self.refresh(browser, sample)
            if updated[0]["mode"] == 6:
                break
        self.assertEqual(updated, [dict(rooms[0], mode=6)])
        await host.send(json.dumps({"op": "map", "map": "homew_dm"}))
        for sample in range(8, 13):
            updated = await self.refresh(browser, sample)
            if updated[0]["map"] == "homew_dm":
                break
        self.assertEqual(updated[0]["map"], "homew_dm")
        await host.close()
        self.assertEqual(await self.refresh(browser, 13), [])

    async def test_duplicate_rooms(self):
        """An earlier host leaving must not redirect a stale selection to a namesake."""
        first, _ = await self.request("create", name="Same", map="final_d2")
        second, _ = await self.request("create", name="Same", map="final_d2")
        stale, directory = await self.request("list")
        self.assertEqual(directory["rooms"], [
            {"row": row, "name": "Same", "map": "final_d2", "players": 1, "mode": 0}
            for row in (0, 1)
        ])
        selected, _ = await self.request("list")
        await first.close()
        await self.request("create", name="Same", map="final_d2")
        for ws in [stale, selected]:
            self.assertEqual([r["row"] for r in await self.refresh(ws, 2)], [1, 2])
        self.assertEqual((await self.select(stale, 0))["reason"], "not_found")
        self.assertEqual((await self.select(selected, 1))["id"], 2)
        self.assertEqual(json.loads(await asyncio.wait_for(second.recv(), 2)), {"op": "add", "id": 2})

    async def test_room_lifecycle(self):
        """Check public discovery, sender IDs, match locks and cleanup."""
        host, response = await self.request("create", name="Host", map="final_d2")
        self.assertEqual(response, {"op": "welcome", "id": 1, "map_updates": True})
        _, incompatible = await self.request("list", version=16)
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
        self.assertEqual(directory["rooms"], [{"row": 0, "name": "Host", "map": "final_d2", "players": 2, "mode": 0}])
        await host.close()
        await asyncio.wait_for(guest.wait_closed(), 2)
        self.assertFalse(server.rooms)


if __name__ == "__main__":
    unittest.main()
