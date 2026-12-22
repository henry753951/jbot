import hmac
import itertools
import logging
import secrets
import time
from collections.abc import Awaitable, Callable, Hashable
from dataclasses import dataclass, field
from pathlib import Path
from typing import Final

from google.protobuf.message import DecodeError, Message

from jbot import topics
from jbot.topics import Kind, Owner, Topic
from jbot.v1 import hub_pb2, sync_pb2
from jbot_hub.sync.clock import hub_now_ns
from jbot_hub.sync.store import StateStore

log = logging.getLogger(__name__)

# How long a datagram address stays bound after its last AttachDatagram. Clients
# resend every few seconds; after this the session's streams fall back to the
# reliable transport.
DATAGRAM_BINDING_TIMEOUT_S: Final = 5.0

MAX_DATAGRAM_BYTES: Final = 1200
"""Largest serialized Frame sent as one datagram; larger stream frames take the session.

Below every common path MTU after IP and UDP headers, so no datagram is fragmented: one lost
fragment loses the whole datagram, which would make large frames on Wi-Fi likely drops.
`jbot_client` applies the same limit in the other direction.
"""

type Send = Callable[[bytes, str | None], None]
"""Delivers one serialized Frame to a remote client. Must not block.

The second argument names the stream topic the frame carries, or is None for a frame that
must arrive, in order. A newer frame of a stream topic supersedes an unsent older one: the
transport should drop the older frame so a slow client gets the newest sample, not a backlog.
"""

type Close = Callable[[int, str], None]
"""Closes the connection to a remote client with a WebSocket close code and reason, after the
frames already sent. Must not block."""

type _SendDatagram = Callable[[bytes], None]

_ROLES = {
    sync_pb2.ROLE_ROBOT: Owner.ROBOT,
    sync_pb2.ROLE_PHONE: Owner.PHONE,
    sync_pb2.ROLE_DASHBOARD: Owner.DASHBOARD,
    sync_pb2.ROLE_SERVICE: Owner.SERVICE,
}


class ProtocolError(Exception):
    """A frame or call that breaks the topic contract. The hub refuses it."""


@dataclass(frozen=True)
class Session:
    """A remote client attached by a transport.

    The transport passes every received frame to `receive`, which raises
    ProtocolError when the client breaks the contract, and calls `close` once
    the connection ends.
    """

    receive: Callable[[bytes], Awaitable[None]]
    close: Callable[[], None]


@dataclass(frozen=True)
class DatagramChannel[A: Hashable]:
    """The hub's side of a datagram socket, opened by a datagram transport.

    The transport passes every received datagram and its sender address to
    `receive` and calls `close` when the socket closes. Datagrams are untrusted:
    anything that is not a valid AttachDatagram or `stream` Publish from a bound
    address is dropped, never raised.
    """

    receive: Callable[[bytes, A], None]
    close: Callable[[], None]


@dataclass(frozen=True)
class _DatagramRoute:
    address: Hashable
    send: _SendDatagram
    expires_at: float
    """`time.monotonic()` deadline."""


@dataclass(eq=False)
class _Peer:
    send: Send
    close: Close
    role: Owner | None = None
    identity: sync_pb2.Sender = field(default_factory=sync_pb2.Sender)
    connected_at_ns: int = 0
    round_trip_us: int = 0
    token: int = 0
    datagram: _DatagramRoute | None = None
    last_seq: dict[str, int] = field(default_factory=dict[str, int])
    subscriptions: set[str] = field(default_factory=set[str])
    refused: bool = False
    """Set once the hub closed the connection; frames still in flight are ignored."""


@dataclass(frozen=True)
class _ForwardedCall:
    caller: _Peer
    caller_call_id: int
    server: _Peer


