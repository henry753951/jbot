import asyncio
import contextlib
from typing import Self

from websockets.asyncio.server import Server, ServerConnection, serve
from websockets.exceptions import ConnectionClosed

from jbot.v1.sync_pb2 import (
    CLOSE_CODE_TOKEN_REJECTED,
    Call,
    Frame,
    Publish,
    Reply,
    Sender,
    Welcome,
)

SESSION_TOKEN = 77


class FakeHub:
    """A scripted stand-in for the hub: answers Hello, TimeSync, Subscribe and Call the way the
    real one does and records every frame clients send, by WebSocket and by datagram."""

    def __init__(self, *, udp: bool = False, clock_offset_ns: int = 0, token: str = "") -> None:
        self.received: list[Frame] = []
        self.datagrams: list[Frame] = []
        self._datagram_arrived = asyncio.Event()
        self._frame_arrived = asyncio.Event()
        self.retained: dict[str, bytes] = {}
        self.refusals: dict[str, str] = {}
        """Command topic -> error the hub replies with; other calls succeed."""
        self.answer_calls = True
        self._udp = udp
        self._token = token
        """Like the real hub's: a Hello without it is refused, unless it is empty."""
        self._clock_offset_ns = clock_offset_ns
        self._server: Server | None = None
        self._datagram_transport: asyncio.DatagramTransport | None = None
        self._connections: set[ServerConnection] = set()
        self.port = 0

    async def __aenter__(self) -> Self:
        await self.start()
        return self

    async def __aexit__(self, *_: object) -> None:
        await self.stop()

    @property
    def url(self) -> str:
        return f"ws://127.0.0.1:{self.port}/sync"

    async def start(self) -> None:
        self._server = await serve(self._serve, "127.0.0.1", self.port, compression=None)
        self.port = self._server.sockets[0].getsockname()[1]
        if self._udp:
            hub = self

            class Receiver(asyncio.DatagramProtocol):
                def datagram_received(self, data: bytes, addr: tuple[str | object, ...]) -> None:
                    hub.datagrams.append(Frame.FromString(data))
                    hub._datagram_arrived.set()

            self._datagram_transport, _ = await asyncio.get_running_loop().create_datagram_endpoint(
                Receiver, local_addr=("127.0.0.1", self.port)
            )

    async def stop(self) -> None:
        """Go away like a restarting hub: close every connection and stop listening."""
        if self._server is not None:
            self._server.close()
            await self._server.wait_closed()
            self._server = None
        if self._datagram_transport is not None:
            self._datagram_transport.close()
            self._datagram_transport = None

    async def push(
        self, topic: str, payload: bytes, seq: int, sender: Sender | None = None
    ) -> None:
        publish = Publish(topic=topic, seq=seq, payload=payload, sender=sender)
        frame = Frame(publish=publish).SerializeToString()
        for connection in list(self._connections):
            with contextlib.suppress(ConnectionClosed):
                await connection.send(frame)

    async def call(self, topic: str, payload: bytes, call_id: int, sender: Sender) -> None:
        """Route a call to the connected clients the way the hub forwards one to the server."""
        call = Call(call_id=call_id, topic=topic, payload=payload, sender=sender)
        for connection in list(self._connections):
            with contextlib.suppress(ConnectionClosed):
                await connection.send(Frame(call=call).SerializeToString())

    async def reply(self, call_id: int) -> Reply:
        """The client's Reply to a call made with `call`, once it arrives."""
        while (
            reply := next(
                (f.reply for f in self.frames("reply") if f.reply.call_id == call_id), None
            )
        ) is None:
            self._frame_arrived.clear()
            await self._frame_arrived.wait()
        return reply

    async def wait_for_datagrams(self, count: int) -> None:
        while len(self.datagrams) < count:
            self._datagram_arrived.clear()
            await self._datagram_arrived.wait()

    def frames(self, body: str) -> list[Frame]:
        return [frame for frame in self.received if frame.WhichOneof("body") == body]

    async def _serve(self, connection: ServerConnection) -> None:
        self._connections.add(connection)
        try:
            async for data in connection:
                assert isinstance(data, bytes)
                frame = Frame.FromString(data)
                self.received.append(frame)
                self._frame_arrived.set()
                if frame.HasField("hello") and frame.hello.token != self._token != "":
                    await connection.close(CLOSE_CODE_TOKEN_REJECTED, "access token rejected")
                    return
                for reply in self._answer(frame):
                    await connection.send(reply.SerializeToString())
        except ConnectionClosed:
            pass
        finally:
            self._connections.discard(connection)

    def _answer(self, frame: Frame) -> list[Frame]:
        match frame.WhichOneof("body"):
            case "hello":
                udp_port = self.port if self._udp else 0
                return [Frame(welcome=Welcome(session_token=SESSION_TOKEN, udp_port=udp_port))]
            case "subscribe":
                return [
                    Frame(publish=Publish(topic=name, seq=1, payload=self.retained[name]))
                    for name in frame.subscribe.topics
                    if name in self.retained
                ]
            case "time_sync":
                reply = Frame()
                reply.time_sync.client_sent_ns = frame.time_sync.client_sent_ns
                reply.time_sync.hub_unix_ns = frame.time_sync.client_sent_ns + self._clock_offset_ns
                return [reply]
            case "call" if self.answer_calls:
                error = self.refusals.get(frame.call.topic)
                reply = Reply(call_id=frame.call.call_id, ok=error is None, error=error or "")
                return [Frame(reply=reply)]
            case _:
                return []
