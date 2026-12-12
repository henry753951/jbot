import asyncio
import contextlib
import itertools
import logging
import weakref
from collections import deque
from collections.abc import Awaitable, Callable, Coroutine
from dataclasses import dataclass, field
from types import TracebackType
from typing import Final, Self
from urllib.parse import urlsplit

from google.protobuf.message import DecodeError, Message
from websockets.asyncio.client import ClientConnection, connect
from websockets.exceptions import ConnectionClosed, InvalidHandshake

from jbot import topics
from jbot.topics import Kind, Owner, Topic
from jbot.v1.sync_pb2 import (
    CLOSE_CODE_SERVE_CONFLICT,
    CLOSE_CODE_TOKEN_REJECTED,
    ROLE_DASHBOARD,
    ROLE_PHONE,
    ROLE_ROBOT,
    ROLE_SERVICE,
    AttachDatagram,
    Call,
    Frame,
    Hello,
    Publish,
    Reply,
    Role,
    Sender,
    Serve,
    Subscribe,
)
from jbot_client.clock import HubClock

log = logging.getLogger(__name__)

MAX_DATAGRAM_BYTES: Final = 1200
"""Largest serialized Frame sent as one UDP datagram; larger stream frames take the WebSocket.

Below every common path MTU (1500 bytes on Ethernet and Wi-Fi, less through VPNs and
tunnels) after IP and UDP headers, so a datagram is never fragmented: losing one fragment
loses the whole datagram, which turns a large frame on Wi-Fi into a likely drop.
"""

_RECONNECT_MIN_S: Final = 0.25
_RECONNECT_MAX_S: Final = 5.0
_HANDSHAKE_TIMEOUT_S: Final = 5.0
# The hub forgets a datagram address after 5 s without an AttachDatagram.
_ATTACH_PERIOD_S: Final = 1.0
_TIME_SYNCS_PER_ATTACH: Final = 5
# The hub's WebSocket server (uvicorn) refuses larger messages too.
_MAX_MESSAGE_BYTES: Final = 16 * 2**20
_REFUSALS: Final = (CLOSE_CODE_TOKEN_REJECTED, CLOSE_CODE_SERVE_CONFLICT)
_OWNERS: Final = {
    ROLE_ROBOT: Owner.ROBOT,
    ROLE_PHONE: Owner.PHONE,
    ROLE_DASHBOARD: Owner.DASHBOARD,
    ROLE_SERVICE: Owner.SERVICE,
}

type CommandHandler[M: Message] = Callable[[M, Sender], Awaitable[None]]
"""Answers one call: the request and who made it. Raise CallError to refuse it."""


class CallError(Exception):
    """The owner of a command topic refused a call; the message is its reason.

    A command handler raises it to refuse a call with that reason.
    """


class HubDisconnectedError(ConnectionError):
    """The connection to the hub ended before the operation completed."""


class HubRefusedError(Exception):
    """The hub closed the connection for good: it rejected the access token, or another client
    already serves this one's command topics. Reconnecting would get the same answer.

    `code` is the `jbot.v1.CloseCode`, `reason` the hub's words.
    """

    def __init__(self, url: str, code: int, reason: str) -> None:
        hint = "; pass --token or set JBOT_HUB_TOKEN" if code == CLOSE_CODE_TOKEN_REJECTED else ""
        super().__init__(f"the hub at {url} refused this client: {reason}{hint}")
        self.code = code
        self.reason = reason


class HubProtocolError(Exception):
    """The hub sent something this client cannot make sense of; it is likely a different version."""


@dataclass(frozen=True)
class Delivery[M: Message]:
    """A message and who published it, as the hub vouches for it.

    `sender` is empty for values the hub published itself or restored from disk.
    """

    message: M
    sender: Sender