class Hub:
    """Routes topics between remote sessions and keeps retained state.

    Clients attach through a transport with `connect` and speak `jbot.v1.Frame`;
    a datagram transport adds `open_datagrams`, over which attached sessions
    exchange their streams. The hub publishes hub-owned topics (hub/presence)
    itself and relays calls to the session that serves the command.
    """

    def __init__(self, state_dir: Path, token: str | None = None) -> None:
        """With a `token`, only clients whose Hello carries it may connect."""
        self._token = token
        self._store = StateStore(state_dir)
        self._seq: dict[str, int] = {}
        self._retained: dict[str, sync_pb2.Publish] = {}
        self._remote: dict[str, set[_Peer]] = {}
        # Insertion-ordered: hub/presence lists peers in the order they connected.
        self._peers: dict[_Peer, None] = {}
        self._servers: dict[str, _Peer] = {}
        self._forwarded: dict[int, _ForwardedCall] = {}
        self._call_ids = itertools.count(1)
        self._tokens: dict[int, _Peer] = {}
        self._datagram_peers: dict[Hashable, _Peer] = {}
        self._udp_port = 0
        no_sender = sync_pb2.Sender()
        for topic in topics.ALL:
            if topic.persist and (payload := self._restore(topic)) is not None:
                self._retained[topic.name] = self._stamp(topic, hub_now_ns(), payload, no_sender)
        self._publish_presence()

    def connect(self, send: Send, close: Close) -> Session:
        peer = _Peer(send, close)
        return Session(
            receive=lambda data: self._receive(peer, data),
            close=lambda: self._disconnect(peer),
        )

    def open_datagrams[A: Hashable](
        self, port: int, send_to: Callable[[bytes, A], None]
    ) -> DatagramChannel[A]:
        """Carry `stream` topics over a datagram socket bound to `port`.

        Welcome announces `port` to clients from now on. `send_to` must not block.
        """
        if self._udp_port:
            raise RuntimeError("a datagram channel is already open")
        self._udp_port = port

        def close() -> None:
            self._udp_port = 0
            for peer in self._datagram_peers.values():
                peer.datagram = None
            self._datagram_peers.clear()

        return DatagramChannel(
            receive=lambda data, address: self._receive_datagram(data, address, send_to),
            close=close,
        )

    def retained[M: Message](self, topic: Topic[M]) -> M | None:
        _require_registered(topic)
        publish = self._retained.get(topic.name)
        return None if publish is None else topic.message.FromString(publish.payload)

    def _restore[M: Message](self, topic: Topic[M]) -> bytes | None:
        """The persisted payload of `topic`, unless it does not decode.

        Replaying a damaged file would break every subscriber of the topic, the robot agent
        among them for control/state; its next publish overwrites the file.
        """
        payload = self._store.load(topic.name)
        if payload is None:
            return None
        try:
            _decode(topic.message, payload)
        except ProtocolError as error:
            log.warning("not restoring %s: %s", topic.name, error)
            return None
        return payload

    def _publish_presence(self) -> None:
        presence = hub_pb2.Presence(
            peers=[
                hub_pb2.Peer(
                    role=peer.identity.role,
                    name=peer.identity.name,
                    connected_at_unix_ns=peer.connected_at_ns,
                    round_trip_us=peer.round_trip_us,
                )
                for peer in self._peers
            ]
        )
        payload = presence.SerializeToString()
        self._dispatch(
            topics.HUB_PRESENCE, hub_now_ns(), payload, origin=None, sender=sync_pb2.Sender()
        )

    def _stamp[M: Message](
        self, topic: Topic[M], sent_at_ns: int, payload: bytes, sender: sync_pb2.Sender
    ) -> sync_pb2.Publish:
        # Subscribers see the hub as the publisher, so the hub numbers what it
        # forwards; publishers' own seq values only matter on the way in.
        seq = self._seq.get(topic.name, 0) + 1
        self._seq[topic.name] = seq
        return sync_pb2.Publish(
            topic=topic.name, seq=seq, sent_at_unix_ns=sent_at_ns, payload=payload, sender=sender
        )

    def _dispatch[M: Message](
        self,
        topic: Topic[M],
        sent_at_ns: int,
        payload: bytes,
        origin: _Peer | None,
        sender: sync_pb2.Sender,
    ) -> None:
        publish = self._stamp(topic, sent_at_ns, payload, sender)
        if topic.kind is Kind.STATE:
            self._retained[topic.name] = publish
            if topic.persist:
                self._store.save(topic.name, payload)
        subscribers = self._remote.get(topic.name)
        if not subscribers:
            return
        frame = sync_pb2.Frame(publish=publish).SerializeToString()
        stream = topic.name if topic.kind is Kind.STREAM else None
        fits_datagram = stream is not None and len(frame) <= MAX_DATAGRAM_BYTES
        for peer in list(subscribers):
            if peer is origin:
                continue
            route = self._datagram_route(peer) if fits_datagram else None
            if route is None:
                peer.send(frame, stream)
            else:
                route.send(frame)

    async def _receive(self, peer: _Peer, data: bytes) -> None:
        if peer.refused:
            return
        frame = _decode(sync_pb2.Frame, data)
        body = frame.WhichOneof("body")
        if body == "hello":
            self._hello(peer, frame.hello)
            return
        if peer.role is None:
            raise ProtocolError("the first frame must be Hello")
        match body:
            case "subscribe":
                self._subscribe(peer, frame.subscribe)
            case "publish":
                self._publish(peer, peer.role, frame.publish)
            case "serve":
                self._serve(peer, frame.serve)
            case "call":
                self._call(peer, frame.call)
            case "reply":
                self._relay_reply(peer, frame.reply)
            case "time_sync":
                self._note_round_trip(peer, frame.time_sync.round_trip_us)
                reply = sync_pb2.Frame()
                reply.time_sync.client_sent_ns = frame.time_sync.client_sent_ns
                # Stamped as the last step before the reply is handed to the
                # transport: the client pairs it with the midpoint of its round trip.
                reply.time_sync.hub_unix_ns = hub_now_ns()
                peer.send(reply.SerializeToString(), None)
            case _:
                raise ProtocolError(f"clients may not send {body} frames")

    def _disconnect(self, peer: _Peer) -> None:
        for name in peer.subscriptions:
            self._remote[name].discard(peer)
        peer.subscriptions.clear()
        self._tokens.pop(peer.token, None)
        self._unbind_datagrams(peer)
        for name in [name for name, server in self._servers.items() if server is peer]:
            del self._servers[name]
        for call_id, call in list(self._forwarded.items()):
            if call.server is peer:
                del self._forwarded[call_id]
                self._reply_to(call, ok=False, error=f"{peer.identity.name} went away")
            elif call.caller is peer:
                del self._forwarded[call_id]
        if peer in self._peers:
            del self._peers[peer]
            log.info("%s disconnected", peer.identity.name or "client")
            self._publish_presence()

    def _hello(self, peer: _Peer, hello: sync_pb2.Hello) -> None:
        if peer.role is not None:
            raise ProtocolError("Hello was already sent")
        if self._token is not None and not hmac.compare_digest(
            hello.token.encode(), self._token.encode()
        ):
            reason = "access token rejected" if hello.token else "this hub requires an access token"
            log.warning("refused %r: %s", hello.client_name, reason)
            self._refuse(peer, sync_pb2.CLOSE_CODE_TOKEN_REJECTED, reason)
            return
        role = _ROLES.get(hello.role)
        if role is None:
            raise ProtocolError(f"role {sync_pb2.Role.Name(hello.role)} cannot connect")
        peer.role = role
        peer.identity = sync_pb2.Sender(role=hello.role, name=hello.client_name)
        peer.connected_at_ns = hub_now_ns()
        peer.token = self._new_token()
        self._tokens[peer.token] = peer
        log.info("%s connected as %s", hello.client_name or "client", role.value)
        welcome = sync_pb2.Welcome(session_token=peer.token, udp_port=self._udp_port)
        peer.send(sync_pb2.Frame(welcome=welcome).SerializeToString(), None)
        self._peers[peer] = None
        self._publish_presence()

    def _refuse(self, peer: _Peer, code: int, reason: str) -> None:
        peer.refused = True
        peer.close(code, reason)
        self._disconnect(peer)

    def _note_round_trip(self, peer: _Peer, round_trip_us: int) -> None:
        if round_trip_us and round_trip_us != peer.round_trip_us:
            peer.round_trip_us = round_trip_us
            self._publish_presence()

    def _new_token(self) -> int:
        while (token := secrets.randbits(64)) == 0 or token in self._tokens:
            pass
        return token

    def _receive_datagram[A: Hashable](
        self, data: bytes, address: A, send_to: Callable[[bytes, A], None]
    ) -> None:
        try:
            frame = _decode(sync_pb2.Frame, data)
        except ProtocolError:
            log.debug("ignoring undecodable datagram from %s", address)
            return
        match frame.WhichOneof("body"):
            case "attach_datagram":
                self._attach_datagrams(
                    frame.attach_datagram.session_token,
                    address,
                    lambda payload: send_to(payload, address),
                )
            case "publish":
                self._receive_datagram_publish(frame.publish, address)
            case body:
                log.debug("ignoring %s datagram from %s", body, address)

    def _attach_datagrams(self, token: int, address: Hashable, send: _SendDatagram) -> None:
        peer = self._tokens.get(token)
        if peer is None:
            log.debug("ignoring AttachDatagram with an unknown session token from %s", address)
            return
        if peer.datagram is not None and peer.datagram.address != address:
            self._unbind_datagrams(peer)
        displaced = self._datagram_peers.get(address)
        if displaced is not None and displaced is not peer:
            self._unbind_datagrams(displaced)
        self._datagram_peers[address] = peer
        expires_at = time.monotonic() + DATAGRAM_BINDING_TIMEOUT_S
        peer.datagram = _DatagramRoute(address, send, expires_at)

    def _receive_datagram_publish(self, publish: sync_pb2.Publish, address: Hashable) -> None:
        peer = self._datagram_peers.get(address)
        if peer is None or peer.role is None or self._datagram_route(peer) is None:
            log.debug("ignoring Publish from unbound address %s", address)
            return
        topic = topics.BY_NAME.get(publish.topic)
        if topic is None or topic.kind is not Kind.STREAM:
            log.debug("ignoring datagram Publish on %r: not a stream topic", publish.topic)
            return
        try:
            self._publish(peer, peer.role, publish)
        except ProtocolError as error:
            log.warning("dropping datagram from %s: %s", address, error)

    def _datagram_route(self, peer: _Peer) -> _DatagramRoute | None:
        """The peer's bound datagram route, or None (dropping it) once it has expired."""
        route = peer.datagram
        if route is None or time.monotonic() < route.expires_at:
            return route
        self._unbind_datagrams(peer)
        return None

    def _unbind_datagrams(self, peer: _Peer) -> None:
        if peer.datagram is None:
            return
        if self._datagram_peers.get(peer.datagram.address) is peer:
            del self._datagram_peers[peer.datagram.address]
        peer.datagram = None

    def _subscribe(self, peer: _Peer, subscribe: sync_pb2.Subscribe) -> None:
        requested = [_lookup(name) for name in subscribe.topics]
        for topic in requested:
            _require_subscribable(topic)
        removed = [_lookup(name) for name in subscribe.remove_streams]
        for topic in removed:
            if topic.kind is not Kind.STREAM:
                raise ProtocolError("only streams can be removed")
        for topic in removed:
            if topic.name in peer.subscriptions:
                peer.subscriptions.remove(topic.name)
                self._remote[topic.name].discard(peer)
        for topic in requested:
            if topic.name in peer.subscriptions:
                continue
            peer.subscriptions.add(topic.name)
            self._remote.setdefault(topic.name, set()).add(peer)
            if (retained := self._retained.get(topic.name)) is not None:
                peer.send(sync_pb2.Frame(publish=retained).SerializeToString(), None)

    def _publish(self, peer: _Peer, role: Owner, publish: sync_pb2.Publish) -> None:
        topic = _lookup(publish.topic)
        _require_publisher(topic, role)
        if topic.kind is Kind.STREAM:
            last = peer.last_seq.get(topic.name)
            if last is not None and publish.seq <= last:
                return
            peer.last_seq[topic.name] = publish.seq
        payload = publish.payload
        _decode(topic.message, payload)
        self._dispatch(topic, publish.sent_at_unix_ns, payload, origin=peer, sender=peer.identity)

    def _serve(self, peer: _Peer, serve: sync_pb2.Serve) -> None:
        requested = [_lookup(name) for name in serve.topics]
        for topic in requested:
            if topic.kind is not Kind.COMMAND:
                raise ProtocolError(f"{topic.name} is a {topic.kind.value} topic, not a command")
            if topic.owner is not peer.role:
                raise ProtocolError(f"only the {topic.owner.value} may serve {topic.name}")
        servers = {
            server
            for topic in requested
            if (server := self._servers.get(topic.name)) is not None and server is not peer
        }
        if other := next((s for s in servers if s.identity != peer.identity), None):
            log.warning(
                "refused %s: %s already serves these commands", _describe(peer), _describe(other)
            )
            self._refuse(
                peer,
                sync_pb2.CLOSE_CODE_SERVE_CONFLICT,
                f"another {_describe(other)} is already connected to this hub",
            )
            return
        for replaced in servers:
            log.info("%s replaces its previous connection", _describe(peer))
            self._refuse(
                replaced,
                sync_pb2.CLOSE_CODE_SERVE_CONFLICT,
                f"a newer connection of {_describe(peer)} replaced this one",
            )
        for topic in requested:
            self._servers[topic.name] = peer

    def _call(self, peer: _Peer, call: sync_pb2.Call) -> None:
        topic = _lookup(call.topic)
        if topic.kind is not Kind.COMMAND:
            raise ProtocolError(f"{topic.name} is a {topic.kind.value} topic, not a command")
        _decode(topic.message, call.payload)
        server = self._servers.get(topic.name)
        if server is None:
            reply = sync_pb2.Reply(
                call_id=call.call_id,
                ok=False,
                error=f"nothing serves {topic.name}; is the {topic.owner.value} connected?",
            )
            peer.send(sync_pb2.Frame(reply=reply).SerializeToString(), None)
            return
        call_id = next(self._call_ids)
        self._forwarded[call_id] = _ForwardedCall(peer, call.call_id, server)
        forwarded = sync_pb2.Call(
            call_id=call_id, topic=topic.name, payload=call.payload, sender=peer.identity
        )
        server.send(sync_pb2.Frame(call=forwarded).SerializeToString(), None)

    def _relay_reply(self, peer: _Peer, reply: sync_pb2.Reply) -> None:
        call = self._forwarded.get(reply.call_id)
        if call is None or call.server is not peer:
            raise ProtocolError(f"Reply to call {reply.call_id}, which was not forwarded to it")
        del self._forwarded[reply.call_id]
        self._reply_to(call, ok=reply.ok, error=reply.error)

    def _reply_to(self, call: _ForwardedCall, *, ok: bool, error: str) -> None:
        reply = sync_pb2.Reply(call_id=call.caller_call_id, ok=ok, error=error)
        call.caller.send(sync_pb2.Frame(reply=reply).SerializeToString(), None)


