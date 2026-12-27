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
        await ws.send(json.dumps(dict(op=op, version=version, **fields)))
        return ws, json.loads(await asyncio.wait_for(ws.recv(), 2))

    async def test_room_lifecycle(self):
        """Check discovery, passwords, authenticated sender IDs, match locks and cleanup."""
        host, public = await self.request("create", name="Host", map="final_d2")
        code = public["code"]
        private_host, private = await self.request(
            "create", name="Private", map="final_d2", password="ключ"
        )
        _, directory = await self.request("list")
        self.assertEqual([item["code"] for item in directory["rooms"]], [code])
        _, denied = await self.request("join", code=private["code"], password="wrong")
        self.assertEqual(denied["reason"], "denied")
        _, joined = await self.request("join", code=private["code"], password="ключ")
        self.assertEqual(joined["id"], 2)
        await private_host.close()
        _, incompatible = await self.request("join", version=15, code=code)
        self.assertEqual(incompatible["reason"], "version")

        guest, welcome = await self.request("join", code=code)
        self.assertEqual(welcome["id"], 2)
        self.assertEqual(json.loads(await asyncio.wait_for(host.recv(), 2)), {"op": "add", "id": 2})
        await guest.send(server.HEADER.pack(1, 1, 2) + b"input")
        self.assertEqual(await asyncio.wait_for(host.recv(), 2), server.HEADER.pack(2, 1, 2) + b"input")
        await host.send(json.dumps({"op": "locked", "value": True}))
        # Ordered delivery of the next snapshot confirms the lock has been processed.
        await host.send(server.HEADER.pack(0, 2, 0) + b"snapshot")
        self.assertEqual(await asyncio.wait_for(guest.recv(), 2), server.HEADER.pack(1, 2, 0) + b"snapshot")
        _, locked = await self.request("join", code=code)
        self.assertEqual(locked["reason"], "full")
        await host.close()
        await asyncio.wait_for(guest.wait_closed(), 2)
        self.assertNotIn(code, server.rooms)


if __name__ == "__main__":
    unittest.main()