class HubClient:
    """A typed client of the sync hub that keeps itself connected.

    Use it as `async with HubClient(url, role, name) as hub:`. It connects in the background,
    reconnects with backoff when the hub or network goes away, and renews subscriptions on
    every connection. When the hub offers UDP, small stream frames travel by datagram.

    Delivery follows the topic kind. Streams are lossy: a sample published while disconnected
    is dropped, and a subscriber only ever holds the newest unread one. State publishes and
    command calls wait for a connection and arrive in order.

    An unexpected failure of the background connection, or the hub refusing this client
    (HubRefusedError), cancels the task that entered the context; leaving the context then
    raises it. `token` is the hub's access token, presented in every Hello.
    """

    def __init__(
        self, url: str, role: Role, name: str, *, token: str = "", udp: bool = True
    ) -> None:
        if urlsplit(url).scheme not in ("ws", "wss"):
            raise ValueError(f"hub URL must be ws:// or wss://, not {url!r}")
        self._url = url
        self._role = role
        self._name = name
        self._token = token
        self._identity = Sender(role=role, name=name)
        self._udp = udp
        self.clock = HubClock()
        """The hub time base; stamp `captured_at_unix_ns` and similar fields with `now_ns()`."""
        self._connection: _Connection | None = None
        self._connected = asyncio.Event()
        self._disconnected = asyncio.Event()
        self._disconnected.set()
        self._subscribed: set[str] = set()
        # Weak, so a subscription nobody holds any more stops receiving.
        self._inboxes: dict[str, weakref.WeakSet[_Inbox]] = {}
        self._retained: dict[str, Publish] = {}
        self._handlers: dict[
            str, Callable[[Call, ClientConnection], Coroutine[None, None, None]]
        ] = {}
        self._handling: set[asyncio.Task[None]] = set()
        self._last_seq: dict[str, int] = {}
        self._publish_seq = itertools.count(1)
        self._call_ids = itertools.count(1)
        self._calls: dict[int, asyncio.Future[Reply]] = {}
        self._round_trips: deque[asyncio.Future[None] | None] = deque()
        self._supervisor: asyncio.Task[None] | None = None

    async def __aenter__(self) -> Self:
        owner = asyncio.current_task()
        supervisor = asyncio.create_task(self._run(), name=f"hub client {self._name}")

        def cancel_owner(task: asyncio.Task[None]) -> None:
            if owner is not None and not task.cancelled() and task.exception() is not None:
                owner.cancel()

        supervisor.add_done_callback(cancel_owner)
        self._supervisor = supervisor
        return self

    async def __aexit__(
        self,
        exc_type: type[BaseException] | None,
        exc: BaseException | None,
        traceback: TracebackType | None,
    ) -> None:
        supervisor = self._supervisor
        if supervisor is None:
            return
        self._supervisor = None
        supervisor.cancel()
        await asyncio.wait([supervisor])
        if not supervisor.cancelled() and (error := supervisor.exception()) is not None:
            raise error

    @property
    def connected(self) -> bool:
        return self._connection is not None

    @property
    def datagrams(self) -> bool:
        """Whether the current connection carries small stream frames over UDP."""
        return self._connection is not None and self._connection.datagrams is not None

    async def wait_connected(self) -> None:
        await self._connected.wait()

    async def wait_disconnected(self) -> None:
        """Return once there is no connection to the hub; at once while there is none."""
        await self._disconnected.wait()

    async def publish[M: Message](self, topic: Topic[M], message: M) -> None:
        """Publish `message` on `topic` as this client's role; the hub refuses other owners.

        A stream sample goes out once, by datagram when attached and it fits in
        MAX_DATAGRAM_BYTES, else over the WebSocket, and is dropped while disconnected. A state
        value waits for a connection; once sent it is also this client's retained value and
        reaches its own subscribers, because the hub echoes nothing back to the publisher.
        """
        if topic.kind is Kind.COMMAND:
            raise ValueError(f"{topic.name} is a command topic; call it instead")
        publish = Publish(
            topic=topic.name,
            seq=next(self._publish_seq),
            sent_at_unix_ns=self.clock.now_ns(),
            payload=message.SerializeToString(),
        )
        frame = Frame(publish=publish).SerializeToString()
        if topic.kind is Kind.STATE:
            await self._send_reliably(frame)
            publish.sender.CopyFrom(self._identity)
            self._accept_state(publish)
            return
        connection = self._connection
        if connection is None:
            return
        if connection.datagrams is not None and len(frame) <= MAX_DATAGRAM_BYTES:
            connection.datagrams.sendto(frame)
            return
        try:
            await connection.websocket.send(frame)
        except ConnectionClosed:
            log.debug("dropped a %s sample: the connection closed", topic.name)

    def subscribe[M: Message](self, topic: Topic[M]) -> "Subscription[M]":
        """Messages on `topic` from now on, across reconnects: `async for m in hub.subscribe(T)`.

        A stream subscription holds only the newest unread sample, so a slow consumer skips
        samples instead of falling behind. A state subscription yields every value in order,
        starting with the hub's retained one.
        """
        return self._open_subscription(
            topic, lambda publish: topic.message.FromString(publish.payload)
        )

    def deliveries[M: Message](self, topic: Topic[M]) -> "Subscription[Delivery[M]]":
        """Like `subscribe`, with the sender of each message."""
        return self._open_subscription(
            topic,
            lambda publish: Delivery(topic.message.FromString(publish.payload), publish.sender),
        )

    async def serve[M: Message](self, topic: Topic[M], handler: CommandHandler[M]) -> None:
        """Answer calls on a command topic this client's role owns, across reconnects.

        Each call runs `handler` in its own task; the caller gets ok, the CallError message,
        or, for any other exception, an internal error (logged here).
        """
        if topic.kind is not Kind.COMMAND:
            raise ValueError(f"{topic.name} is a {topic.kind.value} topic, not a command")
        if topic.owner is not _OWNERS.get(self._role):
            raise ValueError(f"{topic.name} is owned by {topic.owner.value}, not this client")
        if topic.name in self._handlers:
            raise ValueError(f"{topic.name} already has a handler")

        async def answer(call: Call, websocket: ClientConnection) -> None:
            reply = Reply(call_id=call.call_id, ok=True)
            try:
                await handler(topic.message.FromString(call.payload), call.sender)
            except CallError as error:
                reply.ok, reply.error = False, str(error)
            except Exception:
                log.exception("handling %s failed", topic.name)
                reply.ok, reply.error = False, f"{self._name} failed to handle {topic.name}"
            # The call_id means something only on the connection the call came by.
            with contextlib.suppress(ConnectionClosed):
                await websocket.send(Frame(reply=reply).SerializeToString())

        self._handlers[topic.name] = answer
        connection = self._connection
        if connection is not None:
            with contextlib.suppress(ConnectionClosed):
                await connection.websocket.send(
                    Frame(serve=Serve(topics=[topic.name])).SerializeToString()
                )

    async def retained[M: Message](self, topic: Topic[M]) -> M | None:
        """The hub's current value of a state topic, or None when it has none.

        Waits for a connection and a round trip to the hub, so a retained value has arrived
        by the time this returns.
        """
        if topic.kind is not Kind.STATE:
            raise ValueError(f"{topic.name} is a {topic.kind.value} topic; only state is retained")
        await self._ensure_subscribed(topic.name)
        while True:
            connection = await self._wait_connection()
            try:
                await self._round_trip(connection)
                break
            except (ConnectionClosed, HubDisconnectedError):
                await connection.ended.wait()
        publish = self._retained.get(topic.name)
        return None if publish is None else topic.message.FromString(publish.payload)

    async def call[M: Message](self, topic: Topic[M], message: M) -> None:
        """Send a request to the owner of a command topic and wait for its reply.

        Raises CallError when the owner refuses it, and HubDisconnectedError when the connection
        ends first. A call is never resent: it may already have run.
        """
        if topic.kind is not Kind.COMMAND:
            raise ValueError(f"{topic.name} is a {topic.kind.value} topic, not a command")
        connection = await self._wait_connection()
        call_id = next(self._call_ids)
        reply_future = asyncio.get_running_loop().create_future()
        self._calls[call_id] = reply_future
        call = Call(call_id=call_id, topic=topic.name, payload=message.SerializeToString())
        try:
            await connection.websocket.send(Frame(call=call).SerializeToString())
            reply = await reply_future
        except ConnectionClosed as error:
            raise HubDisconnectedError(f"lost the hub while calling {topic.name}") from error
        finally:
            self._calls.pop(call_id, None)
        if not reply.ok:
            raise CallError(reply.error)

    async def _run(self) -> None:
        delay_s = _RECONNECT_MIN_S
        while True:
            connection: _Connection | None = None
            try:
                async with connect(
                    self._url, compression=None, max_size=_MAX_MESSAGE_BYTES
                ) as websocket:
                    connection = await self._open(websocket)
                    await self._serve(connection)
            except (OSError, TimeoutError, ConnectionClosed, InvalidHandshake) as error:
                if isinstance(error, ConnectionClosed) and (
                    (close := error.rcvd) is not None and close.code in _REFUSALS
                ):
                    raise HubRefusedError(self._url, close.code, close.reason) from None
                log.warning("hub at %s unavailable: %s", self._url, error or type(error).__name__)
            if connection is not None:
                delay_s = _RECONNECT_MIN_S
            await asyncio.sleep(delay_s)
            delay_s = min(delay_s * 2, _RECONNECT_MAX_S)

    async def _open(self, websocket: ClientConnection) -> "_Connection":
        """Handshake: Hello, Welcome, renew subscriptions, then one TimeSync round trip.

        The hub answers frames in order, so once the TimeSync reply is in, every retained
        value it replays for the subscriptions has been received.
        """
        hello = Hello(role=self._role, client_name=self._name, token=self._token)
        await websocket.send(Frame(hello=hello).SerializeToString())
        async with asyncio.timeout(_HANDSHAKE_TIMEOUT_S):
            first = _decode_frame(await websocket.recv(decode=False))
            if not first.HasField("welcome"):
                raise HubProtocolError(f"expected Welcome, got {first.WhichOneof('body')}")
            self._last_seq.clear()
            self._retained.clear()
            self.clock.forget()
            if self._handlers:
                serve = Serve(topics=sorted(self._handlers))
                await websocket.send(Frame(serve=serve).SerializeToString())
            renewed = set(self._subscribed)
            if renewed:
                subscribe = Subscribe(topics=sorted(renewed))
                await websocket.send(Frame(subscribe=subscribe).SerializeToString())
            await websocket.send(Frame(time_sync=self.clock.request()).SerializeToString())
            while not (frame := _decode_frame(await websocket.recv(decode=False))).HasField(
                "time_sync"
            ):
                self._handle(frame, websocket)
            self.clock.update(frame.time_sync)

        datagrams = None
        if self._udp and first.welcome.udp_port:
            datagrams = await self._open_datagrams(websocket, first.welcome.udp_port)
        connection = _Connection(websocket, datagrams, first.welcome.session_token)
        self._connection = connection
        self._disconnected.clear()
        self._connected.set()
        log.info(
            "connected to %s; streams over %s",
            self._url,
            f"UDP port {first.welcome.udp_port}" if datagrams else "the WebSocket",
        )
        if missed := self._subscribed - renewed:
            subscribe = Subscribe(topics=sorted(missed))
            await websocket.send(Frame(subscribe=subscribe).SerializeToString())
        return connection

    async def _open_datagrams(
        self, websocket: ClientConnection, port: int
    ) -> asyncio.DatagramTransport:
        # The address the WebSocket actually reached: a name like "localhost" may resolve to
        # an address family the hub's UDP socket is not bound to.
        host: str = websocket.remote_address[0]
        transport, _ = await asyncio.get_running_loop().create_datagram_endpoint(
            lambda: _DatagramReceiver(self._receive_datagram), remote_addr=(host, port)
        )
        return transport

    async def _serve(self, connection: "_Connection") -> None:
        upkeep = asyncio.create_task(self._upkeep(connection))
        try:
            while True:
                frame = _decode_frame(await connection.websocket.recv(decode=False))
                self._handle(frame, connection.websocket)
        finally:
            upkeep.cancel()
            self._connection = None
            self._connected.clear()
            self._disconnected.set()
            if connection.datagrams is not None:
                connection.datagrams.close()
            pending = [*self._calls.values(), *filter(None, self._round_trips)]
            for future in pending:
                if not future.done():
                    future.set_exception(HubDisconnectedError("lost the hub"))
            self._round_trips.clear()
            connection.ended.set()

    async def _upkeep(self, connection: "_Connection") -> None:
        attach = Frame(attach_datagram=AttachDatagram(session_token=connection.session_token))
        for tick in itertools.count(1):
            if connection.datagrams is not None:
                connection.datagrams.sendto(attach.SerializeToString())
            if tick % _TIME_SYNCS_PER_ATTACH == 0:
                self._round_trips.append(None)
                try:
                    await connection.websocket.send(
                        Frame(time_sync=self.clock.request()).SerializeToString()
                    )
                except ConnectionClosed:
                    return
            await asyncio.sleep(_ATTACH_PERIOD_S)

    async def _round_trip(self, connection: "_Connection") -> None:
        done = asyncio.get_running_loop().create_future()
        self._round_trips.append(done)
        try:
            await connection.websocket.send(
                Frame(time_sync=self.clock.request()).SerializeToString()
            )
        except ConnectionClosed:
            done.cancel()
            raise
        await done

    async def _wait_connection(self) -> "_Connection":
        while (connection := self._connection) is None:
            await self._connected.wait()
        return connection

    async def _send_reliably(self, frame: bytes) -> None:
        while True:
            connection = await self._wait_connection()
            try:
                await connection.websocket.send(frame)
                return
            except ConnectionClosed:
                await connection.ended.wait()

    async def _ensure_subscribed(self, name: str) -> None:
        if name in self._subscribed:
            return
        self._subscribed.add(name)
        connection = self._connection
        if connection is None:
            return
        try:
            await connection.websocket.send(
                Frame(subscribe=Subscribe(topics=[name])).SerializeToString()
            )
        except ConnectionClosed:
            log.debug("subscription to %s waits for the next connection", name)

    def _handle(self, frame: Frame, websocket: ClientConnection) -> None:
        match frame.WhichOneof("body"):
            case "publish":
                self._deliver(frame.publish)
            case "reply":
                future = self._calls.get(frame.reply.call_id)
                if future is not None and not future.done():
                    future.set_result(frame.reply)
            case "time_sync":
                self.clock.update(frame.time_sync)
                done = self._round_trips.popleft() if self._round_trips else None
                if done is not None and not done.done():
                    done.set_result(None)
            case "call" if (answer := self._handlers.get(frame.call.topic)) is not None:
                task = asyncio.create_task(answer(frame.call, websocket))
                self._handling.add(task)
                task.add_done_callback(self._handling.discard)
            case body:
                raise HubProtocolError(f"the hub sent an unexpected {body} frame")

    def _receive_datagram(self, data: bytes) -> None:
        try:
            frame = Frame.FromString(data)
        except DecodeError:
            log.debug("ignoring an undecodable datagram")
            return
        if frame.HasField("publish"):
            self._deliver(frame.publish)

    def _deliver(self, publish: Publish) -> None:
        topic = topics.BY_NAME.get(publish.topic)
        if topic is None:
            log.debug("ignoring unknown topic %r", publish.topic)
            return
        if topic.kind is Kind.STREAM:
            # A stream sample can reach us by datagram and by WebSocket; the hub numbers
            # each topic once, so the higher seq is the newer sample.
            if publish.seq <= self._last_seq.get(topic.name, 0):
                return
            self._last_seq[topic.name] = publish.seq
            for inbox in self._inboxes.get(topic.name, ()):
                inbox.put(publish)
        else:
            self._accept_state(publish)

    def _accept_state(self, publish: Publish) -> None:
        self._retained[publish.topic] = publish
        for inbox in self._inboxes.get(publish.topic, ()):
            inbox.put(publish)

    def _open_subscription[M: Message, T](
        self, topic: Topic[M], decode: Callable[[Publish], T]
    ) -> "Subscription[T]":
        if topic.kind is Kind.COMMAND:
            raise ValueError(f"{topic.name} is a command topic; call it instead")
        inbox = _Inbox(latest_only=topic.kind is Kind.STREAM)
        self._inboxes.setdefault(topic.name, weakref.WeakSet()).add(inbox)
        if (retained := self._retained.get(topic.name)) is not None:
            inbox.put(retained)
        return Subscription(topic.name, inbox, decode, self._ensure_subscribed)


