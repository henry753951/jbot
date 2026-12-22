from google.protobuf.internal import containers as _containers
from google.protobuf.internal import enum_type_wrapper as _enum_type_wrapper
from google.protobuf import descriptor as _descriptor
from google.protobuf import message as _message
from collections.abc import Iterable as _Iterable, Mapping as _Mapping
from typing import ClassVar as _ClassVar, Optional as _Optional, Union as _Union

DESCRIPTOR: _descriptor.FileDescriptor

class Role(int, metaclass=_enum_type_wrapper.EnumTypeWrapper):
    __slots__ = ()
    ROLE_UNSPECIFIED: _ClassVar[Role]
    ROLE_ROBOT: _ClassVar[Role]
    ROLE_PHONE: _ClassVar[Role]
    ROLE_DASHBOARD: _ClassVar[Role]
    ROLE_SERVICE: _ClassVar[Role]

class CloseCode(int, metaclass=_enum_type_wrapper.EnumTypeWrapper):
    __slots__ = ()
    CLOSE_CODE_UNSPECIFIED: _ClassVar[CloseCode]
    CLOSE_CODE_TOKEN_REJECTED: _ClassVar[CloseCode]
    CLOSE_CODE_SERVE_CONFLICT: _ClassVar[CloseCode]
ROLE_UNSPECIFIED: Role
ROLE_ROBOT: Role
ROLE_PHONE: Role
ROLE_DASHBOARD: Role
ROLE_SERVICE: Role
CLOSE_CODE_UNSPECIFIED: CloseCode
CLOSE_CODE_TOKEN_REJECTED: CloseCode
CLOSE_CODE_SERVE_CONFLICT: CloseCode

class Frame(_message.Message):
    __slots__ = ("hello", "subscribe", "publish", "call", "reply", "time_sync", "welcome", "attach_datagram", "serve")
    HELLO_FIELD_NUMBER: _ClassVar[int]
    SUBSCRIBE_FIELD_NUMBER: _ClassVar[int]
    PUBLISH_FIELD_NUMBER: _ClassVar[int]
    CALL_FIELD_NUMBER: _ClassVar[int]
    REPLY_FIELD_NUMBER: _ClassVar[int]
    TIME_SYNC_FIELD_NUMBER: _ClassVar[int]
    WELCOME_FIELD_NUMBER: _ClassVar[int]
    ATTACH_DATAGRAM_FIELD_NUMBER: _ClassVar[int]
    SERVE_FIELD_NUMBER: _ClassVar[int]
    hello: Hello
    subscribe: Subscribe
    publish: Publish
    call: Call
    reply: Reply
    time_sync: TimeSync
    welcome: Welcome
    attach_datagram: AttachDatagram
    serve: Serve
    def __init__(self, hello: _Optional[_Union[Hello, _Mapping]] = ..., subscribe: _Optional[_Union[Subscribe, _Mapping]] = ..., publish: _Optional[_Union[Publish, _Mapping]] = ..., call: _Optional[_Union[Call, _Mapping]] = ..., reply: _Optional[_Union[Reply, _Mapping]] = ..., time_sync: _Optional[_Union[TimeSync, _Mapping]] = ..., welcome: _Optional[_Union[Welcome, _Mapping]] = ..., attach_datagram: _Optional[_Union[AttachDatagram, _Mapping]] = ..., serve: _Optional[_Union[Serve, _Mapping]] = ...) -> None: ...

class Hello(_message.Message):
    __slots__ = ("role", "client_name", "token")
    ROLE_FIELD_NUMBER: _ClassVar[int]
    CLIENT_NAME_FIELD_NUMBER: _ClassVar[int]
    TOKEN_FIELD_NUMBER: _ClassVar[int]
    role: Role
    client_name: str
    token: str
    def __init__(self, role: _Optional[_Union[Role, str]] = ..., client_name: _Optional[str] = ..., token: _Optional[str] = ...) -> None: ...

class Welcome(_message.Message):
    __slots__ = ("session_token", "udp_port")
    SESSION_TOKEN_FIELD_NUMBER: _ClassVar[int]
    UDP_PORT_FIELD_NUMBER: _ClassVar[int]
    session_token: int
    udp_port: int
    def __init__(self, session_token: _Optional[int] = ..., udp_port: _Optional[int] = ...) -> None: ...

