"""Exercise real subprocess I/O; these tests do not execute a phone task."""

import asyncio
import sys
import unittest

from rpc import JsonPeer, RemoteError


PEER = r'''
import json, sys
outer = None
def send(value):
    print(json.dumps(value), flush=True)
for line in sys.stdin:
    value = json.loads(line)
    if "method" not in value:
        send({"id": outer, "result": value["result"]})
    elif value["method"] == "outer":
        outer = value["id"]
        send({"id": "native-callback", "method": "callback", "arguments": value["arguments"]})
    elif value["method"] == "fail":
        send({"id": value["id"], "error": "fixture failure"})
    elif value["method"] == "drop":
        sys.exit(7)
    else:
        send({"id": value["id"], "result": value["arguments"]})
'''


class JsonPeerTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        async def callback(method, arguments):
            self.assertEqual("callback", method)
            # The peer must read this nested request before the original outer
            # request can finish. A sequential read/callback loop deadlocks here.
            return await self.peer.request("child", arguments)

        self.peer = await JsonPeer.start([sys.executable, "-u", "-c", PEER], callback)

    async def asyncTearDown(self):
        await self.peer.close()

    async def test_nested_callback_preserves_text_and_null(self):
        value = {"text": "屏幕😀\n第二行", "unknown": None, "zero": 0}
        actual = await asyncio.wait_for(self.peer.request("outer", value), 2)
        self.assertEqual(value, actual)

    async def test_remote_error_does_not_consume_the_next_reply(self):
        with self.assertRaisesRegex(RemoteError, "fixture failure"):
            await asyncio.wait_for(self.peer.request("fail"), 2)
        self.assertEqual(9, await asyncio.wait_for(self.peer.request("echo", 9), 2))

    async def test_process_exit_rejects_the_pending_request(self):
        with self.assertRaises(EOFError):
            await asyncio.wait_for(self.peer.request("drop"), 2)
        self.assertEqual(7, await self.peer.process.wait())


if __name__ == "__main__":
    unittest.main()