class Subscription[T]:
    """An async iterator over one topic, from `HubClient.subscribe` or `HubClient.deliveries`.

    Subscribes at the hub on the first wait. A cancelled wait (a timeout, say) loses nothing
    and the next one continues; the subscription ends when it is no longer referenced.
    """

    def __init__(
        self,
        topic_name: str,
        inbox: "_Inbox",
        decode: Callable[[Publish], T],
        ensure_subscribed: Callable[[str], Awaitable[None]],
    ) -> None:
        self._topic_name = topic_name
        self._inbox = inbox
        self._decode = decode
        self._ensure_subscribed = ensure_subscribed

    def __aiter__(self) -> Self:
        return self

    async def __anext__(self) -> T:
        await self._ensure_subscribed(self._topic_name)
        return self._decode(await self._inbox.get())


@dataclass(eq=False)
class _Connection:
    websocket: ClientConnection
    datagrams: asyncio.DatagramTransport | None
    session_token: int
    ended: asyncio.Event = field(default_factory=asyncio.Event)


class _Inbox:
    """Publishes waiting for one subscriber; with `latest_only`, just the newest."""

    def __init__(self, latest_only: bool) -> None:
        self._payloads: deque[Publish] = deque(maxlen=1 if latest_only else None)
        self._ready = asyncio.Event()

    def put(self, payload: Publish) -> None:
        self._payloads.append(payload)
        self._ready.set()

    async def get(self) -> Publish:
        while not self._payloads:
            self._ready.clear()
            await self._ready.wait()
        return self._payloads.popleft()


class _DatagramReceiver(asyncio.DatagramProtocol):
    def __init__(self, receive: Callable[[bytes], None]) -> None:
        self._receive = receive

    def datagram_received(self, data: bytes, addr: tuple[str | object, ...]) -> None:
        self._receive(data)

    def error_received(self, exc: Exception) -> None:
        # ICMP "port unreachable" while the hub restarts; the WebSocket notices it too.
        log.debug("UDP error: %s", exc)


def _decode_frame(data: bytes) -> Frame:
    try:
        return Frame.FromString(data)
    except DecodeError as error:
        raise HubProtocolError("the hub sent an undecodable frame") from error
