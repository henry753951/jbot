import asyncio
import logging
from collections import deque

from starlette import status
from starlette.routing import WebSocketRoute
from starlette.websockets import WebSocket, WebSocketDisconnect

from jbot_hub.sync import Hub, ProtocolError, Session

log = logging.getLogger(__name__)

# Frames a client may fall behind by before it is disconnected; a stalled
# client must not grow the hub's memory without bound.
OUTBOX_LIMIT = 1024


def sync_route(hub: Hub, path: str) -> WebSocketRoute:
    """The sync endpoint: one binary `jbot.v1.Frame` per WebSocket message."""

    async def endpoint(websocket: WebSocket) -> None:
        await websocket.accept()
        outbox = _Outbox(websocket)
        session = hub.connect(outbox.send, outbox.close)
        forwarding = asyncio.create_task(outbox.forward())
        try:
            await _receive(websocket, session)
        except ProtocolError as error:
            log.warning("closing sync connection: %s", error)
            outbox.close(status.WS_1008_POLICY_VIOLATION, str(error))
        finally:
            session.close()
            outbox.close()
            await forwarding

    return WebSocketRoute(path, endpoint)


async def _receive(websocket: WebSocket, session: Session) -> None:
    while True:
        message = await websocket.receive()
        if message["type"] == "websocket.disconnect":
            return
        data: bytes | None = message.get("bytes")
        if data is None:
            raise ProtocolError("frames must be sent as binary messages")
        await session.receive(data)


class _Outbox:
    """Frames on their way to one client.

    Ordered frames queue up to OUTBOX_LIMIT. A stream topic holds at most one unsent frame, its
    newest, in the queue position of the oldest one it replaced: camera frames and poses for a
    slow client are skipped instead of piling up as latency and memory.
    """

    def __init__(self, websocket: WebSocket) -> None:
        self._websocket = websocket
        self._order: deque[bytes | str] = deque()
        """Ordered frames, and stream topic names standing in for their entry in `_latest`."""
        self._latest: dict[str, bytes] = {}
        self._ordered = 0
        self._wakeup = asyncio.Event()
        self._closed = False
        self._close_code: int | None = None
        self._close_reason = ""

    def send(self, frame: bytes, stream: str | None) -> None:
        if self._closed:
            return
        if stream is None:
            if self._ordered >= OUTBOX_LIMIT:
                self.close(status.WS_1008_POLICY_VIOLATION, "client is not reading its frames")
                return
            self._order.append(frame)
            self._ordered += 1
        else:
            if stream not in self._latest:
                self._order.append(stream)
            self._latest[stream] = frame
        self._wakeup.set()

    def close(self, code: int | None = None, reason: str = "") -> None:
        """Stop forwarding after the queued frames; with a code, also close the socket."""
        if self._closed:
            return
        self._closed = True
        self._close_code = code
        self._close_reason = reason
        self._wakeup.set()

    async def forward(self) -> None:
        try:
            while self._order or not self._closed:
                if not self._order:
                    self._wakeup.clear()
                    await self._wakeup.wait()
                    continue
                entry = self._order.popleft()
                if isinstance(entry, str):
                    frame = self._latest.pop(entry)
                else:
                    frame = entry
                    self._ordered -= 1
                await self._websocket.send_bytes(frame)
        except WebSocketDisconnect:
            return
        if self._close_code is not None:
            # A close frame carries at most 123 bytes of reason.
            reason = self._close_reason.encode()[:123].decode(errors="ignore")
            await self._websocket.close(code=self._close_code, reason=reason)
