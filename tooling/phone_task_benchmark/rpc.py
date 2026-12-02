"""Bidirectional JSON-line transport for the JVM/Dart phone benchmark peers."""

from __future__ import annotations

import asyncio
import json
from collections.abc import Awaitable, Callable, Sequence
from typing import Any


class RemoteError(RuntimeError):
    """A peer completed a request with an explicit error."""


class JsonPeer:
    """Keep reading callbacks while an earlier request awaits its result.

    This is necessary for native operatorStart -> Dart operatorStep -> native
    result nesting. Transport messages do not advance the device clock or count
    model requests. Each language keeps its production bridge and owns those
    boundaries separately.
    """

    def __init__(self, process, handler: Callable[[str, Any], Awaitable[Any]]):
        self.process = process
        self.handler = handler
        self._next_id = 0
        self._pending: dict[int, asyncio.Future] = {}
        self._handlers: set[asyncio.Task] = set()
        self._write_lock = asyncio.Lock()
        self._failure: BaseException | None = None
        self._reader = asyncio.create_task(self._read())

    @classmethod
    async def start(cls, command: Sequence[str], handler, *, cwd=None, stderr=None):
        process = await asyncio.create_subprocess_exec(
            *command, cwd=cwd, stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE, stderr=stderr,
        )
        return cls(process, handler)

    async def request(self, method: str, arguments: Any = None) -> Any:
        if self._failure is not None:
            raise self._failure
        self._next_id += 1
        request_id = self._next_id
        future = asyncio.get_running_loop().create_future()
        self._pending[request_id] = future
        try:
            await self._send({"id": request_id, "method": method, "arguments": arguments})
        except Exception:
            self._pending.pop(request_id, None)
            future.cancel()
            raise
        # Cancellation leaves the future in the map until its late reply arrives.
        # That reply is consumed without affecting another outstanding request.
        return await future

    async def _send(self, frame):
        data = (json.dumps(frame, ensure_ascii=True, separators=(",", ":")) + "\n").encode()
        async with self._write_lock:
            self.process.stdin.write(data)
            await self.process.stdin.drain()

    def _fail(self, error: BaseException):
        if self._failure is None:
            self._failure = error
        for future in self._pending.values():
            if not future.done():
                future.set_exception(self._failure)
        self._pending.clear()

    def _handler_done(self, task):
        self._handlers.discard(task)
        if not task.cancelled() and task.exception() is not None:
            self._fail(task.exception())

    async def _answer(self, frame):
        try:
            value = await self.handler(frame["method"], frame["arguments"])
            reply = {"id": frame["id"], "result": value}
        except Exception as error:
            reply = {"id": frame["id"], "error": str(error)}
        await self._send(reply)

    async def _read(self):
        try:
            async for line in self.process.stdout:
                frame = json.loads(line)
                if "method" in frame:
                    task = asyncio.create_task(self._answer(frame))
                    self._handlers.add(task)
                    task.add_done_callback(self._handler_done)
                else:
                    future = self._pending.pop(frame["id"])
                    if future.done():
                        continue
                    if "error" in frame:
                        future.set_exception(RemoteError(frame["error"]))
                    else:
                        future.set_result(frame["result"])
            self._fail(EOFError("Benchmark peer closed its response stream"))
        except asyncio.CancelledError:
            raise
        except Exception as error:
            self._fail(error)

    async def close(self):
        self._fail(EOFError("Benchmark peer was closed"))
        self.process.stdin.close()
        try:
            await self.process.stdin.wait_closed()
        except (BrokenPipeError, ConnectionResetError):
            pass
        try:
            await asyncio.wait_for(self.process.wait(), 5)
        except TimeoutError:
            self.process.kill()
            await self.process.wait()
        tasks = [self._reader, *self._handlers]
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)