def _describe(peer: _Peer) -> str:
    """The peer as people know it, e.g. "robot 'jetbot'"."""
    role = "client" if peer.role is None else peer.role.value
    return f"{role} {peer.identity.name!r}"


def _lookup(name: str) -> Topic[Message]:
    topic = topics.BY_NAME.get(name)
    if topic is None:
        raise ProtocolError(f"unknown topic {name!r}")
    return topic


def _require_registered[M: Message](topic: Topic[M]) -> None:
    if topics.BY_NAME.get(topic.name) != topic:
        raise ProtocolError(f"{topic.name} is not in the generated topic registry")


def _require_subscribable[M: Message](topic: Topic[M]) -> None:
    if topic.kind is Kind.COMMAND:
        raise ProtocolError(f"{topic.name} is a command topic; call it instead")


def _require_publisher[M: Message](topic: Topic[M], role: Owner) -> None:
    _require_subscribable(topic)
    if topic.owner not in (role, Owner.ANY):
        raise ProtocolError(
            f"{role.value} may not publish {topic.name} (owner {topic.owner.value})"
        )


def _decode[M: Message](message_type: type[M], data: bytes) -> M:
    try:
        return message_type.FromString(data)
    except DecodeError as error:
        raise ProtocolError(
            f"payload is not a valid {message_type.DESCRIPTOR.full_name}"
        ) from error