class AttachDatagram(_message.Message):
    __slots__ = ("session_token",)
    SESSION_TOKEN_FIELD_NUMBER: _ClassVar[int]
    session_token: int
    def __init__(self, session_token: _Optional[int] = ...) -> None: ...

class Sender(_message.Message):
    __slots__ = ("role", "name")
    ROLE_FIELD_NUMBER: _ClassVar[int]
    NAME_FIELD_NUMBER: _ClassVar[int]
    role: Role
    name: str
    def __init__(self, role: _Optional[_Union[Role, str]] = ..., name: _Optional[str] = ...) -> None: ...

class Serve(_message.Message):
    __slots__ = ("topics",)
    TOPICS_FIELD_NUMBER: _ClassVar[int]
    topics: _containers.RepeatedScalarFieldContainer[str]
    def __init__(self, topics: _Optional[_Iterable[str]] = ...) -> None: ...

class Subscribe(_message.Message):
    __slots__ = ("topics", "remove_streams")
    TOPICS_FIELD_NUMBER: _ClassVar[int]
    REMOVE_STREAMS_FIELD_NUMBER: _ClassVar[int]
    topics: _containers.RepeatedScalarFieldContainer[str]
    remove_streams: _containers.RepeatedScalarFieldContainer[str]
    def __init__(self, topics: _Optional[_Iterable[str]] = ..., remove_streams: _Optional[_Iterable[str]] = ...) -> None: ...

class Publish(_message.Message):
    __slots__ = ("topic", "seq", "sent_at_unix_ns", "payload", "sender")
    TOPIC_FIELD_NUMBER: _ClassVar[int]
    SEQ_FIELD_NUMBER: _ClassVar[int]
    SENT_AT_UNIX_NS_FIELD_NUMBER: _ClassVar[int]
    PAYLOAD_FIELD_NUMBER: _ClassVar[int]
    SENDER_FIELD_NUMBER: _ClassVar[int]
    topic: str
    seq: int
    sent_at_unix_ns: int
    payload: bytes
    sender: Sender
    def __init__(self, topic: _Optional[str] = ..., seq: _Optional[int] = ..., sent_at_unix_ns: _Optional[int] = ..., payload: _Optional[bytes] = ..., sender: _Optional[_Union[Sender, _Mapping]] = ...) -> None: ...

class Call(_message.Message):
    __slots__ = ("call_id", "topic", "payload", "sender")
    CALL_ID_FIELD_NUMBER: _ClassVar[int]
    TOPIC_FIELD_NUMBER: _ClassVar[int]
    PAYLOAD_FIELD_NUMBER: _ClassVar[int]
    SENDER_FIELD_NUMBER: _ClassVar[int]
    call_id: int
    topic: str
    payload: bytes
    sender: Sender
    def __init__(self, call_id: _Optional[int] = ..., topic: _Optional[str] = ..., payload: _Optional[bytes] = ..., sender: _Optional[_Union[Sender, _Mapping]] = ...) -> None: ...

class Reply(_message.Message):
    __slots__ = ("call_id", "ok", "error")
    CALL_ID_FIELD_NUMBER: _ClassVar[int]
    OK_FIELD_NUMBER: _ClassVar[int]
    ERROR_FIELD_NUMBER: _ClassVar[int]
    call_id: int
    ok: bool
    error: str
    def __init__(self, call_id: _Optional[int] = ..., ok: _Optional[bool] = ..., error: _Optional[str] = ...) -> None: ...

class TimeSync(_message.Message):
    __slots__ = ("client_sent_ns", "hub_unix_ns", "round_trip_us")
    CLIENT_SENT_NS_FIELD_NUMBER: _ClassVar[int]
    HUB_UNIX_NS_FIELD_NUMBER: _ClassVar[int]
    ROUND_TRIP_US_FIELD_NUMBER: _ClassVar[int]
    client_sent_ns: int
    hub_unix_ns: int
    round_trip_us: int
    def __init__(self, client_sent_ns: _Optional[int] = ..., hub_unix_ns: _Optional[int] = ..., round_trip_us: _Optional[int] = ...) -> None: ...
